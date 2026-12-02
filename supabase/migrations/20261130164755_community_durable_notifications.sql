-- Private durable inbox. Legacy gym notifications and comment-thread RPCs stay intact.
create table community.post_alert_preferences (
  recipient uuid not null references community.profiles on delete cascade,
  author uuid not null references community.profiles on delete cascade,
  enabled boolean not null default false,
  primary key(recipient,author), check(recipient<>author)
);
create index community_post_alert_authors on community.post_alert_preferences(author,recipient) where enabled;

create table community.inbox_notifications (
  id bigint generated always as identity primary key,
  recipient uuid not null references community.profiles on delete cascade,
  actor uuid not null references community.profiles on delete cascade,
  kind text not null check(kind in ('routine_share','follow_request','new_post')),
  target uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  read_at timestamptz,
  unique(recipient,kind,target), check(recipient<>actor)
);
create index community_inbox_page on community.inbox_notifications(recipient,id desc);
create index community_inbox_unread on community.inbox_notifications(recipient,id desc) where read_at is null;

create table community.notification_devices (
  id bigint generated always as identity primary key,
  token text not null unique check(length(token) between 20 and 4096),
  recipient uuid not null references community.profiles on delete cascade,
  session_id uuid not null references auth.sessions on delete cascade,
  expires_at timestamptz not null default now()+interval '30 days',
  updated_at timestamptz not null default clock_timestamp()
);
create index community_notification_devices_recipient on community.notification_devices(recipient);
create table community.notification_deliveries (
  id bigint generated always as identity primary key,
  notification_id bigint not null references community.inbox_notifications on delete cascade,
  device_id bigint not null references community.notification_devices on delete cascade,
  -- Bind to the exact registration, even if an FCM token changes account later.
  recipient uuid not null references community.profiles on delete cascade,
  session_id uuid not null references auth.sessions on delete cascade,
  status text not null default 'pending' check(status in ('pending','sending','sent','failed','suppressed')),
  attempts integer not null default 0,
  available_at timestamptz not null default clock_timestamp(),
  claim uuid,
  lease_until timestamptz,
  unique(notification_id,device_id)
);
create index community_notification_deliveries_due on community.notification_deliveries(available_at,id)
  where status in ('pending','sending');
alter table community.post_alert_preferences enable row level security;
alter table community.inbox_notifications enable row level security;
alter table community.notification_devices enable row level security;
alter table community.notification_deliveries enable row level security;
revoke all on community.post_alert_preferences,community.inbox_notifications,
  community.notification_devices,community.notification_deliveries from public,anon,authenticated;

create function community.notification_session_valid() returns boolean
language sql stable security definer set search_path=pg_catalog as $$
  select auth.uid() is not null and auth.jwt()->>'role'='authenticated' and exists (
    select from auth.users u join auth.sessions s on s.user_id=u.id
    where u.id=auth.uid() and s.id::text=auth.jwt()->>'session_id'
      and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until<=now())
  )
$$;

create function community.notification_visible(viewer uuid,n community.inbox_notifications) returns boolean
language sql stable set search_path=pg_catalog as $$
  select viewer=n.recipient and community.unblocked(viewer,n.actor)
    and exists(select from community.profiles where id=viewer and not suspended)
    and exists(select from auth.users where id=n.actor and email_confirmed_at is not null
      and not coalesce(is_anonymous,false) and (banned_until is null or banned_until<=now()))
    and case n.kind
      when 'routine_share' then exists (
        select from community.shared_templates t where t.id=n.target and t.recipient=viewer
          and t.sender=n.actor and community.visible_template(viewer,t)
      )
      when 'follow_request' then exists (
        select from community.follows f where f.followee=viewer and f.follower=n.actor
          and n.target=n.actor and not f.accepted
      )
      when 'new_post' then exists (
        select from community.posts p join community.post_alert_preferences pref
          on pref.author=p.author and pref.recipient=viewer and pref.enabled
        where p.id=n.target and p.author=n.actor and community.can_read_post(viewer,p)
          and exists(select from community.follows f
            where f.follower=viewer and f.followee=p.author and f.accepted)
          and not exists(select from community.thread_mutes m where m.recipient=viewer and m.post=p.id)
      ) else false end
$$;

create function community.notification_data(n community.inbox_notifications) returns jsonb
language sql stable set search_path=pg_catalog as $$
  select jsonb_build_object('id',n.id::text,'kind',n.kind,'target',n.target,
    'actor',jsonb_build_object('id',p.id,'handle',p.handle,'name',p.name),
    'body',case n.kind when 'routine_share' then p.name||' shared a routine with you.'
      when 'follow_request' then p.name||' requested to follow you.'
      when 'new_post' then p.name||' shared a new post.' end,
    'at',n.created_at,'read_at',n.read_at)
  from community.profiles p where p.id=n.actor
