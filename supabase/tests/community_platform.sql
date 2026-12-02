-- Run as the local or staging database administrator. All fixtures roll back.
begin;

create function pg_temp.person(n integer) returns uuid
language sql as $$ select ('17000000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid $$;
create function pg_temp.signed_in(n integer) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.person(n),'role','authenticated','session_id',pg_temp.person(n+100)
  )::text,true);
end;
$$;
create function pg_temp.check_that(ok boolean, message text) returns void
language plpgsql as $$
begin
  if ok is distinct from true then raise exception '%',message; end if;
end;
$$;

insert into auth.users(id,email,email_confirmed_at,is_anonymous)
select pg_temp.person(n),'community-test-'||n||'@example.invalid',now(),false
from generate_series(1,5) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.person(n+100),pg_temp.person(n),now() from generate_series(1,5) n;
insert into community.reviewers values(pg_temp.person(5));
insert into myroutine_sync.accounts(uid,last_seq) values(pg_temp.person(3)::text,2);
insert into myroutine_sync.chunks(uid,id,version,part,bytes)
select pg_temp.person(3)::text,'workout:test-'||n,repeat(n::text,64),0,convert_to(
  jsonb_build_object('name','Strength','date',((extract(epoch from now())*1000)::bigint + case when n=1 then -10000 else 10000 end),
  'duration',60,'notes','private note','route',jsonb_build_array(1,2),'entries','[]'::jsonb)::text,'UTF8')
from generate_series(1,2) n;
insert into myroutine_sync.records(uid,id,version,parts,length,seq)
select uid,id,version,1,length(bytes),part+row_number() over(order by id)
from myroutine_sync.chunks where uid=pg_temp.person(3)::text;

set local role authenticated;
do $$
declare
  gym uuid;
  post uuid;
  code text;
  result jsonb;
