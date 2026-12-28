# EveryParrot Supabase 연결 정보 (공개 가능한 값만 기록)

- **Organization**: `EveryParrot` (`Free - $0/month`)
- **Project**: `everyparrot`
- **Project Ref**: `kwcxpgykzfjeqhhtywhu`
- **Project URL**: `https://kwcxpgykzfjeqhhtywhu.supabase.co`
- **Publishable Key (브라우저 공개용, RLS 보호)**: `sb_publishable_DO0TWqe3fKdCiWq70H16pw_t7pVRwHW`
- **DB Password**: `vault` (`supabase.com`, 계정 `leenamil@gmail.com (everyparrot DB)`)에 암호화 저장됨 — 평문 기록 금지
- **대표 관리자(owner) 이메일**: `leenamil@gmail.com`
- **Site URL**: `https://everyparrot.com/`
- **Redirect URL**: `https://everyparrot.com/**` (기존 `https://talk2nil.github.io/angster-day/**` 유지 가능)
- **OAuth Callback URL (Google / Kakao 공통)**: `https://kwcxpgykzfjeqhhtywhu.supabase.co/auth/v1/callback`

## 설치 완료된 테이블 (모두 RLS 활성화)
1. `public.passports` — 앵무새 패스포트 (신청 시 `status = 'pending'` → 관리자 승인/거절)
2. `public.photos` — 사진첩 (로그인 회원이 올리면 **`status = 'approved'`로 즉시 공개**, 하루 5장)
3. `public.collab_requests` — AI 합동 영상 신청 (신청 시 `pending` → 관리자 승인/거절)
4. `public.board_posts` — 자유 게시판 (로그인 회원 누구나 작성, 하루 10개, 본인/관리자 삭제)
5. `public.comments` — 30자 한 줄 댓글 (`target_type`: photo / collab / board, 본인/관리자 삭제)
6. `public.likes` — 좋아요 (`unique(user_id, target_type, target_id)`, 본인만 추가/취소)
7. `public.admins` — 관리자 명단 (**최대 5명**, `email` PK · `role` `owner`|`admin` · `note` · `created_at` · 트리거 `trg_max_admins`로 5명 제한)
   - `public.is_admin()` 함수가 `public.admins`를 조회 (owner `leenamil@gmail.com` 시드)
   - RLS: 관리자면 `SELECT` 가능, **owner만 `INSERT`/`DELETE`** (대표 owner 행은 UI에서 해제 불가)
   - 대표 관리자가 `#panel-admin` → "관리자 명단 (N / 5명)"에서 이메일 추가/해제
