-- The primary keys on these tables start with post/challenge, not viewer.
create index community_post_likes_actor_post on community.post_likes(actor,post);
create index community_participants_member_challenge on community.participants(member,challenge);

create function community.search_term(word text) returns text
language sql immutable parallel safe set search_path=pg_catalog as $$
  select case word
    when 'db' then 'dumbbell' when 'dumbbells' then 'dumbbell'
    when 'pec' then 'chest' when 'pecs' then 'chest'
    when 'pectoral' then 'chest' when 'pectorals' then 'chest'
    when 'flyes' then 'fly' when 'flies' then 'fly'
    when 'abs' then 'core' when 'abdominal' then 'core' when 'abdominals' then 'core'
    when 'bi' then 'biceps' when 'tri' then 'triceps'
    when 'quad' then 'quadriceps' when 'quads' then 'quadriceps'
    when 'delt' then 'shoulder' when 'delts' then 'shoulder' when 'shoulders' then 'shoulder'
    when 'bodyweight' then 'calisthenics'
    when 'jog' then 'running' when 'jogging' then 'running' when 'biking' then 'cycling'
    else word
  end
$$;

-- Accept literal words, * wildcards (including .*), and | alternatives.
-- Only this fixed tokenization expression ever runs as a regular expression.
create function community.search_variants(query text) returns jsonb
language sql immutable parallel safe set search_path=pg_catalog as $$
  with options as (
    select value, option_number
    from unnest(string_to_array(replace(lower(left(coalesce(query,''),80)),'.*','*'),'|'))
      with ordinality as alternatives(value,option_number)
    where option_number<=6
  ), tokens as (
    select option_number,(word.value)[1] as token, word.position
    from options cross join lateral regexp_matches(options.value,'([[:alnum:]*]+)','g')
      with ordinality as word(value,position)
    where position<=12 and replace((word.value)[1],'*','')<>''
  ), variants as (
    select option_number,coalesce(
      jsonb_agg(token order by position) filter (
        where token not in ('a','an','the','for','with','workout','workouts','exercise','exercises')
      ),
      jsonb_agg(token order by position)
    ) as terms
    from tokens group by option_number
  )
  select coalesce(jsonb_agg(terms order by option_number),'[]'::jsonb) from variants
$$;

create function community.search_rank(variants jsonb, title text, details text) returns integer
language sql immutable parallel safe set search_path=pg_catalog as $$
  with words as materialized (
    select distinct word.value, field.important, community.search_term(word.value) as canonical
    from (values (lower(coalesce(title,'')),true),(lower(coalesce(details,'')),false)) as field(value,important)
    cross join lateral regexp_split_to_table(field.value,'[^[:alnum:]]+') as word(value)
    where word.value<>''
  ), options as (
    select alternative.number,
      (select string_agg(value,' ' order by position)
       from jsonb_array_elements_text(alternative.value) with ordinality as phrase(value,position)) as phrase,
      alternative.value
    from jsonb_array_elements(variants) with ordinality as alternative(value,number)
  ), terms as (
    select distinct options.number, token.value as value, community.search_term(token.value) as canonical
    from options cross join lateral jsonb_array_elements_text(options.value) as token(value)
  ), term_scores as (
    select terms.number,terms.value,coalesce(max(
      case when matched.score>0 then matched.score+case when words.important then 12 else 0 end else 0 end
    ),0) as score
    from terms left join words on true
    cross join lateral (
      select case
        when words.value=terms.value then 36
        when strpos(terms.value,'*')>0 then
          case when words.value like '%'||replace(terms.value,'*','%')||'%' then 18 else 0 end
        when words.canonical=terms.canonical then 30
        when starts_with(words.value,terms.value) then 24
        when strpos(words.value,terms.value)>0 then 12
        else 0
      end as score
    ) matched
    group by terms.number,terms.value
  ), option_scores as (
    select number,sum(score)::integer as score
    from term_scores group by number having min(score)>0
  ), normalized_title as (
    select btrim(regexp_replace(lower(coalesce(title,'')),'[^[:alnum:]]+',' ','g')) as value
  )
  select coalesce(max(option_scores.score+case
    when normalized_title.value=options.phrase then 120
    when starts_with(normalized_title.value,options.phrase) then 70
    when strpos(normalized_title.value,options.phrase)>0 then 28
    else 0 end),0)
  from option_scores join options using (number) cross join normalized_title
