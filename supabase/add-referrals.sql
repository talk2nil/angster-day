-- EveryParrot · 친구 초대 링크 (2단계 리워드: 가입 +5점 / 패스포트 승인 +10점) SQL
-- Created: 2026-12-28
-- Supabase SQL Editor (프로젝트 everyparrot / kwcxpgykzfjeqhhtywhu, postgres 권한)에서 1회 실행.
-- 여러 번 실행해도 안전한(idempotent) 스크립트입니다.
--
-- 확정 정책 (2026-12-28 남일님 확정 · 같은 날 하루 한도 3명 → 100명으로 상향)
--  - 초대 링크: https://everyparrot.com/?ref=<8자리 코드> (사용자마다 1개, public.referral_codes)
--  - 1단계 +5점: 초대 링크로 들어온 '새 회원'(auth.users.created_at 이 24시간 이내)이 처음 로그인해
--                claim_referral(code) 을 부르면 초대한 사람에게 +5점.
--                하루(KST 자정 기준) 보상 한도: 초대한 사람 1명당 100명.
--                한도를 넘은 날의 가입은 referrals 행만 기록하고 +5점은 주지 않음(2단계 +10점은 나중에 지급).
--  - 2단계 +10점: 초대받은 회원의 첫 패스포트가 status='approved' 가 되는 순간(트리거)
--                초대한 사람에게 +10점. 초대받은 회원 1명당 평생 1회(passport_rewarded).
--  - 점수는 public.care_progress 의 points + monthly_points 에 직접 더한다(이번 달이 아니면 monthly_points는 새로 10/5부터).
--    연속일(streak)·오늘의 돌봄 미션 기록과는 무관.
--
-- 악용 방지 (모두 서버에서 강제)
--  - 본인 초대(self-referral, inviter_id = invitee_id) 차단
--  - 한 회원은 평생 한 명의 초대자에게만(referrals.invitee_id UNIQUE)
--  - 이미 있던 기존 회원은 소급 적용 불가(auth.users.created_at 이 24시간 이전이면 not_eligible)
--  - public.referral_codes / public.referrals 는 RLS 활성 + anon/authenticated 테이블 권한 전부 회수
--    → REST API 직접 읽기/쓰기 불가. 오직 security definer RPC/트리거만 변경.
--  - public.care_progress 는 기존처럼 authenticated 에게 SELECT 전용 — 포인트 변경은 RPC/트리거만.
--
-- 프론트엔드: angster-web/supabase/client.js (EP_SUPABASE.getMyReferral / claimReferral) +
--             angster-web/index.html 마이페이지(#panel-mypage)의 '💌 친구 초대하기' 카드.

grant usage on schema public to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 1) public.referral_codes — 회원별 초대 코드 (1인 1코드, 8자리 대문자+숫자)
--    헷갈리기 쉬운 0/O/1/I 는 뺀 32자 알파벳 사용 (ABCDEFGHJKLMNPQRSTUVWXYZ23456789)
-- ---------------------------------------------------------------------------
create table if not exists public.referral_codes (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  code       text not null unique check (code ~ '^[A-Z0-9]{8}$'),
  created_at timestamptz not null default now()
);

alter table public.referral_codes enable row level security;

-- 직접 접근 정책 없음(전부 거부) + 테이블 권한 회수 → RPC 로만 접근
revoke all on table public.referral_codes from public, anon, authenticated;
grant all on table public.referral_codes to service_role;

-- ---------------------------------------------------------------------------
-- 2) public.referrals — 초대 기록 (초대받은 회원 1명당 1행, 평생 1명의 초대자)
-- ---------------------------------------------------------------------------
create table if not exists public.referrals (
  id                    uuid primary key default gen_random_uuid(),
  inviter_id            uuid not null references auth.users(id) on delete cascade,
  invitee_id            uuid not null unique references auth.users(id) on delete cascade,
  code                  text not null,
  signup_rewarded       boolean not null default false,
  signup_rewarded_at    timestamptz,
  passport_rewarded     boolean not null default false,
  passport_rewarded_at  timestamptz,
  created_at            timestamptz not null default now(),
  constraint referrals_no_self check (inviter_id <> invitee_id)
);

