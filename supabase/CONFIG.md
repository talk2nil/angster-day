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
9. `public.referral_codes` — 회원별 친구 초대 코드 (2026-12-28 설치, `angster-web/supabase/add-referrals.sql`)
   - 컬럼: `user_id`(PK, auth.users FK) · `code`(UNIQUE, 8자리 `^[A-Z0-9]{8}$`) · `created_at`
   - 코드는 헷갈리는 0/O/1/I 를 뺀 32자 알파벳 `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` 로 만든 8글자 (`gen_random_uuid()` 기반)
10. `public.referrals` — 친구 초대 기록 (2026-12-28 설치, 위 SQL)
   - 컬럼: `id`(PK) · `inviter_id`(초대한 사람, auth.users FK) · `invitee_id`(초대받은 사람, **UNIQUE** auth.users FK) · `code` · `signup_rewarded`(bool) · `signup_rewarded_at` · `passport_rewarded`(bool) · `passport_rewarded_at` · `created_at`
   - CHECK `referrals_no_self` (`inviter_id <> invitee_id`) — 본인 초대 차단
   - RLS 활성 + 정책 없음(전부 거부) + anon/authenticated 테이블 권한 회수 → REST 직접 읽기/쓰기 불가. 오직 아래 SECURITY DEFINER RPC/트리거만 변경

## RLS 정책 요약 (2026-12-28 보안 보강 반영 · 실DB에서 확인한 실제 정책)
- `passports`: 승인된 여권은 공개 / 본인·관리자만 대기·거절 행 조회 / INSERT `Insert own pending passports`(본인 + `status='pending'`) / UPDATE·DELETE는 `Admin manages passports`(관리자 ALL) + `passports_delete_own_or_admin` → 회원은 UPDATE 불가, 관리자만 승인·거절·복구
  - 2026-12-28 추가: `trg_passports_protect_fields` BEFORE UPDATE 트리거로 비관리자는 `no_seq`·`user_id`·`created_at` 을 절대 못 바꿈 (아래 "보안 보강 6종" ④)
  - 2026-12-28 추가(베타 전 마감): `passports_no_seq_key` **UNIQUE (`no_seq`)** + `trg_passports_assign_no_seq` BEFORE INSERT 트리거 — 회원 INSERT 의 `no_seq` 는 클라이언트가 보낸 값을 무시하고 항상 `nextval('public.passports_no_seq_seq')` 로 재발급 (아래 "베타 전 보안 마감 4종" ①)
- `photos`: **로그인한 회원은 `photos_insert_own` 으로 INSERT(즉시 공개 `approved` 또는 `pending`)** / 조회는 `photos_select_approved_or_own`(승인행 전체 공개 + 본인·관리자) / DELETE는 `photos_owner_delete`(본인 또는 관리자) / UPDATE는 `Admin manages photos`(관리자만)
  - `photos_insert_own` `with check`: `auth.uid() = user_id` + `status in ('approved','pending')` + (`passport_id is null` 또는 `passport_id` 가 내 패스포트 `p.user_id = auth.uid()`, 상태 무관 — 신청 직후 `pending` 패스포트의 첫 사진도 저장됨)
  - 사진 삭제는 갤러리 사진 상세 `#modal`의 "이 사진 삭제하기" 버튼(본인·관리자에게만 표시)