$$;

create function community.follow_relationship(viewer uuid,subject uuid,requested_handle text default null)
returns jsonb language sql stable set search_path=pg_catalog as $$
  select jsonb_build_object('following',outgoing.accepted,'follows_you',coalesce(incoming.accepted,false),
    'private',p.private)
  from community.profiles p
  left join community.follows outgoing on outgoing.follower=viewer and outgoing.followee=p.id
  left join community.follows incoming on incoming.follower=p.id and incoming.followee=viewer
  where p.id=subject and p.id<>viewer and community.unblocked(viewer,p.id)
    and (not p.private or outgoing.accepted is not null or incoming.accepted
      or p.handle=lower(btrim(requested_handle)))
$$;

create function community.notify_social_event() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_table_name='shared_templates' then
    if new.recipient is not null and community.can_receive_template(new.sender,new.recipient) then
      insert into community.inbox_notifications(recipient,actor,kind,target)
        values(new.recipient,new.sender,'routine_share',new.id) on conflict do nothing;
    end if;
  elsif tg_table_name='follows' then
    if not new.accepted and community.unblocked(new.follower,new.followee) then
      -- A declined/cancelled request can be sent again later. Give that new
      -- event its own id and delivery claims, rather than reviving old pushes.
      delete from community.inbox_notifications where recipient=new.followee
        and actor=new.follower and kind='follow_request' and target=new.follower;
      insert into community.inbox_notifications(recipient,actor,kind,target)
        values(new.followee,new.follower,'follow_request',new.follower);
    end if;
  elsif tg_table_name='posts' then
    insert into community.inbox_notifications(recipient,actor,kind,target)
      select pref.recipient,new.author,'new_post',new.id
      from community.post_alert_preferences pref where pref.author=new.author and pref.enabled
        and community.unblocked(pref.recipient,new.author) and community.can_read_post(pref.recipient,new)
        and exists(select from community.follows f
          where f.follower=pref.recipient and f.followee=new.author and f.accepted)
      on conflict do nothing;
  end if;
  return new;
end;
$$;
create trigger community_template_notification after insert on community.shared_templates
  for each row execute function community.notify_social_event();
create trigger community_follow_notification after insert on community.follows
  for each row execute function community.notify_social_event();
create trigger community_post_notification after insert on community.posts
  for each row execute function community.notify_social_event();

create function community.queue_notification_delivery() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_op='INSERT' and community.notification_visible(new.recipient,new) then
    insert into community.notification_deliveries(notification_id,device_id,recipient,session_id)
      select new.id,d.id,d.recipient,d.session_id from community.notification_devices d
      join auth.sessions s on s.id=d.session_id and s.user_id=d.recipient
      where d.recipient=new.recipient and d.expires_at>now()
    on conflict do nothing;
  end if;
  -- Broadcast is an invalidation only; clients refetch through the guarded RPC.
  -- Native PostgreSQL test environments need not install the Realtime service.
  if to_regprocedure('realtime.send(jsonb,text,text,boolean)') is not null then
    begin
      execute 'select realtime.send($1,$2,$3,$4)'
        using '{}'::jsonb,'notification_changed','community-notifications:'||new.recipient::text,true;
    exception when others then
      raise warning 'Notification saved; realtime invalidation was unavailable.';
    end;
  end if;
  return new;
end;
$$;
create trigger community_notification_delivery after insert or update of read_at on community.inbox_notifications
  for each row execute function community.queue_notification_delivery();

