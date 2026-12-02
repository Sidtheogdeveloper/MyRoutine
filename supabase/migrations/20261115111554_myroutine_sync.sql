-- Firebase ID tokens are verified by Supabase's third-party auth integration.
-- Keep account data and privileged functions outside the exposed Data API schema.
create schema myroutine_sync;
revoke all on schema myroutine_sync from public, anon, authenticated;

create table myroutine_sync.accounts (
    uid text primary key,
    last_seq bigint not null default 0,
    deleted boolean not null default false,
    upload_day date,
    uploaded_bytes bigint not null default 0
);
create table myroutine_sync.records (
    uid text not null references myroutine_sync.accounts(uid),
    id text not null,
    version text,
    parts integer not null,
    length integer not null,
    seq bigint not null,
    primary key (uid, id),
    unique (uid, seq)
);
create table myroutine_sync.chunks (
    uid text not null references myroutine_sync.accounts(uid),
    id text not null,
    version text not null,
    part integer not null,
    bytes bytea not null,
    staged_at timestamptz not null default now(),
    primary key (uid, id, version, part)
);
alter table myroutine_sync.accounts enable row level security;
alter table myroutine_sync.records enable row level security;
alter table myroutine_sync.chunks enable row level security;
revoke all on all tables in schema myroutine_sync from public, anon, authenticated;

