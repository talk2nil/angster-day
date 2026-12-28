select
  (pg_get_functiondef('public.record_care_action(text)'::regprocedure) like '%''pet_head''%') as has_pet_head,
  (pg_get_functiondef('public.record_care_action(text)'::regprocedure) like '%''kiss''%') as has_kiss,
  (pg_get_functiondef('public.record_care_action(text)'::regprocedure) like '%''clean''%') as has_clean,
  (pg_get_functiondef('public.record_care_action(text)'::regprocedure) like '%v_actions ? ''sleep''%') as done_sleep,
  (pg_get_functiondef('public.record_care_action(text)'::regprocedure) like '%? ''pet_head''%') as done_pet_head,
  has_function_privilege('anon','public.record_care_action(text)','execute') as anon_exec,
  has_function_privilege('authenticated','public.record_care_action(text)','execute') as auth_exec,
  has_function_privilege('anon','public.get_care_leaderboard(text,integer)','execute') as anon_lb,
  has_table_privilege('authenticated','public.care_progress','select') as auth_select,
  has_table_privilege('authenticated','public.care_progress','insert') as auth_insert;