- `board_posts`, `comments`, `likes`: 조회 전체 공개 / 작성·좋아요는 로그인 본인 / 삭제는 본인 또는 관리자 / 관리자 `Admin manages ...` ALL
- `collab_requests`: `collab_select_public_or_own`(`approved`·`published` 또는 본인·관리자) / INSERT `collab_insert_own`(`auth.uid() = user_id` + `status='pending'` + 내 패스포트가 `approved` + 상대 패스포트가 `approved`·`ai_consent = true`·`user_id <> auth.uid()`) / UPDATE·DELETE 관리자 + `collab_delete_own_or_admin`
- `care_progress`: `care_progress_select_own_or_admin` 만 남김. 쓰기 정책(`care_progress_insert_own`, `care_progress_update_own`)은 2026-12-28 제거 — 점수는 RPC로만
- 관리자 판정은 `public.is_admin()` — **실DB 확인(2026-12-28): `LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''`, `public.admins` 테이블에서 `lower(auth.jwt()->>'email') = email` 존재 여부** (`client.rpc('is_admin')`, 실패 시 `leenamil@gmail.com` 이메일로 폴백)
- 실DB 모든 테이블 RLS 활성화. `anon` 은 SELECT 만(공개 정책이 허용하는 행만), INSERT/UPDATE/DELETE 는 401/42501
- 라이브 실DB 활성 트리거(2026-12-28 확인): `trg_board_public_author`, `trg_comments_public_author`(작성자 이름 보호) · `trg_passports_referral_reward`(초대 +10점) · `trg_auth_users_welcome_email`(환영 메일) · `trg_max_admins`(관리자 5명) · **신규** `trg_photos_daily_limit`, `trg_board_daily_limit`, `trg_collab_daily_limit`(하루 한도) · `trg_passports_protect_fields`(패스포트 번호 보호) · `trg_passports_assign_no_seq`(패스포트 번호 서버 발급, 2026-12-28)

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
-- public.referral_codes / public.referrals (친구 초대, 2026-12-28 — add-referrals.sql 에 포함)
revoke all on table public.referral_codes, public.referrals from public, anon, authenticated;
grant all on table public.referral_codes, public.referrals to service_role;
revoke all on function public.get_or_create_my_referral() from public, anon, authenticated;
grant execute on function public.get_or_create_my_referral() to authenticated, service_role;
revoke all on function public.claim_referral(text) from public, anon, authenticated;
grant execute on function public.claim_referral(text) to authenticated, service_role;
revoke all on function public.reward_referral_passport_approved() from public, anon, authenticated;
```

## 작성자 이름 보호 트리거 (2026-12-27 적용)
- `public.enforce_public_author_name()` (security definer) + `trg_board_public_author`(board_posts), `trg_comments_public_author`(comments) — `before insert or update of author_name`
- 어떤 경로로 저장하든 `author_name`을 서버에서 다시 계산: 공지/관리자 댓글 → `운영진`, 그 외 → 승인 패스포트 이름(없으면 대기 패스포트 이름, 없으면 `익명 집사`)
- 기존 행 정리 UPDATE 포함 (`angster-web/supabase/fix-public-author-name.sql`). 해당 파일의 함수는 comments 테이블에 category 컬럼이 없는 문제를 피하도록 중첩 IF로 수정된 버전(2026-12-27)

## 보안 보강 6종 (2026-12-28 적용 완료 · `add-security-hardening.sql`)
시큐어코딩 점검(`🛡️-everyparrot-시큐어코딩-보안-점검`, 2026-12-28)의 권장 SQL 6가지를 실DB(`kwcxpgykzfjeqhhtywhu`)에 적용. 정상 회원 흐름 변경 없음.

| # | 항목 | 실DB 객체 | 내용 |
|---|---|---|---|
| ① | 하루 한도 서버 강제 | `public.enforce_daily_post_limits()` (SECURITY DEFINER, `set search_path = public`, anon/authenticated EXECUTE 회수) + `trg_photos_daily_limit`(photos) · `trg_board_daily_limit`(board_posts) · `trg_collab_daily_limit`(collab_requests) `BEFORE INSERT` | 사진 5 / 글 10 / 합동 신청 3 (KST `Asia/Seoul` 자정 기준, `public.is_admin()` 예외). 회원 JWT 요청은 `created_at := now()` 로 고정해 날짜 위조 우회 차단. 같은 회원 동시 요청은 `pg_advisory_xact_lock`으로 직렬화 |
| ② | 합동 신청 서버 검증 | 정책 `collab_insert_own` (INSERT, authenticated) — 옛 `Insert own pending collab requests` 제거 | `auth.uid() = user_id`, `status='pending'`, 내 패스포트가 내 것+`approved`, 상대 패스포트가 `approved`+`ai_consent=true`+`user_id <> auth.uid()` |
| ③ | 저장소 버킷 강화 | `storage.buckets` parrot-media: `file_size_limit = 1048576`(1MB), `allowed_mime_types = ['image/jpeg','image/png','image/webp']` + 정책 `Users upload to their own parrot-media folder`(INSERT authenticated: `bucket_id='parrot-media'` AND `(storage.foldername(name))[1] = auth.uid()::text`) | 형식·용량·내 폴더 검사. 기존 업로드 정책과 같은 정의(이름 유지) |
| ④ | 패스포트 고정 필드 보호 | `public.protect_passport_fields()` + `trg_passports_protect_fields` BEFORE UPDATE on `passports` | 비관리자는 `no_seq`·`user_id`·`created_at` 변경 불가(트리거가 OLD 값으로 되돌림). 관리자는 가능 |
| ⑤ | 사진 연결 패스포트 검증 | 정책 `photos_insert_own` (INSERT, authenticated) — 옛 `photos_auth_insert_approved` 제거 | `auth.uid() = user_id`, `status in ('approved','pending')`, `passport_id is null OR exists(passports p where p.id=passport_id and p.user_id=auth.uid())` (상태 무관 → 대기 패스포트 첫 사진 OK) |
| ⑥ | `care_progress` 쓰기 정책 제거 | `care_progress_insert_own`, `care_progress_update_own` DROP | 쓰기 권한도 이미 없음(auth SELECT 전용) — 점수는 RPC(`record_care_action`/`record_pet_strokes`)·트리거로만 |

- **적용 전 실DB 확인**: `is_admin()` = `SECURITY DEFINER`, `search_path TO ''`, `public.admins` 이메일 조회 · 기존 정책 이름 `photos_auth_insert_approved` / `Insert own pending collab requests` / `Users upload to their own parrot-media folder` / `care_progress_insert_own`·`care_progress_update_own` · 기존 트리거 5종(`trg_board_public_author`, `trg_comments_public_author`, `trg_passports_referral_reward`, `trg_auth_users_welcome_email`, `trg_max_admins`) — 모두 위 SQL ②·⑤·⑥에서 옛 정책을 이름으로 지우고 새로 만든 뒤 재확인함
- **검증(2026-12-28, 전부 단일 DO 블록 롤백 트랜잭션 — 잔여 행 0 확인)**:
  - 정상: 신규 회원 `pending` 패스포트 신청 → 첫 사진(`approved`)·`pending` 사진 저장 OK · 사진 5장까지 OK · 게시판 10개까지 OK(작성자 이름은 앵무새 이름으로 서버 계산) · 합동 신청 3건까지 OK · 관리자 JWT는 사진 5장 초과 후에도 OK · `record_care_action('feed')` RPC OK
  - 차단: 사진 6번째 → `P0001`("오늘은 사진을 5장까지…"), `created_at` 과거로 위조해도 `P0001` · 게시판 11번째 → `P0001` · 합동 4번째 → `P0001` · 남의 패스포트/대기 패스포트로 합동 신청, 동의 안 한 상대(`ai_consent=false`), 대기 상대, 자기 자신, `my_passport_id=null`, `status='approved'`, 남의 `user_id` → 모두 `42501` · 남의 패스포트를 붙인 사진, `status='rejected'` 사진, 남의 `user_id` 사진 → `42501` · `care_progress` 직접 INSERT/UPSERT → `42501` · 비관리자 패스포트 `no_seq=0`·`user_id`·`created_at` 변경 → OLD 값 유지(이름 변경은 가능), 관리자 JWT는 `no_seq=777` 변경 가능
  - anon REST 확인: 승인 사진 2건·`published` 합동 신청만 조회, `anon` INSERT 401(`42501 permission denied`)
  - 테스트로 소비된 `passports_no_seq_seq` 는 `setval(..., max(no_seq)+1 = 2, false)` 로 되돌려 다음 신규 패스포트는 NO. 003
- **프론트 마이크로 보강(`index.html`, 같은 날)**: ① `showUploadResult()` 로 넘기는 `res.message`·`err.message` 를 `escapeHtml()` 로 감쌈(패스포트 신청 실패 메시지 2곳) ② 관리자 대기 카드의 `social_url` 링크에 `/^https?:\/\//i` 검사 추가 ③ 오프라인 미리보기 관리자 목록의 `p.img`·`ph.img` 를 `escapeHtml()` 처리. QuickJS 문법검사 OK · 기존 초대 UI 단위 테스트 회귀 없음(HEAD 와 동일한 사전 실패 2건 외 PASS)

