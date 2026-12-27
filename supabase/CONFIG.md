# EveryParrot Supabase 연결 정보 (공개 가능한 값만 기록)

- **Organization**: `EveryParrot` (`Free - $0/month`)
- **Project**: `everyparrot`
- **Project Ref**: `kwcxpgykzfjeqhhtywhu`
- **Project URL**: `https://kwcxpgykzfjeqhhtywhu.supabase.co`
- **Publishable Key (브라우저 공개용, RLS 보호)**: `sb_publishable_DO0TWqe3fKdCiWq70H16pw_t7pVRwHW`
- **DB Password**: `vault` (`supabase.com`, 계정 `leenamil@gmail.com (everyparrot DB)`)에 암호화 저장됨 — 평문 기록 금지
- **Admin Email (`public.is_admin()`)**: `leenamil@gmail.com`
- **Site URL**: `https://talk2nil.github.io/angster-day/`
- **Redirect URL**: `https://talk2nil.github.io/angster-day/**`
- **OAuth Callback URL (Google / Kakao 등록용)**: `https://kwcxpgykzfjeqhhtywhu.supabase.co/auth/v1/callback`

## 설치 완료된 테이블 (모두 RLS 활성화)
1. `public.passports`
2. `public.photos`
3. `public.collab_requests`
4. `public.board_posts`
5. `public.comments`
6. `public.likes`

## 스토리지 버킷
- `parrot-media` (`Public`, 업로드 경로: `<user-uuid>/<filename>`, 로그인 사용자만 업로드 허용)
