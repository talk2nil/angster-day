-- EveryParrot · 보안 보강 6종 (2026-12-28)
-- ============================================================================
-- 관리자/보안 점검(2026-12-28, 🛡️-everyparrot-시큐어코딩-보안-점검)에서 나온 권장 방어 조치 6가지를
-- 실제 운영 DB(kwcxpgykzfjeqhhtywhu)에 적용한 SQL 원본입니다.
--   · 회원의 정상 흐름(패스포트 신청·첫 사진·사진첩 업로드·게시판·댓글·좋아요·합동 신청·돌봄 게임)은
--     하나도 바뀌지 않습니다 (화면이 이미 하던 검사를 서버가 한 번 더 지켜 주는 것).
--   · 여러 번 실행해도 안전합니다 (create or replace / drop if exists).
-- 실행: Supabase SQL Editor 또는 Management API (postgres)
-- ----------------------------------------------------------------------------
-- 적용 전 실DB 확인(2026-12-28):
--   · public.is_admin() = SECURITY DEFINER, set search_path TO '', public.admins 를 이메일로 조회
--   · photos INSERT 정책 이름 = "photos_auth_insert_approved" (status='approved' 만)
--   · collab_requests INSERT 정책 이름 = "Insert own pending collab requests"
--   · care_progress INSERT/UPDATE 정책 = care_progress_insert_own / care_progress_update_own
--   · storage.objects 업로드 정책 = "Users upload to their own parrot-media folder"
--   · 기존 트리거: trg_board_public_author, trg_comments_public_author,
--     trg_passports_referral_reward, trg_auth_users_welcome_email, trg_max_admins
-- ============================================================================


-- ----------------------------------------------------------------------------
-- ① 서버 측 하루 한도 트리거 (사진 5장 · 게시판 글 10개 · 합동 신청 3건, KST 자정 기준)
--    - 브라우저(client.js / index.html)만 검사하던 하루 한도를 DB 가 직접 강제한다.
--    - 관리자(public.is_admin() = true)는 예외.
--    - 회원 요청은 created_at 을 서버 시각으로 고정해 날짜를 과거로 돌려 한도를 우회하지 못하게 한다.
--    - 같은 회원의 동시 요청은 advisory lock 으로 직렬화해 한도 경계에서도 초과되지 않게 한다.
-- ----------------------------------------------------------------------------
create or replace function public.enforce_daily_post_limits()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_limit integer;
  v_cnt integer;
  v_day_start timestamptz;
begin
  -- 관리자는 한도 예외 (앱의 isAdmin 예외와 동일)
  if public.is_admin() then
    return new;
  end if;

  -- 한도 우회 방지: 회원이 보낸 created_at 은 무시하고 지금 시각으로 고정
  if auth.uid() is not null then
    new.created_at := now();
  end if;

  -- 한국 시간(Asia/Seoul) 자정 기준 오늘 00:00 ~ 지금
  v_day_start := date_trunc('day', now() at time zone 'Asia/Seoul') at time zone 'Asia/Seoul';

  if TG_TABLE_NAME = 'photos' then
    v_limit := 5;
    perform pg_advisory_xact_lock(hashtext('daily_limit:' || TG_TABLE_NAME || ':' || new.user_id::text));
    select count(*) into v_cnt
      from public.photos
     where user_id = new.user_id and created_at >= v_day_start;
  elsif TG_TABLE_NAME = 'board_posts' then
    v_limit := 10;
    perform pg_advisory_xact_lock(hashtext('daily_limit:' || TG_TABLE_NAME || ':' || new.user_id::text));
    select count(*) into v_cnt
      from public.board_posts
     where user_id = new.user_id and created_at >= v_day_start;
  elsif TG_TABLE_NAME = 'collab_requests' then
    v_limit := 3;
    perform pg_advisory_xact_lock(hashtext('daily_limit:' || TG_TABLE_NAME || ':' || new.user_id::text));
    select count(*) into v_cnt
      from public.collab_requests
     where user_id = new.user_id and created_at >= v_day_start;
  else
    return new;
  end if;

  if v_cnt >= v_limit then
    if TG_TABLE_NAME = 'photos' then
      raise exception '오늘은 사진을 %장까지 다 올리셨어요! 내일 다시 올려 주세요.', v_limit using errcode = 'P0001';
    elsif TG_TABLE_NAME = 'board_posts' then
      raise exception '오늘은 게시판 글을 %개까지 다 쓰셨어요! 내일 다시 올려 주세요.', v_limit using errcode = 'P0001';
    else
      raise exception '오늘 신청 한도(%건)를 모두 사용했어요! 내일 다시 신청해 주세요.', v_limit using errcode = 'P0001';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.enforce_daily_post_limits() from public, anon, authenticated;

drop trigger if exists trg_photos_daily_limit on public.photos;
create trigger trg_photos_daily_limit
  before insert on public.photos
  for each row execute function public.enforce_daily_post_limits();

drop trigger if exists trg_board_daily_limit on public.board_posts;
create trigger trg_board_daily_limit
  before insert on public.board_posts
  for each row execute function public.enforce_daily_post_limits();

drop trigger if exists trg_collab_daily_limit on public.collab_requests;
create trigger trg_collab_daily_limit
  before insert on public.collab_requests
  for each row execute function public.enforce_daily_post_limits();


