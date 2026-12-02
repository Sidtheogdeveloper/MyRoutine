-- Run after the Community migrations against the pilot database. All fixtures roll back.
begin;
create function pg_temp.person(n integer) returns uuid language sql as $$
  select ('29000000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.person(n),'role','authenticated','session_id',pg_temp.person(n+100)
  )::text,true)
$$;

insert into auth.users(id,email,email_confirmed_at,is_anonymous)
select pg_temp.person(n),'social-fixture-'||n||'@example.invalid',now(),false
from generate_series(1,4) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.person(n+100),pg_temp.person(n),now() from generate_series(1,4) n;
insert into community.profiles(id,handle,name,private)
values (pg_temp.person(1),'athlete_one','Athlete One',true),
       (pg_temp.person(2),'athlete_two','Athlete Two',false),
       (pg_temp.person(3),'tester_three','Tester Three',false);
insert into community.gyms(owner,name,location,status,contact)
  values (pg_temp.person(1),'Blue Sky Gym','Old Town','approved','private@example.invalid'),
         (pg_temp.person(1),'Blue Sky Pending','Old Town','pending','private@example.invalid');
set local role authenticated;
do $$
declare
  entries constant jsonb := '[{"id":1,"name":"Squat","mode":"Strength","bodyweight":75,"notes":"Private entry",
    "sets":[{"reps":8,"weight":25,"notes":"Private set","complete":true,"holdStartedAt":123}]}]';
  share uuid;
  result jsonb;
  post uuid;
begin
  if has_table_privilege('authenticated','community.shared_templates','select')
     or has_table_privilege('anon','community.post_likes','select')
     or has_function_privilege('anon','public.community_action(text,jsonb)','execute') then
    raise exception 'An untrusted role has direct access';
  end if;
  perform pg_temp.login(1);
  result := public.community_action('send_template',jsonb_build_object(
    'recipient',pg_temp.person(2),'title','Private Strength','entries',entries));
  share := (result->>'id')::uuid;
  perform pg_temp.login(3);
  begin
    perform public.community_action('open_template',jsonb_build_object('template',share));
    raise exception 'A third account read a direct template';
  exception when sqlstate 'PT404' then null;
  end;
  perform pg_temp.login(2);
  result := public.community_action('open_template',jsonb_build_object('template',share));
  if result#>>'{entries,0,sets,0,reps}' is distinct from '8'
     or result::text ~ '(Private entry|Private set|bodyweight|holdStartedAt)'
     or result#>>'{entries,0,sets,0,complete}' is distinct from 'false' then
    raise exception 'Template snapshot leaked personal workout data or lost set prescriptions';
  end if;
  result := public.community_action('search_community','{"query":"blue sky"}');
  if jsonb_array_length(result->'gyms')<>1 or result#>>'{gyms,0,name}' is distinct from 'Blue Sky Gym'
     or result::text ~ '"(contact|owner|proof)"' then
    raise exception 'Discovery leaked pending gym or private registration data';
  end if;
  result := public.community_action('search_community','{"query":"athlete"}');
  if jsonb_array_length(result->'people')<>0 then raise exception 'Partial search exposed a private profile'; end if;
  perform public.community_action('follow',jsonb_build_object('member',pg_temp.person(1)));
  perform pg_temp.login(1);
  perform public.community_action('approve_follow',jsonb_build_object('member',pg_temp.person(2)));
  result := public.community_action('publish_template',jsonb_build_object(
    'audience','followers','title','Private Plank','entries',entries));
  share := (result->>'id')::uuid;
  perform pg_temp.login(2);
  result := public.community_action('search_community','{"query":"plank"}');
  if result#>>'{templates,0,title}' is distinct from 'Private Plank' then raise exception 'Allowed follower cannot discover template'; end if;
  result := public.community_action('feed',jsonb_build_object('member',pg_temp.person(1)));
  post := (result#>>'{posts,0,id}')::uuid;
  perform public.community_action('react_post',jsonb_build_object('post',post,'liked',true));
  result := public.community_action('feed',jsonb_build_object('member',pg_temp.person(1)));
  if result#>>'{posts,0,likes}' is distinct from '1' or result#>>'{posts,0,liked}' is distinct from 'true' then
    raise exception 'Post like not persisted';
  end if;
  perform pg_temp.login(3);
  begin
    perform public.community_action('react_post',jsonb_build_object('post',post,'liked',true));
    raise exception 'A non-follower reacted to a private post';
  exception when sqlstate 'PT404' then null;
  end;
  result := public.community_action('search_community','{"query":"plank"}');
  if jsonb_array_length(result->'templates')<>0 then raise exception 'Search leaked private template'; end if;
  perform pg_temp.login(1);
  perform public.community_action('block',jsonb_build_object('member',pg_temp.person(2)));
  perform pg_temp.login(2);
  result := public.community_action('template_inbox');
  if jsonb_array_length(result->'templates')<>0 then raise exception 'Inbox leaked a blocked share'; end if;
  begin
    perform public.community_action('open_template',jsonb_build_object('template',share));
    raise exception 'Blocked account read a shared template';
  exception when sqlstate 'PT404' then null;
  end;
  perform pg_temp.login(4);
  begin
    perform public.community_action('template_inbox');
    raise exception 'An account without a community profile accessed templates';
  exception when sqlstate 'PT403' then null;
  end;
end;
$$;
rollback;
