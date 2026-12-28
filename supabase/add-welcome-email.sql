-- EveryParrot — 새 가입 환영 메일 자동 발송 (2026-12-28 적용)
-- 흐름: auth.users INSERT → public.send_welcome_email_on_signup() → pg_net http_post
--       → Edge Function `send-welcome-email` → Resend API → 가입자 이메일
--
-- 사전 준비 (Supabase Dashboard 또는 Management API):
--   1) Edge Function `send-welcome-email` 배포 (verify_jwt = false)
--      소스: supabase/functions/send-welcome-email/index.ts (템플릿은 email-templates/welcome.html 내장)
--   2) Edge Function Secrets 등록: RESEND_API_KEY (Resend 발신 전용 키 · everyparrot.com), WELCOME_WEBHOOK_SECRET
--   3) Supabase Vault 에 'welcome_webhook_secret' 이름으로 WELCOME_WEBHOOK_SECRET 과 같은 값을 저장
--      (아래 SQL 의 <WELCOME_WEBHOOK_SECRET> 자리에 실제 값을 넣어 실행하되, 값은 저장소·대화에 평문 기록하지 않는다)
--        select vault.create_secret('<WELCOME_WEBHOOK_SECRET>', 'welcome_webhook_secret',
--                                   'auth.users welcome trigger ↔ send-welcome-email edge function');
--
-- 발신 정보: From EveryParrot <hello@everyparrot.com> · Reply-To everyparrotcom@gmail.com
-- 제목: [EveryParrot] 정말 반갑고, 가입해 주셔서 진심으로 감사합니다! 🌻 Welcome to EveryParrot!
-- 이메일이 없는 회원(예: 카카오 이메일 미동의)은 조용히 건너뛴다.

create extension if not exists pg_net with schema extensions;

create or replace function public.send_welcome_email_on_signup()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_secret text;
  v_url text := 'https://kwcxpgykzfjeqhhtywhu.supabase.co/functions/v1/send-welcome-email';
begin
  -- 이메일이 없는 회원(예: 카카오 이메일 미동의)은 조용히 건너뛴다
  if new.email is null or btrim(new.email) = '' then
    return new;
  end if;

  select decrypted_secret into v_secret
    from vault.decrypted_secrets
   where name = 'welcome_webhook_secret'
   limit 1;

  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-welcome-secret', coalesce(v_secret, '')
    ),
    body := jsonb_build_object(
      'type', 'INSERT',
      'schema', 'auth',
      'table', 'users',
      'record', jsonb_build_object(
        'id', new.id,
        'email', new.email,
        'created_at', new.created_at,
        'raw_user_meta_data', coalesce(new.raw_user_meta_data, '{}'::jsonb),
        'app_metadata', coalesce(new.raw_app_meta_data, '{}'::jsonb)
      )
    )
  );

  return new;
exception
  when others then
    -- 환영 메일 실패가 회원 가입 자체를 막지 않는다
    raise warning 'send_welcome_email_on_signup failed: % (%)', sqlerrm, sqlstate;
    return new;
end;
$$;

revoke all on function public.send_welcome_email_on_signup() from public, anon, authenticated;

drop trigger if exists trg_auth_users_welcome_email on auth.users;
create trigger trg_auth_users_welcome_email
  after insert on auth.users
  for each row
  execute function public.send_welcome_email_on_signup();
