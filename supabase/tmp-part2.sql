-- 3) public.get_care_leaderboard(p_scope text default 'monthly', p_limit integer default 10)
--    공개 랭킹 (anon + authenticated). 절대 user_id·email·실명을 반환하지 않음.
--    p_scope: 'monthly' (이달의 TOP 10, KST 이번 달 monthly_points > 0)
--             'all'     (전체 누적 TOP 10, points > 0)
--    display_name 은 승인된 패스포트의 '앵무새 이름'만 (없으면 '익명 집사' / 'Parrot Friend').
--    화면에서 'NO. ' || lpad(no_seq + 1, 3, '0') || ' ' || display_name 형태로 번호를 붙일 수 있음.
--    반환: rank, display_name, display_name_en, no_seq, country_code, points, monthly_points,
--          streak, is_founder, is_collab_star, top_badge, badges[]
-- ---------------------------------------------------------------------------
create or replace function public.get_care_leaderboard(p_scope text default 'monthly', p_limit integer default 10)
returns table (
  rank integer,
  display_name text,
  display_name_en text,
  no_seq integer,
  country_code text,
  points integer,
  monthly_points integer,
  streak integer,
  is_founder boolean,
  is_collab_star boolean,
  top_badge text,
  badges text[]
)
language sql
stable
security definer
set search_path = public
as $$
  with params as (
    select
      case when lower(coalesce(p_scope, '')) = 'all' then 'all' else 'monthly' end as scope,
      (now() at time zone 'Asia/Seoul')::date as cur_date,
      to_char((now() at time zone 'Asia/Seoul')::date, 'YYYY-MM') as cur_month,
      greatest(1, least(coalesce(p_limit, 10), 100)) as lim
  ),
  base as (
    select
      cp.user_id,
      cp.points,
      cp.monthly_points,
      cp.streak,
      cp.last_mission_date,
      cp.last_pet_mission_date,
      cp.updated_at,
      case when p.scope = 'monthly' then cp.monthly_points else cp.points end as score,
      p.cur_date
    from public.care_progress cp
    cross join params p
    where (p.scope = 'monthly' and cp.points_month = p.cur_month and cp.monthly_points > 0)
       or (p.scope = 'all' and cp.points > 0)
  ),
  ranked as (
    select
      b.*,
      -- 끊긴 연속일은 0으로 계산 (마지막 달성일이 오늘/어제일 때만 유효)
      case when greatest(b.last_mission_date, b.last_pet_mission_date) is not null
                and greatest(b.last_mission_date, b.last_pet_mission_date) >= b.cur_date - 1
           then b.streak else 0 end as eff_streak,
      row_number() over (
        order by b.score desc, b.streak desc, b.updated_at asc, b.user_id asc
      ) as rn
    from base b
  ),
  top as (
    select r.* from ranked r cross join params p where r.rn <= p.lim
  ),
  who as (
    select
      t.user_id,
      t.rn,
      t.points,
      t.monthly_points,
      t.eff_streak,
      pp.id as passport_id,
      nullif(btrim(pp.name), '') as parrot_name,
      pp.no_seq as parrot_no_seq,
      pp.country as parrot_country
    from top t
    left join lateral (
      -- 가장 먼저 발급된 승인 패스포트 1개 (NO. 001 = no_seq 0)
      select pa.id, pa.name, pa.no_seq, pa.country
        from public.passports pa
       where pa.user_id = t.user_id
         and pa.status = 'approved'
       order by pa.no_seq asc nulls last, pa.created_at asc, pa.id asc
       limit 1
    ) pp on true
  ),
  flags as (
    select
      w.*,
      (w.parrot_no_seq is not null and w.parrot_no_seq between 0 and 9) as founder_flag,
      (
        w.passport_id is not null and exists (
          select 1
            from public.collab_requests cr
           where cr.status in ('approved', 'published')
             and (cr.my_passport_id = w.passport_id or cr.target_passport_id = w.passport_id)
        )
      ) as collab_flag
    from who w
  )
  select
    f.rn::integer                                   as rank,
    coalesce(f.parrot_name, '익명 집사')             as display_name,
    coalesce(f.parrot_name, 'Parrot Friend')        as display_name_en,
    f.parrot_no_seq                                 as no_seq,
    f.parrot_country                                as country_code,
    f.points                                        as points,
    f.monthly_points                                as monthly_points,
    f.eff_streak                                    as streak,
    f.founder_flag                                  as is_founder,
    f.collab_flag                                   as is_collab_star,
    case
      when f.points >= 365 then 'rainbow'
      when f.points >= 100 then 'crown'
      when f.points >= 30  then 'sunflower'
      when f.points >= 7   then 'feather'
      when f.points >= 3   then 'chick'
      when f.points >= 1   then 'egg'
      else null
    end                                             as top_badge,
    array_remove(array[
      case when f.points >= 1   then 'egg' end,
      case when f.points >= 3   then 'chick' end,
      case when f.points >= 7   then 'feather' end,
      case when f.points >= 30  then 'sunflower' end,
      case when f.points >= 100 then 'crown' end,
      case when f.points >= 365 then 'rainbow' end,
      case when f.founder_flag  then 'founder' end,
      case when f.collab_flag   then 'collab_star' end
    ], null)                                        as badges
  from flags f
  order by f.rn asc;
$$;

revoke all on function public.get_care_leaderboard(text, integer) from public, anon, authenticated;
grant execute on function public.get_care_leaderboard(text, integer) to anon, authenticated, service_role;