create index if not exists referrals_inviter_idx on public.referrals (inviter_id);
create index if not exists referrals_inviter_signup_idx on public.referrals (inviter_id, signup_rewarded_at);

-- 악용 방지를 위해 기존 스키마와 어긋난 부분이 있으면 보강 (idempotent)
alter table public.referrals add column if not exists signup_rewarded boolean not null default false;
alter table public.referrals add column if not exists signup_rewarded_at timestamptz;
alter table public.referrals add column if not exists passport_rewarded boolean not null default false;
alter table public.referrals add column if not exists passport_rewarded_at timestamptz;
alter table public.referrals add column if not exists created_at timestamptz not null default now();

alter table public.referrals enable row level security;

-- 직접 접근 정책 없음(전부 거부) + 테이블 권한 회수 → RPC/트리거로만 변경
revoke all on table public.referrals from public, anon, authenticated;
grant all on table public.referrals to service_role;

-- ---------------------------------------------------------------------------
-- 3) public.get_or_create_my_referral()
--    내 초대 코드를 없으면 만들고, 내 초대 현황을 돌려준다. (authenticated 전용)
--    반환: { code, total_signups, today_signups, total_passports, total_points_earned }
--      total_signups        = 내 링크로 가입한 친구 수 (하루 한도로 +5점을 못 받은 가입도 포함)
--      today_signups        = 오늘(KST) +5점이 적립된 가입 수 (하루 한도 100명 중 사용한 수)
--      total_passports      = 초대한 친구 중 패스포트가 승인돼 +10점을 받은 수
--      total_points_earned  = 초대 보너스로 쌓인 누적 점수 (가입 +5 / 승인 +10)
-- ---------------------------------------------------------------------------
create or replace function public.get_or_create_my_referral()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid      uuid := auth.uid();
  v_today    date := (now() at time zone 'Asia/Seoul')::date;
  v_code     text;
  v_try      integer := 0;
  v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_hex      text;
  v_i        integer;
  v_idx      integer;
  v_new_code text;
  v_total_signups   integer;
  v_today_signups   integer;
  v_total_passports integer;
  v_total_points    integer;
begin
  if v_uid is null then
    raise exception '로그인이 필요합니다. (authentication required)' using errcode = '28000';
  end if;

  select rc.code into v_code from public.referral_codes rc where rc.user_id = v_uid;

  if v_code is null then
    loop
      v_try := v_try + 1;
      -- gen_random_uuid() = 128비트 난수 → 16진수 32자 → 2자(1바이트)씩 % 32 로 8글자 코드 생성
      v_hex := replace(gen_random_uuid()::text, '-', '');
      v_new_code := '';
      for v_i in 0..7 loop
        v_idx := (('x' || substr(v_hex, v_i * 2 + 1, 2))::bit(8)::integer) % 32;
        v_new_code := v_new_code || substr(v_alphabet, v_idx + 1, 1);
      end loop;
      begin
        insert into public.referral_codes (user_id, code) values (v_uid, v_new_code);
        v_code := v_new_code;
        exit;
      exception when unique_violation then
        -- 같은 회원이 동시에 요청해 이미 코드가 생겼으면 그것을 사용
        select rc.code into v_code from public.referral_codes rc where rc.user_id = v_uid;
        if v_code is not null then
          exit;
        end if;
        if v_try >= 20 then
          raise;
        end if;
      end;
    end loop;
  end if;

  select count(*)::integer into v_total_signups
    from public.referrals r where r.inviter_id = v_uid;

  select count(*)::integer into v_today_signups
    from public.referrals r
   where r.inviter_id = v_uid
     and r.signup_rewarded
     and r.signup_rewarded_at >= (v_today::timestamp at time zone 'Asia/Seoul');

  select count(*)::integer into v_total_passports
    from public.referrals r
   where r.inviter_id = v_uid
     and r.passport_rewarded;

  select coalesce(sum((case when r.signup_rewarded then 5 else 0 end)
                    + (case when r.passport_rewarded then 10 else 0 end)), 0)::integer
    into v_total_points
    from public.referrals r
   where r.inviter_id = v_uid;

  return jsonb_build_object(
    'code', v_code,
    'total_signups', v_total_signups,
    'today_signups', v_today_signups,
    'total_passports', v_total_passports,
    'total_points_earned', v_total_points
  );
