-- Ranked discovery and profile likes use rollback-only fixtures.
begin;
create function pg_temp.discovery_id(n integer) returns uuid language sql as $$
  select ('39100000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;
create function pg_temp.discovery_login(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub',pg_temp.discovery_id(n),'role','authenticated','session_id',pg_temp.discovery_id(n+100)
  )::text,true)
$$;

insert into auth.users(id,email,email_confirmed_at,is_anonymous)
  select pg_temp.discovery_id(n),'discover-fixture-'||n||'@example.invalid',now(),false
  from generate_series(1,6)n;
insert into auth.sessions(id,user_id,created_at)
  select pg_temp.discovery_id(n+100),pg_temp.discovery_id(n),now() from generate_series(1,6)n;
insert into community.profiles(id,handle,name,private)
values (pg_temp.discovery_id(1),'qz_viewer','Discovery Viewer',false),
       (pg_temp.discovery_id(2),'qzplank','Qzplank',false),
       (pg_temp.discovery_id(3),'qzplank_training','Qzplank Training',false),
       (pg_temp.discovery_id(4),'qz_plausible_private','Plausible Private',true),
       (pg_temp.discovery_id(5),'qz_stranger','Unrelated Viewer',false),
       (pg_temp.discovery_id(6),'qz_discovery_muted','Plank Blocked',false);
insert into community.blocks values(pg_temp.discovery_id(1),pg_temp.discovery_id(6));
insert into community.follows values(pg_temp.discovery_id(1),pg_temp.discovery_id(4),true);
insert into community.gyms(id,owner,name,location,status,contact)
  values (pg_temp.discovery_id(200),pg_temp.discovery_id(2),'Qz Plank Gym','Indiranagar','approved','private@example.invalid'),
         (pg_temp.discovery_id(201),pg_temp.discovery_id(2),'Qz Plank Pending','Indiranagar','pending','private@example.invalid');
insert into community.challenges(id,host,title,starts_at,ends_at)
  values (pg_temp.discovery_id(210),pg_temp.discovery_id(2),'Public-facing Qz Challenge',now(),now()+interval '1 day'),
         (pg_temp.discovery_id(211),pg_temp.discovery_id(2),'Uninvited Qz Challenge',now(),now()+interval '1 day');
insert into community.participants(challenge,member,accepted)
  values (pg_temp.discovery_id(210),pg_temp.discovery_id(1),false);
insert into community.posts(id,author,caption,audience,created_at)
  select pg_temp.discovery_id(n),pg_temp.discovery_id(2),'Qz Public Post '||n,'public',timestamp with time zone '2099-01-01'
  from generate_series(300,324)n;
insert into community.posts(id,author,caption,audience,created_at)
  values (pg_temp.discovery_id(325),pg_temp.discovery_id(4),'Qz private plank caption','followers',timestamp with time zone '2099-01-01'),
         (pg_temp.discovery_id(326),pg_temp.discovery_id(6),'Qz blocked plank caption','public',timestamp with time zone '2099-01-01');
insert into community.post_likes(post,actor)
  select pg_temp.discovery_id(n),pg_temp.discovery_id(1) from generate_series(300,325)n;
insert into community.post_likes(post,actor) values(pg_temp.discovery_id(326),pg_temp.discovery_id(1));

set local role authenticated;
do $$
declare
  entries constant jsonb := '[{"id":1,"name":"Cable Fly","mode":"Strength","muscle":"Chest","equipment":"Cable","sets":[{"reps":8}]}]';
  dumbbell_entries constant jsonb := '[{"id":2,"name":"Bench Press","muscle":"Chest","equipment":"Dumbbell","sets":[{"reps":8}]}]';
  result jsonb;
  cursor jsonb;
  template_id uuid;
  direct_id uuid;
