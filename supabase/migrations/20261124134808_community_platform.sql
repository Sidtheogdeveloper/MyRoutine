create schema community;
revoke all on schema community from public, anon, authenticated;

create table community.reviewers (id uuid primary key references auth.users on delete cascade);
create table community.profiles (
  id uuid primary key references auth.users on delete cascade,
  handle text not null unique check (handle ~ '^[a-z0-9_]{3,24}$'),
  name text not null check (length(name) between 1 and 60),
  private boolean not null default true,
  suspended boolean not null default false
);
create table community.gyms (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references auth.users on delete cascade,
  name text not null check (length(name) between 1 and 100),
  location text not null check (length(location) between 1 and 160),
  contact text not null check (length(contact) between 1 and 180),
  status text not null default 'pending' check (status in ('pending','approved','rejected','suspended')),
  review_note text,
  reviewed_at timestamptz
);
create table community.evidence (
  gym uuid primary key references community.gyms on delete cascade,
  proof text not null check (length(proof) between 1 and 4000),
  document bytea check (octet_length(document) <= 2000000)
);
create table community.memberships (
  gym uuid references community.gyms on delete cascade,
  member uuid references auth.users on delete cascade,
  role text not null check (role in ('member','trainer')),
  joined_at timestamptz not null default now(),
  primary key(gym,member)
);
create table community.gym_invites (
  code uuid primary key default gen_random_uuid(),
  gym uuid not null references community.gyms on delete cascade,
  role text not null check (role in ('member','trainer')),
  expires_at timestamptz not null default (now()+interval '1 day')
);
create table community.assignments (
  gym uuid references community.gyms on delete cascade,
  member uuid,
  trainer uuid,
  primary key(gym,member,trainer),
  foreign key(gym,member) references community.memberships(gym,member) on delete cascade,
  foreign key(gym,trainer) references community.memberships(gym,member) on delete cascade,
  check(member<>trainer)
);
create table community.shared_workouts (
  gym uuid,
  member uuid,
  record_id text,
  primary key(gym,member,record_id),
  foreign key(gym,member) references community.memberships(gym,member) on delete cascade
);
create table community.coaching_history (
  owner_key text not null,
  record_key text not null,
  workout_at_ms bigint not null,
  summary jsonb not null,
  primary key(owner_key,record_key),
  foreign key(owner_key,record_key) references myroutine_sync.records(uid,id) on delete cascade
);
create index community_coaching_history_date on community.coaching_history(owner_key,workout_at_ms desc,record_key);
create table community.routines (
  id bigint generated always as identity primary key,
  gym uuid,
  member uuid,
  editor uuid references auth.users on delete set null,
  editor_name text not null,
  title text not null check (length(title) between 1 and 100),
  entries jsonb not null,
  created_at timestamptz not null default now(),
  foreign key(gym,member) references community.memberships(gym,member) on delete cascade
);
create index community_routines_member on community.routines(gym,member,id desc);

create table community.follows (
  follower uuid references community.profiles on delete cascade,
  followee uuid references community.profiles on delete cascade,
  accepted boolean not null,
  primary key(follower,followee),
  check(follower<>followee)
);
create table community.blocks (
  blocker uuid references community.profiles on delete cascade,
  blocked uuid references community.profiles on delete cascade,
  primary key(blocker,blocked),
  check(blocker<>blocked)
);
create table community.posts (
  id uuid primary key default gen_random_uuid(),
  author uuid not null references community.profiles on delete cascade,
  caption text not null check(length(caption) between 1 and 1500),
  milestone text check(length(milestone)<=160),
  audience text not null check(audience in ('public','followers')),
  photo bytea check(octet_length(photo)<=2000000),
  created_at timestamptz not null default now()
);
create index community_posts_recent on community.posts(created_at desc,id desc);
create table community.reports (
  id uuid primary key default gen_random_uuid(),
  post uuid references community.posts on delete cascade,
  reported_profile uuid references community.profiles on delete cascade,
  reporter uuid references community.profiles on delete set null,
  reason text not null check(length(reason) between 1 and 600),
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  check(num_nonnulls(post,reported_profile)=1),
  unique(post,reporter),
  unique(reported_profile,reporter)
);
create table community.challenges (
  id uuid primary key default gen_random_uuid(),
  host uuid not null references community.profiles on delete cascade,
  title text not null check(length(title) between 1 and 100),
  starts_at timestamptz not null,
  ends_at timestamptz not null check(ends_at>starts_at)
);
create table community.participants (
  challenge uuid references community.challenges on delete cascade,
  member uuid references community.profiles on delete cascade,
  accepted boolean not null default false,
  attempt uuid,
  attempt_at timestamptz,
  score_ms integer check(score_ms between 1000 and 21600000),
  primary key(challenge,member)
);
create table community.notifications (
  id bigint generated always as identity primary key,
  recipient uuid not null references auth.users on delete cascade,
  gym uuid not null references community.gyms on delete cascade,
  body text not null,
  at timestamptz not null default now()
);