end;
$$;

revoke all on function public.get_or_create_my_referral() from public, anon, authenticated;
grant execute on function public.get_or_create_my_referral() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4) public.claim_referral(p_code text)
--    초대 링크(?ref=<code>)로 처음 로그인한 '새 회원'이 초대 코드를 등록한다. (authenticated 전용)
--    - 성공 시 초대한 사람에게 +5점(하루 KST 100명 한도), referrals 기록
--    - 반환: { status, recorded, rewarded, reward }
--      status: 'claimed'          기록 + 초대자에게 +5점 지급
--              'capped'           기록됨. 초대자의 오늘 한도(100명) 초과 → +5점은 없음 (2단계 +10점은 나중에 지급)
--              'already_claimed'  이미 다른(또는 같은) 초대로 등록된 회원 → 아무것도 안 함
--              'self_referral'    내 초대 코드를 내가 입력 → 차단
--              'invalid_code'     없는 코드/형식 오류
--              'not_eligible'     기존 회원(가입 후 24시간 지남) → 소급 적용 불가
-- ---------------------------------------------------------------------------
create or replace function public.claim_referral(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid        uuid := auth.uid();
  v_code       text := upper(btrim(coalesce(p_code, '')));
  v_inviter    uuid;
  v_existing   uuid;
  v_created    timestamptz;
  v_now_kst    timestamp := (now() at time zone 'Asia/Seoul');
  v_today      date := v_now_kst::date;
  v_month      text := to_char(v_now_kst::date, 'YYYY-MM');
  v_today_start timestamptz := (v_today::timestamp at time zone 'Asia/Seoul');
  v_today_cnt  integer;
  v_ref_id     uuid;
begin
  if v_uid is null then
    raise exception '로그인이 필요합니다. (authentication required)' using errcode = '28000';
  end if;

  if v_code !~ '^[A-Z0-9]{8}$' then
    return jsonb_build_object('status', 'invalid_code', 'recorded', false, 'rewarded', false, 'reward', 0);
  end if;

  select rc.user_id into v_inviter from public.referral_codes rc where rc.code = v_code;
  if v_inviter is null then
    return jsonb_build_object('status', 'invalid_code', 'recorded', false, 'rewarded', false, 'reward', 0);
  end if;

  -- 본인 초대 차단
  if v_inviter = v_uid then
    return jsonb_build_object('status', 'self_referral', 'recorded', false, 'rewarded', false, 'reward', 0);
  end if;

  -- 한 회원은 평생 한 명의 초대자에게만
  select r.inviter_id into v_existing from public.referrals r where r.invitee_id = v_uid;
  if v_existing is not null then
    return jsonb_build_object('status', 'already_claimed', 'recorded', false, 'rewarded', false, 'reward', 0);
  end if;

  -- 새 회원만(가입 24시간 이내) — 기존 회원 소급 적용 차단
  select u.created_at into v_created from auth.users u where u.id = v_uid;
  if v_created is null or v_created < now() - interval '24 hours' then
    return jsonb_build_object('status', 'not_eligible', 'recorded', false, 'rewarded', false, 'reward', 0);
  end if;

  -- 초대한 사람의 care_progress 행을 잠가서 하루 한도(100명) 검사를 직렬화
  insert into public.care_progress (user_id) values (v_inviter)
  on conflict (user_id) do nothing;
  perform 1 from public.care_progress cp where cp.user_id = v_inviter for update;

  -- 잠금 후 다시 확인 (동시 요청 대비)
  select r.inviter_id into v_existing from public.referrals r where r.invitee_id = v_uid;
  if v_existing is not null then
    return jsonb_build_object('status', 'already_claimed', 'recorded', false, 'rewarded', false, 'reward', 0);
  end if;

  select count(*)::integer into v_today_cnt
    from public.referrals r
   where r.inviter_id = v_inviter
     and r.signup_rewarded
     and r.signup_rewarded_at >= v_today_start;

  if v_today_cnt >= 100 then
    -- 오늘 한도 초과: 초대 기록만 남기고 +5점은 지급하지 않음 (2단계 +10점은 나중에 지급)
    insert into public.referrals (inviter_id, invitee_id, code)
    values (v_inviter, v_uid, v_code)
    returning id into v_ref_id;
    return jsonb_build_object('status', 'capped', 'recorded', true, 'rewarded', false, 'reward', 0);
  end if;

  insert into public.referrals (inviter_id, invitee_id, code, signup_rewarded, signup_rewarded_at)
  values (v_inviter, v_uid, v_code, true, now())
  returning id into v_ref_id;

  -- 초대한 사람에게 +5점 (care_progress 행이 없으면 위에서 이미 만들었음)
  update public.care_progress cp
     set points         = cp.points + 5,
         monthly_points = case when cp.points_month = v_month then cp.monthly_points + 5 else 5 end,
         points_month   = v_month,
         updated_at     = now()
   where cp.user_id = v_inviter;

  return jsonb_build_object('status', 'claimed', 'recorded', true, 'rewarded', true, 'reward', 5);

exception
  when unique_violation then
    -- 같은 회원이 동시에 두 번 등록 시도 → 이미 등록된 것으로 처리
    return jsonb_build_object('status', 'already_claimed', 'recorded', false, 'rewarded', false, 'reward', 0);
end;
$$;

revoke all on function public.claim_referral(text) from public, anon, authenticated;
grant execute on function public.claim_referral(text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 5) 패스포트 승인 → 초대한 사람에게 +10점 (초대받은 회원 1명당 평생 1회)
--    public.passports 의 status 가 'approved' 가 되면(승인 UPDATE 또는 승인 상태 INSERT)
--    public.referrals 에서 invitee_id = NEW.user_id AND passport_rewarded = false 인 행을 찾아
--    passport_rewarded = true 로 표시하고 초대한 사람의 care_progress 에 +10점.
-- ---------------------------------------------------------------------------
create or replace function public.reward_referral_passport_approved()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ref   public.referrals%rowtype;
  v_month text := to_char((now() at time zone 'Asia/Seoul')::date, 'YYYY-MM');
begin
  if new.status is distinct from 'approved' then
    return new;
  end if;

  select r.* into v_ref
    from public.referrals r
   where r.invitee_id = new.user_id
     and r.passport_rewarded = false
   for update;

  if not found then
    return new;
  end if;

  update public.referrals r
     set passport_rewarded    = true,
         passport_rewarded_at = now()
   where r.id = v_ref.id;

  insert into public.care_progress (user_id) values (v_ref.inviter_id)
  on conflict (user_id) do nothing;

  update public.care_progress cp
     set points         = cp.points + 10,
         monthly_points = case when cp.points_month = v_month then cp.monthly_points + 10 else 10 end,
         points_month   = v_month,
         updated_at     = now()
   where cp.user_id = v_ref.inviter_id;

  return new;
exception
  when others then
    -- 초대 보너스 처리 실패가 패스포트 승인 자체를 막지 않는다
    raise warning 'reward_referral_passport_approved failed: % (%)', sqlerrm, sqlstate;
    return new;
end;
$$;

revoke all on function public.reward_referral_passport_approved() from public, anon, authenticated;

drop trigger if exists trg_passports_referral_reward on public.passports;
create trigger trg_passports_referral_reward
  after insert or update of status on public.passports
  for each row
  when (new.status = 'approved')
  execute function public.reward_referral_passport_approved();

-- ---------------------------------------------------------------------------
-- 참고: 추가 GRANT 규칙
--   grant usage on schema public to anon, authenticated, service_role;            (이미 됨)
--   -- referral_codes / referrals: anon·authenticated 권한 없음 (위에서 revoke)
--   revoke all on function public.get_or_create_my_referral() from public, anon, authenticated;
--   grant execute on function public.get_or_create_my_referral() to authenticated, service_role;
--   revoke all on function public.claim_referral(text) from public, anon, authenticated;
--   grant execute on function public.claim_referral(text) to authenticated, service_role;
--   revoke all on function public.reward_referral_passport_approved() from public, anon, authenticated;
-- ---------------------------------------------------------------------------
