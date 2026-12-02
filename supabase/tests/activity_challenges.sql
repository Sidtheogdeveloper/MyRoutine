-- Run against a local database with the activity challenges migration.
begin;

create function pg_temp.person(n integer) returns uuid
language sql as $$ select ('18000000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid $$;
create function pg_temp.sign_in(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.person(n),'role','authenticated','session_id',pg_temp.person(n+100)
  )::text,true)::text where true;
$$;
create function pg_temp.require(ok boolean, message text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception '%',message; end if;
end;
$$;
create function pg_temp.rpc(action text, data jsonb default '{}'::jsonb)
returns jsonb language sql as $$ select public.community_action(action,data) $$;

insert into auth.users(id,email,email_confirmed_at,is_anonymous)
select pg_temp.person(n),'activity-challenge-'||n||'@example.invalid',now(),false
from generate_series(1,4) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.person(n+100),pg_temp.person(n),now() from generate_series(1,4) n;
insert into community.profiles(id,handle,name,private)
select pg_temp.person(n),'challenge_test_'||n,'Athlete '||n,true
from generate_series(1,4) n;
insert into community.follows values(pg_temp.person(1),pg_temp.person(2),true),
  (pg_temp.person(2),pg_temp.person(1),true);
insert into community.gyms(id,owner,name,location,contact,status)
values(pg_temp.person(10),pg_temp.person(1),'Challenge Gym','Test City','Test Contact','approved');
insert into community.memberships(gym,member,role)
values(pg_temp.person(10),pg_temp.person(2),'member'),(pg_temp.person(10),pg_temp.person(4),'trainer');

set local role authenticated;
do $$
declare
  schedule jsonb := jsonb_build_object(
    'title','Summer goal','starts_at',now()+interval '1 day',
    'ends_at',now()+interval '8 days','handles',jsonb_build_array('challenge_test_2')
  );
  weekly uuid;
  running uuid;
  team uuid;
  result jsonb;
begin
  perform pg_temp.require(not has_table_privilege('authenticated','community.coaching_history','SELECT'),
    'Challenge members must not get direct access to other workout data');
  perform pg_temp.sign_in(1);
  weekly := (pg_temp.rpc('create_activity_challenge',schedule||'{"metric":"workout_days"}')->>'id')::uuid;
  running := (pg_temp.rpc('create_activity_challenge',schedule||'{"metric":"running_distance"}')->>'id')::uuid;
  perform pg_temp.sign_in(4);
  team := (pg_temp.rpc('create_activity_challenge',schedule||jsonb_build_object(
    'metric','team_workouts','gym',pg_temp.person(10),'target',5
  ))->>'id')::uuid;
  perform set_config('test.challenges',jsonb_build_object('week',weekly,'run',running,'team',team)::text,true);

  perform pg_temp.sign_in(2);
  result := pg_temp.rpc('state');
  perform pg_temp.require(jsonb_array_length(result->'challenges')=3,'Member should see friends and gym challenges');
  perform pg_temp.require(jsonb_array_length(result->'challenge_gyms')=0,'Ordinary members should not be allowed to host gym challenges');
  perform pg_temp.require(jsonb_array_length(pg_temp.rpc('challenge_status',jsonb_build_object('challenge',weekly))->'participants')=0,
    'Unaccepted participants must not see scores or names');
  begin
    perform pg_temp.rpc('create_activity_challenge',schedule||jsonb_build_object(
      'metric','team_workouts','gym',pg_temp.person(10),'target',5
    ));
    raise exception 'An ordinary member created a gym challenge';
  exception when sqlstate 'PT403' then null;
  end;
  perform pg_temp.rpc('accept_challenge',jsonb_build_object('challenge',weekly));
  perform pg_temp.rpc('accept_challenge',jsonb_build_object('challenge',running));
  perform pg_temp.rpc('accept_challenge',jsonb_build_object('challenge',team));

  perform pg_temp.sign_in(3);
  perform pg_temp.require(jsonb_array_length(pg_temp.rpc('state')->'challenges')=0,'Outsiders must not discover challenges');
  perform pg_temp.require(jsonb_array_length(pg_temp.rpc('search_community','{"query":"summer goal"}')->'challenges')=0,
    'Search must not reveal hidden challenges');
  begin
    perform pg_temp.rpc('challenge_status',jsonb_build_object('challenge',team));
    raise exception 'An outsider accessed a gym challenge';
  exception when sqlstate 'PT404' then null;
  end;
end;
$$;
reset role;

update community.challenges set starts_at=now()-interval '3 days',ends_at=now()+interval '4 days'
where id in (select value::uuid from jsonb_each_text(current_setting('test.challenges')::jsonb));

insert into myroutine_sync.accounts(uid,last_seq) values(pg_temp.person(2)::text,5);
insert into myroutine_sync.chunks(uid,id,version,part,bytes)
select pg_temp.person(2)::text,'workout:activity-'||activity.n,repeat(activity.n::text,64),0,
  convert_to(jsonb_build_object(
    'date',(extract(epoch from now()+activity.time_offset)*1000)::bigint,
    'entries',case when activity.name='Strength' then '[{"name":"Squat","sets":[{"complete":true,"reps":10}]}]'::jsonb else '[]'::jsonb end,
    'cardio',case when activity.meters>0 then jsonb_build_object(
      'activity',activity.name,'distanceMeters',activity.meters,'route','private route'
    ) end
  )::text,'UTF8')
from (values
  (1,'Running',5000,interval '-2 days -8 hours'),
  (2,'Walk',9000,interval '-2 days -7 hours'),
  (3,'Strength',0,interval '-1 day -7 hours'),
  (4,'Running',7000,interval '-4 days'),
  (5,'Running',6000,interval '1 day')
) activity(n,name,meters,time_offset);
insert into myroutine_sync.records(uid,id,version,parts,length,seq)
select uid,id,version,1,length(bytes),row_number() over(order by id)
from myroutine_sync.chunks where uid=pg_temp.person(2)::text;

set local role authenticated;
do $$
declare
  ids jsonb := current_setting('test.challenges')::jsonb;
  result jsonb;
begin
  perform pg_temp.sign_in(2);
  result := pg_temp.rpc('challenge_status',jsonb_build_object('challenge',ids->'week'));
  perform pg_temp.require(result#>>'{participants,0,score}'='2','Two workout periods should count, including a saved strength workout');
  result := pg_temp.rpc('challenge_status',jsonb_build_object('challenge',ids->'run'));
  perform pg_temp.require((result#>>'{participants,0,score}')::numeric=5000,'Only runs in the current scoring window should count');
  perform pg_temp.require(result::text not like '%private route%','The leaderboard must omit private workout details');
  result := pg_temp.rpc('challenge_status',jsonb_build_object('challenge',ids->'team'));
  perform pg_temp.require(result->>'team_score'='3','All three eligible workouts should count toward the team total');
  perform pg_temp.rpc('leave_activity_challenge',jsonb_build_object('challenge',ids->'team'));
  perform pg_temp.sign_in(4);
  result := pg_temp.rpc('challenge_status',jsonb_build_object('challenge',ids->'team'));
  perform pg_temp.require(result->>'team_score'='0','Leaving should remove a contribution');
end;
$$;
rollback;
