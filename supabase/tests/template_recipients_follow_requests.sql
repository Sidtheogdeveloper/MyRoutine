-- Synthetic users only; run after the complete migration chain. No fixtures persist.
begin;
create function pg_temp.person(n integer) returns uuid language sql as $$
  select ('89000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.person(n),'role','authenticated','session_id',pg_temp.person(n+100)
  )::text,true)
$$;
insert into auth.users(id,email,email_confirmed_at,is_anonymous,banned_until)
select pg_temp.person(n),'recipient-fixture-'||n||'@example.invalid',
  case when n<>9 then now() end,false,
  case when n=8 then now()+interval '1 day' end
from generate_series(1,13) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.person(n+100),pg_temp.person(n),now() from generate_series(1,13) n;
insert into community.profiles(id,handle,name,private,suspended) values
  (pg_temp.person(1),'sender_person','Sender Person',false,false),
  (pg_temp.person(2),'public_runner','Public Road Runner',false,false),
  (pg_temp.person(3),'private_approved','Approved Road Runner',true,false),
  (pg_temp.person(4),'private_pending','Pending Road Runner',true,false),
  (pg_temp.person(5),'private_unknown','Unknown Road Runner',true,false),
  (pg_temp.person(6),'blocked_runner','Blocked Road Runner',false,false),
  (pg_temp.person(7),'suspended_runner','Suspended Road Runner',false,true),
  (pg_temp.person(8),'banned_runner','Banned Road Runner',false,false),
  (pg_temp.person(9),'unverified_runner','Unverified Road Runner',false,false),
  (pg_temp.person(10),'rank','Zed Person',false,false),
  (pg_temp.person(11),'beta_rank','Rank',false,false),
  (pg_temp.person(12),'rank_prefix','Prefix Person',false,false),
  (pg_temp.person(13),'a_rank_contains','Contains Person',false,false);
insert into community.follows(follower,followee,accepted) values
  (pg_temp.person(1),pg_temp.person(3),true),
  (pg_temp.person(1),pg_temp.person(4),false),
  (pg_temp.person(2),pg_temp.person(4),false),
  (pg_temp.person(2),pg_temp.person(5),false);
insert into community.blocks values(pg_temp.person(6),pg_temp.person(1));

set local role authenticated;
do $$
declare
  entries constant jsonb := '[{"id":1,"name":"Squat","mode":"Strength","sets":[{"reps":8}]}]';
  result jsonb;
  share uuid;
  target integer;
