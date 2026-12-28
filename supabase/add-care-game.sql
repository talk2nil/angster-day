-- EveryParrot · 돌봐주기 게임(Care Game) · 배지 · 랭킹 SQL
-- Created: 2026-12-28
-- Supabase SQL Editor (프로젝트 everyparrot / kwcxpgykzfjeqhhtywhu, postgres 권한)에서 1회 실행.
-- 여러 번 실행해도 안전한(idempotent) 스크립트입니다.
--
-- 확정 정책 (2026-12-28 남일님 확정 · 같은 날 8종으로 확장)
--  - 매일 KST(Asia/Seoul) 기준 8가지 완료 → +3점 (하루 최대 3점) — 돌보기는 어려워서 3점!
--    밥(feed)·물(water)·목욕(bath)·똥 치우기(clean)·머리 쓰다듬기(pet_head)·뽀뽀하기(kiss)·장난감(toy)·재우기(sleep)
--  - 추가 미션: 매일 KST 기준 '쓰다듬기 50~100회 중 오늘의 랜덤 목표'(record_pet_strokes) 완료 → +1점 (하루 최대 1점)
--    → 하루 최대 +4점 (돌보기 +3점, 쓰다듬기 +1점). 연속일(streak)은 하루에 한 번만 늘어남.
--  - 누적 점수(points)는 빠진 날이 있어도 줄지 않음
--  - 월간 점수(monthly_points)는 KST 'YYYY-MM'(points_month) 기준으로 새 달이면 0부터 다시 쌓임
--  - 연속 달성일(streak): 마지막 달성일이 어제(v_today - 1)면 +1, 아니면 1로 시작
--  - 배지: 🥚 egg(1) 🐣 chick(3) 🪶 feather(7) 🌻 sunflower(30) 👑 crown(100) 🌈 rainbow(365)
--          특별: founder(NO. 001~010 = passports.no_seq 0~9, 승인된 패스포트) / collab_star(합동 영상 완료)
--  - 랭킹·배지에는 실명·이메일·user UUID를 절대 노출하지 않음 (앵무새 이름 또는 '익명 집사' / 'Parrot Friend')
--
-- 보안 요약
--  - public.care_progress: RLS 활성. authenticated 에게는 SELECT(본인 행 또는 관리자)만 부여.
--    INSERT/UPDATE 테이블 권한은 주지 않음 → REST API로 points를 직접 조작(PATCH/POST) 불가.
--    포인트 적립/오늘 행동 기록은 오직 security definer RPC public.record_care_action() 만 수행.
--  - record_care_action: authenticated 만 EXECUTE (anon 은 REVOKE).
--  - get_care_leaderboard: anon + authenticated 모두 EXECUTE. 안전한 공개 필드만 반환.

-- ---------------------------------------------------------------------------
-- 0) 스키마 사용 권한 (기존 프로젝트에서 이미 부여됨 — 재실행 대비 포함)
-- ---------------------------------------------------------------------------
grant usage on schema public to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 1) public.care_progress — 회원별 돌봐주기 진행 상황 (1인 1행)
-- ---------------------------------------------------------------------------
create table if not exists public.care_progress (
  user_id uuid primary key references auth.users(id) on delete cascade,
  points integer not null default 0 check (points >= 0),
  monthly_points integer not null default 0 check (monthly_points >= 0),
  points_month text not null default '',
  streak integer not null default 0 check (streak >= 0),
  last_mission_date date,
  today_date date,
  today_actions jsonb not null default '[]'::jsonb,
  pet_count_today integer not null default 0,
  pet_count_date date,
  last_pet_mission_date date,
  updated_at timestamptz not null default now()
);

-- 기존에 일부만 만들어진 경우에도 컬럼이 빠지지 않도록 보강 (idempotent)
alter table public.care_progress add column if not exists points integer not null default 0;
alter table public.care_progress add column if not exists monthly_points integer not null default 0;
alter table public.care_progress add column if not exists points_month text not null default '';
alter table public.care_progress add column if not exists streak integer not null default 0;
alter table public.care_progress add column if not exists last_mission_date date;
alter table public.care_progress add column if not exists today_date date;
alter table public.care_progress add column if not exists today_actions jsonb not null default '[]'::jsonb;
alter table public.care_progress add column if not exists pet_count_today integer not null default 0;
alter table public.care_progress add column if not exists pet_count_date date;
alter table public.care_progress add column if not exists last_pet_mission_date date;
alter table public.care_progress add column if not exists updated_at timestamptz not null default now();

alter table public.care_progress enable row level security;

