alter table community.challenges
  add column metric text not null default 'plank'
    check (metric in ('plank','workout_days','running_distance','team_workouts')),
  add column gym uuid references community.gyms on delete cascade,
  add column target integer,
  add constraint challenge_target_by_metric check (
    (metric = 'team_workouts' and target is not null and target between 1 and 100000)
    or (metric <> 'team_workouts' and target is null)
  ),
  add constraint plank_friends_only check (metric <> 'plank' or gym is null);

create index challenge_by_gym on community.challenges(gym,ends_at desc) where gym is not null;
create index challenge_by_participant on community.participants(member,challenge);
create index community_gym_for_member on community.memberships(member,gym);

alter table community.coaching_history
  add column running_meters numeric not null default 0
    check (running_meters between 0 and 1000000);

-- The existing coaching projection already identifies synced workout records.
-- Preserve its public summary and keep the running-only measurement private.
create function community.project_running_meters() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare
  workout jsonb;
  distance numeric;
begin
  new.running_meters := 0;
  if jsonb_typeof(new.summary->'distance_meters') is distinct from 'number' then
    return new;
  end if;
  distance := (new.summary->>'distance_meters')::numeric;
  if distance not between 0.01 and 1000000 then return new; end if;

  select convert_from(string_agg(c.bytes,''::bytea order by c.part),'UTF8')::jsonb
    into workout
    from myroutine_sync.records r join myroutine_sync.chunks c using (uid,id,version)
    where r.uid=new.owner_key and r.id=new.record_key and c.part<r.parts;
  if workout#>>'{cardio,activity}' = 'Running' then
    new.running_meters := round(distance,2);
  end if;
  return new;
exception when data_exception then
  return new;
end;
$$;

create trigger project_running_meters before insert or update of summary
  on community.coaching_history for each row execute function community.project_running_meters();

update community.coaching_history set summary=summary
  where jsonb_typeof(summary->'distance_meters')='number';

create function community.active_gym_challenge_member(person uuid, gym_id uuid)
returns boolean language sql stable set search_path=pg_catalog as $$
  select exists (
    select from community.gyms g where g.id=gym_id and g.status='approved'
      and (g.owner=person or exists (
        select from community.memberships m where m.gym=g.id and m.member=person
      ))
  )
$$;

create function community.activity_challenge_scores(
  viewer uuid, item community.challenges
) returns jsonb language sql stable set search_path=pg_catalog as $$
  with bounds as (
    select (extract(epoch from item.starts_at)*1000)::bigint as start_ms,
      (extract(epoch from least(item.ends_at,now()))*1000)::bigint as end_ms
  ),
  members as (
    select u.id,u.handle,u.name,p.accepted,
      coalesce(l.firebase_uid,u.id::text) as owner_key
    from community.participants p join community.profiles u on u.id=p.member
    left join myroutine_sync.legacy_logins l on l.supabase_uid=u.id
    where p.challenge=item.id and not u.suspended
      and community.unblocked(item.host,u.id)
      and (item.gym is null or community.active_gym_challenge_member(u.id,item.gym))
      and (p.accepted or now()<item.starts_at)
  ),
  scores as (
    select m.*,
      case item.metric
        when 'workout_days' then count(distinct (h.workout_at_ms-b.start_ms)/86400000)
        when 'running_distance' then coalesce(sum(h.running_meters),0)
        when 'team_workouts' then count(h.record_key)
      end as score
    from members m cross join bounds b
    left join community.coaching_history h on m.accepted
      and h.owner_key=m.owner_key
      and h.workout_at_ms>=b.start_ms and h.workout_at_ms<b.end_ms
      and (
        (item.metric='running_distance' and h.running_meters>0)
        or (
          item.metric<>'running_distance' and (
            case when jsonb_typeof(h.summary->'distance_meters')='number'
              then (h.summary->>'distance_meters')::numeric>0 else false end
            or exists (
              select from jsonb_array_elements(h.summary->'entries') as entry
              where jsonb_array_length(entry->'sets')>0
            )
          )
        )
      )
    group by m.id,m.handle,m.name,m.accepted,m.owner_key
  ),
  visible as (
    select s.*,rank() over(order by s.score desc) as rank
    from scores s where s.accepted and community.unblocked(viewer,s.id)
  ),
  standings as (
    select entry.id,entry.handle,entry.name,entry.accepted,entry.score,entry.rank
    from (
      select v.id,v.handle,v.name,true as accepted,v.score,
        case when item.metric<>'team_workouts' then v.rank end as rank
      from visible v
      union all
      select s.id,s.handle,s.name,false,null,null
      from scores s where not s.accepted and community.unblocked(viewer,s.id)
    ) entry
    order by entry.accepted desc,(entry.id=viewer) desc,entry.score desc nulls last,entry.handle
    limit 100
  )
  select jsonb_build_object(
    'participants',coalesce((
      select jsonb_agg(to_jsonb(s)-'id' order by s.accepted desc,s.score desc nulls last,s.handle)
      from standings s
    ),'[]'),
    'team_score',case when item.metric='team_workouts'
      then coalesce((select sum(score) from scores where accepted),0) end
  )
