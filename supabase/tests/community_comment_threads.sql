-- Isolated, rollback-only fixtures for Community comments and notifications.
begin;
create function pg_temp.thread_id(n integer) returns uuid language sql as $$
  select ('58900000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.thread_login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.thread_id(n),'role','authenticated','session_id',pg_temp.thread_id(n+100)
  )::text,true)
$$;

insert into auth.users(id,email,email_confirmed_at,is_anonymous)
  select pg_temp.thread_id(n),'thread-fixture-'||n||'@example.invalid',now(),false
  from generate_series(1,6)n;
insert into auth.sessions(id,user_id,created_at)
  select pg_temp.thread_id(n+100),pg_temp.thread_id(n),now() from generate_series(1,6)n;
insert into community.profiles(id,handle,name,private)
values (pg_temp.thread_id(1),'thread_owner','Thread Owner',true),
       (pg_temp.thread_id(2),'thread_sender','Thread Sender',false),
       (pg_temp.thread_id(3),'thread_stranger','Thread Stranger',false),
       (pg_temp.thread_id(4),'thread_member','Thread Member',false),
       (pg_temp.thread_id(6),'thread_blocked','Thread Blocked',false);
insert into community.reviewers values(pg_temp.thread_id(5));
insert into community.follows
  values (pg_temp.thread_id(2),pg_temp.thread_id(1),true),
         (pg_temp.thread_id(4),pg_temp.thread_id(1),true),
         (pg_temp.thread_id(6),pg_temp.thread_id(1),true);
insert into community.blocks values(pg_temp.thread_id(6),pg_temp.thread_id(2));
insert into community.posts(id,author,caption,audience)
  values (pg_temp.thread_id(201),pg_temp.thread_id(1),'Private workout discussion','followers'),
         (pg_temp.thread_id(202),pg_temp.thread_id(2),'Public comment pagination','public');
insert into community.post_comments(id,post,author,body,created_at)
  select pg_temp.thread_id(n),pg_temp.thread_id(202),pg_temp.thread_id(2),'Visible comment '||n,
    '2026-11-24T20:00:00Z' from generate_series(300,330)n;

set local role authenticated;
do $$
declare
  post uuid := pg_temp.thread_id(201);
  other_post uuid := pg_temp.thread_id(202);
  root uuid;
  reply uuid;
  notice uuid;
  report_id uuid;
  result jsonb;
  next_page jsonb;