8. `public.care_progress` — 돌봐주기 게임 진행 상황 (2026-12-28 설치, `angster-web/supabase/add-care-game.sql`)
   - 컬럼: `user_id`(PK, auth.users FK) · `points` · `monthly_points` · `points_month`('YYYY-MM') · `streak` · `last_mission_date` · `today_date` · `today_actions`(jsonb 배열: `feed`/`water`/`bath`/`clean`/`pet_head`/`kiss`/`toy`/`sleep` 8종) · `pet_count_today` · `pet_count_date` · `last_pet_mission_date` · `updated_at`
   - RLS: 본인 행(또는 관리자)만 `SELECT`. **authenticated 에게는 SELECT 권한만 부여** — INSERT/UPDATE 테이블 권한 없음(직접 REST 쓰기 401). 포인트 적립은 아래 RPC로만 가능
   - RPC `public.record_care_action(p_action text)` (security definer, **authenticated 전용**, anon REVOKE): KST(`Asia/Seoul`) 날짜 기준으로 오늘 행동 기록 → 8가지 모두 완료 && 오늘 첫 완료면 **`+3점`**(하루 최대 3점, `monthly_points`도 +3, 누적 점수는 안 줄어듦, 월 바뀌면 `monthly_points` 리셋, 연속일 `streak` = 어제 완료면 +1 아니면 1). 반환 JSON = `care_progress` 행 + `mission_just_completed` (2026-12-28: 돌보기 어려워서 +1→+3점 상향)
   - RPC `public.get_care_leaderboard(p_scope text default 'monthly', p_limit integer default 10)` (security definer, **anon + authenticated**): 공개 랭킹. **`user_id`·이메일·실명 미반환**. 반환 `rank, display_name(앵무새 이름/익명 집사), display_name_en(.../Parrot Friend), no_seq, country_code, points, monthly_points, streak(끊겼으면 0으로 계산), is_founder(no_seq 0~9), is_collab_star(collab_requests approved/published 출연), top_badge, badges[]`
     - `'monthly'` = 이번 KST 달 `points_month` 일치 && `monthly_points > 0`, 정렬 `monthly_points desc, streak desc, updated_at asc`; `'all'` = `points > 0`, 정렬 `points desc, streak desc, updated_at asc`; `p_limit` 1~100 (기본 10)
   - 함수 `public.pet_daily_target(p_date date)` (immutable, anon+authenticated 실행 가능): 그날의 쓰다듬기 목표 횟수 = `50 + (FNV-1a 32bit('YYYY-MM-DD') % 51)` → **매일 50~100 사이 랜덤, 날짜로만 결정**(폰·PC 같은 날 같은 숫자). `index.html`의 `petDailyTarget()`과 완전히 같은 공식 (2026-12-28: 75, 12-29: 71, 12-30: 81)
   - RPC `public.record_pet_strokes(p_delta integer)` (security definer, **authenticated 전용**, anon REVOKE): 쓰다듬기 횟수 배치 기록(`p_delta` 1~250). KST 날짜 기준 `pet_count_date`가 오늘이 아니면 0부터 → `pet_count_today = least(5000, pet_count_today + p_delta)`. `pet_count_today >= pet_daily_target(오늘)` && 오늘 `last_pet_mission_date`가 아직 오늘이 아니면 `+1점`(`points`+1, `monthly_points` 월 바뀌면 1부터, `last_pet_mission_date = today`). **하루 최대 1점**. 점수 규칙(2026-12-28): **돌보기 +3점 · 쓰다듬기 +1점 = 하루 최대 +4점**. `streak`는 하루에 한 번만 증가(다른 미션을 이미 오늘 달성했으면 유지, 아니면 가장 최근 달성일 = 어제일 때 +1 아니면 1). 반환 JSON = `care_progress` 행 + `pet_mission_just_completed` + `pet_target`(오늘의 목표 50~100)
   - 배지 키: `egg`(1) 🥚 · `chick`(3) 🐣 · `feather`(7) 🪶 · `sunflower`(30) 🌻 · `crown`(100) 👑 · `rainbow`(365) 🌈 · 특별 `founder`(NO.001~010) 🛂 · `collab_star`(합동 영상 출연) 🎬

## RLS 정책 요약 (2026-12-27 갱신)
- `passports`: 승인된 여권은 공개 / 본인·관리자만 대기·거절 행 조회 / INSERT는 본인 + `status='pending'` / UPDATE는 관리자(승인·거절) 또는 본인
- `photos`: **로그인한 회원은 `status='approved'`로 INSERT 가능(즉시 공개)** / 조회는 승인행 전체 공개 / DELETE는 본인 또는 관리자 / UPDATE는 관리자
  - 사진 삭제는 갤러리 사진 상세 `#modal`의 "이 사진 삭제하기" 버튼(본인·관리자에게만 표시)
- `board_posts`, `comments`, `likes`: 조회 전체 공개 / 작성·좋아요는 로그인 본인 / 삭제는 본인 또는 관리자
- `collab_requests`: `published` 또는 본인·관리자만 조회 / INSERT 본인 + `pending` / UPDATE 관리자
- 관리자 판정은 `client.rpc('is_admin')` (실패 시 `leenamil@gmail.com` 이메일로 폴백)

