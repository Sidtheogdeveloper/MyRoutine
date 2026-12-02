create table community.post_comments (
  id uuid primary key default gen_random_uuid(),
  post uuid not null references community.posts on delete cascade,
  author uuid not null references community.profiles on delete cascade,
  root uuid,
  reply_to uuid,
  body text check (body is null or char_length(body) between 1 and 1000),
  created_at timestamptz not null default clock_timestamp(),
  unique (post,id),
  foreign key (post,root) references community.post_comments(post,id) on delete cascade,
  foreign key (post,reply_to) references community.post_comments(post,id) on delete cascade,
  check ((root is null) = (reply_to is null))
);
create index post_comments_thread_page_idx on community.post_comments(post,root,created_at desc,id desc);
create index post_comments_author_rate_idx on community.post_comments(author,created_at desc);
create index post_comments_reply_to_idx on community.post_comments(post,reply_to);

create table community.thread_mutes (
  recipient uuid not null references community.profiles on delete cascade,
  post uuid not null references community.posts on delete cascade,
  primary key (recipient,post)
);
create index thread_mutes_post_idx on community.thread_mutes(post);

create table community.thread_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient uuid not null references community.profiles on delete cascade,
  comment uuid not null references community.post_comments on delete cascade,
  kind text not null check (kind in ('reply','mention')),
  created_at timestamptz not null default clock_timestamp(),
  read_at timestamptz,
  unique (recipient,comment)
);
create index thread_notifications_page_idx on community.thread_notifications(recipient,created_at desc,id desc);
create index thread_notifications_unread_idx on community.thread_notifications(recipient) where read_at is null;
create index thread_notifications_comment_idx on community.thread_notifications(comment);

create table community.comment_reports (
  id uuid primary key default gen_random_uuid(),
  comment uuid not null references community.post_comments on delete cascade,
  reporter uuid not null references community.profiles on delete cascade,
  reason text not null check (char_length(reason) between 3 and 300),
  created_at timestamptz not null default clock_timestamp(),
  resolved_at timestamptz,
  unique (comment,reporter)
);
create index comment_reports_moderation_idx on community.comment_reports(created_at,id) where resolved_at is null;
create index comment_reports_reporter_idx on community.comment_reports(reporter);

alter table community.post_comments enable row level security;
alter table community.thread_mutes enable row level security;
alter table community.thread_notifications enable row level security;
alter table community.comment_reports enable row level security;
revoke all on community.post_comments,community.thread_mutes,community.thread_notifications,community.comment_reports from public,anon,authenticated;

-- The caller has already checked post visibility before reading a comment.
create function community.can_read_thread_comment(viewer uuid, item community.post_comments) returns boolean
language sql stable set search_path=pg_catalog as $$
  select community.unblocked(viewer,item.author)
    and (item.root is null or exists (
      select from community.post_comments root_item
      where root_item.id=item.root and community.unblocked(viewer,root_item.author)
    ));
$$;

create function community.thread_comment_data(viewer uuid, item community.post_comments) returns jsonb
language sql stable set search_path=pg_catalog as $$
  select jsonb_build_object(
    'id',item.id,'root',item.root,'body',item.body,'created_at',item.created_at,
    'name',case when item.body is not null then p.name end,
    'handle',case when item.body is not null then p.handle end,
    'own',item.author=viewer,
    'reply_to_handle',(
      select reply_author.handle
      from community.post_comments target join community.profiles reply_author on reply_author.id=target.author
      where target.id=item.reply_to and target.body is not null and community.unblocked(viewer,target.author)
    ),
    'reply_count',case when item.root is null then (
      select count(*) from community.post_comments reply
      where reply.post=item.post and reply.root=item.id and reply.body is not null
        and community.unblocked(viewer,reply.author)
    ) else 0 end
  )
  from community.profiles p where p.id=item.author;
$$;