drop policy if exists "care_progress_select_own_or_admin" on public.care_progress;
create policy "care_progress_select_own_or_admin"
  on public.care_progress for select
  to authenticated
  using (auth.uid() = user_id or public.is_admin());

drop policy if exists "care_progress_insert_own" on public.care_progress;
create policy "care_progress_insert_own"
  on public.care_progress for insert
  to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "care_progress_update_own" on public.care_progress;
create policy "care_progress_update_own"
  on public.care_progress for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- Data API GRANT (Supabase 2026-10-30 기본값 변경 대응 — 명시적 GRANT 필요)
-- 일부러 authenticated 에게 INSERT/UPDATE 를 주지 않음: 포인트는 RPC(record_care_action)로만 적립.
revoke all on table public.care_progress from public, anon, authenticated;
grant select on table public.care_progress to authenticated;
grant all on table public.care_progress to service_role;

-- ---------------------------------------------------------------------------
-- 2) public.record_care_action(p_action text) — 돌봄 행동 기록 + 하루 미션 완료 시 +3점
--    security definer. authenticated 전용. KST 서버 시각 기준으로 검증하므로
--    클라이언트 devtools 로 하루에 3점 이상(돌보기) 받을 수 없음.
--    점수 규칙(2026-12-28): 돌보기 8가지 완료 +3점 · 쓰다듬기 목표 달성 +1점 = 하루 최대 +4점.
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

  -- (c) 8가지 모두 완료 && 오늘 아직 미션 완료 전 → +3점 (돌보기 미션)
  if v_done and v_row.last_mission_date is distinct from v_today then
    update public.care_progress cp
       set today_date        = v_today,
           today_actions     = v_actions,
           points            = cp.points + 3,
           monthly_points    = case when cp.points_month = v_month then cp.monthly_points + 3 else 3 end,
           points_month      = v_month,
           streak            = case
                                 when cp.last_mission_date = v_today or cp.last_pet_mission_date = v_today then cp.streak
                                 when greatest(cp.last_mission_date, cp.last_pet_mission_date) = v_today - 1 then cp.streak + 1
                                 else 1
                               end,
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
                              when greatest(cp.last_mission_date, cp.last_pet_mission_date) is null then cp.streak
                              when cp.last_mission_date = v_today or cp.last_pet_mission_date = v_today then cp.streak
                              when greatest(cp.last_mission_date, cp.last_pet_mission_date) >= v_today - 1 then cp.streak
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

-- ---------------------------------------------------------------------------
-- 2-1) public.pet_daily_target(p_date date) — 그날(KST)의 쓰다듬기 목표 횟수 (50~100 랜덤, 날짜마다 고정)
--    FNV-1a 32bit 해시('YYYY-MM-DD') % 51 + 50 — index.html 의 petDailyTarget() 과 완전히 같은 공식.
--    날짜 문자열로만 결정되므로 폰·PC 어디서 열어도 같은 날엔 같은 숫자가 나옴.
-- ---------------------------------------------------------------------------
create or replace function public.pet_daily_target(p_date date)
returns integer
language plpgsql
immutable
as $$
declare
  v_s text    := to_char(p_date, 'YYYY-MM-DD');
  h   bigint  := 2166136261;
  i   integer;
