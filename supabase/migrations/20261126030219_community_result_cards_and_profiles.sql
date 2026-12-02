alter table community.profiles add column bio text not null default ''
  check (char_length(bio) <= 150);
alter table community.posts add column workout_card jsonb;
create index community_followers_accepted on community.follows(followee, follower) where accepted;

create function community.result_action(action text, data jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid := auth.uid();
  member_id uuid;
  member community.profiles;
  card jsonb;
  item jsonb;
  caption text;
  audience text;
  own_profile community.profiles;
  directory jsonb;
  published_id uuid;
begin
  if actor is null or auth.jwt()->>'role' is distinct from 'authenticated' or not exists (
    select from auth.users u join auth.sessions s on s.user_id=u.id
    where u.id=actor and s.id::text=auth.jwt()->>'session_id'
      and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until<=now())
  ) then raise sqlstate 'PT403' using message='A verified MyRoutine account is required.'; end if;

  select p.* into own_profile from community.profiles p where p.id=actor;
  if action='result_save_profile' then
    if own_profile.suspended is true then
      raise sqlstate 'PT403' using message='An active community profile is required.';
    end if;
    if data ? 'bio' and (jsonb_typeof(data->'bio') is distinct from 'string'
      or char_length(btrim(data->>'bio'))>150) then
      raise sqlstate 'PT400' using message='Keep your bio to 150 characters.';
    end if;
    perform community.run('profile',data);
    if data ? 'bio' then
      update community.profiles set bio=btrim(data->>'bio') where id=actor;
    end if;
    return '{}'::jsonb;
  end if;
  if own_profile.id is null or own_profile.suspended then
    raise sqlstate 'PT403' using message='An active community profile is required.';
  end if;

  if action='result_publish' then
    card := data->'card';
    caption := btrim(data->>'caption');
    audience := data->>'audience';
    if jsonb_typeof(card) is distinct from 'object' then
      raise sqlstate 'PT400' using message='Choose workout results to share.';
    end if;
    if (card - array['title','items']) <> '{}'::jsonb
      or jsonb_typeof(card->'title') is distinct from 'string'
      or char_length(btrim(card->>'title')) not between 1 and 120
      or jsonb_typeof(card->'items') is distinct from 'array' then
      raise sqlstate 'PT400' using message='Check the workout card title and results.';
    end if;
    if jsonb_array_length(card->'items') not between 1 and 12 then
      raise sqlstate 'PT400' using message='Choose between 1 and 12 workout results.';
    end if;
    for item in select value from jsonb_array_elements(card->'items') loop
      if jsonb_typeof(item) is distinct from 'object' then
        raise sqlstate 'PT400' using message='Invalid workout result.';
      end if;
      if (item - array['kind','label','value']) <> '{}'::jsonb
        or coalesce(item->>'kind','') not in ('exercise','record','pace')
        or jsonb_typeof(item->'label') is distinct from 'string'
        or char_length(btrim(item->>'label')) not between 1 and 100
        or jsonb_typeof(item->'value') is distinct from 'string'
        or char_length(btrim(item->>'value')) not between 1 and 60 then
        raise sqlstate 'PT400' using message='Invalid workout result.';
      end if;
    end loop;
    if coalesce(audience,'') not in ('public','followers') or
      coalesce(char_length(caption),0)>1500 then
      raise sqlstate 'PT400' using message='Check the caption and audience.';
    end if;
    if own_profile.private and audience='public' then
      raise sqlstate 'PT403' using message='Switch your profile to public to publish a public post.';
    end if;
    insert into community.posts(author,caption,audience,workout_card)
      values(actor,coalesce(nullif(caption,''),btrim(card->>'title')),audience,card)
      returning id into published_id;
    return jsonb_build_object('id',published_id);
  elsif action='result_cards' then
    if jsonb_typeof(data->'posts') is distinct from 'array' then
      raise sqlstate 'PT400' using message='Choose posts to load.';
    end if;
    if jsonb_array_length(data->'posts')>25 then
      raise sqlstate 'PT400' using message='Too many posts.';
    end if;
    return jsonb_build_object('cards',coalesce((
      select jsonb_object_agg(p.id,p.workout_card)
      from community.posts p where p.workout_card is not null
        and p.id in (select value::uuid from jsonb_array_elements_text(data->'posts'))
        and community.can_read_post(actor,p)
    ),'{}'::jsonb));
  elsif action in ('result_profile','result_followers','result_following') then
    member_id := coalesce(nullif(data->>'member','')::uuid,actor);
    select p.* into member from community.profiles p where p.id=member_id
      and community.unblocked(actor,p.id)
      and (p.id=actor or not p.private or exists (
        select from community.follows f where f.follower=actor and f.followee=p.id and f.accepted
      ));
    if member.id is null then return '{}'::jsonb; end if;
    if action='result_profile' then return jsonb_build_object('bio',member.bio); end if;
    select coalesce(jsonb_agg(to_jsonb(visible) order by visible.handle),'[]'::jsonb)
      into directory from (
        select p.id,p.handle,p.name
        from community.follows f
        join community.profiles p on p.id=case when action='result_followers' then f.follower else f.followee end
        where f.accepted and community.unblocked(actor,p.id)
          and ((action='result_followers' and f.followee=member.id)
            or (action='result_following' and f.follower=member.id))
          and p.handle>coalesce(data->>'after','')
        order by p.handle limit 25
      ) visible;
    return jsonb_build_object('profiles',directory);
  end if;
  raise sqlstate 'PT400' using message='Unknown result or profile action.';
end;
$$;

revoke all on function community.result_action(text,jsonb) from public,anon,authenticated;
grant execute on function community.result_action(text,jsonb) to authenticated;
create function public.community_result_action(action text, data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select community.result_action(action,data) $$;
revoke all on function public.community_result_action(text,jsonb) from public,anon,authenticated;
grant execute on function public.community_result_action(text,jsonb) to authenticated;
