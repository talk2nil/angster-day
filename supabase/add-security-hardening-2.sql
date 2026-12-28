-- EveryParrot · 베타 전 보안 마감 2차 (2026-12-28)
-- ============================================================================
-- 베타(첫 10명 모집) 전에 마감한 보안 조치 중 DB 에 적용하는 부분입니다.
--   · 회원의 정상 흐름(패스포트 신청·승인, 첫 사진, 사진첩, 게시판, 돌봄 게임)은 바뀌지 않습니다.
--   · 여러 번 실행해도 안전합니다 (drop if exists / create or replace).
--   · 통째로 한 트랜잭션(begin ~ commit)으로 실행합니다.
-- 실행: Supabase SQL Editor 또는 Management API (postgres)
-- ----------------------------------------------------------------------------
-- 적용 전 실DB 확인 (2026-12-28):
--   · public.passports 2행: 앵스터 no_seq=0(status approved), 토실이 no_seq=1(status approved)
--     → 중복 0건, NULL 0건
--   · passports_no_seq_seq: last_value=2, is_called=false → 다음 신규 번호는 2 (= NO. 003)
--   · no_seq 컬럼: integer NOT NULL, 기본값 nextval('passports_no_seq_seq'::regclass),
--     시퀀스는 passports.no_seq 에 OWNED BY (앱이 직접 번호를 넣는 곳은 없음)
--   · passports 제약: passports_pkey / passports_user_id_fkey 뿐 (UNIQUE 없음)
--   · passports 트리거: trg_passports_protect_fields(BEFORE UPDATE),
--     trg_passports_referral_reward(AFTER INSERT OR UPDATE OF status)
--   · storage.objects 정책(parrot-media): INSERT "Users upload to their own parrot-media folder",
--     DELETE "parrot_media_delete_own_or_admin" (내 폴더 OR 관리자) — 이미 존재
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- ① 패스포트 번호(no_seq) UNIQUE 제약 — 어떤 경로에서도 같은 번호가 두 번 저장되지 않는다
--    - 회원이 no_seq 를 0 으로 보내 NO.001·파운더 배지를 받거나, 이미 있는 번호를 보내
--      번호를 겹치게 하는 것을 DB 가 막는다. (오류 23505 duplicate key)
-- ----------------------------------------------------------------------------
alter table public.passports
  drop constraint if exists passports_no_seq_key;
alter table public.passports
  add constraint passports_no_seq_key unique (no_seq);

-- ----------------------------------------------------------------------------
-- ② 패스포트 번호 발급은 서버가 전담 (BEFORE INSERT 트리거)
--    - 관리자가 아니면 클라이언트가 보낸 no_seq 를 무시하고 항상
--      nextval('public.passports_no_seq_seq') 로 새 번호를 발급한다. (NO. 003, 004, …)
--    - 관리자(public.is_admin() = true, 예: NO.001 시드·테스트)는 지정한 번호를 그대로 쓸 수 있고,
--      비워 두면(NULL) 새 번호를 자동 발급한다.
--    - 컬럼 기본값(nextval)을 남겨 두면 기본값과 트리거가 번호를 두 번 뽑아(003 → 005 …)
--      번호가 띄엄띄엄해지므로, 기본값은 제거하고 트리거에서만 한 번 발급한다.
-- ----------------------------------------------------------------------------
alter table public.passports alter column no_seq drop default;

create or replace function public.assign_passport_no_seq()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    new.no_seq := nextval('public.passports_no_seq_seq');
  elsif new.no_seq is null then
    new.no_seq := nextval('public.passports_no_seq_seq');
  end if;
  return new;
end;
$$;

revoke all on function public.assign_passport_no_seq() from public, anon, authenticated;

drop trigger if exists trg_passports_assign_no_seq on public.passports;
create trigger trg_passports_assign_no_seq
  before insert on public.passports
  for each row execute function public.assign_passport_no_seq();

-- ----------------------------------------------------------------------------
-- ③ (확인·재현용) 저장소 parrot-media 삭제 정책 — 파일 주인(내 폴더) 또는 관리자만 삭제
--    - 실DB(2026-12-28)에 이미 같은 정의로 존재함을 확인했고, 저장소 SQL 로도 재현되도록
--      같은 정의를 다시 만든다. (삭제 버튼 → DB 행 삭제 → Storage 파일 삭제가 관리자에게도 동작)
-- ----------------------------------------------------------------------------
drop policy if exists "parrot_media_delete_own_or_admin" on storage.objects;
create policy "parrot_media_delete_own_or_admin"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'parrot-media'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.is_admin()
    )
  );

commit;


-- ----------------------------------------------------------------------------
-- 확인용 (필요할 때 따로 실행)
-- ----------------------------------------------------------------------------
-- select no_seq, name, status from public.passports order by no_seq;
-- select last_value, is_called from public.passports_no_seq_seq;
-- select conname, pg_get_constraintdef(oid) from pg_constraint
--  where conrelid = 'public.passports'::regclass order by conname;
-- select tgname, pg_get_triggerdef(oid) from pg_trigger
--  where tgrelid = 'public.passports'::regclass and not tgisinternal order by tgname;
-- select column_name, column_default from information_schema.columns
--  where table_schema = 'public' and table_name = 'passports' and column_name = 'no_seq';
-- select policyname, cmd, roles::text, qual from pg_policies
--  where schemaname = 'storage' and tablename = 'objects' and cmd = 'DELETE';