$$;

create function community.discovery_posts(viewer uuid, requested_post uuid, cursor_at timestamptz, cursor_id uuid)
returns jsonb language sql stable set search_path=pg_catalog as $$
  with visible as (
    select p.id,p.author,u.handle,u.name,p.caption,p.milestone,p.audience,p.created_at,p.photo is not null as has_photo
    from (
      select requested_post as post where requested_post is not null
      union all
      select l.post from community.post_likes l where requested_post is null and l.actor=viewer
    ) selection
    join community.posts p on p.id=selection.post
    join community.profiles u on u.id=p.author
    where community.can_read_post(viewer,p)
      and (cursor_at is null or (p.created_at,p.id)<(cursor_at,cursor_id))
    order by p.created_at desc,p.id desc limit 25
  )
  select coalesce(jsonb_agg(to_jsonb(v)||jsonb_build_object(
    'template',case when t.id is not null then jsonb_build_object('id',t.id,'title',t.title,'exercises',jsonb_array_length(t.entries)) end,
    'liked',exists(select from community.post_likes l where l.post=v.id and l.actor=viewer),
    'likes',(select count(*) from community.post_likes l where l.post=v.id)
  ) order by v.created_at desc,v.id desc),'[]'::jsonb)
  from visible v left join community.shared_templates t on t.post=v.id
$$;

create function community.template_search_details(entries jsonb) returns text
language sql immutable parallel safe set search_path=pg_catalog as $$
  select string_agg(concat_ws(' ',e->>'name',e->>'muscle',e->>'equipment',e->>'mode'),' ' order by position)
  from jsonb_array_elements(entries) with ordinality as exercise(e,position)
$$;