## 베타 전 보안 마감 4종 (2026-12-28 적용 완료 · `add-security-hardening-2.sql`)
베타(첫 10명 모집) 전에 마감한 보안 조치 4가지. 정상 회원 흐름(Google·Kakao 로그인, NO.001·NO.002 패스포트, 사진 업로드, 환영 메일) 변경 없음.

| # | 항목 | 실DB 객체 / 변경 | 내용 |
|---|---|---|---|
| ① | 패스포트 번호 `no_seq` INSERT 보호 + UNIQUE | 제약 `passports_no_seq_key` **UNIQUE (`no_seq`)** · 함수 `public.assign_passport_no_seq()` (SECURITY DEFINER, `search_path = public`, anon/authenticated EXECUTE 회수) + 트리거 `trg_passports_assign_no_seq` BEFORE INSERT on `passports` · `no_seq` 컬럼 기본값(`nextval`) 제거 | 관리자(`public.is_admin()`)가 아니면 클라이언트가 보낸 `no_seq`(0, 999 …)를 무시하고 **항상 `nextval('public.passports_no_seq_seq')` 발급**. 관리자는 지정한 번호를 그대로 쓸 수 있고(NO.001 시드 `no_seq=0` 등), 비우면(NULL) 자동 발급. 컬럼 기본값을 남기면 기본값과 트리거가 번호를 두 번 뽑아(003→005 …) 띄므로 기본값은 제거하고 트리거에서만 한 번 발급. `no_seq` UPDATE 보호는 기존 `trg_passports_protect_fields` 가 그대로 담당 |
| ② | Supabase Email 가입 제공자 비활성화 | Auth 설정 `external_email_enabled = false` (Management API `PATCH /v1/projects/kwcxpgykzfjeqhhtywhu/config/auth`) | Google(`external_google_enabled=true`)·Kakao(`external_kakao_enabled=true`)는 그대로 ON 유지. 공개 `auth/v1/settings` → `external.email=false`, `google=true`, `kakao=true`. 이메일 가입 API 시도 → `400 email_provider_disabled`("Email signups are disabled"). PATCH 전후 Auth 설정 키 비교 시 바뀐 것은 `external_email_enabled` 하나뿐 (`site_url`, `uri_allow_list`, `jwt_exp`, `mailer_autoconfirm` 등 불변). Google·Kakao `authorize` → 302 정상 |
| ③ | 사진·패스포트 삭제 시 Storage 실제 파일도 삭제 | `storage.objects` DELETE 정책 `parrot_media_delete_own_or_admin` (TO authenticated): `bucket_id = 'parrot-media' AND ((storage.foldername(name))[1] = auth.uid()::text OR public.is_admin())` — 실DB 확인(2026-12-28, 같은 정의로 재생성) · `angster-web/supabase/client.js` `deletePhoto()`·`deletePassport()` | DB 삭제 전에 지워질 행들의 `img_url`·`user_id` 를 모아 두고(패스포트는 연결 사진 행까지 — `photos.passport_id` FK `ON DELETE CASCADE`), DB 삭제 성공 후 **이 프로젝트 `parrot-media` 공개 주소(`https://kwcxpgykzfjeqhhtywhu.supabase.co/storage/v1/object/public/parrot-media/…`)이고 경로 첫 폴더 = 그 행의 `user_id`** 인 후보만, `passports.img_url`·`photos.img_url` 정확 일치 참조를 두 테이블 모두 조회해 **합계 0(두 조회 모두 성공)일 때만** `client.storage.from('parrot-media').remove([path])` 호출. `remove()` 반환 `data` 에 그 `name` 이 있는지 확인해 없으면 `console.warn`(화면 삭제 결과는 성공 유지). 외부 주소·`everyparrot.com/images/`·남의 폴더·조회 실패는 절대 지우지 않음 (2026-12-28 밤 `deletePassport()`·공유 참조검사까지 확장 — 아래 '베타 전 마감 잔여 보강(C·D·B)' 참고) |
| ④ | 개인정보처리방침 Resend 위탁 공개 | `angster-web/privacy.html` 섹션 4 (KO·EN, GA4 문단 바로 아래) | KO: `가입 환영 메일 발송을 위해 회원 이메일 주소가 Resend(도쿄 ap-northeast-1 리전)로 전달됩니다.` / EN: `Your email address is passed to Resend (Tokyo ap-northeast-1 region) solely to deliver the welcome email upon sign-up.` |

