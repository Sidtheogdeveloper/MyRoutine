begin;
create function pg_temp.result_id(n integer) returns uuid language sql as $$
  select ('39140000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.result_login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.result_id(n),'role','authenticated','session_id',pg_temp.result_id(n+100)
  )::text,true)
$$;

insert into auth.users(id,email,email_confirmed_at,is_anonymous)
  select pg_temp.result_id(n),'result-fixture-'||n||'@example.invalid',now(),false
  from generate_series(1,4)n;
insert into auth.sessions(id,user_id,created_at)
  select pg_temp.result_id(n+100),pg_temp.result_id(n),now() from generate_series(1,4)n;
insert into community.profiles(id,handle,name,private) values
  (pg_temp.result_id(1),'card_creator','Card Creator',true),
  (pg_temp.result_id(2),'card_reader','Card Reader',false),
  (pg_temp.result_id(3),'card_pending','Card Pending',false),
  (pg_temp.result_id(4),'card_blocked','Card Blocked',false);
insert into community.follows values
  (pg_temp.result_id(2),pg_temp.result_id(1),true),
  (pg_temp.result_id(3),pg_temp.result_id(1),false),
  (pg_temp.result_id(4),pg_temp.result_id(1),true),
  (pg_temp.result_id(1),pg_temp.result_id(2),true);
insert into community.blocks values (pg_temp.result_id(4),pg_temp.result_id(1));

set local role authenticated;
do $$
declare
  card constant jsonb := '{"title":"Afternoon run","items":[{"kind":"pace","label":"Average pace","value":"5:40 /km"}]}';
  post_id text;
  query jsonb;
begin
  if has_table_privilege('authenticated','community.posts','select')
    or has_function_privilege('anon','public.community_result_action(text,jsonb)','execute') then
    raise exception 'The result endpoint or backing table was exposed';
  end if;
  perform pg_temp.result_login(1);
  perform public.community_result_action('result_save_profile',
    '{"handle":"card_creator","name":"Card Creator","private":true,"bio":"I run on weekends."}');
  post_id := public.community_result_action('result_publish',
    jsonb_build_object('audience','followers','card',card))->>'id';
  if post_id is null then raise exception 'Post was not created'; end if;
  query := jsonb_build_object('posts',jsonb_build_array(post_id));
  begin
    perform public.community_result_action('result_publish',
      jsonb_build_object('audience','followers','card',card||'{"route":[[1,2]],"notes":"Private"}'));
    raise exception 'The result endpoint stored private workout fields';
  exception when sqlstate 'PT400' then null;
  end;
  if public.community_result_action('result_followers')#>>'{profiles,0,handle}' is distinct from 'card_reader'
    or jsonb_array_length(public.community_result_action('result_followers')->'profiles') <> 1
    or public.community_result_action('result_following')#>>'{profiles,0,handle}' is distinct from 'card_reader' then
    raise exception 'Followers or following were incorrect';
  end if;

  perform pg_temp.result_login(2);
  if public.community_result_action('result_cards',query)->'cards'->post_id is distinct from card then
    raise exception 'The accepted follower could not read the card';
  end if;
  if public.community_result_action('result_profile',
    jsonb_build_object('member',pg_temp.result_id(1)))->>'bio' is distinct from 'I run on weekends.' then
    raise exception 'The accepted follower could not read the bio';
  end if;
  for n in 3..4 loop
    perform pg_temp.result_login(n);
    if public.community_result_action('result_cards',query)->'cards' <> '{}'::jsonb
      or public.community_result_action('result_profile',jsonb_build_object('member',pg_temp.result_id(1))) <> '{}'::jsonb then
      raise exception 'A pending or blocked follower accessed a private result or bio';
    end if;
  end loop;
end;
$$;
rollback;