create function community.notification_action(action text,data jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  viewer uuid := auth.uid();
  member_id uuid;
  notification_id bigint;
  cursor_id bigint;
  item community.inbox_notifications%rowtype;
  result jsonb;
  enabled boolean;
  delivery_scheduled boolean := false;
  device_token text;
begin
  if action not in ('state','notification_list','notification_read','post_alert_preference',
      'set_post_alert_preference','notification_register_device','notification_unregister_device',
      'follow_status','follow','unfollow','feed','open_post','liked_posts') then
    return community.recipient_action(action,data);
  end if;
  if not coalesce(community.notification_session_valid(),false) then
    raise sqlstate 'PT403' using message='A verified MyRoutine account is required.';
  end if;
  if action='state' then
    result:=community.recipient_action(action,data);
    return result||jsonb_build_object('notification_unread_count',(
      select count(*) from community.inbox_notifications n where n.recipient=viewer
        and n.read_at is null and community.notification_visible(viewer,n)
    ));
  end if;
  if not exists(select from community.profiles where id=viewer and not suspended) then
    raise sqlstate 'PT403' using message='An active community profile is required.';
  end if;
  if action in ('feed','open_post','liked_posts') then
    result:=community.recipient_action(action,data);
    return result||jsonb_build_object('posts',coalesce((
      select jsonb_agg(entry.post||jsonb_build_object('relationship',
        community.follow_relationship(viewer,(entry.post->>'author')::uuid,entry.post->>'handle'))
        order by entry.position)
      from jsonb_array_elements(result->'posts') with ordinality as entry(post,position)
    ),'[]'));
  elsif action in ('follow_status','follow','unfollow') then
    begin member_id:=(data->>'member')::uuid;
    exception when invalid_text_representation then
      raise sqlstate 'PT400' using message='Choose a person.'; end;
    if action in ('follow','unfollow') then
      perform community.recipient_action(action,data);
      if action='unfollow' then
        delete from community.post_alert_preferences where recipient=viewer and author=member_id;
      end if;
    end if;
    return jsonb_build_object('relationship',community.follow_relationship(viewer,member_id,data->>'handle'));
  elsif action='notification_list' then
    begin cursor_id:=nullif(data->>'before','')::bigint;
    exception when invalid_text_representation or numeric_value_out_of_range then
      raise sqlstate 'PT400' using message='Invalid notification page.'; end;
    return jsonb_build_object('notifications',coalesce((
      select jsonb_agg(community.notification_data(n) order by n.id desc) from (
        select n.* from community.inbox_notifications n where n.recipient=viewer
          and (cursor_id is null or n.id<cursor_id) and community.notification_visible(viewer,n)
        order by n.id desc limit 50
      ) n
    ),'[]'::jsonb),'unread_count',(
      select count(*) from community.inbox_notifications n where n.recipient=viewer
        and n.read_at is null and community.notification_visible(viewer,n)
    ));
  elsif action='notification_read' then
    begin notification_id:=(data->>'id')::bigint;
    exception when invalid_text_representation or numeric_value_out_of_range then
      raise sqlstate 'PT400' using message='Invalid notification.'; end;
    select * into item from community.inbox_notifications n where n.id=notification_id
      and n.recipient=viewer and community.notification_visible(viewer,n) for update;
    if not found then raise sqlstate 'PT404' using message='This notification is no longer available.'; end if;
    update community.inbox_notifications set read_at=coalesce(read_at,clock_timestamp())
      where id=item.id returning * into item;
    return jsonb_build_object('notification',community.notification_data(item));
  elsif action in ('post_alert_preference','set_post_alert_preference') then
    begin member_id:=(data->>'member')::uuid;
    exception when invalid_text_representation then
      raise sqlstate 'PT400' using message='Choose a person.'; end;
    if not exists(select from community.follows f where f.follower=viewer and f.followee=member_id
      and f.accepted and community.unblocked(viewer,member_id)) then
      if action='post_alert_preference' then
        return '{"enabled":false,"eligible":false}'::jsonb;
      end if;
      raise sqlstate 'PT403' using message='Follow this account before turning on post alerts.';
    end if;
    if action='set_post_alert_preference' then
      if jsonb_typeof(data->'enabled') is distinct from 'boolean' then
        raise sqlstate 'PT400' using message='Choose whether post alerts are enabled.'; end if;
      insert into community.post_alert_preferences(recipient,author,enabled)
        values(viewer,member_id,(data->>'enabled')::boolean)
        on conflict(recipient,author) do update set enabled=excluded.enabled;
    end if;
    select coalesce((select p.enabled from community.post_alert_preferences p
      where p.recipient=viewer and p.author=member_id),false) into enabled;
    return jsonb_build_object('enabled',enabled,'eligible',true);
  end if;
  device_token:=data->>'token';
  if device_token is null or length(device_token) not between 20 and 4096
    or device_token !~ '^[A-Za-z0-9:_-]+$' then
    raise sqlstate 'PT400' using message='The device notification token is invalid.'; end if;
  if action='notification_unregister_device' then
    delete from community.notification_devices where token=device_token
      and recipient=viewer and session_id::text=auth.jwt()->>'session_id';
  else
    -- Removing an old registration also removes its delivery claims, fencing
    -- retries when the same physical device signs into another account/session.
    delete from community.notification_devices where token=device_token and
      (recipient<>viewer or session_id::text<>auth.jwt()->>'session_id');
    insert into community.notification_devices(token,recipient,session_id)
      values(device_token,viewer,(auth.jwt()->>'session_id')::uuid)
      on conflict(token) do update set expires_at=now()+interval '30 days',updated_at=clock_timestamp();
    if to_regclass('cron.job') is not null then
      execute 'select exists (select from cron.job where jobname=$1 and active)'
        into delivery_scheduled using 'community-push';
    end if;
    return jsonb_build_object('delivery_scheduled',delivery_scheduled);
  end if;
  return '{}'::jsonb;
end;
$$;

create function public.community_notification_push_batch(batch_size integer default 50) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  job record;
  rows jsonb := '[]';
  claim_id uuid;
begin
  for job in
    select d.*,n as notification,dev.token,dev.expires_at,dev.recipient as device_recipient,
      dev.session_id as device_session
    from community.notification_deliveries d
    join community.inbox_notifications n on n.id=d.notification_id
    join community.notification_devices dev on dev.id=d.device_id
    where d.status in ('pending','sending') and d.available_at<=clock_timestamp()
      and (d.lease_until is null or d.lease_until<=clock_timestamp())
    order by d.available_at,d.id for update of d skip locked limit least(greatest(coalesce(batch_size,50),1),100)
  loop
    if job.attempts>=5 or job.expires_at<=now() or job.device_recipient<>job.recipient
      or job.device_session<>job.session_id or (job.notification).read_at is not null
      or not community.notification_visible(job.recipient,job.notification)
      or not exists(select from auth.sessions s join auth.users u on u.id=s.user_id
        where s.id=job.session_id and s.user_id=job.recipient and u.email_confirmed_at is not null
          and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())) then
      update community.notification_deliveries set status='suppressed',claim=null,lease_until=null where id=job.id;
      continue;
    end if;
    claim_id:=gen_random_uuid();
    update community.notification_deliveries set status='sending',claim=claim_id,
      lease_until=clock_timestamp()+interval '2 minutes',attempts=attempts+1 where id=job.id;
    rows:=rows||jsonb_build_array(jsonb_build_object('id',job.id::text,'claim',claim_id,'token',job.token,
      'notification_id',job.notification_id::text,'kind',(job.notification).kind));
  end loop;
  return rows;