- **적용 전 실DB 확인(2026-12-28)**: `passports` 2행 — 앵스터 `no_seq=0`(approved), 토실이 `no_seq=1`(approved), 중복·NULL 0건 · `passports_no_seq_seq` `last_value=2, is_called=false` → 다음 신규 번호 **NO. 003** · `no_seq` 기본값 `nextval(...)`, NOT NULL, UNIQUE 제약 없음 · 기존 트리거 `trg_passports_protect_fields`(BEFORE UPDATE)·`trg_passports_referral_reward`(AFTER INSERT/UPDATE OF status)
- **검증(롤백 트랜잭션, `.sec4_work/test_no_seq.sql`, 잔여 행 0)**:
  - 회원 JWT(authenticated) `no_seq=0` INSERT → **2** 배정(0 무시) · `no_seq` 생략 → **3**(번호 건너뜀 없음, nextval 1회만 소비) · `no_seq=999` → **4**
  - 관리자 JWT `no_seq=0`·`no_seq=2` INSERT → `23505` `duplicate key value violates unique constraint "passports_no_seq_key"` · 관리자 UPDATE 로 기존 번호(0)로 변경 → `23505`
  - 관리자 JWT `no_seq=777` → 777 그대로 · 관리자 자동 발급 → 5 · 비관리자 UPDATE `no_seq` → 기존 값 유지(OLD 보호 트리거)
  - 저장소 삭제 정책 식: 주인(`uid` 폴더) 허용 / 다른 회원 거부 / 관리자 허용 확인
  - 테스트 후 `setval('public.passports_no_seq_seq', 2, false)` 복구 확인(다음 신규 패스포트 NO. 003), `passports` 2행 원상태
- **사진 삭제 프론트 검증(QuickJS)**: 1차 `.sec4_work/test_delete_photo.py`(16/16, `?v=7` 시점 — 공유 `img_url` 참조검사 없던 버전; 2026-12-28 밤 로직 변경으로 대체됨) → **`.sec4_work/test_delete_storage_cleanup.py` 29/29 PASS** 로 대체(아래 '베타 전 마감 잔여 보강(C·D·B)' 참고)
- **`?v=` 안내**: 2026-12-28 밤 `index.html` 스크립트 태그를 `supabase/client.js?v=7` → **`supabase/client.js?v=8`** 로 올림. GitHub Pages 캐시(보통 최대 10분) 후 새 `client.js` 적용
- **검증 못 한 것**: 실제 로그인 세션으로 Storage API `.remove()` 가 파일을 지우는 엔드투엔드 확인은 실사용 세션이 없어 하지 못함. DB 정책·표현식·클라이언트 로직(모의 Supabase 클라이언트)으로 검증함

## 베타 전 마감 잔여 보강 — C·D·B (2026-12-28 밤, 커밋 7381475 뒤)

### B. 이메일 전용 계정 0명 · 이메일 가입 차단 상태 재확인 (읽기 전용, 2026-12-28 19:2x KST)
- 실DB `auth.identities` provider 별: **google 2명 · kakao 3명 · email 0명**
- `auth.users` 중 email provider 만 쓰는 계정: **0명** (이메일 가입을 끄지 말아야 할 계정 없음)
- 공개 `GET https://kwcxpgykzfjeqhhtywhu.supabase.co/auth/v1/settings`: `external.email = false`, `google = true`, `kakao = true`, `disable_signup = false`(Allow new users to sign up 유지) → 이메일 가입은 꺼져 있고 Google·Kakao 신규 가입 경로는 열려 있음
- `passports` 최종 상태 재확인(읽기 전용): `no_seq` 컬럼 기본값 없음(NOT NULL) · 제약 `passports_no_seq_key` **UNIQUE (`no_seq`)** · 트리거 `trg_passports_assign_no_seq` BEFORE INSERT(`assign_passport_no_seq()`, SECURITY DEFINER, `search_path=public`, proacl `{postgres=X/postgres}` → anon/authenticated EXECUTE 없음) · `trg_passports_protect_fields` BEFORE UPDATE · `trg_passports_referral_reward` AFTER INSERT OR UPDATE OF status → `passports_no_seq_seq` `last_value=2, is_called=false` (다음 신규 번호 NO. 003)

