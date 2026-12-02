-- Requires native-local realtime stub before applying the migration, or real Supabase Realtime.
begin;
create function pg_temp.person(n integer) returns uuid language sql as $$
  select ('97000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.person(n),'role','authenticated','session_id',pg_temp.person(n+100)
  )::text,true)
$$;
insert into auth.users(id,email,email_confirmed_at,is_anonymous)
select pg_temp.person(n),'notification-realtime-'||n||'@example.invalid',now(),false from generate_series(1,2) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.person(n+100),pg_temp.person(n),now() from generate_series(1,2) n;
insert into community.profiles(id,handle,name,private) values
  (pg_temp.person(1),'realtime_one','One',false),(pg_temp.person(2),'realtime_two','Two',true);
set local role authenticated;
do $$ begin
  perform pg_temp.login(1);
  perform public.community_action('follow',jsonb_build_object('member',pg_temp.person(2)));
end; $$;
reset role;
do $$ begin
  if not exists(select from realtime.messages where topic='community-notifications:'||pg_temp.person(2)::text
    and payload='{}'::jsonb) then raise exception 'A notification did not broadcast a private empty invalidation'; end if;
end; $$;
set local role authenticated;
do $$ begin
  perform pg_temp.login(2);
  perform set_config('realtime.topic','community-notifications:'||pg_temp.person(2)::text,true);
  if (select count(*) from realtime.messages)<>1 then raise exception 'Verified recipient cannot receive own invalidation'; end if;
  perform set_config('realtime.topic','community-notifications:'||pg_temp.person(1)::text,true);
  if exists(select from realtime.messages) then raise exception 'A recipient can subscribe to someone else''s topic'; end if;
end; $$;
reset role;
delete from auth.sessions where id=pg_temp.person(102);
set local role authenticated;
do $$ begin
  perform pg_temp.login(2);
  perform set_config('realtime.topic','community-notifications:'||pg_temp.person(2)::text,true);
  if exists(select from realtime.messages) then raise exception 'A revoked session can receive invalidations'; end if;
end; $$;
reset role;
rollback;
