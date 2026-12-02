create table community.shared_templates (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null references community.profiles on delete cascade,
  recipient uuid references community.profiles on delete cascade,
  post uuid unique references community.posts on delete cascade,
  title text not null check (length(title) between 1 and 100),
  entries jsonb not null,
  created_at timestamptz not null default now(),
  check (num_nonnulls(recipient,post)=1),
  check (recipient is distinct from sender)
);
create index community_shared_templates_inbox on community.shared_templates(recipient,created_at desc);
create index community_shared_templates_sender on community.shared_templates(sender,created_at desc);
alter table community.shared_templates enable row level security;
revoke all on community.shared_templates from public, anon, authenticated;

create table community.post_likes (
  post uuid references community.posts on delete cascade,
  actor uuid references community.profiles on delete cascade,
  primary key(post,actor)
);
alter table community.post_likes enable row level security;
revoke all on community.post_likes from public, anon, authenticated;

create function community.visible_template(actor uuid, t community.shared_templates) returns boolean
language sql stable set search_path=pg_catalog as $$
  select (t.recipient is not null and actor in (t.recipient,t.sender) and community.unblocked(t.recipient,t.sender))
    or (t.post is not null and exists(
      select from community.posts p where p.id=t.post and community.can_read_post(actor,p)
    ));
$$;

-- Share prescribed exercises and sets only. Personal workout data never enters the snapshot.
create function community.template_entries(raw jsonb) returns jsonb
language plpgsql immutable set search_path=pg_catalog as $$
declare
  entry jsonb;
  s jsonb;
  targets jsonb;
  entries jsonb := '[]';
  clean jsonb;
  field text;
begin
  if jsonb_typeof(raw) is distinct from 'array' or octet_length(raw::text)>64000 then
    raise sqlstate 'PT400' using message='Choose a template with up to 40 exercises.';
  end if;
  if jsonb_array_length(raw) not between 1 and 40 then
    raise sqlstate 'PT400' using message='Choose a template with up to 40 exercises.';
  end if;
  for entry in select value from jsonb_array_elements(raw) loop
    if jsonb_typeof(entry->'id') is distinct from 'number' or (entry->>'id') !~ '^-?[0-9]{1,16}$'
       or jsonb_typeof(entry->'name') is distinct from 'string' or length(btrim(entry->>'name')) not between 1 and 120
       or jsonb_typeof(entry->'sets') is distinct from 'array'
       or (entry->>'mode' is not null and entry->>'mode' not in ('Strength','Bodyweight','Assisted','Timed','Cardio')) then
      raise sqlstate 'PT400' using message='The template contains an invalid exercise.';
    end if;
    if jsonb_array_length(entry->'sets') not between 1 and 30 then
      raise sqlstate 'PT400' using message='Use between 1 and 30 sets per exercise.';
    end if;
    clean := jsonb_strip_nulls(jsonb_build_object(
      'id',entry->'id','name',btrim(entry->>'name'),'mode',entry->>'mode',
      'muscle',left(entry->>'muscle',100),'equipment',left(entry->>'equipment',100),
      'type',left(entry->>'type',50),'difficulty',left(entry->>'difficulty',50),
      'superset',left(entry->>'superset',50),'unilateral',entry->'unilateral'='true'::jsonb
    ));
    foreach field in array array['repMin','repMax','restSeconds','increment'] loop
      if entry->>field is not null then
        if jsonb_typeof(entry->field) is distinct from 'number' then
          raise sqlstate 'PT400' using message='The template contains invalid targets.';
        end if;
        clean := clean || jsonb_build_object(field,entry->field);
      end if;
    end loop;
    if coalesce((clean->>'repMin')::numeric,8)<1 or coalesce((clean->>'repMax')::numeric,12)<coalesce((clean->>'repMin')::numeric,8)
       or coalesce((clean->>'repMax')::numeric,12)>1000
       or coalesce((clean->>'restSeconds')::numeric,90) not between 1 and 3600
       or coalesce((clean->>'increment')::numeric,2.5)<=0 or coalesce((clean->>'increment')::numeric,2.5)>100 then
      raise sqlstate 'PT400' using message='The template contains invalid targets.';
    end if;
    targets := '[]';
    for s in select value from jsonb_array_elements(entry->'sets') loop
      if jsonb_typeof(s) is distinct from 'object' or jsonb_typeof(s->'reps') is distinct from 'number'
         or s->>'reps' !~ '^[0-9]{1,4}$' or (s->>'reps')::integer>1000
         or coalesce(s->>'type','Working') not in ('Working','Warm-up','Drop set','Failure') then
        raise sqlstate 'PT400' using message='The template contains invalid sets.';
      end if;
      entry := jsonb_build_object('reps',s->'reps','type',coalesce(s->>'type','Working'),'complete',false);
      foreach field in array array['weight','assistance','seconds','distance','rpe'] loop
        if s->>field is not null then
          if jsonb_typeof(s->field) is distinct from 'number'
             or (s->>field)::numeric not between 0 and (case field when 'seconds' then 86400 when 'distance' then 1000 when 'rpe' then 10 else 10000 end) then
            raise sqlstate 'PT400' using message='The template contains invalid set targets.';
          end if;
          entry := entry || jsonb_build_object(field,s->field);
        end if;
      end loop;
      targets := targets || jsonb_build_array(entry);
    end loop;
    entries := entries || jsonb_build_array(clean || jsonb_build_object('sets',targets));
  end loop;
  return entries;
