-- EveryParrot · Storage SELECT 정책 추가 (parrot-media, 2026-12-28)
-- ============================================================================
-- parrot-media 버킷의 파일을 "내 폴더(내 uid 폴더) 또는 관리자"만 조회(목록·메타데이터)할 수 있게 한다.
--   · 공개 버킷(Public)이라 공개 URL 다운로드·getPublicUrl 은 이 정책과 무관하게 그대로 동작한다.
--   · Storage API remove() 는 내부적으로 DELETE … RETURNING 을 쓰므로, SELECT 정책이 없으면
--     실제 파일은 지워져도 반환 data 가 비어 클라이언트가 삭제 실패로 오인할 수 있다.
--     이 정책으로 내 폴더 파일 삭제 결과가 제대로 반환된다.
--   · 여러 번 실행해도 안전하다 (drop policy if exists → create policy).
--   · 통째로 한 트랜잭션(begin ~ commit)으로 실행한다.
-- 실행: Supabase SQL Editor 또는 Management API (postgres)
-- ----------------------------------------------------------------------------
-- 적용 전 실DB 확인 (2026-12-28):
--   · storage.objects 정책은 parrot-media 관련 2개뿐 — DELETE parrot_media_delete_own_or_admin,
--     INSERT "Users upload to their own parrot-media folder". SELECT 정책은 0개.
-- 적용 후 실DB 확인 (2026-12-28):
--   · pg_policies: parrot_media_select_own_or_admin (SELECT, authenticated,
--     bucket_id = 'parrot-media' AND (foldername(name)[1] = auth.uid()::text OR public.is_admin()))
-- ============================================================================

begin;

drop policy if exists "parrot_media_select_own_or_admin" on storage.objects;

create policy "parrot_media_select_own_or_admin"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'parrot-media'
    and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin())
  );

commit;
