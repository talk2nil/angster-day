# EveryParrot Supabase 연결 정보 (공개 가능한 값만 기록)

- **Organization**: `EveryParrot` (`Free - $0/month`)
- **Project**: `everyparrot`
- **Project Ref**: `kwcxpgykzfjeqhhtywhu`
- **Project URL**: `https://kwcxpgykzfjeqhhtywhu.supabase.co`
- **Publishable Key (브라우저 공개용, RLS 보호)**: `sb_publishable_DO0TWqe3fKdCiWq70H16pw_t7pVRwHW`
- **DB Password**: `vault` (`supabase.com`, 계정 `leenamil@gmail.com (everyparrot DB)`)에 암호화 저장됨 — 평문 기록 금지
- **Admin Email (`public.is_admin()`)**: `leenamil@gmail.com`
- **Site URL**: `https://everyparrot.com/`
- **Redirect URL**: `https://everyparrot.com/**` (기존 `https://talk2nil.github.io/angster-day/**` 유지 가능)
- **OAuth Callback URL (Google / Kakao 등록용)**: `https://kwcxpgykzfjeqhhtywhu.supabase.co/auth/v1/callback`

## 설치 완료된 테이블 (모두 RLS 활성화)
1. `public.passports`
2. `public.photos`
3. `public.collab_requests`
4. `public.board_posts`
5. `public.comments`
6. `public.likes`

## OAuth 연결 상태
- **Google OAuth**: **활성화 완료 (`Enabled`)**
  - Google Cloud 프로젝트: `everyparrot` (프로젝트 번호 `543598392485`)
  - OAuth 클라이언트: `EveryParrot Supabase Web` (`543598392485-v9l3j46lij6p11uk1g98ls42chrg30u3.apps.googleusercontent.com`)
  - Client Secret: `vault` (`EVERYPARROT_GOOGLE_CLIENT_SECRET`, `supabase.com` 전용)에 암호화 저장됨
  - 현재 상태: **테스트 중** (테스트 사용자 `leenamil@gmail.com` 등록 완료, 최대 100명 · 추후 `everyparrot.com` 도메인/개인정보처리방침 등록 후 **앱 게시**)
- **Kakao OAuth**: 대기 중 (추후 연결 예정)

## 스토리지 버킷
- `parrot-media` (`Public`, 업로드 경로: `<user-uuid>/<filename>`, 로그인 사용자만 업로드 허용)
