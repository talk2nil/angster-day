-- EveryParrot (앵무새의 이야기) Supabase Schema & RLS Policies
-- Created: 2026-12-27
-- Admin email: leenamil@gmail.com

create extension if not exists "pgcrypto";

-- Helper: check if the current authenticated user is the site admin
create or replace function public.is_admin()
returns boolean
language sql
stable
as $$
  select lower(coalesce(auth.jwt() ->> 'email', '')) = 'leenamil@gmail.com';
$$;

-- 1. Passports (앵무새 패스포트)
create table if not exists public.passports (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  no_seq serial,
  name text not null check (char_length(name) between 1 and 40),
  breed_age text not null check (char_length(breed_age) between 1 and 60),
  region text default '',
  country text not null default 'KR',
  country_other text default '',
  intro text not null check (char_length(intro) between 1 and 120),
  greeting text default '' check (char_length(greeting) <= 40),
  social_url text default '' check (social_url = '' or social_url ~* '^https?://'),
  ai_consent boolean not null default false,
  img_url text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now()
);

alter table public.passports enable row level security;

create policy "passports_read_approved_or_own_or_admin"
  on public.passports for select
  using (status = 'approved' or auth.uid() = user_id or public.is_admin());

create policy "passports_insert_own"
  on public.passports for insert
  with check (auth.uid() = user_id and status = 'pending');

create policy "passports_update_own_or_admin"
  on public.passports for update
  using (auth.uid() = user_id or public.is_admin())
  with check (public.is_admin() or (auth.uid() = user_id and status = 'pending'));

create policy "passports_delete_own_or_admin"
  on public.passports for delete
  using (auth.uid() = user_id or public.is_admin());

-- 2. Photos (사진첩)
create table if not exists public.photos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  passport_id uuid not null references public.passports(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 60),
  caption text default '' check (char_length(caption) <= 200),
  img_url text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now()
);

alter table public.photos enable row level security;

create policy "photos_read_approved_or_own_or_admin"
  on public.photos for select
  using (status = 'approved' or auth.uid() = user_id or public.is_admin());

create policy "photos_insert_own"
  on public.photos for insert
  with check (auth.uid() = user_id and status = 'pending');

create policy "photos_update_admin"
  on public.photos for update
  using (public.is_admin());

create policy "photos_delete_own_or_admin"
  on public.photos for delete
  using (auth.uid() = user_id or public.is_admin());

-- 3. Collab Video Requests (AI 합동 영상 신청)
create table if not exists public.collab_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  my_passport_id uuid not null references public.passports(id) on delete cascade,
  target_passport_id uuid not null references public.passports(id) on delete cascade,
  dialogue text default '' check (char_length(dialogue) <= 80),
  youtube_url text default '' check (youtube_url = '' or youtube_url ~* '^https?://'),
  status text not null default 'pending' check (status in ('pending', 'approved', 'published', 'rejected')),
  created_at timestamptz not null default now()
);

alter table public.collab_requests enable row level security;

create policy "collab_read_published_or_own_or_admin"
  on public.collab_requests for select
  using (status = 'published' or auth.uid() = user_id or public.is_admin());

create policy "collab_insert_own"
  on public.collab_requests for insert
  with check (auth.uid() = user_id and status = 'pending');

create policy "collab_update_admin"
  on public.collab_requests for update
  using (public.is_admin());

create policy "collab_delete_own_or_admin"
  on public.collab_requests for delete
  using (auth.uid() = user_id or public.is_admin());

-- 4. Free Board Posts (자유 게시판)
create table if not exists public.board_posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  author_name text not null check (char_length(author_name) between 1 and 30),
  category text not null default '수다' check (category in ('공지', '수다', '질문', '자랑')),
  title text not null check (char_length(title) between 1 and 50),
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);

alter table public.board_posts enable row level security;

create policy "board_read_all"
  on public.board_posts for select
  using (true);

create policy "board_insert_own"
  on public.board_posts for insert
  with check (
    auth.uid() = user_id
    and (category <> '공지' or public.is_admin())
  );

create policy "board_delete_own_or_admin"
  on public.board_posts for delete
  using (auth.uid() = user_id or public.is_admin());

-- 5. Short Comments (30자 한 줄 댓글)
create table if not exists public.comments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  target_type text not null check (target_type in ('photo', 'collab', 'board')),
  target_id text not null,
  author_name text not null check (char_length(author_name) between 1 and 30),
  body text not null check (char_length(body) between 1 and 30),
  created_at timestamptz not null default now()
);

alter table public.comments enable row level security;

create policy "comments_read_all"
  on public.comments for select
  using (true);

create policy "comments_insert_own"
  on public.comments for insert
  with check (auth.uid() = user_id);

create policy "comments_delete_own_or_admin"
  on public.comments for delete
  using (auth.uid() = user_id or public.is_admin());

-- 6. Likes (좋아요)
create table if not exists public.likes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  target_type text not null check (target_type in ('photo', 'collab', 'board')),
  target_id text not null,
  created_at timestamptz not null default now(),
  unique (user_id, target_type, target_id)
);

alter table public.likes enable row level security;

create policy "likes_read_all"
  on public.likes for select
  using (true);

create policy "likes_insert_own"
  on public.likes for insert
  with check (auth.uid() = user_id);

create policy "likes_delete_own"
  on public.likes for delete
  using (auth.uid() = user_id);

-- 7. Storage bucket for parrot photos
insert into storage.buckets (id, name, public)
values ('parrot-media', 'parrot-media', true)
on conflict (id) do nothing;

create policy "parrot_media_public_read"
  on storage.objects for select
  using (bucket_id = 'parrot-media');

create policy "parrot_media_auth_upload"
  on storage.objects for insert
  with check (bucket_id = 'parrot-media' and auth.role() = 'authenticated');

create policy "parrot_media_delete_own_or_admin"
  on storage.objects for delete
  using (
    bucket_id = 'parrot-media'
    and (auth.uid() = owner or public.is_admin())
  );