### C. 사진·패스포트 삭제 시 저장소 파일 정리 (`angster-web/supabase/client.js`, `?v=8`)
- 공용 헬퍼:
  - `storagePathFromPublicUrl(url)` — **이 프로젝트 Supabase origin(`https://kwcxpgykzfjeqhhtywhu.supabase.co`) + `/storage/v1/object/public/parrot-media/`** 일 때만 경로 조각을 디코딩(`.`·`..`·`/`·`\`·제어문자·잘못된 인코딩 거부). 외부 주소·`everyparrot.com/images/`·다른 호스트·다른 버킷은 빈 문자열
  - `ownedStoragePath(url, userId)` — 위 경로의 **첫 폴더 === 그 행의 `user_id`** 일 때만 버킷 경로 반환 (남의 폴더 파일은 절대 삭제 안 함)
  - `countImgUrlReferences(url)` — `passports` 와 `photos` 에 각각 `select("id", { count: "exact", head: true }).eq("img_url", url)`; **두 조회가 모두 성공하고 count 가 숫자일 때만 합계**, 오류·예외·count 없음이면 `null`
  - `removeDeletedImageFiles(candidates)` — 후보(각 행의 `img_url` + `user_id`)마다 경로 중복을 제거하고 남은 참조가 0 일 때만 `client.storage.from('parrot-media').remove([path])` → 반환 `data` 배열에 `name === path` 가 있는지 확인하고 없으면 `console.warn("[EveryParrot] storage remove returned no removed file:", …)`. 오류·예외는 `console.warn` 만 하고 화면의 DB 삭제 결과(`ok`)는 유지
- `deletePhoto(id, imageUrl?)` — 삭제 전 `photos.select("img_url, user_id").eq("id", id).maybeSingle()` 로 주소·주인 확보(**2번째 인자 URL 은 행에 `img_url` 이 없을 때만 대체용**, `user_id` 는 DB 행 값만 신뢰) → DB 삭제 성공 → 참조검사 → `remove()`
- `deletePassport(id)` — 삭제 전 `passports.select("img_url, user_id").eq("id", id).maybeSingle()` + `photos.select("img_url, user_id").eq("passport_id", id)` 로 **패스포트 자체 `img_url` 과 연결 사진 행들의 `img_url`·`user_id`** 를 함께 수집(패스포트를 지우면 연결 사진 행은 FK `ON DELETE CASCADE` 로 함께 지워짐 — 실DB 제약 `photos_passport_id_fkey … ON DELETE CASCADE` 확인) → DB 삭제 성공 → 후보마다 참조검사 → `remove()`
- `index.html` 스크립트 태그: `supabase/client.js?v=7` → **`supabase/client.js?v=8`**
- **`storage.objects` 정책 실DB 확인(2026-12-28, `parrot-media` 관련 전부 — `add-storage-select-policy.sql` 적용 후)**:
  | 정책 | cmd | 역할 | 식 |
  |---|---|---|---|
  | `parrot_media_select_own_or_admin` | SELECT | authenticated | `bucket_id = 'parrot-media' AND ((storage.foldername(name))[1] = auth.uid()::text OR public.is_admin())` |
  | `parrot_media_delete_own_or_admin` | DELETE | authenticated | `bucket_id = 'parrot-media' AND ((storage.foldername(name))[1] = auth.uid()::text OR is_admin())` |
  | `Users upload to their own parrot-media folder` | INSERT | authenticated | `bucket_id = 'parrot-media' AND (storage.foldername(name))[1] = auth.uid()::text` |
  - **SELECT 정책 `parrot_media_select_own_or_admin` 추가(2026-12-28, `angster-web/supabase/add-storage-select-policy.sql` — 멱등 `drop policy if exists` + `create policy`)**: 내 폴더(첫 폴더 = `auth.uid()::text`) 또는 관리자(`public.is_admin()`)만 `parrot-media` 객체를 조회(목록·메타데이터)할 수 있다. 공개 버킷이라 공개 URL 다운로드·`getPublicUrl` 은 이 정책과 무관하게 그대로 동작하고, 앱은 `storage.from().list()` 를 쓰지 않는다. Storage API `remove()` 는 내부적으로 `DELETE … RETURNING` 을 쓰므로 **이 SELECT 정책이 있어야 지워진 객체가 반환 `data` 에 제대로 들어온다** — 정책이 없으면 실제로는 지워졌어도 반환 `data` 가 빈 배열로 올 수 있어 클라이언트는 `console.warn` 만 남기고 삭제를 성공 처리한다(이전 판에 적은 'SELECT 정책 없어도 지워짐' 설명은 반환값 확인이 안 된다는 점에서 부정확했다). 실DB `pg_policies` 확인: SELECT 정책 1개(`parrot_media_select_own_or_admin`, authenticated, `bucket_id = 'parrot-media'::text AND ((storage.foldername(name))[1] = (auth.uid())::text OR is_admin())`)
- **parrot-media 고아 파일 정리 (2026-12-28 밤 KST, 남일님 승인 후 삭제 완료)**:
  - 삭제 전 실DB 재확인(읽기 전용): 버킷 객체 **10개** 중 `passports.img_url`·`photos.img_url` 참조가 모두 **0** 인 고아 **8개**(합계 **1,270,185 bytes**), 참조 중 2개(패스포트·사진 공용 1개, 사진 1개)
  - 고아 8개는 **Supabase Storage REST API**(`DELETE /storage/v1/object/parrot-media` + `{"prefixes":[…]}`)로 삭제 — `storage.objects` 에 직접 SQL `DELETE` 하지 않음(실제 파일 blob 까지 지워지도록). 응답 200 · 삭제된 객체 8개 반환
  - 삭제 후 실DB 확인: `storage.objects` (`bucket_id = 'parrot-media'`) **2개** (10 → 2), 고아 **0개**
  - 삭제 후 HTTP 확인: NO. 001 앵스터 패스포트 이미지(`everyparrot.com/images/passport-angster-001.jpg`) **200** · NO. 002 토실이 패스포트 이미지 **200** · 참조 중 사진 2건 **200** · 삭제한 고아 표본 공개 URL **400**(Storage 에서 찾을 수 없음)
  - 고아 판정 기준: `storage.objects where bucket_id = 'parrot-media'` 의 `name` 이 `passports.img_url`·`photos.img_url` 어느 값에도 `%/parrot-media/<name>` 로 포함되지 않는 객체 (`public` 에서 `img_url` 을 가진 컬럼은 이 두 테이블뿐임을 `information_schema.columns` 로 확인)
  - **개별 파일 경로·회원 UUID는 공개 저장소(CONFIG.md 등)에 기록하지 않는다.** (2026-12-28 이전 판에 적혀 있던 고아 8개·참조 2개의 파일 경로와 회원 UUID 는 이 문서에서 삭제함)
- **검증(QuickJS + 모의 Supabase 클라이언트, `.sec4_work/test_delete_storage_cleanup.py` 29/29 PASS)**:
  - `deletePhoto`: 참조 0 → 두 테이블 count 후 `remove([path])`·warn 없음 · 패스포트와 공유(참조 1) → remove 안 함 · 다른 사진과 공유 → remove 안 함 · passports/photos count 오류 → remove 안 함 · count null → remove 안 함 · `remove()` 빈 배열/다른 이름/null → warn + 삭제 성공 유지 · `remove()` 오류/예외 → warn + 성공 유지 · `everyparrot.com/images/` → count·remove 모두 생략 · 다른 호스트 같은 경로 → 생략 · 폴더 ≠ 행 `user_id` → 생략 · 다른 버킷/`%2e%2e`/`%2F`/잘못된 인코딩 → 생략 · DB 삭제 0행 → `ok:false`, count·remove 없음 · 사전 조회 오류 → 삭제는 진행, remove 없음 · 2번째 인자 URL 은 행 `img_url` 이 null 일 때만 쓰고 DB 값이 있으면 DB 값 우선 · 쿼리 문자열 제거·`%20` 디코딩
  - `deletePassport`: 패스포트 자체 + 연결 사진 2장 → 3개 경로 remove, 다른 패스포트 사진은 유지(캐스케이드) · 같은 URL 중복 후보 → 참조 2회 조회 후 1회만 remove · 연결 사진이 다른 패스포트와 공유 → 그 파일은 유지하고 자기 파일만 remove · `everyparrot.com/images/` 정적 패스포트 이미지 → 건드리지 않고 연결 사진만 remove · 연결 사진 조회 오류 → 자기 파일만 remove + warn · DB 삭제 0행 → `ok:false`, remove 없음 · 연결 사진이 남의 폴더 → 생략 · count 오류 → 전부 유지 + warn · `remove()` 빈 배열 3건 → warn 3건 + 성공 유지
  - QuickJS `new Function()` 문법검사 `client.js` OK · `privacy.html` HTML 파서 오류 0
- **검증 못 한 것**: 실제 로그인 세션으로 `deletePhoto`/`deletePassport` → Storage `.remove()` 가 파일을 정말 지우는 엔드투엔드 확인(실사용 세션 없음). 또 RLS 상 `count` 는 내가 볼 수 있는 행만 세므로, 남의 비공개(pending) 행이 같은 `img_url` 을 참조하는 교차 소유 상황은 클라이언트가 못 볼 수 있음(앱 정상 흐름에서는 생기지 않고, 폴더 ≠ `user_id` 인 파일은 애초에 삭제 대상에서 제외하므로 남의 파일이 지워지는 일은 없음)

### D. 개인정보처리방침 (`angster-web/privacy.html`, 시행일 2026-12-27 유지)
- KO 1번: `소셜 로그인(Google 등)` → **`소셜 로그인(Google, 카카오)`**
- KO 2번: `<li>가입 환영 메일 발송</li>` 추가
- EN 2번: `<li>Sending a welcome email when you sign up</li>` 추가
- KO 머리말: `시행일: 2026-12-27 · 최종 수정일: 2026-12-28 · 문의: …` / EN 머리말: `Effective Date: December 27, 2026 · Last updated: 2026-12-28 · Contact: …`
- 기존 섹션 4 Resend 문장(KO `가입 환영 메일 발송을 위해 회원 이메일 주소가 Resend(도쿄 ap-northeast-1 리전)로 전달됩니다.` / EN `Your email address is passed to Resend (Tokyo ap-northeast-1 region) solely to deliver the welcome email upon sign-up.`)와 GA4 문단은 그대로 유지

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
  - 클라이언트(`countMyToday`)와 서버(client.js `createPhoto`/`createBoardPost`/`createCollabRequest` 내부 `count=exact` head 쿼리, `created_at >= startOfTodayKST`), 그리고 **DB 트리거 `enforce_daily_post_limits()`**(2026-12-28 추가 — 직접 REST 요청도 차단, `created_at` 위조 불가, 관리자 예외) 세 겹으로 검사
  - DB 트리거 초과 시 오류: `P0001` + 화면과 같은 안내 문구("오늘은 사진을 5장까지 다 올리셨어요! 내일 다시 올려 주세요." / "오늘은 게시판 글을 10개까지 다 쓰셨어요! …" / "오늘 신청 한도(3건)를 모두 사용했어요! …")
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
- **Email 가입 제공자(이메일+비밀번호)**: **비활성화 (2026-12-28 베타 전 마감)** — `external_email_enabled = false`. 공개 `auth/v1/settings` 의 `external.email = false`, 이메일 가입 API 는 `400 email_provider_disabled`. 회원은 Google·Kakao OAuth 로만 가입·로그인(Google 계정 이메일은 OAuth 로 받아 환영 메일·관리자 판정에 사용)

## 스토리지 버킷
- `parrot-media` (`Public`) — 2026-12-28 보강:
  - `file_size_limit = 1048576` (**1MB**) · `allowed_mime_types = ['image/jpeg','image/png','image/webp']` (svg/html 등 차단)
  - 업로드 정책 `Users upload to their own parrot-media folder` (INSERT, `authenticated`): `bucket_id = 'parrot-media'` AND `(storage.foldername(name))[1] = auth.uid()::text` — **내 폴더 `<내 uuid>/<filename>` 에만** 업로드 가능
  - 삭제 정책 `parrot_media_delete_own_or_admin` (DELETE, `authenticated`): `bucket_id = 'parrot-media'` AND `((storage.foldername(name))[1] = auth.uid()::text OR public.is_admin())` — **내 폴더 파일 또는 관리자만 삭제** (2026-12-28 실DB 확인·같은 정의로 재생성). 사진·패스포트 삭제(`client.js` `deletePhoto`·`deletePassport`)는 DB 행 삭제 후 공유 참조 0을 확인하고 이 정책으로 실제 Storage 파일까지 지운다
  - 조회 정책 `parrot_media_select_own_or_admin` (SELECT, `authenticated`): `bucket_id = 'parrot-media'` AND `((storage.foldername(name))[1] = auth.uid()::text OR public.is_admin())` — **내 폴더 파일 또는 관리자만 조회** (2026-12-28 `add-storage-select-policy.sql` 적용·실DB 확인). `parrot-media` 는 Public 버킷이라 공개 URL 다운로드·`getPublicUrl` 은 이 정책과 무관하게 동작하며, Storage API `remove()` 의 `DELETE … RETURNING` 반환값도 이 정책으로 확인된다
  - 고아 파일 정리 완료(2026-12-28 승인 후 Storage REST API 로 삭제): 버킷 객체 **2개** · 고아 **0개** — 개별 파일 경로·회원 UUID는 기록하지 않음 (위 '베타 전 마감 잔여 보강(C·D·B)' 참고)
  - 1MB 근거: 실측 업로드 10장 93~270KB(최대 264KB), 앱 압축(긴 변 ≤1280px, q0.8→300KB 초과 시 q0.68)의 최악(랜덤 노이즈 1280px)도 q0.68 = 877KB → 정상 압축 사진은 1MB 아래

## 친구 초대 링크 — 2단계 리워드 (Referral, 2026-12-28 적용 · `add-referrals.sql`)
- **초대 링크**: `https://everyparrot.com/?ref=<8자리 코드>` (회원마다 1개, `public.referral_codes`)
- **1단계 +5점**: 초대 링크(`?ref=`)로 들어와 가입한 **새 회원**(`auth.users.created_at` 이 24시간 이내)이 처음 로그인하면 프론트가 `claim_referral(code)` 를 1회 호출 → 초대한 사람의 `care_progress.points` + `monthly_points` 에 **+5점**
  - **하루(KST 자정 기준) 보상 한도: 초대한 사람 1명당 100명** (2026-12-28 남일님 결정: "회원 가입이 많을 때까지는 하루에 100명" ← 당초 3명에서 상향). 한도를 넘은 날의 가입은 `referrals` 행만 기록되고 `signup_rewarded=false`(+5점 없음), 그 친구의 패스포트 승인 +10점은 나중에 지급
  - 초대한 사람의 `care_progress` 행이 없으면 `claim_referral` 이 자동 생성
  - 이번 달이 아니면 `monthly_points` 는 5부터 새로 시작(`points_month` 갱신). `streak`·`last_mission_date` 는 건드리지 않음
- **2단계 +10점**: 초대받은 회원의 패스포트가 `status='approved'` 가 될 때(`UPDATE OF status` 또는 `INSERT` 트리거 `trg_passports_referral_reward` → `reward_referral_passport_approved()`) → `referrals.passport_rewarded = true` 로 표시하고 초대한 사람에게 **+10점**. 초대받은 회원 1명당 평생 1회(두 번째 패스포트·재승인은 지급 안 함). 오류가 나도 패스포트 승인 자체는 막지 않음(exception 처리)
- **RPC `public.get_or_create_my_referral()`** (security definer, **authenticated 전용**, anon REVOKE): 내 코드를 없으면 만들어 반환. 반환 `{ code, total_signups, today_signups, total_passports, total_points_earned }`
  - `total_signups` = 내 링크로 가입한 친구 수(한도 초과로 +5점 못 받은 가입 포함) · `today_signups` = 오늘(KST) +5점이 적립된 수(하루 한도 100 중 사용량) · `total_passports` = 승인 보너스를 받은 친구 수 · `total_points_earned` = 초대 보너스 누적 점수(가입 +5 / 승인 +10)
- **RPC `public.claim_referral(p_code text)`** (security definer, **authenticated 전용**, anon REVOKE): 반환 `{ status, recorded, rewarded, reward }`
  - `status`: `claimed`(기록 +5점) · `capped`(기록, 오늘 100명 한도 초과로 +5점 없음) · `already_claimed`(이미 초대 등록된 회원) · `self_referral`(본인 코드) · `invalid_code`(없는/형식 오류 코드) · `not_eligible`(가입 24시간 지난 기존 회원 — 소급 불가)
  - 코드는 대소문자 무시(`abc12345` → `ABC12345`). 동시 요청은 초대한 사람의 `care_progress` 행 잠금(`FOR UPDATE`)으로 한도 검사를 직렬화
- **악용 방지(서버 강제)**: 본인 초대 체크 + CHECK 제약 / `invitee_id UNIQUE`(평생 한 명의 초대자) / 가입 24시간 지난 회원 소급 불가 / `referral_codes`·`referrals` 직접 접근 전면 차단 / `care_progress` 는 SELECT 만 허용(포인트는 RPC·트리거로만)
- **프론트엔드 (`index.html` + `client.js`)**
  - 페이지 로드 시 `?ref=<코드>` → `localStorage.ep_ref_code` 에 대문자로 저장하고 주소창에서 `ref` 제거(`captureReferralFromUrl`)
  - 로그인 상태가 되면 `claim_referral(code)` 1회 호출 → 서버가 응답하면(`claimed`/`capped`/`already_claimed`/`not_eligible`/`invalid_code`/`self_referral`) `ep_ref_code` 삭제, 네트워크 오류만 남겨 다음 로그인·새로고침 때 재시도. 결과는 `EP_APP.onReferralClaimed(result)` → 하단 토스트
  - `get_or_create_my_referral()` 결과는 `snapshot.referral` 로 `EP_APP.onServerState` 에 실림 (`EP_STATE.referral`)
  - **마이페이지 `#panel-mypage` → `💌 친구 초대하기` 카드** (내 계정 카드 바로 아래): 초대 링크 `https://everyparrot.com/?ref=XXXXXXXX` + `복사` 버튼(복사 시 `복사됐어요!` 토스트, 클립보드 API 실패 시 textarea 폴백) + 규칙 한 줄 `가입 완료 +5점 (하루 100명) · 패스포트 승인 +10점!` + 카운터 `가입 N명 (오늘 N / 100명) · 패스포트 승인 N명 · 누적 보너스 N점`. 한/영 전환 지원. 마이페이지를 열 때마다 `EP_SUPABASE.refreshReferral()` 로 현황 갱신
  - `EP_SUPABASE.getMyReferral()` · `EP_SUPABASE.refreshReferral()` · `EP_SUPABASE.claimReferral(code)` 공개
- **검증(2026-12-28, 전부 롤백 트랜잭션)**: 코드 생성·고정, 본인 초대 차단, 기존 회원(24시간 경과) not_eligible, 가입 +5점·`care_progress` 자동 생성, 중복 already_claimed, 잘못된 코드, 소문자 코드, 다른 초대자 차단, 월 바뀜 시 `monthly_points` 5부터, 패스포트 승인 +10점 1회(두 번째·재승인 무시), 하루 100명 한도(100명 claimed + 101번째 capped, 101번째 패스포트 승인 +10점은 지급), UNIQUE/CHECK 제약 확인. anon/authenticated 직접 테이블 접근 42501 확인. 롤백 후 테이블 0행
- 2026-12-28 하루 한도를 3명 → **100명**으로 바꾸려면: `claim_referral` 안의 `if v_today_cnt >= 100 then` 숫자, `index.html` 의 `EP_REF_DAILY_CAP = 100` 과 `mypage_invite_rules` i18n 문구(하루 100명 / up to 100/day), `client.js` 의 `REF_DAILY_CAP = 100` 을 함께 수정

## 사이트 파일
- `supabase/client.js?v=8` — Supabase 인증/데이터/저장소/친구 초대 클라이언트 (index.html 하단에서 로드). 2026-12-28 밤 `deletePhoto()`·`deletePassport()` 가 DB 삭제 후 `parrot-media` 실제 파일을 **공유 참조 0 확인 뒤에만** 지우도록 보강, `index.html` 태그를 `?v=8` 로 올림
- `privacy.html` — 개인정보처리방침(KO·EN). 2026-12-28 섹션 4 Resend 위탁 문구 추가 → 같은 날 밤 KO 1번 `(Google, 카카오)`, KO·EN 2번 가입 환영 메일 발송 항목, 머리말 최종 수정일(`최종 수정일: 2026-12-28` / `Last updated: 2026-12-28`) 추가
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