do $$
declare item record;
begin
  for item in select tablename from pg_tables where schemaname='community' loop
    execute format('alter table community.%I enable row level security',item.tablename);
    execute format('revoke all on community.%I from public, anon, authenticated',item.tablename);
  end loop;
end;
$$;

create function community.unblocked(a uuid,b uuid) returns boolean
language sql stable set search_path=pg_catalog as $$
  select not exists(select from community.blocks where (blocker=a and blocked=b) or (blocker=b and blocked=a))
    and not exists(select from community.profiles where id in (a,b) and suspended);
$$;

create function community.can_read_post(actor uuid, p community.posts) returns boolean
language sql stable set search_path=pg_catalog as $$
  select p.author=actor or (community.unblocked(actor,p.author) and (
    (p.audience='public' and exists(select from community.profiles where id=p.author and not private))
    or exists(select from community.follows where follower=actor and followee=p.author and accepted)
  ));
$$;

create function community.workout_summary(owner_key text, record_key text, version text)
returns jsonb language plpgsql stable set search_path=pg_catalog as $$
declare workout jsonb;
begin
  select convert_from(string_agg(c.bytes,''::bytea order by c.part),'UTF8')::jsonb into workout
  from myroutine_sync.chunks c where c.uid=owner_key and c.id=record_key and c.version=workout_summary.version;
  if jsonb_typeof(workout) is distinct from 'object' or
      coalesce(workout->>'date','') !~ '^[0-9]{1,15}$' then return null; end if;
  return jsonb_build_object('id',record_key,'name',left(workout->>'name',120),
    'date',(workout->>'date')::bigint,
    'duration',case when jsonb_typeof(workout->'duration')='number' then workout->'duration' end,
    'distance_meters',case when jsonb_typeof(workout#>'{cardio,distanceMeters}')='number' then workout#>'{cardio,distanceMeters}' end,
    'entries',coalesce((
      select jsonb_agg(jsonb_build_object('name',left(e->>'name',120),'sets',coalesce((
        select jsonb_agg(jsonb_build_object(
          'weight',case when jsonb_typeof(s->'weight')='number' then s->'weight' end,
          'reps',case when jsonb_typeof(s->'reps')='number' then s->'reps' end,
          'seconds',case when jsonb_typeof(s->'seconds')='number' then s->'seconds' end) order by position)
        from jsonb_array_elements(case when jsonb_typeof(e->'sets')='array' then e->'sets' else '[]' end)
             with ordinality as items(s,position)
        where s->'complete' is distinct from 'false'::jsonb and position<=100
      ),'[]'::jsonb)) order by ix)
      from jsonb_array_elements(case when jsonb_typeof(workout->'entries')='array' then workout->'entries' else '[]' end)
           with ordinality as entries(e,ix) where ix<=100
    ),'[]'::jsonb));
exception when data_exception then return null;
end;
$$;

-- Workout sync owns the raw backup. Cache only the fields coaching can expose.
create function community.refresh_coaching_history() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare info jsonb;
begin
  if new.id not like 'workout:%' then return new; end if;
  if new.version is not null then
    info := community.workout_summary(new.uid,new.id,new.version);
  end if;
  if info is null then
    delete from community.coaching_history where owner_key=new.uid and record_key=new.id;
  else
    insert into community.coaching_history values(new.uid,new.id,(info->>'date')::bigint,info)
    on conflict(owner_key,record_key) do update set
      workout_at_ms=excluded.workout_at_ms,summary=excluded.summary;
  end if;
  return new;
end;
$$;
create trigger project_coaching_history after insert or update of version on myroutine_sync.records
for each row execute function community.refresh_coaching_history();
insert into community.coaching_history(owner_key,record_key,workout_at_ms,summary)
select r.uid,r.id,(v.info->>'date')::bigint,v.info
from myroutine_sync.records r cross join lateral
  (select community.workout_summary(r.uid,r.id,r.version) as info) v
where r.id like 'workout:%' and r.version is not null and v.info is not null;

create function community.run(action text, data jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid := auth.uid();
  profile community.profiles%rowtype;
  gym_id uuid := nullif(data->>'gym','')::uuid;
  member_id uuid := nullif(data->>'member','')::uuid;
  post_id uuid := nullif(data->>'post','')::uuid;
  challenge_id uuid := nullif(data->>'challenge','')::uuid;
  target uuid;
  gym_row community.gyms%rowtype;
  invitation community.gym_invites%rowtype;
  challenge_row community.challenges%rowtype;
  participant community.participants%rowtype;
  post_row community.posts%rowtype;
  joined timestamptz;
  image_bytes bytea;
  new_id uuid;
  latest_revision bigint;
  score integer;
  closed boolean;
  reviewer boolean;
  allowed boolean;
begin
  if actor is null or auth.jwt()->>'role' is distinct from 'authenticated' or not exists (
      select from auth.users u join auth.sessions s on s.user_id=u.id
      where u.id=actor and s.id::text=auth.jwt()->>'session_id'
       and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
       and (u.banned_until is null or u.banned_until<=now())
  ) then raise sqlstate 'PT403' using message='A verified MyRoutine account is required.'; end if;
  reviewer := exists(select from community.reviewers where id=actor);
  select p.* into profile from community.profiles p where p.id=actor;
  if action='state' then
    return jsonb_build_object('profile',case when profile.id is not null then to_jsonb(profile) end,
      'reviewer',reviewer,
      'gyms',coalesce((select jsonb_agg(to_jsonb(x) order by x.name) from (
        select g.id,g.name,g.location,g.status,case when g.owner=actor then g.review_note end as review_note,
          g.owner=actor as owner,m.role,m.joined_at,
          case when g.owner=actor then g.contact end as contact
        from community.gyms g left join community.memberships m on m.gym=g.id and m.member=actor
        where g.owner=actor or (m.member is not null and g.status='approved')
      ) x),'[]'::jsonb),
      'notifications',coalesce((select jsonb_agg(to_jsonb(n) order by n.id desc) from (
        select id,body,at from community.notifications where recipient=actor order by id desc limit 20
      ) n),'[]'::jsonb),
      'challenges',coalesce((select jsonb_agg(to_jsonb(c) order by c.starts_at desc)
        from community.challenges c join community.participants p on p.challenge=c.id where p.member=actor
      ),'[]'::jsonb));
  end if;
  if action='profile' then
    insert into community.profiles(id,handle,name,private)
    values(actor,lower(btrim(data->>'handle')),btrim(data->>'name'),coalesce((data->>'private')::boolean,true))
    on conflict(id) do update set handle=excluded.handle,name=excluded.name,private=excluded.private;
    return '{}'::jsonb;
  end if;
  if action='review_queue' and reviewer then
    return jsonb_build_object('gyms',coalesce((
      select jsonb_agg(to_jsonb(q)) from (
        select g.id,g.name,g.location,g.contact,g.status,e.proof,e.document is not null as has_document
        from community.gyms g left join community.evidence e on e.gym=g.id
        where g.status in ('pending','approved') order by (g.status='pending') desc,g.name limit 100
      ) q),'[]'),
      'reports',coalesce((select jsonb_agg(to_jsonb(q)) from (
        select r.id,r.post,r.reported_profile,r.reason,p.caption,p.milestone,p.photo is not null as has_photo,
          u.handle,u.name
        from community.reports r left join community.posts p on p.id=r.post
        left join community.profiles u on u.id=r.reported_profile
        where r.resolved_at is null order by r.created_at limit 100
      ) q),'[]'));
  end if;
  if action='review_document' and reviewer then
    return jsonb_build_object('document',(select encode(e.document,'base64') from community.evidence e where e.gym=gym_id));
  end if;
  if action='review_gym' and reviewer then
    update community.gyms set status=data->>'status',review_note=left(data->>'note',1000),reviewed_at=now()
    where id=gym_id and ((status='pending' and data->>'status' in ('approved','rejected')) or
      (status='approved' and data->>'status'='suspended'));
    if not found then raise sqlstate 'PT409' using message='This review is no longer pending.'; end if;
    return '{}'::jsonb;
  end if;
  if action='review_report' and reviewer then
    select post,reported_profile into target,member_id from community.reports where id=(data->>'report')::uuid and resolved_at is null for update;
    if not found then raise sqlstate 'PT404' using message='Report not found.'; end if;
    if data->>'decision'='remove' and target is not null then delete from community.posts where id=target;
    elsif data->>'decision'='remove' then
      update community.profiles set suspended=true where id=member_id;
      update community.reports set resolved_at=now() where reported_profile=member_id and resolved_at is null;
    elsif data->>'decision'='dismiss' then update community.reports set resolved_at=now() where id=(data->>'report')::uuid;
    else raise sqlstate 'PT400' using message='Choose a review decision.'; end if;
    return '{}'::jsonb;
  end if;
  if profile.id is null then raise sqlstate 'PT403' using message='Create a community profile first.'; end if;

  if action='apply_gym' then
    if length(data->>'document')>2700000 then raise sqlstate 'PT400' using message='Document is too large.'; end if;
    if gym_id is null then
      insert into community.gyms(owner,name,location,contact) values(actor,btrim(data->>'name'),btrim(data->>'location'),btrim(data->>'contact')) returning id into gym_id;
    else
      update community.gyms set name=btrim(data->>'name'),location=btrim(data->>'location'),contact=btrim(data->>'contact'),
        status='pending',review_note=null,reviewed_at=null where id=gym_id and owner=actor and status='rejected';
      if not found then raise sqlstate 'PT403' using message='This application cannot be resubmitted.'; end if;
    end if;
    insert into community.evidence(gym,proof,document) values(gym_id,btrim(data->>'proof'),decode(data->>'document','base64'))
    on conflict(gym) do update set proof=excluded.proof,document=excluded.document;
    return jsonb_build_object('gym',gym_id);
  end if;
  if action='invite_preview' or action='join_gym' then
    select i.* into invitation from community.gym_invites i join community.gyms g on g.id=i.gym
    where i.code=(data->>'code')::uuid and i.expires_at>now() and g.status='approved' for update of i;
    if invitation.code is null then raise sqlstate 'PT404' using message='This invitation is unavailable or expired.'; end if;
    select g.* into gym_row from community.gyms g where g.id=invitation.gym;
    if action='invite_preview' then return jsonb_build_object('gym',gym_row.name,'role',invitation.role); end if;
    if data->'accepted' is distinct from 'true'::jsonb or gym_row.owner=actor then raise sqlstate 'PT403' using message='Confirm the invitation before joining.'; end if;
    insert into community.memberships(gym,member,role) values(invitation.gym,actor,invitation.role)
      on conflict(gym,member) do nothing;
    if not found then raise sqlstate 'PT409' using message='You already belong to this gym.'; end if;
    delete from community.gym_invites where code=invitation.code;
    return '{}'::jsonb;
  end if;

  if gym_id is not null then
    select * into gym_row from community.gyms where id=gym_id;
    if gym_row.id is null or gym_row.status<>'approved' then raise sqlstate 'PT403' using message='This gym is unavailable.'; end if;
    allowed := gym_row.owner=actor;
    if action='gym_invite' and allowed then
      insert into community.gym_invites(gym,role) values(gym_id,data->>'role') returning code into new_id;
      return jsonb_build_object('code',new_id);
    elsif action='assign_trainer' and allowed then
      target := (data->>'trainer')::uuid;
      if not exists(select from community.memberships where gym=gym_id and member=member_id and role='member')
          or not exists(select from community.memberships where gym=gym_id and member=target and role='trainer') then
        raise sqlstate 'PT400' using message='Choose a member and trainer from this gym.';
      end if;
      if data->'remove'='true'::jsonb then
        delete from community.assignments where gym=gym_id and member=member_id and trainer=target;
      else
        insert into community.assignments values(gym_id,member_id,target) on conflict do nothing;
      end if;
      return '{}'::jsonb;
    elsif action='leave_gym' or (action='remove_member' and allowed) then
      delete from community.memberships where gym=gym_id and member=case when action='leave_gym' then actor else member_id end;
      delete from community.notifications where gym=gym_id and recipient=case when action='leave_gym' then actor else member_id end;
      return '{}'::jsonb;
    elsif action='gym_members' and (allowed or exists(select from community.memberships where gym=gym_id and member=actor)) then
      return jsonb_build_object('members',coalesce((
        select jsonb_agg(jsonb_build_object('id',m.member,'role',m.role,'name',p.name,'handle',p.handle))
        from community.memberships m join community.profiles p on p.id=m.member where m.gym=gym_id and
          (allowed or m.member=actor or exists(select from community.assignments a where a.gym=gym_id and
            ((a.trainer=actor and a.member=m.member) or (a.member=actor and a.trainer=m.member))))
      ),'[]'),'assignments',coalesce((
        select jsonb_agg(jsonb_build_object('member',a.member,'trainer',a.trainer))
        from community.assignments a where a.gym=gym_id and (allowed or a.member=actor or a.trainer=actor)
      ),'[]'));
    end if;

    select m.joined_at into joined from community.memberships m where m.gym=gym_id and m.member=member_id and m.role='member';
    allowed := exists(select from community.assignments a where a.gym=gym_id and a.member=member_id and a.trainer=actor);
    if joined is null or (actor<>member_id and not allowed) then
      raise sqlstate 'PT403' using message='Only an assigned trainer or the member can view coaching records.';
    end if;
    if action='history' and (allowed or actor=member_id) then
      target := member_id;
      return jsonb_build_object('workouts',coalesce((
        select jsonb_agg(w.summary order by w.workout_at_ms desc,w.record_key desc)
        from (
          select h.summary,h.workout_at_ms,h.record_key from community.coaching_history h
          where h.owner_key=coalesce(
            (select firebase_uid from myroutine_sync.legacy_logins where supabase_uid=target),target::text)
            and (h.workout_at_ms >= extract(epoch from joined)*1000
              or exists(select from community.shared_workouts sw where sw.gym=gym_id and sw.member=member_id and sw.record_id=h.record_key))
            and (data->>'before_ms' is null or (h.workout_at_ms,h.record_key)<((data->>'before_ms')::bigint,data->>'before_id'))
          order by h.workout_at_ms desc,h.record_key desc limit 60
        ) w
      ),'[]'::jsonb),'shared',case when actor=member_id then coalesce((
        select jsonb_agg(record_id) from community.shared_workouts where gym=gym_id and member=member_id
      ),'[]'::jsonb) else '[]'::jsonb end);
    elsif action='share_workout' and actor=member_id then
      if not exists(select from myroutine_sync.records r where r.uid=coalesce(
        (select firebase_uid from myroutine_sync.legacy_logins where supabase_uid=actor),actor::text)
        and r.id=data->>'record' and r.id like 'workout:%' and r.version is not null) then
        raise sqlstate 'PT404' using message='Sync this workout before sharing it.';
      end if;
      if data->'remove'='true'::jsonb then
        delete from community.shared_workouts where gym=gym_id and member=actor and record_id=data->>'record';
      else
        insert into community.shared_workouts values(gym_id,actor,data->>'record') on conflict do nothing;
      end if;
      return '{}'::jsonb;
    elsif action='routine_history' then
      return jsonb_build_object('revisions',coalesce((select jsonb_agg(to_jsonb(v) order by v.id desc)
        from (select id,editor_name,title,entries,created_at from community.routines where gym=gym_id and member=member_id order by id desc limit 30) v),'[]'::jsonb));
    elsif action='update_routine' and allowed then
      perform from community.memberships where gym=gym_id and member=member_id for update;
      if not found then raise sqlstate 'PT409' using message='This member has left the gym.'; end if;
      perform from community.assignments where gym=gym_id and member=member_id and trainer=actor for share;
      if not found then raise sqlstate 'PT403' using message='This trainer assignment has ended.'; end if;
      select id into latest_revision from community.routines where gym=gym_id and member=member_id order by id desc limit 1;
      if latest_revision is distinct from (data->>'base_revision')::bigint then
        raise sqlstate 'PT409' using message='The routine changed. Go back and refresh before editing.';
      end if;
      if jsonb_typeof(data->'entries') is distinct from 'array' then raise sqlstate 'PT400' using message='Add at least one exercise.'; end if;
      if jsonb_array_length(data->'entries') not between 1 and 40 or octet_length((data->'entries')::text)>64000 or exists (
        select from jsonb_array_elements(data->'entries') e where jsonb_typeof(e->'id') is distinct from 'number'
          or jsonb_typeof(e->'name') is distinct from 'string'
          or length(btrim(e->>'name')) not between 1 and 120
          or case when jsonb_typeof(e->'sets')='array' then
            jsonb_array_length(e->'sets') not between 1 and 30 or exists (
              select from jsonb_array_elements(e->'sets') s where jsonb_typeof(s) is distinct from 'object'
            )
          else true end
      ) then raise sqlstate 'PT400' using message='Invalid routine exercises.'; end if;
      insert into community.routines(gym,member,editor,editor_name,title,entries)
        values(gym_id,member_id,actor,profile.name,btrim(data->>'title'),data->'entries');
      insert into community.notifications(recipient,gym,body) values(member_id,gym_id,profile.name || ' updated your gym routine.');
      return '{}'::jsonb;
    end if;
  end if;

  if profile.suspended then raise sqlstate 'PT403' using message='Your social profile has been suspended.'; end if;
  if action='report_profile' then
    if member_id is null or member_id=actor or not community.unblocked(actor,member_id)
      or not exists(select from community.profiles where id=member_id) then
      raise sqlstate 'PT404' using message='Profile not found.';
    end if;
    insert into community.reports(reported_profile,reporter,reason) values(member_id,actor,btrim(data->>'reason'))
    on conflict(reported_profile,reporter) do update set reason=excluded.reason,resolved_at=null
      where community.reports.resolved_at is not null;
    return '{}'::jsonb;
  end if;
  if action='people' then
    return jsonb_build_object('people',coalesce((select jsonb_agg(to_jsonb(p)) from (
      select u.id,u.name,u.handle,u.private,
        (select accepted from community.follows where follower=actor and followee=u.id) as following
      from community.profiles u where u.id<>actor and community.unblocked(actor,u.id)
        and (not u.private or u.handle=lower(btrim(data->>'search')))
        and (coalesce(data->>'search','')='' or strpos(u.handle,lower(btrim(data->>'search')))>0)
      order by u.handle limit 50
    ) p),'[]'),'requests',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'handle',p.handle,'name',p.name))
      from community.follows f join community.profiles p on p.id=f.follower
      where f.followee=actor and not f.accepted and community.unblocked(actor,p.id)),'[]'),
    'blocked',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'handle',p.handle))
      from community.blocks b join community.profiles p on p.id=b.blocked where b.blocker=actor),'[]'));
  end if;
  if action in ('follow','unfollow','approve_follow','decline_follow','block','unblock') then
    select id into target from community.profiles where id=member_id and id<>actor;
    if target is null then raise sqlstate 'PT404' using message='Profile not found.'; end if;
    case action
      when 'block' then
        insert into community.blocks values(actor,target) on conflict do nothing;
        delete from community.follows where (follower=actor and followee=target) or (follower=target and followee=actor);
      when 'unblock' then delete from community.blocks where blocker=actor and blocked=target;
      when 'unfollow' then delete from community.follows where follower=actor and followee=target;
      when 'decline_follow' then delete from community.follows where follower=target and followee=actor and not accepted;
      when 'approve_follow' then
        update community.follows set accepted=true where follower=target and followee=actor and community.unblocked(actor,target);
      when 'follow' then
        if not community.unblocked(actor,target) then raise sqlstate 'PT404' using message='Profile not found.'; end if;
        insert into community.follows select actor,target,not private from community.profiles where id=target on conflict do nothing;
    end case;
    return '{}'::jsonb;
  end if;
  if action='feed' then
    return jsonb_build_object('posts',coalesce((select jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id desc) from (
      select p.id,p.author,u.handle,u.name,p.caption,p.milestone,p.audience,p.created_at,p.photo is not null as has_photo
      from community.posts p join community.profiles u on u.id=p.author
      where community.can_read_post(actor,p) and (member_id is null or p.author=member_id)
        and (data->>'before_at' is null or (p.created_at,p.id)<((data->>'before_at')::timestamptz,(data->>'before_id')::uuid))
      order by p.created_at desc,p.id desc limit 25
    ) v),'[]'));
  elsif action in ('post_photo','report_photo','report_post','delete_post') then
    select * into post_row from community.posts where id=post_id;
    if post_row.id is null or not (community.can_read_post(actor,post_row) or
        (action='report_photo' and reviewer and exists(select from community.reports where post=post_id and resolved_at is null)))
    then raise sqlstate 'PT404' using message='Post not found.'; end if;
    if action in ('post_photo','report_photo') then return jsonb_build_object('photo',encode(post_row.photo,'base64')); end if;
    if action='delete_post' and post_row.author=actor then
      delete from community.posts where id=post_id;
      return '{}'::jsonb;
    elsif action='report_post' and post_row.author<>actor then
      insert into community.reports(post,reporter,reason) values(post_id,actor,btrim(data->>'reason'))
      on conflict(post,reporter) do nothing;
      return '{}'::jsonb;
    end if;
  elsif action='create_post' then
    if length(data->>'photo')>2700000 then raise sqlstate 'PT400' using message='Photo is too large.'; end if;
    image_bytes := decode(data->>'photo','base64');
    if image_bytes is not null and encode(substring(image_bytes from 1 for 3),'hex')<>'ffd8ff'
       and encode(substring(image_bytes from 1 for 8),'hex')<>'89504e470d0a1a0a' then
      raise sqlstate 'PT400' using message='Choose a JPEG or PNG photo.';
    end if;
    if image_bytes is null and nullif(btrim(data->>'milestone'),'') is null then
      raise sqlstate 'PT400' using message='Choose a milestone or photo.';
    end if;
    if profile.private and data->>'audience'='public' then
      raise sqlstate 'PT403' using message='Switch your profile to public to publish a public post.';
    end if;
    insert into community.posts(author,caption,milestone,audience,photo)
      values(actor,btrim(data->>'caption'),nullif(btrim(data->>'milestone'),''),data->>'audience',image_bytes);
    return '{}'::jsonb;
  end if;
  if action='create_challenge' then
    if (data->>'starts_at')::timestamptz<=now() or (data->>'ends_at')::timestamptz>(data->>'starts_at')::timestamptz+interval '30 days' then
      raise sqlstate 'PT400' using message='Set a future start and a deadline within 30 days.';
    end if;
    if jsonb_typeof(data->'handles') is distinct from 'array' then raise sqlstate 'PT400' using message='Invite at least one friend.'; end if;
    if jsonb_array_length(data->'handles') not between 1 and 20 then raise sqlstate 'PT400' using message='Invite up to 20 friends.'; end if;
    insert into community.challenges(host,title,starts_at,ends_at)
      values(actor,btrim(data->>'title'),(data->>'starts_at')::timestamptz,(data->>'ends_at')::timestamptz) returning id into new_id;
    insert into community.participants(challenge,member,accepted) values(new_id,actor,true);
    insert into community.participants(challenge,member)
      select new_id,p.id from community.profiles p
      where p.id<>actor and community.unblocked(actor,p.id)
        and p.handle in (select lower(btrim(h)) from jsonb_array_elements_text(data->'handles') h)
        and exists(select from community.follows where follower=actor and followee=p.id and accepted)
        and exists(select from community.follows where follower=p.id and followee=actor and accepted);
    get diagnostics score=row_count;
    if score<>(select count(distinct lower(btrim(h))) from jsonb_array_elements_text(data->'handles') h)
      then raise sqlstate 'PT400' using message='Each invitee must follow you and be followed back.'; end if;
    return jsonb_build_object('id',new_id);
  end if;

  if challenge_id is not null then
    select * into challenge_row from community.challenges where id=challenge_id for update;
    select * into participant from community.participants where challenge=challenge_id and member=actor;
    if participant.member is null or not community.unblocked(actor,challenge_row.host) then
      raise sqlstate 'PT404' using message='Challenge not found.';
    end if;
    closed := now()>=challenge_row.ends_at or (now()>=challenge_row.starts_at and not exists(
      select from community.participants where challenge=challenge_id and accepted and score_ms is null));
    if action='challenge_status' then
      return jsonb_build_object('challenge',to_jsonb(challenge_row),'server_now',clock_timestamp(),
        'accepted',participant.accepted,'closed',closed,'attempt',participant.attempt,
        'finished',participant.score_ms is not null,
        'participants',coalesce((select jsonb_agg(to_jsonb(v) order by v.rank nulls last,v.handle) from (
          select p.handle,p.name,v.accepted,v.score_ms is not null as finished,
            case when closed then v.score_ms end as score_ms,
            case when closed and v.score_ms is not null then v.rank end as rank
          from (
            select x.*,rank() over(order by x.score_ms desc nulls last) as rank
            from community.participants x where x.challenge=challenge_id and (x.accepted or now()<challenge_row.starts_at)
          ) v join community.profiles p on p.id=v.member where community.unblocked(actor,v.member)
        ) v),'[]'));
    elsif action in ('accept_challenge','decline_challenge') and now()<challenge_row.starts_at and actor<>challenge_row.host then
      if action='accept_challenge' then update community.participants set accepted=true where challenge=challenge_id and member=actor;
      else delete from community.participants where challenge=challenge_id and member=actor; end if;
      return '{}'::jsonb;
    end if;
    if not participant.accepted or closed or now()<challenge_row.starts_at or participant.score_ms is not null then
      raise sqlstate 'PT409' using message='A scored attempt is unavailable.';
    end if;
    if action='start_attempt' then
      if participant.attempt is not null then raise sqlstate 'PT409' using message='An attempt is already running.'; end if;
      new_id := gen_random_uuid();
      update community.participants set attempt=new_id,attempt_at=clock_timestamp() where challenge=challenge_id and member=actor;
      return jsonb_build_object('attempt',new_id);
    elsif action in ('cancel_attempt','finish_attempt') then
      if participant.attempt is null or participant.attempt is distinct from (data->>'attempt')::uuid then
         raise sqlstate 'PT409' using message='This attempt is no longer running.';
      end if;
      if action='finish_attempt' then
        score := (data->>'milliseconds')::integer;
        if score is null or score not between 1000 and 21600000 or
           score>extract(epoch from (clock_timestamp()-participant.attempt_at))*1000+1000 then
          raise sqlstate 'PT400' using message='Invalid attempt duration.';
        end if;
      end if;
      update community.participants set score_ms=score,attempt=null,attempt_at=null where challenge=challenge_id and member=actor;
      return '{}'::jsonb;
    end if;
  end if;
  raise sqlstate 'PT403' using message='You do not have access to this action.';
end;
$$;

revoke all on all functions in schema community from public, anon, authenticated;
grant usage on schema community to authenticated;
grant execute on function community.run(text,jsonb) to authenticated;
create function public.community_action(action text, data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select community.run(action,data) $$;
revoke all on function public.community_action(text,jsonb) from public, anon, authenticated;
grant execute on function public.community_action(text,jsonb) to authenticated;