begin
  for i in 1..length(v_s) loop
    h := ((h # ascii(substr(v_s, i, 1))) & 4294967295);
    h := ((h * 16777619) & 4294967295);
  end loop;
  return 50 + (h % 51);
end;
$$;

revoke all on function public.pet_daily_target(date) from public, anon, authenticated;
grant execute on function public.pet_daily_target(date) to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2-2) public.record_pet_strokes(p_delta integer) — 쓰다듬기 횟수 기록 + 오늘의 목표(50~100 랜덤) 달성 시 +1점
--    security definer. authenticated 전용. KST 서버 시각 기준. p_delta 는 1~250 (배치 동기화 한 번에).
--    하루 최대 1점(돌봄 미션 +3점과 별개 → 하루 최대 +4점). 누적 점수는 절대 줄지 않음.
-- ---------------------------------------------------------------------------
create or replace function public.record_pet_strokes(p_delta integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_now_kst timestamp := (now() at time zone 'Asia/Seoul');
  v_today  date := v_now_kst::date;
  v_month  text := to_char(v_now_kst::date, 'YYYY-MM');
  v_delta  integer := coalesce(p_delta, 0);
  v_row    public.care_progress%rowtype;
  v_count  integer;
  v_target integer;
  v_just   boolean := false;
begin
  if v_uid is null then
    raise exception '로그인이 필요합니다. (authentication required)' using errcode = '28000';
  end if;

  if v_delta < 1 or v_delta > 250 then
    raise exception '한 번에 기록할 수 있는 쓰다듬기 횟수는 1~250회입니다: %', v_delta using errcode = '22023';
  end if;

  insert into public.care_progress (user_id) values (v_uid)
  on conflict (user_id) do nothing;

  select * into v_row
    from public.care_progress
   where user_id = v_uid
   for update;

  -- 오늘의 목표 횟수 (KST 날짜로 결정되는 50~100 랜덤 — JS petDailyTarget() 과 같은 FNV-1a 공식)
  v_target := public.pet_daily_target(v_today);

  -- 오늘이 아니면 0부터, 오늘이면 이어서 누적 (하루 상한 5000회)
  v_count := case when v_row.pet_count_date is distinct from v_today then 0 else coalesce(v_row.pet_count_today, 0) end;
  v_count := least(5000, v_count + v_delta);

  if v_count >= v_target and v_row.last_pet_mission_date is distinct from v_today then
    -- 오늘의 목표 달성 && 오늘 아직 쓰다듬기 미션 보상 전 → +1점
    update public.care_progress cp
       set pet_count_today        = v_count,
           pet_count_date         = v_today,
           points                 = cp.points + 1,
           monthly_points         = case when cp.points_month = v_month then cp.monthly_points + 1 else 1 end,
           points_month           = v_month,
           streak                 = case
                                      when cp.last_mission_date = v_today or cp.last_pet_mission_date = v_today then cp.streak
                                      when greatest(cp.last_mission_date, cp.last_pet_mission_date) = v_today - 1 then cp.streak + 1
                                      else 1
                                    end,
           last_pet_mission_date  = v_today,
           updated_at             = now()
     where cp.user_id = v_uid
    returning cp.* into v_row;
    v_just := true;
  else
    -- 미션 완료 전: 횟수만 갱신. 월이 바뀌었으면 monthly_points 0으로, 끊긴 연속일은 0으로 정리.
    update public.care_progress cp
       set pet_count_today = v_count,
           pet_count_date  = v_today,
           monthly_points  = case when cp.points_month = v_month then cp.monthly_points else 0 end,
           points_month    = v_month,
           streak          = case
                               when greatest(cp.last_mission_date, cp.last_pet_mission_date) is null then cp.streak
                               when cp.last_mission_date = v_today or cp.last_pet_mission_date = v_today then cp.streak
                               when greatest(cp.last_mission_date, cp.last_pet_mission_date) >= v_today - 1 then cp.streak
                               else 0
                             end,
           updated_at      = now()
     where cp.user_id = v_uid
    returning cp.* into v_row;
  end if;

  return to_jsonb(v_row) || jsonb_build_object('pet_mission_just_completed', v_just, 'pet_target', v_target);
end;
$$;

revoke all on function public.record_pet_strokes(integer) from public, anon, authenticated;
grant execute on function public.record_pet_strokes(integer) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3) public.get_care_leaderboard(p_scope text default 'monthly', p_limit integer default 10)
--    공개 랭킹 (anon + authenticated). 절대 user_id·email·실명을 반환하지 않음.
--    p_scope: 'monthly' (이달의 TOP 10, KST 이번 달 monthly_points > 0)
--             'all'     (전체 누적 TOP 10, points > 0)
--    display_name 은 승인된 패스포트의 '앵무새 이름'만 (없으면 '익명 집사' / 'Parrot Friend').
--    화면에서 'NO. ' || lpad(no_seq + 1, 3, '0') || ' ' || display_name 형태로 번호를 붙일 수 있음.
--    반환: rank, display_name, display_name_en, no_seq, country_code, points, monthly_points,
--          streak, is_founder, is_collab_star, top_badge, badges[]
-- ---------------------------------------------------------------------------
create or replace function public.get_care_leaderboard(p_scope text default 'monthly', p_limit integer default 10)
returns table (
  rank integer,
  display_name text,
  display_name_en text,
  no_seq integer,
  country_code text,
  points integer,
  monthly_points integer,
  streak integer,
  is_founder boolean,
  is_collab_star boolean,
  top_badge text,
  badges text[]
)
language sql
stable
security definer
set search_path = public
as $$
  with params as (
    select
      case when lower(coalesce(p_scope, '')) = 'all' then 'all' else 'monthly' end as scope,
      (now() at time zone 'Asia/Seoul')::date as cur_date,
      to_char((now() at time zone 'Asia/Seoul')::date, 'YYYY-MM') as cur_month,
      greatest(1, least(coalesce(p_limit, 10), 100)) as lim
  ),
  base as (
    select
      cp.user_id,
      cp.points,
      cp.monthly_points,
      cp.streak,
      cp.last_mission_date,
      cp.last_pet_mission_date,
      cp.updated_at,
      case when p.scope = 'monthly' then cp.monthly_points else cp.points end as score,
      p.cur_date
    from public.care_progress cp
    cross join params p
    where (p.scope = 'monthly' and cp.points_month = p.cur_month and cp.monthly_points > 0)
       or (p.scope = 'all' and cp.points > 0)
  ),
  ranked as (
    select
      b.*,
      -- 끊긴 연속일은 0으로 계산 (마지막 달성일이 오늘/어제일 때만 유효)
      case when greatest(b.last_mission_date, b.last_pet_mission_date) is not null
                and greatest(b.last_mission_date, b.last_pet_mission_date) >= b.cur_date - 1
           then b.streak else 0 end as eff_streak,
      row_number() over (
        order by b.score desc, b.streak desc, b.updated_at asc, b.user_id asc
      ) as rn
    from base b
  ),
  top as (
    select r.* from ranked r cross join params p where r.rn <= p.lim
  ),
  who as (
    select
      t.user_id,
      t.rn,
      t.points,
      t.monthly_points,
      t.eff_streak,
      pp.id as passport_id,
      nullif(btrim(pp.name), '') as parrot_name,
      pp.no_seq as parrot_no_seq,
      pp.country as parrot_country
    from top t
    left join lateral (
      -- 가장 먼저 발급된 승인 패스포트 1개 (NO. 001 = no_seq 0)
      select pa.id, pa.name, pa.no_seq, pa.country
        from public.passports pa
       where pa.user_id = t.user_id
         and pa.status = 'approved'
       order by pa.no_seq asc nulls last, pa.created_at asc, pa.id asc
       limit 1
    ) pp on true
  ),
  flags as (
    select
      w.*,
      (w.parrot_no_seq is not null and w.parrot_no_seq between 0 and 9) as founder_flag,
      (
        w.passport_id is not null and exists (
          select 1
            from public.collab_requests cr
           where cr.status in ('approved', 'published')
             and (cr.my_passport_id = w.passport_id or cr.target_passport_id = w.passport_id)
        )
      ) as collab_flag
    from who w
  )
  select
    f.rn::integer                                   as rank,
    coalesce(f.parrot_name, '익명 집사')             as display_name,
    coalesce(f.parrot_name, 'Parrot Friend')        as display_name_en,
    f.parrot_no_seq                                 as no_seq,
    f.parrot_country                                as country_code,
    f.points                                        as points,
    f.monthly_points                                as monthly_points,
    f.eff_streak                                    as streak,
    f.founder_flag                                  as is_founder,
    f.collab_flag                                   as is_collab_star,
    case
      when f.points >= 365 then 'rainbow'
      when f.points >= 100 then 'crown'
      when f.points >= 30  then 'sunflower'
      when f.points >= 7   then 'feather'
      when f.points >= 3   then 'chick'
      when f.points >= 1   then 'egg'
      else null
    end                                             as top_badge,
    array_remove(array[
      case when f.points >= 1   then 'egg' end,
      case when f.points >= 3   then 'chick' end,
      case when f.points >= 7   then 'feather' end,
      case when f.points >= 30  then 'sunflower' end,
      case when f.points >= 100 then 'crown' end,
      case when f.points >= 365 then 'rainbow' end,
      case when f.founder_flag  then 'founder' end,
      case when f.collab_flag   then 'collab_star' end
    ], null)                                        as badges
  from flags f
  order by f.rn asc;
$$;

revoke all on function public.get_care_leaderboard(text, integer) from public, anon, authenticated;
grant execute on function public.get_care_leaderboard(text, integer) to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4) (참고) 배지 목록 — 프론트엔드 표시용
--    egg        🥚 알에서 콕!        1점
--    chick      🐣 삐약이 집사       3점
--    feather    🪶 깃털 친구         7점
--    sunflower  🌻 해씨 마스터       30점
--    crown      👑 황금 횃대         100점
--    rainbow    🌈 올스타 집사       365점
--    founder    🛂 1세대 파운더      NO. 001~010 (no_seq 0~9, 승인)
--    collab_star 🎬 스타 데뷔        합동 영상 완료(approved/published) 패스포트
--
-- 5) 돌봄 행동 키 8종 — feed · water · bath · clean · pet_head · kiss · toy · sleep
--    쓰다듬기 미션: record_pet_strokes(p_delta 1~250) 누적 pet_count_today >= pet_daily_target(오늘, 50~100 랜덤) → 하루 +1점
-- ---------------------------------------------------------------------------