## Data API GRANT (Supabase 2026-10-30 기본값 변경 대응 — 1회 실행 완료)
새 프로젝트는 `public` 테이블이 Data API에 자동 노출되지 않으므로 아래 GRANT가 필요합니다 (RLS는 별도로 그대로 유지).
```sql
grant usage on schema public to anon, authenticated, service_role;
grant select on table public.passports, public.photos, public.collab_requests, public.board_posts, public.comments, public.likes to anon;
grant select, insert, update, delete on table public.passports, public.photos, public.collab_requests, public.board_posts, public.comments, public.likes to authenticated;
grant all on table public.passports, public.photos, public.collab_requests, public.board_posts, public.comments, public.likes to service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant execute on function public.is_admin() to anon, authenticated, service_role;
-- public.admins (관리자 명단)
grant select, insert, delete on table public.admins to authenticated;
grant all on table public.admins to service_role;
-- public.care_progress (돌봐주기 게임, 2026-12-28 — add-care-game.sql 에 포함)
revoke all on table public.care_progress from public, anon, authenticated;
grant select on table public.care_progress to authenticated;   -- INSERT/UPDATE 는 일부러 안 줌 (포인트 조작 방지)
grant all on table public.care_progress to service_role;
revoke all on function public.record_care_action(text) from public, anon, authenticated;
grant execute on function public.record_care_action(text) to authenticated, service_role;
revoke all on function public.pet_daily_target(date) from public, anon, authenticated;
grant execute on function public.pet_daily_target(date) to anon, authenticated, service_role;
revoke all on function public.record_pet_strokes(integer) from public, anon, authenticated;
grant execute on function public.record_pet_strokes(integer) to authenticated, service_role;
revoke all on function public.get_care_leaderboard(text, integer) from public, anon, authenticated;
grant execute on function public.get_care_leaderboard(text, integer) to anon, authenticated, service_role;
```

## 작성자 이름 보호 트리거 (2026-12-27 적용)
- `public.enforce_public_author_name()` (security definer) + `trg_board_public_author`(board_posts), `trg_comments_public_author`(comments) — `before insert or update of author_name`
- 어떤 경로로 저장하든 `author_name`을 서버에서 다시 계산: 공지/관리자 댓글 → `운영진`, 그 외 → 승인 패스포트 이름(없으면 대기 패스포트 이름, 없으면 `익명 집사`)
- 기존 행 정리 UPDATE 포함 (`angster-web/supabase/fix-public-author-name.sql`). 해당 파일의 함수는 comments 테이블에 category 컬럼이 없는 문제를 피하도록 중첩 IF로 수정된 버전(2026-12-27)

## NO. 001 앵스터 패스포트 (2026-12-27 DB 등록)
- `public.passports` 에 관리자(leenamil@gmail.com) 소유 `no_seq = 0` 행으로 등록 (`angster-web/supabase/add-no001-angster.sql`, `status='approved'`, `ai_consent=true`, `img_url='https://everyparrot.com/images/passport-angster-001.jpg'`). 화면 번호 = `no_seq + 1` → NO. 001
- 화면의 NO. 001 카드는 계속 `index.html` 의 정적 카드 하나만 표시(중복 방지: `realPassportToItem().isStaticNo001` 인 행은 `renderPassports()` 카드 생성·`renderCountryStats()` 집계에서 제외). DB 행은 합동 영상 신청(`collab_requests` uuid FK), 작성자 이름, 사진 연결에 쓰임
- `collab_requests.my_passport_id` / `target_passport_id` 는 `public.passports(id)` uuid FK 이므로 NO. 001 도 실제 행이어야 함 → 관리자 신청 시 내 패스포트 NO. 001 · 친구 NO. 002 토실이, 토실이 집사 신청 시 친구 NO. 001 앵스터가 목록에 뜸
- `no_seq = 0` 은 serial 시퀀스를 소비하지 않으므로 다음 신규 발급은 NO. 003

