-- Privacy is re-evaluated on list/open and at push claim time, not only creation.
begin;
create function pg_temp.person(n integer) returns uuid language sql as $$
  select ('98000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.person(n),'role','authenticated','session_id',pg_temp.person(n+100)
  )::text,true)
$$;
insert into auth.users(id,email,email_confirmed_at,is_anonymous)
select pg_temp.person(n),'notification-privacy-'||n||'@example.invalid',now(),false from generate_series(1,2) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.person(n+100),pg_temp.person(n),now() from generate_series(1,2) n;
insert into community.profiles(id,handle,name,private) values
  (pg_temp.person(1),'privacy_sender','Sender',false),
  (pg_temp.person(2),'privacy_recipient','Recipient',false);
set local role authenticated;
do $$
declare result jsonb; entries constant jsonb := '[{"id":1,"name":"Squat","sets":[{"reps":8}]}]';
begin
  perform pg_temp.login(2);
  perform public.community_action('notification_register_device','{"token":"privacy_check_device_token"}');
  perform public.community_action('follow',jsonb_build_object('member',pg_temp.person(1)));
  perform public.community_action('set_post_alert_preference',jsonb_build_object('member',pg_temp.person(1),'enabled',true));
  perform pg_temp.login(1);
  result:=public.community_action('publish_template',jsonb_build_object('title','Private later','audience','public','entries',entries));
  perform pg_temp.login(2);
  result:=public.community_action('notification_list');
  if jsonb_array_length(result->'notifications')<>1 then raise exception 'An opted-in follower received no post alert'; end if;
  perform set_config('test.hidden_notification',result#>>'{notifications,0,id}',true);
  perform public.community_action('unfollow',jsonb_build_object('member',pg_temp.person(1)));
  perform pg_temp.login(1);
  perform public.community_action('profile','{"handle":"privacy_sender","name":"Sender","private":true}');
  perform pg_temp.login(2);
  result:=public.community_action('notification_list');
  if jsonb_array_length(result->'notifications')<>0 then raise exception 'A newly private post still appears in inbox'; end if;
  begin
    perform public.community_action('notification_read',jsonb_build_object('id',current_setting('test.hidden_notification')));
    raise exception 'A deep link bypassed changed post audience';
  exception when sqlstate 'PT404' then null; end;
end;
$$;
reset role;
set local role service_role;
do $$ begin
  if jsonb_array_length(public.community_notification_push_batch(50))<>0 then
    raise exception 'A newly invisible post was pushed'; end if;
end; $$;
reset role;
set local role authenticated;
do $$
declare result jsonb; entries constant jsonb := '[{"id":1,"name":"Squat","sets":[{"reps":8}]}]';
begin
  perform pg_temp.login(1);
  perform public.community_action('send_template',jsonb_build_object('recipient',pg_temp.person(2),
    'title','Blocked later','entries',entries));
  perform pg_temp.login(2);
  result:=public.community_action('notification_list');
  perform set_config('test.blocked_notification',result#>>'{notifications,0,id}',true);
  perform public.community_action('block',jsonb_build_object('member',pg_temp.person(1)));
  result:=public.community_action('notification_list');
  if jsonb_array_length(result->'notifications')<>0 then raise exception 'Blocked sender remains in inbox'; end if;
  begin
    perform public.community_action('notification_read',jsonb_build_object('id',current_setting('test.blocked_notification')));
    raise exception 'Blocked notification deep link opened';
  exception when sqlstate 'PT404' then null; end;
end;
$$;
reset role;
set local role service_role;
do $$ begin
  if jsonb_array_length(public.community_notification_push_batch(50))<>0 then
    raise exception 'Blocked sender was pushed'; end if;
end; $$;
reset role;
rollback;
