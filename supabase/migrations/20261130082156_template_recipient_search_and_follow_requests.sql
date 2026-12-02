-- Recipient lookup is separate from general discovery: public accounts and
-- approved private accounts support partial names, while other private accounts
-- are only discoverable by exact handle and cannot receive a template yet.
create index community_pending_follows_recipient
  on community.follows(followee,follower) where not accepted;

create function community.can_receive_template(sender_id uuid, recipient_id uuid)
returns boolean language sql stable set search_path=pg_catalog as $$
  select sender_id is not null and recipient_id is not null and sender_id<>recipient_id
    and community.unblocked(sender_id,recipient_id)
    and exists (
      select from community.profiles p join auth.users u on u.id=p.id
      where p.id=recipient_id and not p.suspended
        and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
        and (u.banned_until is null or u.banned_until<=now())
        and (not p.private or exists (
          select from community.follows f
          where f.follower=sender_id and f.followee=p.id and f.accepted
        ))
    )
$$;

create function community.recipient_action(action text,data jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid := auth.uid();
  target uuid;
  query text;
  result jsonb;
begin
  if action not in ('search_template_recipients','send_template','follow_requests','state') then
    return community.activity_challenge_action(action,data);
  end if;

  if actor is null or auth.jwt()->>'role' is distinct from 'authenticated' or not exists (
    select from auth.users u join auth.sessions s on s.user_id=u.id
    where u.id=actor and s.id::text=auth.jwt()->>'session_id'
      and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until<=now())
  ) then raise sqlstate 'PT403' using message='A verified MyRoutine account is required.'; end if;

  if action='state' then
    result := community.activity_challenge_action(action,data);
    return result || jsonb_build_object('follow_request_count',(
      select count(*) from community.follows f
      join community.profiles p on p.id=f.follower
      join auth.users u on u.id=p.id
      where f.followee=actor and not f.accepted and community.unblocked(actor,p.id)
        and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
        and (u.banned_until is null or u.banned_until<=now())
    ));
  end if;

  if not exists(select from community.profiles where id=actor and not suspended) then
    raise sqlstate 'PT403' using message='An active community profile is required.';
  end if;

  if action='follow_requests' then
    return jsonb_build_object('requests',coalesce((
      select jsonb_agg(to_jsonb(request) order by request.handle,request.id) from (
        select p.id,p.handle,p.name
        from community.follows f join community.profiles p on p.id=f.follower
        join auth.users u on u.id=p.id
        where f.followee=actor and not f.accepted and community.unblocked(actor,p.id)
          and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
          and (u.banned_until is null or u.banned_until<=now())
        order by p.handle,p.id limit 100
      ) request
    ),'[]'::jsonb));
  elsif action='search_template_recipients' then
    query := left(lower(trim(leading '@' from btrim(coalesce(data->>'query','')))),80);
    if length(query)<2 then return '{"people":[]}'::jsonb; end if;
    return jsonb_build_object('people',coalesce((
      select jsonb_agg(to_jsonb(person)-'rank' order by person.rank,person.handle,person.id)
        from (
          select p.id,p.handle,p.name,p.private,f.accepted as following,
            community.can_receive_template(actor,p.id) as can_receive,
            case when community.can_receive_template(actor,p.id) then null
              when f.accepted=false then 'follow_pending' else 'follow_required' end as reason,
            case when p.handle=query then 0 when lower(p.name)=query then 1
              when starts_with(p.handle,query) or starts_with(lower(p.name),query) then 2
              else 3 end as rank
          from community.profiles p join auth.users u on u.id=p.id
          left join community.follows f on f.follower=actor and f.followee=p.id
          where p.id<>actor and community.unblocked(actor,p.id)
            and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
            and (u.banned_until is null or u.banned_until<=now())
            and (p.handle=query or (
              (not p.private or f.accepted=true)
              and (strpos(p.handle,query)>0 or strpos(lower(p.name),query)>0)
            ))
          order by rank,p.handle,p.id limit 20
        ) person
    ),'[]'::jsonb));
  end if;

  begin
    target := (data->>'recipient')::uuid;
  exception when invalid_text_representation then
    raise sqlstate 'PT400' using message='Choose a recipient before sharing.';
  end;
  if not community.can_receive_template(actor,target) then
    raise sqlstate 'PT404' using message='This person cannot receive your template. Private accounts must approve your follow request first.';
  end if;
  -- Keep the existing prescription sanitizer, rate limit, and attribution chain.
  return community.activity_challenge_action(action,data);
end;
$$;

revoke all on function community.can_receive_template(uuid,uuid) from public,anon,authenticated;
revoke all on function community.recipient_action(text,jsonb) from public,anon,authenticated;
grant execute on function community.recipient_action(text,jsonb) to authenticated;
revoke execute on function community.activity_challenge_action(text,jsonb) from authenticated;

create or replace function public.community_action(action text,data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select community.recipient_action(action,data) $$;