-- ----------------------------------------------------------------------------
-- ② 합동 영상 신청(collab_requests) INSERT 정책 — 서버가 소유·동의를 확인
--    - 내 패스포트(my_passport_id)가 내 것이고 승인(approved) 상태여야 한다.
--    - 친구 패스포트(target_passport_id)는 승인 + AI 출연 동의(ai_consent = true) + 남의 것이어야 한다.
--    - 화면(openCollabApplyModal)이 이미 같은 조건으로 목록을 만들지만, 직접 REST 요청도 막는다.
--    - 실DB의 옛 정책 "Insert own pending collab requests" (user_id·status 만 확인)은 제거한다.
--      (정책 여러 개는 OR 로 합쳐지므로 옛 정책을 남기면 우회된다.)
-- ----------------------------------------------------------------------------
drop policy if exists "collab_insert_own" on public.collab_requests;
drop policy if exists "Insert own pending collab requests" on public.collab_requests;

create policy "collab_insert_own"
  on public.collab_requests for insert
  to authenticated
  with check (
    auth.uid() = user_id
    and status = 'pending'
    and my_passport_id is not null
    and target_passport_id is not null
    and exists (
      select 1 from public.passports p
       where p.id = my_passport_id
         and p.user_id = auth.uid()
         and p.status = 'approved'
    )
    and exists (
      select 1 from public.passports t
       where t.id = target_passport_id
         and t.status = 'approved'
         and t.ai_consent = true
         and t.user_id <> auth.uid()
    )
  );


-- ----------------------------------------------------------------------------
-- ③ 저장소 버킷 parrot-media 강화
--    - 용량 1MB(1048576) : 실제 압축 사진은 93~270KB(실측 10장), 1280px·q0.68 최악(노이즈)도 877KB 로 1MB 아래.
--    - 형식: image/jpeg, image/png, image/webp 만 허용 (svg/html 등 차단)
--    - 업로드 경로는 반드시 <내 auth.uid()>/... 폴더 안 (남의 폴더에 올리기 차단)
--      ※ 이 폴더 검사 정책은 실DB에 "Users upload to their own parrot-media folder" 이름으로 이미 있었고,
--        같은 정의로 다시 만들어 SQL 파일만으로 재현 가능하게 한다.
-- ----------------------------------------------------------------------------
update storage.buckets
   set file_size_limit = 1048576,
       allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']
 where id = 'parrot-media';

drop policy if exists "parrot_media_auth_upload" on storage.objects;
drop policy if exists "Users upload to their own parrot-media folder" on storage.objects;

create policy "Users upload to their own parrot-media folder"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'parrot-media'
    and (storage.foldername(name))[1] = auth.uid()::text
  );


-- ----------------------------------------------------------------------------
-- ④ 패스포트 번호·소유자·작성시각 보호 (BEFORE UPDATE 트리거)
--    - 관리자가 아니면 no_seq(패스포트 번호), user_id(소유자), created_at 을 바꿀 수 없다.
--    - 대기 중에 no_seq 를 0 으로 바꿔 승인 순간 NO.001·파운더 배지를 받는 식의 조작을 막는다.
--    - 관리자(승인·거절·복구)는 그대로 변경 가능.
-- ----------------------------------------------------------------------------
create or replace function public.protect_passport_fields()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    new.no_seq := old.no_seq;
    new.user_id := old.user_id;
    new.created_at := old.created_at;
  end if;
  return new;
end;
$$;

revoke all on function public.protect_passport_fields() from public, anon, authenticated;

drop trigger if exists trg_passports_protect_fields on public.passports;
create trigger trg_passports_protect_fields
  before update on public.passports
  for each row execute function public.protect_passport_fields();


-- ----------------------------------------------------------------------------
-- ⑤ 사진(photos) INSERT 정책 — 연결 패스포트가 내 것인지 확인
--    - passport_id 가 비어 있거나(NULL 허용 — 실DB는 nullable), 내 패스포트(user_id = auth.uid())여야 한다.
--    - 상태는 'approved'(사진첩 즉시 공개)와 'pending'(첫 패스포트 사진 등) 둘 다 허용한다.
--      → 패스포트를 막 신청한 'pending' 패스포트의 첫 사진도 그대로 저장된다.
--    - 실DB의 옛 정책 "photos_auth_insert_approved" (passport_id 미확인)은 제거한다.
-- ----------------------------------------------------------------------------
drop policy if exists "photos_insert_own" on public.photos;
drop policy if exists "photos_auth_insert_approved" on public.photos;

create policy "photos_insert_own"
  on public.photos for insert
  to authenticated
  with check (
    auth.uid() = user_id
    and status in ('approved', 'pending')
    and (
      passport_id is null
      or exists (
        select 1 from public.passports p
         where p.id = passport_id
           and p.user_id = auth.uid()
      )
    )
  );


-- ----------------------------------------------------------------------------
-- ⑥ 쓰지 않는 care_progress 쓰기 정책 제거 — 점수는 RPC(record_care_action / record_pet_strokes)로만
--    (지금도 authenticated 는 SELECT 권한만 있어 무력하지만, 나중에 GRANT ALL 이 실행돼도 바로 막히도록 지운다.)
-- ----------------------------------------------------------------------------
drop policy if exists "care_progress_insert_own" on public.care_progress;
drop policy if exists "care_progress_update_own" on public.care_progress;


-- ----------------------------------------------------------------------------
-- 확인용 (필요할 때 따로 실행)
-- ----------------------------------------------------------------------------
-- select policyname, cmd, roles, qual, with_check from pg_policies
--  where schemaname = 'public' and tablename in ('photos','collab_requests','care_progress') order by 1;
-- select tgname, tgrelid::regclass, pg_get_triggerdef(oid) from pg_trigger
--  where not tgisinternal and tgname in ('trg_photos_daily_limit','trg_board_daily_limit','trg_collab_daily_limit','trg_passports_protect_fields');
-- select id, file_size_limit, allowed_mime_types from storage.buckets where id = 'parrot-media';
-- select policyname, cmd, roles, with_check from pg_policies where schemaname='storage' and tablename='objects' and cmd='INSERT';