end;
$$;

create function community.social_action(action text, data jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  viewer uuid := auth.uid();
  me community.profiles%rowtype;
  target uuid;
  post_row community.posts%rowtype;
  template community.shared_templates%rowtype;
  title text;
  query text;
  feed jsonb;
begin
  if action not in ('feed','search_community','template_inbox','send_template','publish_template','open_template','react_post') then
    return community.run(action,data);
  end if;

  -- The original feed implements the existing account and audience checks.
  if action='feed' then
    feed := community.run(action,data);
    return jsonb_build_object('posts',coalesce((
      select jsonb_agg(p.item || jsonb_build_object(
        'template',case when t.id is not null then jsonb_build_object('id',t.id,'title',t.title,'exercises',jsonb_array_length(t.entries)) end,
        'liked',exists(select from community.post_likes l where l.post=(p.item->>'id')::uuid and l.actor=viewer),
        'likes',(select count(*) from community.post_likes l where l.post=(p.item->>'id')::uuid)
      ) order by p.position)
      from jsonb_array_elements(feed->'posts') with ordinality p(item,position)
      left join community.shared_templates t on t.post=(p.item->>'id')::uuid
    ),'[]'));
  end if;
  if viewer is null or auth.jwt()->>'role' is distinct from 'authenticated' or not exists (
    select from auth.users u join auth.sessions s on s.user_id=u.id
    where u.id=viewer and s.id::text=auth.jwt()->>'session_id'
      and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until<=now())
  ) then raise sqlstate 'PT403' using message='A verified MyRoutine account is required.'; end if;
  select * into me from community.profiles where id=viewer;
  if me.id is null or me.suspended then
    raise sqlstate 'PT403' using message='An active community profile is required.';
  end if;

  if action='search_community' then
    query := left(lower(trim(leading '@' from btrim(coalesce(data->>'query','')))),80);
    if length(query)<2 then return '{"people":[],"gyms":[],"templates":[]}'::jsonb; end if;
    return jsonb_build_object(
      'people',coalesce((select jsonb_agg(to_jsonb(v)) from (
        select p.id,p.handle,p.name,p.private,
          (select f.accepted from community.follows f where f.follower=viewer and f.followee=p.id) as following
        from community.profiles p where p.id<>viewer and community.unblocked(viewer,p.id)
          and (p.handle=query or ((not p.private or exists (
            select from community.follows f where f.follower=viewer and f.followee=p.id and f.accepted
          )) and (strpos(p.handle,query)>0 or strpos(lower(p.name),query)>0)))
        order by (p.handle=query) desc,p.handle limit 20
      ) v),'[]'),
      'gyms',coalesce((select jsonb_agg(to_jsonb(v)) from (
        select g.id,g.name,g.location from community.gyms g where g.status='approved'
          and (strpos(lower(g.name),query)>0 or strpos(lower(g.location),query)>0)
        order by g.name limit 20
      ) v),'[]'),
      'templates',coalesce((select jsonb_agg(to_jsonb(v)) from (
        select t.id,t.title,p.name as sender_name,jsonb_array_length(t.entries) as exercises
        from community.shared_templates t join community.profiles p on p.id=t.sender
        where t.post is not null and strpos(lower(t.title),query)>0 and community.visible_template(viewer,t)
        order by t.created_at desc limit 20
      ) v),'[]')
    );
  elsif action='template_inbox' then
    return jsonb_build_object('templates',coalesce((select jsonb_agg(to_jsonb(v)) from (
      select t.id,t.title,p.name as sender_name,p.handle as sender_handle,t.created_at,
        jsonb_array_length(t.entries) as exercises
      from community.shared_templates t join community.profiles p on p.id=t.sender
      where t.recipient=viewer and community.visible_template(viewer,t)
      order by t.created_at desc limit 50
    ) v),'[]'));
  elsif action='open_template' then
    select * into template from community.shared_templates t
      where t.id=(data->>'template')::uuid and community.visible_template(viewer,t);
    if not found then raise sqlstate 'PT404' using message='This template is unavailable.'; end if;
    return jsonb_build_object('id',template.id,'title',template.title,'entries',template.entries);
  elsif action='react_post' then
    select * into post_row from community.posts where id=(data->>'post')::uuid;
    if not found or not community.can_read_post(viewer,post_row) then
      raise sqlstate 'PT404' using message='Post not found.';
    end if;
    if data->'liked'='true'::jsonb then
      insert into community.post_likes values(post_row.id,viewer) on conflict do nothing;
    else
      delete from community.post_likes l where l.post=post_row.id and l.actor=viewer;
    end if;
    return jsonb_build_object('likes',(select count(*) from community.post_likes where post=post_row.id),
      'liked',exists(select from community.post_likes l where l.post=post_row.id and l.actor=viewer));
  end if;

  perform from community.profiles where id=viewer for update;
  if (select count(*) from community.shared_templates where sender=viewer and created_at>now()-interval '1 hour')>=30 then
    raise sqlstate 'PT429' using message='Sharing limit reached. Try again in an hour.';
  end if;
  title := btrim(data->>'title');
  if title is null or length(title) not between 1 and 100 then
    raise sqlstate 'PT400' using message='Give your workout template a title under 100 characters.';
  end if;
  template.entries := community.template_entries(data->'entries');
  if action='send_template' then
    select p.id into target from community.profiles p where p.id=(data->>'recipient')::uuid and p.id<>viewer and
      community.unblocked(viewer,p.id) and (not p.private or exists(
        select from community.follows f where f.follower=viewer and f.followee=p.id and f.accepted
      ));
    if not found then raise sqlstate 'PT404' using message='This person cannot receive your template.'; end if;
    insert into community.shared_templates(sender,recipient,title,entries)
      values(viewer,target,title,template.entries) returning id into template.id;
  else
    if data->>'audience'='public' and me.private then
      raise sqlstate 'PT403' using message='Switch your profile to public to publish a public post.';
    end if;
    insert into community.posts(author,caption,audience)
      values(viewer,coalesce(nullif(btrim(data->>'caption'),''),title),data->>'audience') returning id into target;
    insert into community.shared_templates(sender,post,title,entries)
      values(viewer,target,title,template.entries) returning id into template.id;
  end if;
  return jsonb_build_object('id',template.id);
end;
$$;

revoke all on function community.visible_template(uuid,community.shared_templates) from public, anon, authenticated;
revoke all on function community.template_entries(jsonb) from public, anon, authenticated;
revoke all on function community.social_action(text,jsonb) from public, anon, authenticated;
grant execute on function community.social_action(text,jsonb) to authenticated;
revoke execute on function community.run(text,jsonb) from authenticated;

create or replace function public.community_action(action text, data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select community.social_action(action,data) $$;