begin
  if has_function_privilege('anon','public.community_thread_action(text,jsonb)','execute')
     or has_table_privilege('authenticated','community.post_comments','select')
     or has_table_privilege('authenticated','community.thread_notifications','select')
     or has_function_privilege('authenticated','community.thread_comment_data(uuid,community.post_comments)','execute') then
    raise exception 'Thread backing data or a raw reader was exposed';
  end if;

  perform pg_temp.thread_login(3);
  begin
    perform public.community_thread_action('thread_list',jsonb_build_object('post',post));
    raise exception 'A stranger read a private thread';
  exception when sqlstate 'PT404' then null;
  end;
  begin
    perform public.community_thread_action('thread_add',jsonb_build_object('post',post,'body','Unauthorized comment'));
    raise exception 'A stranger wrote to a private thread';
  exception when sqlstate 'PT404' then null;
  end;

  perform pg_temp.thread_login(1);
  result := public.community_thread_action('thread_add',jsonb_build_object('post',post,'body','First comment'));
  root := (result#>>'{comment,id}')::uuid;
  perform pg_temp.thread_login(2);
  begin
    perform public.community_thread_action('thread_add',jsonb_build_object('post',other_post,'reply_to',root,'body','Cross-post reply'));
    raise exception 'A reply was attached to a different post';
  exception when sqlstate 'PT404' then null;
  end;
  result := public.community_thread_action('thread_add',jsonb_build_object(
    'post',post,'reply_to',root,'body','Hello @thread_owner @THREAD_MEMBER @thread_stranger @thread_blocked'
  ));
  reply := (result#>>'{comment,id}')::uuid;
  if result#>>'{comment,root}' is distinct from root::text
     or result#>>'{comment,reply_to_handle}' is distinct from 'thread_owner' then
    raise exception 'Reply metadata was incorrect: %',result;
  end if;
  result := public.community_thread_action('thread_list',jsonb_build_object('post',post,'root',root));
  if result#>>'{comments,0,id}' is distinct from reply::text then
    raise exception 'Reply did not appear below its root: %',result;
  end if;

  perform pg_temp.thread_login(1);
  result := public.community_thread_action('thread_notifications');
  if jsonb_array_length(result->'notifications')<>1
     or result#>>'{notifications,0,kind}' is distinct from 'reply'
     or result#>>'{notifications,0,comment}' is distinct from reply::text then
    raise exception 'Reply and mention did not deduplicate for the same recipient: %',result;
  end if;
  notice := (result#>>'{notifications,0,id}')::uuid;
  result := public.community_thread_action('thread_notification_read',jsonb_build_object('notification',notice));
  if result#>>'{notification,post}' is distinct from post::text then
    raise exception 'Notification did not link back to the correct thread';
  end if;
  if public.community_thread_action('thread_notifications')#>>'{notifications,0,read_at}' is null then
    raise exception 'Reading a notification did not persist';
  end if;

  perform pg_temp.thread_login(3);
  if jsonb_array_length(public.community_thread_action('thread_notifications')->'notifications')<>0 then
    raise exception 'A mention leaked a private post to a stranger';
  end if;
  begin
    perform public.community_thread_action('thread_notification_read',jsonb_build_object('notification',notice));
    raise exception 'A stranger read another recipient''s notification';
  exception when sqlstate 'PT404' then null;
  end;

  perform pg_temp.thread_login(6);
  if jsonb_array_length(public.community_thread_action('thread_notifications')->'notifications')<>0 then
    raise exception 'A blocked sender generated a notification';
  end if;
  result := public.community_thread_action('thread_list',jsonb_build_object('post',post,'root',root));
  if jsonb_array_length(result->'comments')<>0 then raise exception 'Blocked reply appeared'; end if;

  perform pg_temp.thread_login(4);
  result := public.community_thread_action('thread_notifications');
  if result#>>'{notifications,0,kind}' is distinct from 'mention' then
    raise exception 'Mention did not notify an authorized reader';
  end if;
  perform public.community_thread_action('thread_mute',jsonb_build_object('post',post,'muted',true));
  perform pg_temp.thread_login(2);
  perform public.community_thread_action('thread_add',jsonb_build_object('post',post,'body','Muted @thread_member'));
  perform pg_temp.thread_login(4);
  result := public.community_thread_action('thread_list',jsonb_build_object('post',post));
  if result->>'muted' is distinct from 'true'
     or jsonb_array_length(public.community_thread_action('thread_notifications')->'notifications')<>1 then
    raise exception 'Mute did not suppress future alerts while keeping previous notices';
  end if;
  perform public.community_thread_action('thread_mute',jsonb_build_object('post',post,'muted',false));
  perform public.community_thread_action('thread_report',jsonb_build_object('post',post,'comment',reply,'reason','Repeated abuse'));
  begin
    perform public.community_thread_action('thread_delete',jsonb_build_object('post',post,'comment',reply));
    raise exception 'Another commenter deleted a reply';
  exception when sqlstate 'PT403' then null;
  end;
  begin
    perform public.community_thread_action('thread_reports');
    raise exception 'A non-reviewer read the moderation queue';
  exception when sqlstate 'PT403' then null;
  end;

  perform pg_temp.thread_login(5);
  result := public.community_thread_action('thread_reports');
  if result#>>'{reports,0,comment}' is distinct from reply::text then
    raise exception 'Comment report did not reach the reviewer queue';
  end if;
  report_id := (result#>>'{reports,0,id}')::uuid;
  perform public.community_thread_action('thread_resolve',jsonb_build_object('report',report_id,'decision','remove'));
  perform pg_temp.thread_login(4);
  if jsonb_array_length(public.community_thread_action('thread_notifications')->'notifications')<>0 then
    raise exception 'A removed comment remained visible through notifications';
  end if;
  result := public.community_thread_action('thread_list',jsonb_build_object('post',other_post));
  next_page := (result->'comments')->29;
  if jsonb_array_length(result->'comments')<>30 then raise exception 'Wrong first comment page size'; end if;
  result := public.community_thread_action('thread_list',jsonb_build_object(
    'post',other_post,'before_at',next_page->>'created_at','before_id',next_page->>'id'
  ));
  if jsonb_array_length(result->'comments')<>1
     or result#>>'{comments,0,id}' is distinct from pg_temp.thread_id(300)::text then
    raise exception 'Comment pagination skipped or duplicated a row: %',result;
  end if;
end;
$$;
rollback;
