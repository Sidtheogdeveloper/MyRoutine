-- Collections are saved with each member's private synced template library.
-- Shared attribution uses server-resolved references and the original audience rules.
alter table community.shared_templates
  add column source_template uuid references community.shared_templates(id) on delete set null,
  add column adapted boolean not null default false;
create index community_shared_templates_source on community.shared_templates(source_template);

create function community.template_attribution(viewer uuid, template_id uuid) returns jsonb
language sql stable set search_path=pg_catalog as $$
  with recursive ancestry as (
    select t.id,t.sender,t.source_template,1 as depth
    from community.shared_templates t where t.id=template_id
    union all
    select parent.id,parent.sender,parent.source_template,a.depth+1
    from ancestry a join community.shared_templates parent on parent.id=a.source_template
    where a.depth<32
  ), original as (
    select * from ancestry order by depth desc limit 1
  )
  select case
    when not exists(select from ancestry where depth>1) then
      case when (select adapted from community.shared_templates where id=template_id)
        then jsonb_build_object('adapted',true) else null end
    when exists (
      select from original o
      join community.shared_templates t on t.id=o.id
      join community.profiles p on p.id=o.sender
      where community.visible_template(viewer,t) and not p.suspended
        and community.unblocked(viewer,p.id)
    ) then (
      select jsonb_build_object('adapted',true,'template',o.id,'handle',p.handle,'name',p.name)
      from original o join community.profiles p on p.id=o.sender
    )
    else jsonb_build_object('adapted',true)
  end
$$;

create function community.template_library_action(action text,data jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  viewer uuid := auth.uid();
  source community.shared_templates%rowtype;
  result jsonb;
  source_id uuid;
  result_id uuid;
  cursor uuid;
  depth integer := 0;
begin
  if action not in ('send_template','publish_template','open_template','feed','open_post','liked_posts','search_community','template_inbox') then
    return community.discovery_action(action,data);
  end if;

  if action in ('send_template','publish_template') then
    -- Let the existing sharing handler enforce verified account, suspension,
    -- recipient, audience, rate limits, and the sanitized prescription snapshot.
    if data->>'source_template' is not null then
      begin
        source_id := (data->>'source_template')::uuid;
      exception when invalid_text_representation then
        raise sqlstate 'PT400' using message='The source workout reference is invalid.';
      end;
      select * into source from community.shared_templates t
        where t.id=source_id and community.visible_template(viewer,t);
      if not found then
        raise sqlstate 'PT404' using message='The original shared workout is unavailable.';
      end if;
      -- Bounding the chain prevents deeply repeated adaptations from becoming
      -- unbounded work whenever a result or feed renders.
      cursor := source_id;
      while cursor is not null loop
        depth := depth+1;
        if depth>=32 then
          raise sqlstate 'PT400' using message='Save this workout as a new local template before sharing again.';
        end if;
        select t.source_template into cursor from community.shared_templates t where t.id=cursor;
      end loop;
    end if;
    result := community.discovery_action(action,data);
    result_id := (result->>'id')::uuid;
    if source_id is not null then
      update community.shared_templates set source_template=source_id,adapted=true where id=result_id and sender=viewer;
    end if;
    return result;
  end if;

  result := community.discovery_action(action,data);
  if action='open_template' then
    select * into source from community.shared_templates where id=(result->>'id')::uuid;
    return result || jsonb_build_object(
      'sender_handle',(select p.handle from community.profiles p where p.id=source.sender),
      'attribution',community.template_attribution(viewer,source.id)
    );
  elsif action in ('feed','open_post','liked_posts') then
    return result || jsonb_build_object('posts',coalesce((
      select jsonb_agg(
        case when item.value->'template' is not null and item.value->'template'<>'null'::jsonb
          then jsonb_set(item.value,'{template}',
            item.value->'template'||jsonb_build_object(
              'attribution',community.template_attribution(viewer,(item.value#>>'{template,id}')::uuid)
            ))
          else item.value end order by item.position)
      from jsonb_array_elements(result->'posts') with ordinality item(value,position)
    ),'[]'::jsonb));
  else
    return result || jsonb_build_object('templates',coalesce((
      select jsonb_agg(item.value||jsonb_build_object(
        'attribution',community.template_attribution(viewer,(item.value->>'id')::uuid)
      ) order by item.position)
      from jsonb_array_elements(result->'templates') with ordinality item(value,position)
    ),'[]'::jsonb));
  end if;
end;
$$;

revoke all on function community.template_attribution(uuid,uuid) from public,anon,authenticated;
revoke all on function community.template_library_action(text,jsonb) from public,anon,authenticated;
grant execute on function community.template_library_action(text,jsonb) to authenticated;
revoke execute on function community.discovery_action(text,jsonb) from authenticated;

create or replace function public.community_action(action text,data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select community.template_library_action(action,data) $$;

