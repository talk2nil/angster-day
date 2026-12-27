-- EveryParrot — NO. 001 앵스터 패스포트를 DB에 등록 (관리자 leenamil@gmail.com 소유)
--
-- 배경: NO. 001 앵스터는 index.html 에 정적으로만 있어서 관리자 계정의 public.passports 행이 0개였고,
--       관리자가 [합동 영상 신청하기]를 누르면 "먼저 내 앵무새 패스포트를 만들어 주세요!"가 떴다.
--       collab_requests.my_passport_id / target_passport_id 가 public.passports(id) uuid FK 이므로
--       NO. 001 을 실제 행으로 등록해야 앵스터 → 토실이, 토실이 → 앵스터 양방향이 모두 동작한다.
--
-- 표시 번호: 화면 번호 = no_seq + 1. NO. 001 이 되려면 no_seq = 0.
--            no_seq = 0 은 serial 시퀀스를 소비하지 않으므로 다음 신규 패스포트는 NO. 003 이 된다.
-- 화면 중복 방지: index.html 은 no_seq = 0 인 행을 패스포트 카드로 다시 그리지 않고(위 정적 NO. 001 카드 하나만 표시),
--                 나라별 현황 집계에서도 제외한다. DB 행은 합동 영상 신청 / 작성자 이름 / 사진 연결에만 쓰인다.
-- 멱등(idempotent): 여러 번 실행해도 행이 하나만 유지된다.

do $$
declare
  admin_uid uuid;
  existing_id uuid;
begin
  select id into admin_uid
    from auth.users
   where lower(email) = 'leenamil@gmail.com'
   limit 1;

  if admin_uid is null then
    raise exception 'admin user leenamil@gmail.com not found in auth.users';
  end if;

  select id into existing_id
    from public.passports
   where no_seq = 0
   limit 1;

  if existing_id is null then
    insert into public.passports
      (user_id, no_seq, name, breed_age, region, country, country_other, intro, greeting, social_url, ai_consent, img_url, status)
    values
      (admin_uid, 0, '앵스터', '썬코뉴어 / 약 2살 8개월', '서울', 'KR', '',
       '한 손에 쏙 감겨 눈 감는 망고 젤리이자 호기심 대장! 매일 오전 10시에 일상을 전하고 있어요.',
       '안녕! 오늘 뭐 먹었어?',
       'https://www.youtube.com/channel/UCIfCKMCnpwGbUsl3wrIdN_w',
       true, 'https://everyparrot.com/images/passport-angster-001.jpg', 'approved');
  else
    update public.passports
       set user_id = admin_uid,
           name = '앵스터',
           breed_age = '썬코뉴어 / 약 2살 8개월',
           region = '서울',
           country = 'KR',
           country_other = '',
           intro = '한 손에 쏙 감겨 눈 감는 망고 젤리이자 호기심 대장! 매일 오전 10시에 일상을 전하고 있어요.',
           greeting = '안녕! 오늘 뭐 먹었어?',
           social_url = 'https://www.youtube.com/channel/UCIfCKMCnpwGbUsl3wrIdN_w',
           ai_consent = true,
           img_url = 'https://everyparrot.com/images/passport-angster-001.jpg',
           status = 'approved'
     where id = existing_id;
  end if;
end $$;

-- 확인용: no_seq + 1 = 화면 표시 번호
select id, user_id, no_seq, (no_seq + 1) as display_no, name, breed_age, status, ai_consent,
       (user_id = (select id from auth.users where lower(email) = 'leenamil@gmail.com' limit 1)) as owned_by_admin
  from public.passports
 order by no_seq;