## 사이트 쪽 업로드 규칙 (client.js / index.html)
- **자동 이미지 최적화**: 여권 사진·사진첩 사진 모두 `<canvas>`로 긴 변 **≤ 1280px**(비율 유지, 업스케일 없음), `image/jpeg` 품질 **0.8**, 결과가 **300KB를 넘으면 0.68로 한 번 더** 압축 → `parrot-media` 버킷의 `<user-uuid>/<timestamp-random>.jpg` 경로로 업로드
- **하루 한도 (KST 자정 기준, 관리자 `is_admin() === true`는 예외)**
  - `public.photos`: **1인 하루 5장** — 초과 시 "오늘은 사진을 5장까지 다 올리셨어요! 내일 다시 올려 주세요."
  - `public.board_posts`: **1인 하루 10개** — 초과 시 "오늘은 게시판 글을 10개까지 다 쓰셨어요! 내일 다시 올려 주세요."
  - `public.collab_requests`: **1인 하루 3건** (2026-12-28 추가) — 초과 시 "오늘 신청 한도(3건)를 모두 사용했어요! 내일 다시 신청해 주세요." · 같은 `(my_passport_id, target_passport_id, 정규화한 dialogue)`가 이미 대기 중이거나 최근 10분 안에 신청됐으면 "이미 같은 내용으로 신청하셨어요! 관리자 탭에서 확인해 주세요."로 차단
  - 클라이언트(`countMyToday`)와 서버(`createPhoto`/`createBoardPost`/`createCollabRequest` 내부 `count=exact` head 쿼리, `created_at >= startOfTodayKST`) 둘 다에서 검사
  - 안내 문구: `#photoUploadModal` "하루 최대 5장까지 올릴 수 있어요. 사진은 가볍게 자동 최적화(최대 1280px)되어 저장돼요. · 오늘 N/5장 사용", `#boardWriteModal` "하루 최대 10개까지 글을 작성할 수 있어요. · 오늘 N/10개 사용", `#uploadModal` "사진은 보기 좋게 자동 최적화(최대 1280px)되어 저장돼요.", `#collabApplyModal` "하루에 3번까지 신청할 수 있어요. (오늘 N / 3건)" + 신청 성공 시 `#collabDoneView` 완료 카드(큰 ✓ · 두 앵무새 이름 · 대사 · 오늘 N / 3건 사용 · 닫기 / 다른 영상 신청하기)

## OAuth 연결 상태
- **Google OAuth**: **활성화 완료 (`Enabled`) · 프로덕션 게시됨** (모든 구글 계정 로그인 가능)
  - Google Cloud 프로젝트: `everyparrot` (프로젝트 번호 `543598392485`)
  - OAuth 클라이언트: `EveryParrot Supabase Web` (`543598392485-v9l3j46lij6p11uk1g98ls42chrg30u3.apps.googleusercontent.com`)
  - Client Secret: `vault` (`EVERYPARROT_GOOGLE_CLIENT_SECRET`, `supabase.com` 전용)에 암호화 저장됨
- **Kakao OAuth**: **활성화 완료 (`Enabled`)**
  - Kakao Developers 앱 `EveryParrot` (앱 ID `1713112`), 카카오 로그인 ON
  - Redirect URI: `https://kwcxpgykzfjeqhhtywhu.supabase.co/auth/v1/callback`
  - Supabase: **Allow users without an email = ON** (이메일 없는 카카오 회원 허용)
  - Client Secret은 `vault` (`supabase.com` 전용)에 암호화 저장됨 — 평문 기록 금지
  - 사이트: `#loginModal`의 노란색 `#loginRealKakaoBtn` (배경 `#FEE500`, 글자 `#191919`) → `window.EP_SUPABASE.signInWithKakao()`
  - 이메일 없는 카카오 회원 표시명: `user_metadata.name` → `full_name` → `nickname` → `preferred_username` → `'카카오 회원'` 순 폴백

## 스토리지 버킷
- `parrot-media` (`Public`, 업로드 경로: `<user-uuid>/<filename>`, 로그인 사용자만 업로드 허용, 본인/관리자만 삭제)