create function community.discovery_action(action text, data jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  viewer uuid := auth.uid();
  query text;
  variants jsonb;
  post_id uuid;
  result jsonb;
  cursor_at timestamptz;
  cursor_id uuid;
begin
  if action='template_inbox' then
    result := community.social_action(action,data);
    return jsonb_build_object('templates',coalesce((
      select jsonb_agg(item.value||jsonb_build_object(
        'search_details',community.template_search_details(t.entries)
      ) order by item.position)
      from jsonb_array_elements(result->'templates') with ordinality as item(value,position)
      join community.shared_templates t on t.id=(item.value->>'id')::uuid
      where t.recipient=viewer and community.visible_template(viewer,t)
    ),'[]'));
  end if;
  if action not in ('search_community','liked_posts','open_post') then
    return community.social_action(action,data);
  end if;
  if viewer is null or auth.jwt()->>'role' is distinct from 'authenticated' or not exists (
    select from auth.users u join auth.sessions s on s.user_id=u.id
    where u.id=viewer and s.id::text=auth.jwt()->>'session_id'
      and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until<=now())
  ) then raise sqlstate 'PT403' using message='A verified MyRoutine account is required.'; end if;
  if not exists(select from community.profiles where id=viewer and not suspended) then
    raise sqlstate 'PT403' using message='An active community profile is required.';
  end if;

  if action='open_post' then
    post_id := nullif(data->>'post','')::uuid;
    if post_id is null then raise sqlstate 'PT404' using message='Post not found.'; end if;
    result := community.discovery_posts(viewer,post_id,null,null);
    if jsonb_array_length(result)=0 then raise sqlstate 'PT404' using message='Post not found.'; end if;
    return jsonb_build_object('posts',result);
  elsif action='liked_posts' then
    cursor_at := nullif(data->>'before_at','')::timestamptz;
    cursor_id := nullif(data->>'before_id','')::uuid;
    if (cursor_at is null)<>(cursor_id is null) then raise sqlstate 'PT400' using message='Invalid post cursor.'; end if;
    return jsonb_build_object('posts',community.discovery_posts(viewer,null,cursor_at,cursor_id));
  end if;

  query := left(lower(trim(leading '@' from btrim(coalesce(data->>'query','')))),80);
  variants := community.search_variants(query);
  if length(query)<2 or jsonb_array_length(variants)=0 then
    return '{"people":[],"gyms":[],"templates":[],"posts":[],"challenges":[]}'::jsonb;
  end if;

  return jsonb_build_object(
    'people',coalesce((select jsonb_agg(to_jsonb(hit) order by hit.rank desc,hit.handle) from (
      select * from (
        select p.id,p.handle,p.name,p.private,f.accepted as following,
          greatest(
            community.search_rank(variants,p.handle,p.name),
            community.search_rank(variants,p.name,p.handle)
          ) + case when p.handle=query then 30 else 0 end as rank
        from community.profiles p
        left join community.follows f on f.follower=viewer and f.followee=p.id
        where p.id<>viewer and community.unblocked(viewer,p.id)
          and (not p.private or f.accepted or p.handle=query)
      ) ranked where rank>0 order by rank desc,handle limit 20
    ) hit),'[]'),
    'gyms',coalesce((select jsonb_agg(to_jsonb(hit) order by hit.rank desc,hit.name,hit.id) from (
      select * from (
        select g.id,g.name,g.location,community.search_rank(variants,g.name,g.location) as rank
        from community.gyms g where g.status='approved'
      ) ranked where rank>0 order by rank desc,name,id limit 20
    ) hit),'[]'),
    'templates',coalesce((select jsonb_agg(to_jsonb(hit) - 'created_at' order by hit.rank desc,hit.created_at desc,hit.id) from (
      select * from (
        select t.id,t.title,p.name as sender_name,jsonb_array_length(t.entries) as exercises,t.created_at,
          community.search_rank(variants,t.title,community.template_search_details(t.entries)) as rank
        from community.shared_templates t join community.profiles p on p.id=t.sender
        where t.post is not null and community.visible_template(viewer,t)
      ) ranked where rank>0 order by rank desc,created_at desc,id limit 20
    ) hit),'[]'),
    'posts',coalesce((select jsonb_agg(to_jsonb(hit) - 'created_at' order by hit.rank desc,hit.created_at desc,hit.id) from (
      select * from (
        select p.id,left(p.caption,240) as caption,u.name,u.handle,p.created_at,
          community.search_rank(variants,coalesce(p.milestone,p.caption),concat_ws(' ',p.caption,t.title)) as rank
        from community.posts p join community.profiles u on u.id=p.author
        left join community.shared_templates t on t.post=p.id
        where community.can_read_post(viewer,p)
      ) ranked where rank>0 order by rank desc,created_at desc,id limit 20
    ) hit),'[]'),
    'challenges',coalesce((select jsonb_agg(to_jsonb(hit) order by hit.rank desc,hit.starts_at desc,hit.id) from (
      select * from (
        select c.*,community.search_rank(variants,c.title,'plank challenge') as rank
        from community.participants p join community.challenges c on c.id=p.challenge
        where p.member=viewer and community.unblocked(viewer,c.host)
      ) ranked where rank>0 order by rank desc,starts_at desc,id limit 20
    ) hit),'[]')
  );
end;
$$;

revoke all on function community.search_term(text) from public,anon,authenticated;
revoke all on function community.search_variants(text) from public,anon,authenticated;
revoke all on function community.search_rank(jsonb,text,text) from public,anon,authenticated;
revoke all on function community.discovery_posts(uuid,uuid,timestamptz,uuid) from public,anon,authenticated;
revoke all on function community.template_search_details(jsonb) from public,anon,authenticated;
revoke all on function community.discovery_action(text,jsonb) from public,anon,authenticated;
grant execute on function community.discovery_action(text,jsonb) to authenticated;
revoke execute on function community.social_action(text,jsonb) from authenticated;

create or replace function public.community_action(action text,data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select community.discovery_action(action,data) $$;