begin
  perform pg_temp.check_that(not has_table_privilege('authenticated','community.evidence','SELECT'),'Evidence must use reviewed RPCs');
  for n in 1..5 loop
    perform pg_temp.signed_in(n);
    perform public.community_action('profile',jsonb_build_object('handle','community_test_'||n,'name','Test '||n,'private',false));
  end loop;
  perform pg_temp.signed_in(1);
  gym := (public.community_action('apply_gym','{"name":"Test gym","location":"Test town","contact":"A listed contact","proof":"A business listing."}') ->>'gym')::uuid;
  begin
    perform public.community_action('gym_invite',jsonb_build_object('gym',gym,'role','member'));
    raise exception 'A pending gym issued an invitation';
  exception when sqlstate 'PT403' then null;
  end;
  perform pg_temp.signed_in(5);
  perform public.community_action('review_gym',jsonb_build_object('gym',gym,'status','approved'));
  perform pg_temp.signed_in(1);
  code := public.community_action('gym_invite',jsonb_build_object('gym',gym,'role','trainer'))->>'code';
  perform pg_temp.signed_in(2);
  perform public.community_action('join_gym',jsonb_build_object('code',code,'accepted',true));
  perform pg_temp.signed_in(1);
  code := public.community_action('gym_invite',jsonb_build_object('gym',gym,'role','member'))->>'code';
  perform pg_temp.signed_in(3);
  perform public.community_action('join_gym',jsonb_build_object('code',code,'accepted',true));
  perform pg_temp.signed_in(1);
  perform public.community_action('assign_trainer',jsonb_build_object('gym',gym,'member',pg_temp.person(3),'trainer',pg_temp.person(2)));
  perform pg_temp.signed_in(2);
  result := public.community_action('history',jsonb_build_object('gym',gym,'member',pg_temp.person(3)));
  perform pg_temp.check_that(jsonb_array_length(result->'workouts')=1,'Default coaching history includes only sessions since membership');
  perform pg_temp.check_that(not(result::text like '%private note%'),'Coaching data must exclude workout notes');
  perform pg_temp.signed_in(3);
  perform public.community_action('share_workout',jsonb_build_object('gym',gym,'member',pg_temp.person(3),'record','workout:test-1'));
  perform pg_temp.signed_in(2);
  result := public.community_action('history',jsonb_build_object('gym',gym,'member',pg_temp.person(3)));
  perform pg_temp.check_that(jsonb_array_length(result->'workouts')=2,'Member can explicitly share earlier session');
  perform public.community_action('update_routine',jsonb_build_object('gym',gym,'member',pg_temp.person(3),'title','Strength','entries','[{"id":1,"name":"Squat","sets":[{"reps":10}]}]'::jsonb));
  begin
    perform public.community_action('update_routine',jsonb_build_object('gym',gym,'member',pg_temp.person(3),'title','Stale edit','entries','[{"id":1,"name":"Squat","sets":[{"reps":10}]}]'::jsonb));
    raise exception 'A stale routine edit was published';
  exception when sqlstate 'PT409' then null;
  end;
  perform pg_temp.signed_in(3);
  result := public.community_action('routine_history',jsonb_build_object('gym',gym,'member',pg_temp.person(3)));
  perform pg_temp.check_that(result#>>'{revisions,0,title}'='Strength','Member receives trainer revision');
  perform public.community_action('leave_gym',jsonb_build_object('gym',gym));
  perform pg_temp.signed_in(2);
  begin
    perform public.community_action('history',jsonb_build_object('gym',gym,'member',pg_temp.person(3)));
    raise exception 'Trainer retained access after the member left';
  exception when sqlstate 'PT403' then null;
  end;

  perform pg_temp.signed_in(1);
  perform public.community_action('create_post','{"caption":"Finished my first workout","milestone":"First session","audience":"public"}');
  post := (public.community_action('feed')#>>'{posts,0,id}')::uuid;
  perform pg_temp.signed_in(3);
  perform public.community_action('profile','{"handle":"community_test_3","name":"Test 3","private":true}');
  perform public.community_action('create_post','{"caption":"Followers only","audience":"followers","photo":"iVBORw0KGgo="}');
  result := public.community_action('feed',jsonb_build_object('member',pg_temp.person(3)));
  declare
    private_post uuid := (result#>>'{posts,0,id}')::uuid;
  begin
    perform pg_temp.signed_in(4);
    perform public.community_action('follow',jsonb_build_object('member',pg_temp.person(3)));
    perform pg_temp.check_that(
      jsonb_array_length(public.community_action('feed',jsonb_build_object('member',pg_temp.person(3)))->'posts')=0,
      'Pending followers cannot read private posts');
    begin
      perform public.community_action('post_photo',jsonb_build_object('post',private_post));
      raise exception 'Pending follower read a private photo';
    exception when sqlstate 'PT404' then null;
    end;
    perform pg_temp.signed_in(3);
    perform public.community_action('approve_follow',jsonb_build_object('member',pg_temp.person(4)));
    perform pg_temp.signed_in(4);
    perform pg_temp.check_that(public.community_action('post_photo',jsonb_build_object('post',private_post))->>'photo' is not null,
      'Approved followers can view private photos');
  end;
  perform pg_temp.signed_in(4);
  perform pg_temp.check_that(jsonb_array_length(public.community_action('feed')->'posts')=2,'Public posts are discoverable');
  perform public.community_action('report_post',jsonb_build_object('post',post,'reason','Test report'));
  perform public.community_action('block',jsonb_build_object('member',pg_temp.person(1)));
  perform pg_temp.check_that(jsonb_array_length(public.community_action('feed')->'posts')=1,'Block removes public posts');
  perform public.community_action('report_profile',jsonb_build_object('member',pg_temp.person(3),'reason','Test profile report'));
  perform pg_temp.signed_in(5);
  result := public.community_action('review_queue');
  perform pg_temp.check_that(jsonb_array_length(result->'reports')=2,'Reviewer sees both report types');
  perform public.community_action('review_report',jsonb_build_object('decision','remove','report',(
    select r->>'id' from jsonb_array_elements(result->'reports') r where r->>'reported_profile'=pg_temp.person(3)::text
  )));
  perform pg_temp.signed_in(3);
  begin
    perform public.community_action('create_post','{"caption":"A new post","milestone":"New milestone","audience":"public"}');
    raise exception 'Suspended profile could post';
  exception when sqlstate 'PT403' then null;
  end;
end;
$$;
reset role;

insert into community.challenges(id,host,title,starts_at,ends_at)
values(pg_temp.person(201),pg_temp.person(1),'Plank test',now()-interval '1 minute',now()+interval '1 hour');
insert into community.participants(challenge,member,accepted,attempt,attempt_at,score_ms) values
  (pg_temp.person(201),pg_temp.person(1),true,null,null,4000),
  (pg_temp.person(201),pg_temp.person(2),true,pg_temp.person(202),clock_timestamp()-interval '5 seconds',null);
set local role authenticated;
do $$
declare result jsonb;
begin
  perform pg_temp.signed_in(2);
  result := public.community_action('challenge_status',jsonb_build_object('challenge',pg_temp.person(201)));
  perform pg_temp.check_that(result->'closed'='false'::jsonb and not exists (
    select from jsonb_array_elements(result->'participants') p where p->>'score_ms' is not null
  ),'Scores are hidden until every accepted participant finishes');
  perform public.community_action('finish_attempt',jsonb_build_object('challenge',pg_temp.person(201),'attempt',pg_temp.person(202),'milliseconds',4000));
  result := public.community_action('challenge_status',jsonb_build_object('challenge',pg_temp.person(201)));
  perform pg_temp.check_that(result->'closed'='true'::jsonb and result#>>'{participants,0,rank}'='1'
    and result#>>'{participants,1,rank}'='1','Results close when last participant submits and ties share rank');
  begin
    perform public.community_action('start_attempt',jsonb_build_object('challenge',pg_temp.person(201)));
    raise exception 'A second scored attempt was allowed';
  exception when sqlstate 'PT409' then null;
  end;
end;
$$;
rollback;
