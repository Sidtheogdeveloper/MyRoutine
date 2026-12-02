-- All notification/token fixtures roll back. Worker calls run as service_role.
begin;
create function pg_temp.person(n integer) returns uuid language sql as $$
  select ('99000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.person(n),'role','authenticated','session_id',pg_temp.person(n+100)
  )::text,true)
$$;
insert into auth.users(id,email,email_confirmed_at,is_anonymous)
select pg_temp.person(n),'notification-fixture-'||n||'@example.invalid',now(),false from generate_series(1,4) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.person(n+100),pg_temp.person(n),now() from generate_series(1,4) n;
insert into community.profiles(id,handle,name,private) values
  (pg_temp.person(1),'notify_author','Author',false),
  (pg_temp.person(2),'notify_recipient','Recipient',true),
  (pg_temp.person(3),'notify_other','Other',false),
  (pg_temp.person(4),'notify_second','Second',false);
set local role authenticated;
do $$
declare
  result jsonb;
  share_id uuid;
  post_id uuid;
  notification_id bigint;
  entries constant jsonb := '[{"id":1,"name":"Squat","sets":[{"reps":8}]}]';
begin
  perform pg_temp.login(2);
  result:=public.community_action('notification_list');
  if result->>'unread_count'<>'0' then raise exception 'Fresh inbox was not empty'; end if;
  perform public.community_action('notification_register_device','{"token":"test_notification_token_device_two"}');
  perform public.community_action('notification_register_device','{"token":"test_notification_token_device_two_second"}');
  perform pg_temp.login(1);
  result:=public.community_action('follow',jsonb_build_object('member',pg_temp.person(2)));
  if result#>>'{relationship,following}' is distinct from 'false' then
    raise exception 'Following a private author did not create a pending request';
  end if;
  perform pg_temp.login(2);
  result:=public.community_action('notification_list');
  if result->>'unread_count'<>'1' or result#>>'{notifications,0,kind}'<>'follow_request' then
    raise exception 'A private follow request did not create an inbox event: %',result; end if;
  notification_id:=(result#>>'{notifications,0,id}')::bigint;
  perform set_config('test.follow_notification',notification_id::text,true);
  perform pg_temp.login(3);
  begin
    perform public.community_action('notification_read',jsonb_build_object('id',notification_id));
    raise exception 'Cross-account notification access was allowed';
  exception when sqlstate 'PT404' then null; end;
  perform pg_temp.login(2);
  perform public.community_action('approve_follow',jsonb_build_object('member',pg_temp.person(1)));
  begin
    perform public.community_action('notification_read',jsonb_build_object('id',notification_id));
    raise exception 'An approved follow request still opened';
  exception when sqlstate 'PT404' then null; end;
  perform pg_temp.login(1);
  result:=public.community_action('send_template',jsonb_build_object(
    'recipient',pg_temp.person(2),'title','Personal routine title','entries',entries));
  share_id:=(result->>'id')::uuid;
  perform pg_temp.login(2);
  result:=public.community_action('notification_list');
  notification_id:=(result#>>'{notifications,0,id}')::bigint;
  if result->>'unread_count'<>'1' or result#>>'{notifications,0,kind}'<>'routine_share'
    or result#>>'{notifications,0,target}'<>share_id::text or result::text like '%Personal routine title%' then
    raise exception 'Shared routine notification is missing or leaks routine contents: %',result; end if;
  perform set_config('test.share_notification',notification_id::text,true);
  result:=public.community_action('notification_read',jsonb_build_object('id',notification_id));
  if result#>>'{notification,read_at}' is null then raise exception 'Notification read state was not persisted'; end if;
  result:=public.community_action('state');
  if result->>'notification_unread_count'<>'0' then raise exception 'Read event remains in badge count'; end if;
  result:=public.community_action('post_alert_preference',jsonb_build_object('member',pg_temp.person(1)));
  if result->>'enabled' is distinct from 'false' or result->>'eligible' is distinct from 'false' then
    raise exception 'A nonfollower can opt into post alerts'; end if;
  result:=public.community_action('follow_status',jsonb_build_object('member',pg_temp.person(1)));
  if result#>>'{relationship,follows_you}' is distinct from 'true'
    or result#>>'{relationship,following}' is not null then
    raise exception 'The follower profile did not expose follow-back state'; end if;
  result:=public.community_action('follow',jsonb_build_object('member',pg_temp.person(1)));
  if result#>>'{relationship,following}' is distinct from 'true' then
    raise exception 'The public follow-back was not accepted'; end if;
  perform public.community_action('set_post_alert_preference',jsonb_build_object('member',pg_temp.person(1),'enabled',true));
  perform pg_temp.login(1);
  result:=public.community_action('publish_template',jsonb_build_object(
    'title','Visible public post','audience','public','entries',entries));
  perform set_config('test.post_template',result->>'id',true);
  perform pg_temp.login(2);
  result:=public.community_action('notification_list');
  if result->>'unread_count'<>'1' or result#>>'{notifications,0,kind}'<>'new_post' then
    raise exception 'Opted-in visible post alert is missing'; end if;
  post_id:=(result#>>'{notifications,0,target}')::uuid;
  notification_id:=(result#>>'{notifications,0,id}')::bigint;
  result:=public.community_action('open_post',jsonb_build_object('post',post_id));
  if result#>>'{posts,0,relationship,following}' is distinct from 'true' then
    raise exception 'The post did not include the author follow state'; end if;
  perform set_config('test.post_notification',notification_id::text,true);
  perform set_config('test.post_id',post_id::text,true);
  perform public.community_thread_action('thread_mute',jsonb_build_object('post',post_id,'muted',true));
  result:=public.community_action('notification_list');
  if result->>'unread_count'<>'0' then raise exception 'Muted thread kept its post alert'; end if;
  perform public.community_thread_action('thread_mute',jsonb_build_object('post',post_id,'muted',false));
  perform pg_temp.login(3);
  result:=public.community_action('notification_list');
  if result->>'unread_count'<>'0' then raise exception 'Unsubscribed person received a post alert'; end if;
  if has_function_privilege('authenticated','public.community_notification_push_batch(integer)','execute')
    or has_table_privilege('authenticated','community.notification_devices','select') then
    raise exception 'Device tokens or worker claims are exposed to clients'; end if;
end;
$$;
reset role;
set local role service_role;
do $$
declare batch jsonb; job jsonb;
begin
  batch:=public.community_notification_push_batch(50);
  if jsonb_array_length(batch)<>2 then raise exception 'Worker failed to suppress resolved/read events or lost active devices: %',batch; end if;
  for job in select value from jsonb_array_elements(batch) loop
    if job->>'kind'<>'new_post' or job ? 'body' or job ? 'target' then
      raise exception 'Worker payload leaked contents or sent an ineligible event'; end if;
  end loop;
  job:=batch->0;
  perform set_config('test.delivery',job->>'id',true);
  perform set_config('test.claim',job->>'claim',true);
  if public.community_notification_push_finish((job->>'id')::bigint,gen_random_uuid(),'sent')->>'updated'<>'false' then
    raise exception 'A stale/forged worker claim completed a delivery'; end if;
  perform public.community_notification_push_finish((job->>'id')::bigint,(job->>'claim')::uuid,'retry');
  job:=batch->1;
  perform public.community_notification_push_finish((job->>'id')::bigint,(job->>'claim')::uuid,'invalid');
  if jsonb_array_length(public.community_notification_push_batch(50))<>0 then
    raise exception 'Claim lease/backoff or invalid-token suppression was bypassed'; end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from community.notification_devices where recipient=pg_temp.person(2))<>1 then
    raise exception 'Invalid token disabled other device registrations'; end if;
  update community.notification_deliveries set available_at=now()-interval '1 second'
    where id=current_setting('test.delivery')::bigint;
end;
$$;
set local role authenticated;
do $$
begin
  perform pg_temp.login(2);
  perform public.community_action('set_post_alert_preference',jsonb_build_object('member',pg_temp.person(1),'enabled',false));
  begin
    perform public.community_action('notification_read',jsonb_build_object('id',current_setting('test.post_notification')));
    raise exception 'Withdrawn post alert remained accessible';
  exception when sqlstate 'PT404' then null; end;
end;
$$;
reset role;
set local role service_role;
do $$
begin
  if jsonb_array_length(public.community_notification_push_batch(50))<>0 then
    raise exception 'Preference withdrawal did not cancel pending retry'; end if;
end;
$$;
reset role;
-- Expired sessions and device reassignment must never leak old notifications.
set local role authenticated;
do $$
declare entries constant jsonb := '[{"id":1,"name":"Squat","sets":[{"reps":8}]}]';
begin
  perform pg_temp.login(2);
  perform public.community_action('notification_register_device','{"token":"test_notification_reassigned_device"}');
  perform pg_temp.login(1);
  perform public.community_action('send_template',jsonb_build_object(
    'recipient',pg_temp.person(2),'title','Before reassignment','entries',entries));
  perform pg_temp.login(3);
  perform public.community_action('notification_register_device','{"token":"test_notification_reassigned_device"}');
  perform pg_temp.login(2);
  perform public.community_action('notification_unregister_device','{"token":"test_notification_reassigned_device"}');
end;
$$;
reset role;
do $$
begin
  if not exists(select from community.notification_devices where token='test_notification_reassigned_device'
    and recipient=pg_temp.person(3)) then raise exception 'Old account unregistered a reassigned device'; end if;
  delete from auth.sessions where id=pg_temp.person(102);
end;
$$;
set local role service_role;
do $$
begin
  if jsonb_array_length(public.community_notification_push_batch(50))<>0 then
    raise exception 'A signed-out session or reassigned token received another account''s push'; end if;
end;
$$;
reset role;
rollback;