begin
  perform pg_temp.login(1);
  result:=public.community_action('search_template_recipients','{"query":"rank"}');
  if result#>>'{people,0,handle}'<>'rank' or result#>>'{people,1,handle}'<>'beta_rank'
    or result#>>'{people,2,handle}'<>'rank_prefix' or result#>>'{people,3,handle}'<>'a_rank_contains' then
    raise exception 'Recipient results are not ranked exact handle, exact name, prefix, contains: %',result;
  end if;
  result:=public.community_action('search_template_recipients','{"query":"Road"}');
  if jsonb_array_length(result->'people')<>2
    or exists(select from jsonb_array_elements(result->'people') p where p->>'can_receive'<>'true') then
    raise exception 'Partial display-name lookup omitted eligible accounts or exposed ineligible private accounts: %',result;
  end if;
  result:=public.community_action('search_template_recipients','{"query":"@PRIVATE_PENDING"}');
  if result#>>'{people,0,can_receive}' is distinct from 'false'
    or result#>>'{people,0,reason}' is distinct from 'follow_pending' then
    raise exception 'An exact private pending recipient lacks a disabled reason: %',result;
  end if;
  result:=public.community_action('search_template_recipients','{"query":"private_unknown"}');
  if result#>>'{people,0,reason}' is distinct from 'follow_required' then
    raise exception 'Exact private discovery lost follow controls';
  end if;
  result:=public.community_action('search_template_recipients','{"query":"private"}');
  if jsonb_array_length(result->'people')<>1 or result#>>'{people,0,handle}'<>'private_approved' then
    raise exception 'Partial handles exposed unapproved private accounts';
  end if;
  result:=public.community_action('search_template_recipients','{"query":"@"}');
  if jsonb_array_length(result->'people')<>0 then raise exception 'An empty lookup enumerates accounts'; end if;
  foreach target in array array[1,4,5,6,7,8,9] loop
    begin
      perform public.community_action('send_template',jsonb_build_object(
        'recipient',pg_temp.person(target),'title','Denied share','entries',entries));
      raise exception 'An ineligible recipient received a template: %',target;
    exception when sqlstate 'PT404' then null;
    end;
  end loop;
  foreach target in array array[2,3] loop
    result:=public.community_action('send_template',jsonb_build_object(
      'recipient',pg_temp.person(target),'title','Eligible share','entries',entries));
    share:=(result->>'id')::uuid;
    perform pg_temp.login(target);
    result:=public.community_action('open_template',jsonb_build_object('template',share));
    if result->>'title'<>'Eligible share' then raise exception 'Eligible recipient cannot open the share'; end if;
    perform pg_temp.login(1);
  end loop;
  result:=public.community_action('follow_requests',jsonb_build_object('member',pg_temp.person(4)));
  if jsonb_array_length(result->'requests')<>0 then raise exception 'Caller can list another recipient''s requests'; end if;
  perform public.community_action('approve_follow',jsonb_build_object('member',pg_temp.person(2)));
  perform pg_temp.login(4);
  result:=public.community_action('follow_requests');
  if jsonb_array_length(result->'requests')<>2 then raise exception 'Owner cannot list pending requests: %',result; end if;
  result:=public.community_action('state');
  if result->>'follow_request_count'<>'2' then raise exception 'State badge count is wrong'; end if;
  perform public.community_action('approve_follow',jsonb_build_object('member',pg_temp.person(1)));
  result:=public.community_action('follow_requests');
  if jsonb_array_length(result->'requests')<>1 or result#>>'{requests,0,handle}'<>'public_runner' then
    raise exception 'Approval did not remove only the selected request';
  end if;
  perform public.community_action('decline_follow',jsonb_build_object('member',pg_temp.person(2)));
  result:=public.community_action('state');
  if result->>'follow_request_count'<>'0' then raise exception 'Declined request remains in badge count'; end if;
  perform pg_temp.login(1);
  result:=public.community_action('search_template_recipients','{"query":"Pending Road"}');
  if result#>>'{people,0,can_receive}' is distinct from 'true' then
    raise exception 'A newly approved recipient is not immediately eligible';
  end if;
  perform public.community_action('send_template',jsonb_build_object(
    'recipient',pg_temp.person(4),'title','After approval','entries',entries));
  perform public.community_action('unfollow',jsonb_build_object('member',pg_temp.person(4)));
  begin
    perform public.community_action('send_template',jsonb_build_object(
      'recipient',pg_temp.person(4),'title','After unfollow','entries',entries));
    raise exception 'Unfollowing did not revoke private sending eligibility';
  exception when sqlstate 'PT404' then null;
  end;
  begin
    perform public.community_action('send_template','{"recipient":"not-a-uuid"}');
    raise exception 'Malformed recipient was accepted';
  exception when sqlstate 'PT400' then null;
  end;
  if has_function_privilege('anon','public.community_action(text,jsonb)','execute')
    or has_function_privilege('authenticated','community.can_receive_template(uuid,uuid)','execute')
    or has_function_privilege('authenticated','community.activity_challenge_action(text,jsonb)','execute') then
    raise exception 'An eligibility helper or earlier dispatcher remains exposed';
  end if;
  perform pg_temp.login(9);
  begin
    perform public.community_action('follow_requests');
    raise exception 'An unverified caller can read requests';
  exception when sqlstate 'PT403' then null;
  end;
end;
$$;
rollback;