create function community.thread_action(action text, data jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  viewer uuid := auth.uid();
  post_item community.posts%rowtype;
  item community.post_comments%rowtype;
  target community.post_comments%rowtype;
  post_id uuid;
  root_id uuid;
  focus_id uuid;
  notification_id uuid;
  cursor_at timestamptz;
  cursor_id uuid;
  body_text text;
  is_muted boolean;
  result jsonb;
begin
  if viewer is null or auth.jwt()->>'role' is distinct from 'authenticated' or not exists (
    select from auth.users u join auth.sessions s on s.user_id=u.id
    where u.id=viewer and s.id::text=auth.jwt()->>'session_id'
      and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until<=now())
  ) then raise sqlstate 'PT403' using message='A verified MyRoutine account is required.'; end if;

  if action in ('thread_reports','thread_resolve') then
    if not exists(select from community.reviewers where id=viewer) then
      raise sqlstate 'PT403' using message='This action is only available to reviewers.';
    end if;
    if action='thread_reports' then
      return jsonb_build_object('reports',coalesce((
        select jsonb_agg(to_jsonb(entry) order by entry.created_at,entry.id)
        from (
          select r.id,r.reason,r.created_at,c.id as comment,c.body,p.handle
          from community.comment_reports r join community.post_comments c on c.id=r.comment
          join community.profiles p on p.id=c.author
          where r.resolved_at is null and c.body is not null
          order by r.created_at,r.id limit 50
        ) entry
      ),'[]'));
    end if;
    if data->>'decision' is null or data->>'decision' not in ('dismiss','remove') then
      raise sqlstate 'PT400' using message='Choose how to resolve the report.';
    end if;
    select r.comment into focus_id from community.comment_reports r
      where r.id=(data->>'report')::uuid and r.resolved_at is null;
    if not found then raise sqlstate 'PT404' using message='Report not found.'; end if;
    if data->>'decision'='remove' then
      update community.post_comments set body=null where id=focus_id;
      update community.comment_reports set resolved_at=clock_timestamp() where comment=focus_id and resolved_at is null;
    else
      update community.comment_reports set resolved_at=clock_timestamp() where id=(data->>'report')::uuid;
    end if;
    return '{}'::jsonb;
  end if;

  if not exists(select from community.profiles where id=viewer and not suspended) then
    raise sqlstate 'PT403' using message='An active community profile is required.';
  end if;

  cursor_at := nullif(data->>'before_at','')::timestamptz;
  cursor_id := nullif(data->>'before_id','')::uuid;
  if (cursor_at is null)<>(cursor_id is null) then
    raise sqlstate 'PT400' using message='Invalid page cursor.';
  end if;
  if action in ('thread_notifications','thread_notification_read') then
    notification_id := nullif(data->>'notification','')::uuid;
    select coalesce(jsonb_agg(to_jsonb(entry) order by entry.created_at desc,entry.id desc),'[]') into result from (
      select n.id,n.kind,n.created_at,n.read_at,c.id as comment,c.root,
        left(c.body,180) as preview,profile.name,profile.handle,
        p.id as post,left(p.caption,200) as caption
      from community.thread_notifications n join community.post_comments c on c.id=n.comment
      join community.posts p on p.id=c.post
      join community.profiles profile on profile.id=c.author
      where n.recipient=viewer and c.body is not null
        and community.can_read_post(viewer,p) and community.can_read_thread_comment(viewer,c)
        and case when action='thread_notifications' then
          cursor_at is null or (n.created_at,n.id)<(cursor_at,cursor_id)
        else n.id=notification_id end
      order by n.created_at desc,n.id desc limit 30
    ) entry;
    if action='thread_notifications' then
      return jsonb_build_object('notifications',result);
    end if;
    if jsonb_array_length(result)=0 then
      raise sqlstate 'PT404' using message='This notification is no longer available.';
    end if;
    update community.thread_notifications
      set read_at=coalesce(read_at,clock_timestamp()) where id=notification_id and recipient=viewer;
    return jsonb_build_object('notification',result->0);
  end if;

  post_id := nullif(data->>'post','')::uuid;
  select p.* into post_item from community.posts p where p.id=post_id and community.can_read_post(viewer,p);
  if not found then raise sqlstate 'PT404' using message='Post not found.'; end if;

  if action='thread_list' then
    root_id := nullif(data->>'root','')::uuid;
    if root_id is not null and not exists (
      select from community.post_comments root_item
      where root_item.id=root_id and root_item.post=post_id and root_item.root is null
        and community.can_read_thread_comment(viewer,root_item)
    ) then raise sqlstate 'PT404' using message='Comment not found.'; end if;
    focus_id := nullif(data->>'focus','')::uuid;
    select exists(select from community.thread_mutes where recipient=viewer and post=post_id) into is_muted;
    return jsonb_build_object('muted',is_muted,'focus',(
      select community.thread_comment_data(viewer,c) from community.post_comments c
      where c.id=focus_id and c.post=post_id and c.body is not null
        and community.can_read_thread_comment(viewer,c)
    ),'comments',coalesce((
      select jsonb_agg(community.thread_comment_data(viewer,entry.item)
        order by (entry.item).created_at desc,(entry.item).id desc)
      from (
        select c as item from community.post_comments c
        where c.post=post_id and c.root is not distinct from root_id
          and (cursor_at is null or (c.created_at,c.id)<(cursor_at,cursor_id))
          and community.can_read_thread_comment(viewer,c)
          and (c.body is not null or exists (
            select from community.post_comments reply
            where reply.post=post_id and reply.root=c.id and reply.body is not null
              and community.unblocked(viewer,reply.author)
          ))
        order by c.created_at desc,c.id desc limit 30
      ) entry
    ),'[]'));
  elsif action='thread_mute' then
    if jsonb_typeof(data->'muted') is distinct from 'boolean' then
      raise sqlstate 'PT400' using message='Choose whether to mute this thread.';
    end if;
    is_muted := (data->>'muted')::boolean;
    if is_muted then
      insert into community.thread_mutes values(viewer,post_id) on conflict do nothing;
    else
      delete from community.thread_mutes where recipient=viewer and post=post_id;
    end if;
    return jsonb_build_object('muted',is_muted);
  elsif action='thread_add' then
    body_text := btrim(data->>'body',E' \t\n\r');
    if body_text is null or char_length(body_text) not between 1 and 1000 then
      raise sqlstate 'PT400' using message='Enter a comment of 1 to 1000 characters.';
    end if;
    focus_id := nullif(data->>'reply_to','')::uuid;
    if focus_id is not null then
      select c.* into target from community.post_comments c
      where c.id=focus_id and c.post=post_id and c.body is not null
        and community.can_read_thread_comment(viewer,c) for share;
      if not found then raise sqlstate 'PT404' using message='Comment not found.'; end if;
      root_id := coalesce(target.root,target.id);
    end if;
    perform from community.profiles where id=viewer for no key update;
    if exists (
      select from community.post_comments c
      where c.author=viewer and c.created_at>clock_timestamp()-interval '1 minute' offset 11
    ) then raise sqlstate 'PT429' using message='Please wait before commenting again.'; end if;
    insert into community.post_comments(post,author,root,reply_to,body)
      values(post_id,viewer,root_id,focus_id,body_text) returning * into item;
    insert into community.thread_notifications(recipient,comment,kind)
      select r.id,item.id,case when r.id=target.author then 'reply' else 'mention' end
      from community.profiles r
      where r.id<>viewer and (
        r.id=target.author or r.handle in (
          select distinct lower(matches.parts[2]) from regexp_matches(
            body_text,'(^|[^a-zA-Z0-9_@])@([a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])','g'
          ) matches(parts) order by lower(matches.parts[2]) limit 8
        )
      )
      and community.can_read_post(r.id,post_item)
      and community.can_read_thread_comment(r.id,item)
      and not exists(select from community.thread_mutes m where m.recipient=r.id and m.post=post_id);
    return jsonb_build_object('comment',community.thread_comment_data(viewer,item));
  elsif action in ('thread_delete','thread_report') then
    focus_id := nullif(data->>'comment','')::uuid;
    select c.* into item from community.post_comments c
      where c.id=focus_id and c.post=post_id and c.body is not null
        and community.can_read_thread_comment(viewer,c);
    if not found then raise sqlstate 'PT404' using message='Comment not found.'; end if;
    if action='thread_delete' then
      if item.author<>viewer then raise sqlstate 'PT403' using message='You can only delete your own comments.'; end if;
      update community.post_comments set body=null where id=focus_id;
    else
      if item.author=viewer then raise sqlstate 'PT400' using message='Choose another comment to report.'; end if;
      body_text := btrim(data->>'reason');
      if body_text is null or char_length(body_text) not between 3 and 300 then
        raise sqlstate 'PT400' using message='Enter a reason of 3 to 300 characters.';
      end if;
      insert into community.comment_reports(comment,reporter,reason)
        values(focus_id,viewer,body_text) on conflict (comment,reporter) do nothing;
    end if;
    return '{}'::jsonb;
  end if;
  raise sqlstate 'PT400' using message='Unknown thread action.';
end;
$$;

revoke all on function community.can_read_thread_comment(uuid,community.post_comments) from public,anon,authenticated;
revoke all on function community.thread_comment_data(uuid,community.post_comments) from public,anon,authenticated;
revoke all on function community.thread_action(text,jsonb) from public,anon,authenticated;
grant execute on function community.thread_action(text,jsonb) to authenticated;

create function public.community_thread_action(action text,data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select community.thread_action(action,data);
$$;
revoke all on function public.community_thread_action(text,jsonb) from public,anon,authenticated;
grant execute on function public.community_thread_action(text,jsonb) to authenticated;
