-- EveryParrot care game: record_care_action (8 actions) only
-- 2) public.record_care_action(p_action text) — 돌봄 행동 기록 + 하루 미션 완료 시 +1점
--    security definer. authenticated 전용. KST 서버 시각 기준으로 검증하므로
--    클라이언트 devtools 로 하루에 2점 이상 받을 수 없음.
-- ---------------------------------------------------------------------------
create or replace function public.record_care_action(p_action text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid     uuid := auth.uid();
  v_now_kst timestamp := (now() at time zone 'Asia/Seoul');
  v_today   date := v_now_kst::date;
  v_month   text := to_char(v_now_kst::date, 'YYYY-MM');
  v_action  text := lower(btrim(coalesce(p_action, '')));
  v_row     public.care_progress%rowtype;
  v_actions jsonb;
  v_done    boolean;
  v_just    boolean := false;
begin
  if v_uid is null then
    raise exception '로그인이 필요합니다. (authentication required)' using errcode = '28000';
  end if;

  if v_action not in ('feed', 'water', 'bath', 'clean', 'pet_head', 'kiss', 'toy', 'sleep') then
    raise exception '알 수 없는 돌봄 행동입니다: % (허용: feed, water, bath, clean, pet_head, kiss, toy, sleep)', coalesce(p_action, 'null')
      using errcode = '22023';
  end if;

  -- (a) 행이 없으면 하나 만들고, 있으면 잠가서 읽는다 (동시 클릭 직렬화)
  insert into public.care_progress (user_id) values (v_uid)
  on conflict (user_id) do nothing;

  select * into v_row
    from public.care_progress
   where user_id = v_uid
   for update;

  -- (b) KST 날짜가 바뀌었으면 오늘 행동 초기화 후 p_action 추가 (중복 추가 없음)
  v_actions := case
                 when v_row.today_date is distinct from v_today then '[]'::jsonb
                 else coalesce(v_row.today_actions, '[]'::jsonb)
               end;
  if not (v_actions ? v_action) then
    v_actions := v_actions || to_jsonb(v_action);
  end if;

  v_done := (v_actions ? 'feed') and (v_actions ? 'water') and (v_actions ? 'bath')
            and (v_actions ? 'clean') and (v_actions ? 'pet_head') and (v_actions ? 'kiss')
            and (v_actions ? 'toy') and (v_actions ? 'sleep');

  -- (c) 8가지 모두 완료 && 오늘 아직 미션 완료 전 → +1점
  if v_done and v_row.last_mission_date is distinct from v_today then
    update public.care_progress cp
       set today_date        = v_today,
           today_actions     = v_actions,
           points            = cp.points + 1,
           monthly_points    = case when cp.points_month = v_month then cp.monthly_points + 1 else 1 end,
           points_month      = v_month,
           streak            = case when cp.last_mission_date = v_today - 1 then cp.streak + 1 else 1 end,
           last_mission_date = v_today,
           updated_at        = now()
     where cp.user_id = v_uid
    returning cp.* into v_row;
    v_just := true;
  else
    -- 미션 완료 전: 날짜/월이 바뀐 경우만 초기화하고 오늘 행동만 갱신.
    -- 끊긴 연속일(마지막 달성일이 어제보다 이전)은 0으로 정리해 화면 표시가 실제와 맞게 함.
    update public.care_progress cp
       set today_date     = v_today,
           today_actions  = v_actions,
           monthly_points = case when cp.points_month = v_month then cp.monthly_points else 0 end,
           points_month   = v_month,
           streak         = case
                              when cp.last_mission_date is null then cp.streak
                              when cp.last_mission_date >= v_today - 1 then cp.streak
                              else 0
                            end,
           updated_at     = now()
     where cp.user_id = v_uid
    returning cp.* into v_row;
  end if;

  return to_jsonb(v_row) || jsonb_build_object('mission_just_completed', v_just);
end;
$$;

revoke all on function public.record_care_action(text) from public, anon, authenticated;
grant execute on function public.record_care_action(text) to authenticated, service_role;