create function myroutine_sync.sync(action text, payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $sync$
declare
    claims jsonb := auth.jwt();
    caller text := claims->>'sub';
    record_id text := payload->>'id';
    requested_version text := payload->>'version';
    base_version text := payload->>'base';
    account myroutine_sync.accounts%rowtype;
    current_record myroutine_sync.records%rowtype;
    packet bytea;
    stored_packet bytea;
    packet_index integer;
    part_count integer;
    actual_count integer;
    record_length integer;
    next_seq bigint;
    upload_date date := (now() at time zone 'UTC')::date;
begin
    -- Firebase tokens without a role reach PostgREST as anon. A publishable
    -- key alone carries none of the signed claims required here.
    if claims->>'iss' is distinct from 'https://securetoken.google.com/myroutine-25744'
        or claims->>'aud' is distinct from 'myroutine-25744'
        or claims->'email_verified' is distinct from 'true'::jsonb
        or coalesce(claims->>'exp', '') !~ '^[0-9]{1,12}$'
        or length(coalesce(caller, '')) not between 1 and 128
        or caller is distinct from payload->>'expectedUid'
    then
        raise sqlstate 'PT403' using message = 'A verified Firebase account is required.';
    end if;
    if (claims->>'exp')::bigint <= extract(epoch from now()) then
        raise sqlstate 'PT401' using message = 'The Firebase session expired.';
    end if;

    if action = 'catalog' then
        if coalesce(payload->>'after', '') !~ '^[0-9]{1,18}$' then
            raise invalid_parameter_value using message = 'Invalid sync cursor.';
        end if;
        return jsonb_build_object('records', coalesce((
            select jsonb_agg(to_jsonb(page) order by page.seq)
            from (
                select r.id, r.version, r.parts, r.seq, r.length
                from myroutine_sync.records r
                where r.uid = caller and r.seq > (payload->>'after')::bigint
                order by r.seq
                limit 100
            ) page
        ), '[]'::jsonb));
    end if;

    if action <> 'delete' and coalesce(record_id, '') !~
        '^(workout|routine|template|bodyweight|water|unlock|claim|setting):[a-zA-Z0-9_.:-]{1,130}$'
    then
        raise invalid_parameter_value using message = 'Invalid sync record ID.';
    end if;
    if action in ('read', 'stage') then
        if coalesce(requested_version, '') !~ '^[a-f0-9]{64}$'
            or coalesce(payload->>'part', '') !~ '^[0-9]{1,3}$'
        then
            raise invalid_parameter_value using message = 'Invalid chunk reference.';
        end if;
        packet_index := (payload->>'part')::integer;
        if packet_index >= 140 then
            raise invalid_parameter_value using message = 'Invalid chunk index.';
        end if;
    end if;

    if action = 'read' then
        select c.bytes into packet
        from myroutine_sync.chunks c
        join myroutine_sync.records r using (uid, id, version)
        where c.uid = caller and c.id = record_id
            and c.version = requested_version and c.part = packet_index
            and c.part < r.parts;
        if not found then
            raise sqlstate 'PT404' using message = 'Sync record version no longer exists.';
        end if;
        return jsonb_build_object('chunk', replace(encode(packet, 'base64'), chr(10), ''));
    end if;

    if action = 'delete' then
        if coalesce(claims->>'auth_time', '') !~ '^[0-9]{1,12}$' then
            raise sqlstate 'PT401' using message = 'Sign in again to delete your account.';
        end if;
        if (claims->>'auth_time')::bigint < extract(epoch from now()) - 300 then
            raise sqlstate 'PT401' using message = 'Sign in again to delete your account.';
        end if;
    elsif action not in ('stage', 'commit') then
        raise invalid_parameter_value using message = 'Invalid sync operation.';
    end if;

    insert into myroutine_sync.accounts(uid) values (caller) on conflict do nothing;
    select a.* into strict account
    from myroutine_sync.accounts a where a.uid = caller for update;

    if action = 'delete' then
        -- A token issued before Firebase deletes the UID cannot repopulate it.
        update myroutine_sync.accounts set deleted = true, last_seq = 0,
            upload_day = null, uploaded_bytes = 0 where uid = caller;
        delete from myroutine_sync.chunks where uid = caller;
        delete from myroutine_sync.records where uid = caller;
        return jsonb_build_object('deleted', true);
    end if;
    if account.deleted then
        raise sqlstate 'PT403' using message = 'This cloud account has been deleted.';
    end if;

    if action = 'stage' then
        if jsonb_typeof(payload->'chunk') is distinct from 'string'
            or length(payload->>'chunk') not between 4 and 240000
            or (payload->>'chunk') !~ '^[A-Za-z0-9+/]+={0,2}$'
        then
            raise invalid_parameter_value using message = 'Invalid sync chunk.';
        end if;
        packet := decode(payload->>'chunk', 'base64');
        select c.bytes into stored_packet from myroutine_sync.chunks c
        where c.uid = caller and c.id = record_id
            and c.version = requested_version and c.part = packet_index;
        if found then
            if stored_packet <> packet then
                raise sqlstate 'PT409' using message = 'Chunk contents changed unexpectedly.';
            end if;
            return jsonb_build_object('staged', true);
        end if;

        -- Bound staging as well as committed data. Reclaim abandoned uploads.
        if account.upload_day is distinct from upload_date then
            delete from myroutine_sync.chunks c
            where c.uid = caller and c.staged_at < now() - interval '1 day'
                and not exists (
                    select 1 from myroutine_sync.records r
                    where r.uid = c.uid and r.id = c.id and r.version = c.version
                );
            account.uploaded_bytes := 0;
        end if;
        if account.uploaded_bytes + length(packet) > 64 * 1024 * 1024 or
            (select coalesce(sum(length(c.bytes)), 0) from myroutine_sync.chunks c
             where c.uid = caller) + length(packet) > 96 * 1024 * 1024
        then
            raise sqlstate 'PT429' using message = 'Cloud sync storage or daily upload limit reached.';
        end if;
        insert into myroutine_sync.chunks(uid, id, version, part, bytes)
        values (caller, record_id, requested_version, packet_index, packet);
        update myroutine_sync.accounts set upload_day = upload_date,
            uploaded_bytes = account.uploaded_bytes + length(packet) where uid = caller;
        return jsonb_build_object('staged', true);
    end if;

    if not (payload ? 'version' and payload ? 'base')
        or (requested_version is not null and requested_version !~ '^[a-f0-9]{64}$')
        or (base_version is not null and base_version !~ '^[a-f0-9]{64}$')
        or coalesce(payload->>'parts', '') !~ '^[0-9]{1,3}$'
    then
        raise invalid_parameter_value using message = 'Invalid sync version.';
    end if;
    part_count := (payload->>'parts')::integer;
    if part_count > 140 or ((requested_version is null) <> (part_count = 0)) then
        raise invalid_parameter_value using message = 'Invalid sync part count.';
    end if;
    select r.* into current_record from myroutine_sync.records r
    where r.uid = caller and r.id = record_id;
    if current_record.version is not distinct from requested_version then
        return jsonb_build_object('committed', true);
    end if;
    if current_record.version is distinct from base_version then
        return jsonb_build_object(
            'conflict', case when current_record.id is not null
            then to_jsonb(current_record) - 'uid' else null end
        );
    end if;

    record_length := 0;
    if requested_version is not null then
        select count(*), coalesce(sum(length(c.bytes)), 0),
            string_agg(c.bytes, ''::bytea order by c.part)
        into actual_count, record_length, packet
        from myroutine_sync.chunks c
        where c.uid = caller and c.id = record_id and c.version = requested_version
            and c.part < part_count;
        if actual_count <> part_count or record_length > 24 * 1024 * 1024
            or encode(sha256(packet), 'hex') is distinct from requested_version
        then
            raise sqlstate 'PT409' using message = 'Sync record is incomplete or invalid.';
        end if;
    end if;
    if current_record.id is null and
        (select count(*) from myroutine_sync.records r where r.uid = caller) >= 30000
    then
        raise sqlstate 'PT429' using message = 'Cloud sync record limit reached.';
    end if;
    update myroutine_sync.accounts set last_seq = last_seq + 1
    where uid = caller returning last_seq into next_seq;
    insert into myroutine_sync.records(uid, id, version, parts, length, seq)
    values (caller, record_id, requested_version, part_count, record_length, next_seq)
    on conflict (uid, id) do update
    set version = excluded.version, parts = excluded.parts,
        length = excluded.length, seq = excluded.seq;
    delete from myroutine_sync.chunks c where c.uid = caller and c.id = record_id
        and (c.version = current_record.version
            or (c.version = requested_version and c.part >= part_count));
    return jsonb_build_object('committed', true);
end;
$sync$;

revoke all on function myroutine_sync.sync(text, jsonb) from public, anon, authenticated;
grant usage on schema myroutine_sync to anon, authenticated;
grant execute on function myroutine_sync.sync(text, jsonb) to anon, authenticated;

create function public.sync_catalog(p_payload jsonb) returns jsonb
language sql security invoker set search_path = pg_catalog
as $$ select myroutine_sync.sync('catalog', p_payload) $$;
revoke all on function public.sync_catalog(jsonb) from public, anon, authenticated;
grant execute on function public.sync_catalog(jsonb) to anon, authenticated;

create function public.sync_read(p_payload jsonb) returns jsonb
language sql security invoker set search_path = pg_catalog
as $$ select myroutine_sync.sync('read', p_payload) $$;
revoke all on function public.sync_read(jsonb) from public, anon, authenticated;
grant execute on function public.sync_read(jsonb) to anon, authenticated;

create function public.sync_stage(p_payload jsonb) returns jsonb
language sql security invoker set search_path = pg_catalog
as $$ select myroutine_sync.sync('stage', p_payload) $$;
revoke all on function public.sync_stage(jsonb) from public, anon, authenticated;
grant execute on function public.sync_stage(jsonb) to anon, authenticated;

create function public.sync_commit(p_payload jsonb) returns jsonb
language sql security invoker set search_path = pg_catalog
as $$ select myroutine_sync.sync('commit', p_payload) $$;
revoke all on function public.sync_commit(jsonb) from public, anon, authenticated;
grant execute on function public.sync_commit(jsonb) to anon, authenticated;

create function public.sync_delete(p_payload jsonb) returns jsonb
language sql security invoker set search_path = pg_catalog
as $$ select myroutine_sync.sync('delete', p_payload) $$;
revoke all on function public.sync_delete(jsonb) from public, anon, authenticated;
grant execute on function public.sync_delete(jsonb) to anon, authenticated;

