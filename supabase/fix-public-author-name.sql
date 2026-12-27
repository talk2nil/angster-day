-- EveryParrot · 공개 작성자 이름(실명·이메일 노출) 정리 SQL
-- Supabase SQL Editor (프로젝트 everyparrot, postgres 권한)에서 1회 실행하세요.
-- 프론트엔드(index.html / client.js)는 이미 화면 표시·새 글 저장 시
-- user_id → 패스포트 앵무새 이름(없으면 '익명 집사', 공지는 '운영진')으로 처리합니다.
-- 이 SQL은 (1) 이미 DB에 저장된 실명/이메일 author_name 정리, (2) 다른 경로로 들어오는
-- 실명·이메일 author_name 저장을 막는 트리거 추가용입니다.

-- ---------------------------------------------------------------------------
-- 1) 기존 board_posts.author_name 정리 (공지 → 운영진, 그 외 → 패스포트 이름 / 익명 집사)
-- ---------------------------------------------------------------------------
update public.board_posts bp
set author_name = '운영진'
where bp.category = '공지';

update public.board_posts bp
set author_name = coalesce(
  (select p.name from public.passports p
    where p.user_id = bp.user_id and p.status = 'approved'
    order by p.no_seq asc
    limit 1),
  '익명 집사')
where bp.category <> '공지';

-- ---------------------------------------------------------------------------
-- 2) 기존 comments.author_name 정리 (→ 패스포트 이름 / 익명 집사)
-- ---------------------------------------------------------------------------
update public.comments c
set author_name = coalesce(
  (select p.name from public.passports p
    where p.user_id = c.user_id and p.status = 'approved'
    order by p.no_seq asc
    limit 1),
  '익명 집사');

-- ---------------------------------------------------------------------------
-- 3) 서버 측 강제 트리거 — 어떤 클라이언트/REST 요청이든 author_name을 다시 계산
--    (board_posts: 공지 = 운영진, 그 외 = 승인 패스포트 이름 → 없으면 익명 집사)
--    (comments: 관리자 = 운영진, 그 외 = 승인 패스포트 이름 → 없으면 익명 집사)
-- ---------------------------------------------------------------------------
create or replace function public.enforce_public_author_name()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text;
begin
  -- 2026-12-27 수정: comments 테이블에는 category 컬럼이 없어
  --   TG_TABLE_NAME = 'board_posts' and new.category = '공지' 를 한 IF에서 평가하면
  --   모든 댓글 INSERT/UPDATE가 42703 record "new" has no field "category" 오류로 실패함.
  --   board_posts 분기를 먼저 분리(중첩 IF)해서 comments에서는 new.category를 참조하지 않게 함.
  if TG_TABLE_NAME = 'board_posts' then
    if new.category = '공지' then
      new.author_name := '운영진';
      return new;
    end if;
  end if;

  if TG_TABLE_NAME = 'comments' then
    if public.is_admin() then
      new.author_name := '운영진';
      return new;
    end if;
  end if;

  select p.name into v_name
    from public.passports p
   where p.user_id = new.user_id
     and p.status = 'approved'
   order by p.no_seq asc
   limit 1;

  if v_name is null then
    -- 아직 승인 전인 본인 패스포트만 이름 사용 (RLS상 본인 행만 읽힘)
    select p.name into v_name
      from public.passports p
     where p.user_id = new.user_id
       and p.status = 'pending'
     order by p.no_seq asc
     limit 1;
  end if;

  new.author_name := coalesce(nullif(btrim(v_name), ''), '익명 집사');
  return new;
end;
$$;

drop trigger if exists trg_board_public_author on public.board_posts;
create trigger trg_board_public_author
  before insert or update of author_name on public.board_posts
  for each row execute function public.enforce_public_author_name();

drop trigger if exists trg_comments_public_author on public.comments;
create trigger trg_comments_public_author
  before insert or update of author_name on public.comments
  for each row execute function public.enforce_public_author_name();

-- ---------------------------------------------------------------------------
-- 4) 확인용 (실행 후 값이 운영진/앵무새 이름/익명 집사인지 확인)
-- ---------------------------------------------------------------------------
-- select id, category, user_id, author_name from public.board_posts order by created_at desc;
-- select id, target_type, user_id, author_name from public.comments order by created_at desc;

-- ---------------------------------------------------------------------------
-- (선택) 추가 보안 강화: anon/비로그인에게 user_id(UUID) 컬럼 노출을 줄이려면
--   화면이 user_id로 패스포트를 매칭하므로 공개 뷰/RPC로 분리하는 별도 작업이 필요합니다.
--   현재 user_id는 UUID일 뿐 이메일·실명이 아니며, 위 트리거로 author_name에는
--   실명·이메일이 남지 않습니다.
-- ---------------------------------------------------------------------------