$$;

create function community.visible_activity_challenges(viewer uuid)
returns table(
  id uuid, host uuid, title text, starts_at timestamptz, ends_at timestamptz,
  metric text, gym uuid, target integer, gym_name text, joined boolean
) language sql stable set search_path=pg_catalog as $$
  select c.id,c.host,c.title,c.starts_at,c.ends_at,c.metric,c.gym,c.target,g.name,p.accepted
  from community.challenges c
  left join community.gyms g on g.id=c.gym
  left join community.participants p on p.challenge=c.id and p.member=viewer
  where community.unblocked(viewer,c.host)
    and (
      (c.gym is null and p.member is not null)
      or (c.gym is not null and community.active_gym_challenge_member(viewer,c.gym)
        and (p.member is not null or now()<c.starts_at))
    )
$$;

revoke all on function community.project_running_meters() from public,anon,authenticated;
revoke all on function community.active_gym_challenge_member(uuid,uuid) from public,anon,authenticated;
revoke all on function community.activity_challenge_scores(uuid,community.challenges) from public,anon,authenticated;
revoke all on function community.visible_activity_challenges(uuid) from public,anon,authenticated;

create function community.activity_challenge_action(action text,data jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid := auth.uid();
  item community.challenges%rowtype;
  requested_gym uuid;
  requested_metric text;
  requested_start timestamptz;
  requested_end timestamptz;
  requested_target integer;
  challenge_id uuid;
  has_joined boolean;
  result jsonb;
  invitees integer;
  query text;
  variants jsonb;
begin
  if action not in ('state','search_community','create_activity_challenge',
      'challenge_status','accept_challenge','decline_challenge','start_attempt',
      'finish_attempt','cancel_attempt','leave_activity_challenge') then
    return community.template_library_action(action,data);
  end if;

  if actor is null or auth.jwt()->>'role' is distinct from 'authenticated' or not exists (
    select from auth.users u join auth.sessions s on s.user_id=u.id
    where u.id=actor and s.id::text=auth.jwt()->>'session_id'
      and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until<=now())
  ) then
    raise sqlstate 'PT403' using message='A verified MyRoutine account is required.';
  end if;

  if action='state' then
    result := community.template_library_action(action,data);
    if not exists (select from community.profiles p where p.id=actor and not p.suspended) then
      return result;
    end if;
    return result || jsonb_build_object(
      'challenge_gyms',coalesce((
        select jsonb_agg(jsonb_build_object('id',g.id,'name',g.name) order by g.name,g.id)
        from community.gyms g where g.status='approved' and (g.owner=actor or exists (
          select from community.memberships m where m.gym=g.id and m.member=actor and m.role='trainer'
        ))
      ),'[]'),
      'challenges',coalesce((
        select jsonb_agg(to_jsonb(c) order by c.starts_at desc,c.id)
        from (
          select * from community.visible_activity_challenges(actor) c
          order by c.starts_at desc,c.id limit 150
        ) c
      ),'[]')
    );
  end if;

  if not exists (select from community.profiles p where p.id=actor and not p.suspended) then
    raise sqlstate 'PT403' using message='An active community profile is required.';
  end if;

  if action='search_community' then
    result := community.template_library_action(action,data);
    query := left(lower(trim(leading '@' from btrim(coalesce(data->>'query','')))),80);
    variants := community.search_variants(query);
    if length(query)<2 or jsonb_array_length(variants)=0 then return result; end if;
    return result || jsonb_build_object('challenges',coalesce((
      select jsonb_agg(to_jsonb(c) order by c.rank desc,c.starts_at desc,c.id)
      from (
        select c.*,r.rank from community.visible_activity_challenges(actor) c
        cross join lateral (
          select community.search_rank(variants,c.title,concat_ws(' ',c.gym_name,
            case c.metric
              when 'workout_days' then 'weekly consistency workout days challenge'
              when 'running_distance' then 'running distance challenge'
              when 'team_workouts' then 'team workout goal challenge'
              else 'plank challenge'
            end)) as rank
        ) r
        where r.rank>0 order by r.rank desc,c.starts_at desc,c.id limit 20
      ) c
    ),'[]'));
  end if;

  if action='create_activity_challenge' then
    requested_metric := data->>'metric';
    requested_gym := nullif(data->>'gym','')::uuid;
    requested_start := (data->>'starts_at')::timestamptz;
    requested_end := (data->>'ends_at')::timestamptz;
    if requested_metric is null or requested_metric not in ('workout_days','running_distance','team_workouts')
      or requested_start is null or requested_start<=now() or requested_start>now()+interval '365 days'
      or requested_end is null or requested_end<=requested_start
      or requested_end>requested_start+interval '720 hours'
      or (requested_metric='workout_days' and requested_end<>requested_start+interval '168 hours')
      or length(btrim(coalesce(data->>'title',''))) not between 1 and 100 then
      raise sqlstate 'PT400' using message='Choose a challenge name and a valid future schedule.';
    end if;
    if requested_metric='team_workouts' then
      if coalesce(data->>'target','') !~ '^[0-9]{1,6}$' then
        raise sqlstate 'PT400' using message='Enter a team target from 1 to 100000 workouts.';
      end if;
      requested_target := (data->>'target')::integer;
      if requested_target not between 1 and 100000 then
        raise sqlstate 'PT400' using message='Enter a team target from 1 to 100000 workouts.';
      end if;
    end if;
    if requested_gym is not null then
      if not exists (
        select from community.gyms g where g.id=requested_gym and g.status='approved'
          and (g.owner=actor or exists (
            select from community.memberships m where m.gym=g.id and m.member=actor and m.role='trainer'
          ))
      ) then
        raise sqlstate 'PT403' using message='Only verified gym owners and trainers can host gym challenges.';
      end if;
    else
      if jsonb_typeof(data->'handles') is distinct from 'array' then
        raise sqlstate 'PT400' using message='Invite at least one friend.';
      end if;
      if jsonb_array_length(data->'handles') not between 1 and 20 then
        raise sqlstate 'PT400' using message='Invite up to 20 friends.';
      end if;
    end if;

    insert into community.challenges(host,title,starts_at,ends_at,metric,gym,target)
    values(actor,btrim(data->>'title'),requested_start,requested_end,
      requested_metric,requested_gym,requested_target)
    returning id into challenge_id;
    insert into community.participants(challenge,member,accepted) values(challenge_id,actor,true);
    if requested_gym is null then
      insert into community.participants(challenge,member)
      select challenge_id,p.id from community.profiles p
      where p.id<>actor and community.unblocked(actor,p.id)
        and p.handle in (select lower(btrim(h)) from jsonb_array_elements_text(data->'handles') h)
        and exists(select from community.follows f where f.follower=actor and f.followee=p.id and f.accepted)
        and exists(select from community.follows f where f.follower=p.id and f.followee=actor and f.accepted);
      get diagnostics invitees=row_count;
      if invitees<>(select count(distinct lower(btrim(h))) from jsonb_array_elements_text(data->'handles') h)
        or invitees=0 then
        raise sqlstate 'PT400' using message='Each invitee must follow you and be followed back.';
      end if;
    end if;
    return jsonb_build_object('id',challenge_id);
  end if;

  challenge_id := nullif(data->>'challenge','')::uuid;
  select * into item from community.challenges c where c.id=challenge_id for update;
  if not found or item.metric='plank' then
    if action='leave_activity_challenge' then
      raise sqlstate 'PT404' using message='Challenge not found.';
    end if;
    return community.template_library_action(action,data);
  end if;

  select p.accepted into has_joined
    from community.participants p where p.challenge=item.id and p.member=actor;
  if not community.unblocked(actor,item.host) or (
    item.gym is null and has_joined is null
  ) or (
    item.gym is not null and (
      not community.active_gym_challenge_member(actor,item.gym)
      or (has_joined is null and now()>=item.starts_at)
    )
  ) then
    raise sqlstate 'PT404' using message='Challenge not found.';
  end if;

  if action='challenge_status' then
    return jsonb_build_object(
      'challenge',to_jsonb(item)||jsonb_build_object('gym_name',(
        select name from community.gyms g where g.id=item.gym
      )),
      'server_now',clock_timestamp(),
      'accepted',has_joined is true,
      'invited',has_joined is false,
      'closed',now()>=item.ends_at
    ) || case
      when has_joined is not true then jsonb_build_object('participants','[]'::jsonb)
      else community.activity_challenge_scores(actor,item)
    end;
  end if;
  if action='accept_challenge' and now()<item.starts_at then
    insert into community.participants(challenge,member,accepted)
    values(item.id,actor,true) on conflict(challenge,member) do update set accepted=true;
    return '{}'::jsonb;
  end if;
  if action in ('decline_challenge','leave_activity_challenge') and actor<>item.host
      and (has_joined is true or now()<item.starts_at) then
    delete from community.participants p where p.challenge=item.id and p.member=actor;
    return '{}'::jsonb;
  end if;
  raise sqlstate 'PT409' using message='This challenge action is unavailable.';
end;
$$;

revoke all on function community.activity_challenge_action(text,jsonb) from public,anon,authenticated;
grant execute on function community.activity_challenge_action(text,jsonb) to authenticated;
revoke execute on function community.template_library_action(text,jsonb) from authenticated;

create or replace function public.community_action(action text,data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select community.activity_challenge_action(action,data) $$;