end;
$$;

create function public.community_notification_push_finish(delivery_id bigint,claim_id uuid,outcome text) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare job community.notification_deliveries%rowtype;
begin
  if outcome not in ('sent','retry','invalid','failed') or outcome is null then
    raise sqlstate 'PT400' using message='Invalid delivery outcome.'; end if;
  select * into job from community.notification_deliveries d where d.id=delivery_id
    and d.claim=claim_id and d.status='sending' and d.lease_until>clock_timestamp() for update;
  if not found then return '{"updated":false}'::jsonb; end if;
  if outcome='invalid' then
    delete from community.notification_devices where id=job.device_id
      and recipient=job.recipient and session_id=job.session_id;
  else
    update community.notification_deliveries set status=case
      when outcome='sent' then 'sent' when outcome='retry' and attempts<5 then 'pending' else 'failed' end,
      available_at=clock_timestamp()+make_interval(secs=>least(3600,30*power(2,attempts-1)::integer)),
      claim=null,lease_until=null where id=job.id;
  end if;
  return '{"updated":true}'::jsonb;
end;
$$;

revoke all on function community.notification_session_valid(),community.notification_visible(uuid,community.inbox_notifications),
  community.follow_relationship(uuid,uuid,text),
  community.notification_data(community.inbox_notifications),community.notify_social_event(),
  community.queue_notification_delivery(),community.notification_action(text,jsonb) from public,anon,authenticated;
grant execute on function community.notification_session_valid(),community.notification_action(text,jsonb) to authenticated;
revoke execute on function community.recipient_action(text,jsonb) from authenticated;
revoke all on function public.community_notification_push_batch(integer),
  public.community_notification_push_finish(bigint,uuid,text) from public,anon,authenticated;
grant execute on function public.community_notification_push_batch(integer),
  public.community_notification_push_finish(bigint,uuid,text) to service_role;
create or replace function public.community_action(action text,data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select community.notification_action(action,data) $$;

do $$
begin
  if to_regclass('realtime.messages') is not null and to_regprocedure('realtime.topic()') is not null then
    execute $policy$create policy community_notification_broadcast_read on realtime.messages
      for select to authenticated using (
        extension='broadcast' and topic=(select realtime.topic())
        and (select community.notification_session_valid())
        and (select realtime.topic())='community-notifications:'||(select auth.uid())::text
      )$policy$;
  end if;
end;
$$;