## 사이트 파일
- `supabase/client.js?v=3` — Supabase 인증/데이터/저장소 클라이언트 (index.html 하단에서 로드)
- `index.html` — 실DB 모드 + 오프라인 체험 모드(localStorage) 자동 폴백

## 새 가입 환영 메일 자동 발송 (2026-12-28 연결)
- **발신 서비스**: Resend 무료 플랜(월 3,000통) · 계정 `everyparrotcom@gmail.com` · 도메인 `everyparrot.com` **verified** (region Tokyo `ap-northeast-1`, domain id `18043721-caed-4fe7-b80b-c388b468d7bf`)
- **가비아 DNS(`dns.gabia.com`) 추가 레코드** (기존 GitHub Pages A 4줄 · `www` CNAME 유지)
  - `TXT resend._domainkey` — Resend DKIM 공개키 (`p=MIGfMA0GCSqGS…IDAQAB`)
  - `CNAME rsend` → `rsend-apne1.forge.rmta.net.` (SPF·Return-Path)
  - `CNAME send` → `send.forge.rmta.net.` (SPF·Return-Path)
  - `TXT _dmarc` → `v=DMARC1; p=none;`
  - Receiving(MX)은 켜지 않음 — 답장은 Reply-To 로 Gmail 에 들어온다
- **메일 내용**: `From: EveryParrot <hello@everyparrot.com>` · `Reply-To: everyparrotcom@gmail.com` · 제목 `[EveryParrot] 정말 반갑고, 가입해 주셔서 진심으로 감사합니다! 🌻 Welcome to EveryParrot!` · HTML = `angster-web/email-templates/welcome.html` (Edge Function `TEMPLATE` 상수에 동일 내용 내장 — 템플릿을 고치면 상수도 갱신 후 재배포)
- **Resend API 키**: `EveryParrot Welcome Email (Supabase)` — Sending access · `everyparrot.com` 전용 · vault `RESEND_API_KEY` 에 저장(평문 기록 금지). (온보딩 중 자동 생성된 `Onboarding` 키 1개가 대시보드에 더 있음)
- **Edge Function `send-welcome-email`** (`verify_jwt = false`, id `4f97f52a-a84c-456a-a68d-bebfaec3c09b`, 소스 `supabase/functions/send-welcome-email/index.ts`)
  - 인증: 요청 헤더 `x-welcome-secret` == Edge Function Secret `WELCOME_WEBHOOK_SECRET` (없으면 401)
  - Secrets: `RESEND_API_KEY`, `WELCOME_WEBHOOK_SECRET` (Supabase Edge Function Secrets)
  - `record.email` 이 없거나 형식이 틀리면 `{ ok: true, skipped: "no_email" }` 로 조용히 건너뜀
- **DB 트리거**: `pg_net` 확장 + `public.send_welcome_email_on_signup()` (security definer) + `trg_auth_users_welcome_email` AFTER INSERT ON `auth.users` → `net.http_post` 로 Edge Function 호출 (비밀은 Supabase Vault `welcome_webhook_secret` 에서 읽음). SQL 원본: `supabase/add-welcome-email.sql`. 실패해도 가입은 막지 않음(`exception` 처리)
- **검증(2026-12-28 15:32 KST)**: 임시 테스트 회원 INSERT → 트리거 → Edge Function → Resend `delivered` 확인 (id `01a2bb59-aca8-7c71-91ec-dd68c8aa53bc`, Resend 대시보드 Emails). 이메일 없는 회원 INSERT 시 발송 없음 확인 후 테스트 회원 삭제. 시크릿 없음/틀림 → 401, GET → 405
- **관리용 토큰**: Supabase Management API 용 7일 만료 프로젝트 스코프 토큰(이름 `EveryParrot email setup (Pickle)`)이 vault `SUPABASE_ACCESS_TOKEN` 에 있음 — 만료 후에는 대시보드에서 삭제 가능
