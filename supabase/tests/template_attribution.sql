-- Synthetic accounts and shares only. All fixtures roll back.
begin;
create function pg_temp.member(n integer) returns uuid language sql as $$
  select ('79000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.member(n),'role','authenticated','session_id',pg_temp.member(n+100)
  )::text,true)
$$;
insert into auth.users(id,email,email_confirmed_at,is_anonymous)
select pg_temp.member(n),'template-attribution-'||n||'@example.invalid',now(),false
from generate_series(1,3) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.member(n+100),pg_temp.member(n),now() from generate_series(1,3) n;
insert into community.profiles(id,handle,name,private) values
  (pg_temp.member(1),'source_creator','Source Creator',true),
  (pg_temp.member(2),'template_adapter','Template Adapter',false),
  (pg_temp.member(3),'third_viewer','Third Viewer',false);

set local role authenticated;
do $$
declare
  entries constant jsonb := '[{"id":1,"name":"Squat","mode":"Strength","sets":[{"reps":8}]}]';
  original uuid;
  adapted uuid;
  result jsonb;
begin
  perform pg_temp.login(1);
  result:=public.community_action('send_template',jsonb_build_object(
    'recipient',pg_temp.member(2),'title','Source workout','entries',entries));
  original:=(result->>'id')::uuid;
  perform set_config('test.original_template',original::text,true);
  perform pg_temp.login(2);
  result:=public.community_action('open_template',jsonb_build_object('template',original));
  if result->>'sender_handle' is distinct from 'source_creator' then
    raise exception 'Saving a shared template loses the creator handle';
  end if;
  result:=public.community_action('publish_template',jsonb_build_object(
    'audience','public','title','Adapted workout','entries',entries,'source_template',original,
    'attribution',jsonb_build_object('handle','spoofed_author')));
  adapted:=(result->>'id')::uuid;
  perform set_config('test.adapted_template',adapted::text,true);
  result:=public.community_action('open_template',jsonb_build_object('template',adapted));
  if result#>>'{attribution,handle}' is distinct from 'source_creator'
     or result#>>'{attribution,adapted}' is distinct from 'true' then
    raise exception 'The original creator is not credited for authorized viewers';
  end if;
  perform pg_temp.login(3);
  result:=public.community_action('open_template',jsonb_build_object('template',adapted));
  if result#>>'{attribution,adapted}' is distinct from 'true'
     or result#>>'{attribution,handle}' is not null
     or result#>>'{attribution,template}' is not null then
    raise exception 'Attribution leaks a private source identity or reference';
  end if;
  begin
    perform public.community_action('publish_template',jsonb_build_object(
      'audience','public','title','Forged source','entries',entries,'source_template',original));
    raise exception 'An unrelated viewer can claim a private source';
  exception when sqlstate 'PT404' then null;
  end;
  result:=public.community_action('search_community','{"query":"adapted"}');
  if result#>>'{templates,0,attribution,adapted}' is distinct from 'true' then
    raise exception 'Search results omit adaptation attribution';
  end if;
end;
$$;
reset role;
delete from community.shared_templates where id=current_setting('test.original_template')::uuid;
set local role authenticated;
do $$
declare result jsonb;
begin
  perform pg_temp.login(3);
  result:=public.community_action('open_template',jsonb_build_object(
    'template',current_setting('test.adapted_template')::uuid));
  if result#>>'{attribution,adapted}' is distinct from 'true' then
    raise exception 'Deleting a source erases the adapted label';
  end if;
  if has_table_privilege('authenticated','community.shared_templates','update')
     or has_function_privilege('authenticated','community.template_attribution(uuid,uuid)','execute') then
    raise exception 'Direct attribution mutation or private source lookup was exposed';
  end if;
end;
$$;
rollback;