begin
  if has_table_privilege('authenticated','community.post_likes','select')
     or has_function_privilege('authenticated','community.discovery_posts(uuid,uuid,timestamptz,uuid)','execute')
     or has_function_privilege('anon','public.community_action(text,jsonb)','execute') then
    raise exception 'The discovery backing table or a raw reader was exposed';
  end if;
  perform pg_temp.discovery_login(2);
  result := public.community_action('publish_template',jsonb_build_object(
    'title','Qz Cable Day','entries',entries,'audience','public'));
  template_id := (result->>'id')::uuid;
  perform public.community_action('publish_template',jsonb_build_object(
    'title','Qz Bench Day','entries',dumbbell_entries,'audience','public'));
  result := public.community_action('send_template',jsonb_build_object(
    'title','Qz Direct Copy','entries',entries,'recipient',pg_temp.discovery_id(1)));
  direct_id := (result->>'id')::uuid;

  perform pg_temp.discovery_login(1);
  result := public.community_action('search_community','{"query":"@qzplank"}');
  if result#>>'{people,0,id}' is distinct from pg_temp.discovery_id(2)::text
     or result#>>'{people,1,id}' is distinct from pg_temp.discovery_id(3)::text
     or (result#>>'{people,0,rank}')::int<=(result#>>'{people,1,rank}')::int then
    raise exception 'An exact handle did not outrank a prefix result: %', result->'people';
  end if;
  result := public.community_action('search_community','{"query":"qz pla.*"}');
  if not exists(select from jsonb_array_elements(result->'gyms') item where item->>'id'=pg_temp.discovery_id(200)::text)
     or exists(select from jsonb_array_elements(result->'gyms') item where item->>'id'=pg_temp.discovery_id(201)::text)
     or result::text like '%private@example.invalid%' then
    raise exception 'Search did not match an approved gym or exposed private registration data';
  end if;
  result := public.community_action('search_community','{"query":"absent|indira"}');
  if not exists(select from jsonb_array_elements(result->'gyms') item where item->>'id'=pg_temp.discovery_id(200)::text) then
    raise exception 'Search ignored the second alternative or the gym location';
  end if;
  result := public.community_action('search_community','{"query":"pecs qz"}');
  if not exists(select from jsonb_array_elements(result->'templates') item where item->>'id'=template_id::text)
     or exists(select from jsonb_array_elements(result->'templates') item where item->>'id'=direct_id::text) then
    raise exception 'Muscle metadata was ignored or a direct template appeared in Community search';
  end if;
  result := public.community_action('search_community','{"query":"qz dumbbells workout"}');
  if result#>>'{templates,0,title}' is distinct from 'Qz Bench Day' then
    raise exception 'Equipment synonyms did not match a saved exercise';
  end if;
  result := public.community_action('template_inbox');
  if not exists(select from jsonb_array_elements(result->'templates') item
    where item->>'id'=direct_id::text and item->>'search_details' like '%Cable Fly Chest Cable%'
      and not(item?'entries')) then
    raise exception 'Direct template search metadata is missing or a full exercise snapshot was exposed';
  end if;
  result := public.community_action('search_community','{"query":"qz pla"}');
  if not exists(select from jsonb_array_elements(result->'posts') item where item->>'id'=pg_temp.discovery_id(325)::text)
    or exists(select from jsonb_array_elements(result->'posts') item where item->>'id'=pg_temp.discovery_id(326)::text)
    or not exists(select from jsonb_array_elements(result->'challenges') item where item->>'id'=pg_temp.discovery_id(210)::text)
    or exists(select from jsonb_array_elements(result->'challenges') item where item->>'id'=pg_temp.discovery_id(211)::text) then
    raise exception 'Post visibility, plank metadata, or challenge invitation checks did not hold';
  end if;
  result := public.community_action('open_post',jsonb_build_object('post',pg_temp.discovery_id(325)));
  if result#>>'{posts,0,id}' is distinct from pg_temp.discovery_id(325)::text
     or result#>>'{posts,0,liked}' is distinct from 'true' then
    raise exception 'A visible result did not return the full post';
  end if;

  result := public.community_action('liked_posts');
  if jsonb_array_length(result->'posts')<>25
     or result#>>'{posts,0,id}' is distinct from pg_temp.discovery_id(325)::text
     or exists(select from jsonb_array_elements(result->'posts') item where item->>'id'=pg_temp.discovery_id(326)::text) then
    raise exception 'Liked posts page did not preserve access rules, cursor shape or ordering';
  end if;
  cursor := result#>'{posts,24}';
  result := public.community_action('liked_posts',jsonb_build_object('before_at',cursor->>'created_at','before_id',cursor->>'id'));
  if jsonb_array_length(result->'posts')<>1
     or result#>>'{posts,0,id}' is distinct from pg_temp.discovery_id(300)::text then
    raise exception 'Tied post timestamps caused duplicate or missing likes with pagination';
  end if;

  perform pg_temp.discovery_login(5);
  result := public.community_action('search_community','{"query":"plausible private"}');
  if jsonb_array_length(result->'people')<>0 or jsonb_array_length(result->'posts')<>0 then
    raise exception 'A private user or post was exposed by searching a name or caption';
  end if;
  result := public.community_action('search_community','{"query":"@qz_plausible_private"}');
  if result#>>'{people,0,id}' is distinct from pg_temp.discovery_id(4)::text then
    raise exception 'Exact-handle private profile discovery changed';
  end if;
  result := public.community_action('liked_posts',jsonb_build_object('member',pg_temp.discovery_id(1)));
  if jsonb_array_length(result->'posts')<>0 then raise exception 'One account could see another account’s likes'; end if;
  begin
    perform public.community_action('open_post',jsonb_build_object('post',pg_temp.discovery_id(325)));
    raise exception 'A non-follower opened a private post';
  exception when sqlstate 'PT404' then null;
  end;

  perform pg_temp.discovery_login(1);
  perform public.community_action('react_post',jsonb_build_object('post',pg_temp.discovery_id(325),'liked',false));
  result := public.community_action('liked_posts');
  if exists(select from jsonb_array_elements(result->'posts') item where item->>'id'=pg_temp.discovery_id(325)::text) then
    raise exception 'An unliked post remained in the profile likes list';
  end if;
end;
$$;
rollback;
