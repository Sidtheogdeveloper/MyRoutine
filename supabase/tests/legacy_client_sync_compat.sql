begin;
insert into auth.users(id,email,email_confirmed_at,is_anonymous)
values ('82000000-0000-4000-8000-000000000001','compat@example.invalid',now(),false);
insert into myroutine_sync.legacy_logins(firebase_uid,email_hash,supabase_uid)
values ('legacy-compat',sha256(convert_to('compat@example.invalid','UTF8')),'82000000-0000-4000-8000-000000000001');
insert into myroutine_sync.accounts(uid) values ('legacy-compat');

create function pg_temp.legacy_claims(email text, verified boolean default true, project text default 'myroutine-25744')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',jsonb_build_object(
    'sub','legacy-compat','aud',project,'iss','https://securetoken.google.com/'||project,
    'email',email,'email_verified',verified,'exp',extract(epoch from now())::bigint+300,
    'auth_time',extract(epoch from now())::bigint
  )::text,true);
end;
$$;

set local role anon;
do $$
declare
  expected jsonb := '{"expectedUid":"legacy-compat"}';
  payload bytea := convert_to('{"name":"Compatibility workout","date":1766660000000,"entries":[]}', 'UTF8');
  version_hash text := encode(sha256(payload),'hex');
  result jsonb;
begin
  perform pg_temp.legacy_claims('COMPAT@example.invalid');
  result := public.sync_stage(expected||jsonb_build_object('id','workout:compat','version',version_hash,'part',0,'chunk',replace(encode(payload,'base64'),chr(10),'')));
  if result->>'staged' is distinct from 'true' then raise exception 'Legacy sync stage failed.'; end if;
  result := public.sync_commit(expected||jsonb_build_object('id','workout:compat','version',version_hash,'parts',1,'base',null));
  if result->>'committed' is distinct from 'true' then raise exception 'Legacy sync commit failed.'; end if;
  if jsonb_array_length(public.sync_catalog(expected||'{"after":0}')->'records')<>1 then
    raise exception 'Legacy client could not list its linked backup.';
  end if;
  result := public.sync_read(expected||jsonb_build_object('id','workout:compat','version',version_hash,'part',0));
  if decode(result->>'chunk','base64') is distinct from payload then
    raise exception 'Legacy backup restore bytes changed.';
  end if;
  begin
    perform public.sync_delete(expected);
    raise exception 'A linked Firebase session deleted a Supabase account backup.';
  exception when sqlstate 'PT403' then null;
  end;
  perform pg_temp.legacy_claims('different@example.invalid');
  begin
    perform public.sync_catalog(expected||'{"after":0}');
    raise exception 'A mismatched verified email accessed a linked backup.';
  exception when sqlstate 'PT403' then null;
  end;
  perform pg_temp.legacy_claims('compat@example.invalid',false);
  begin
    perform public.sync_catalog(expected||'{"after":0}');
    raise exception 'An unverified email accessed a linked backup.';
  exception when sqlstate 'PT403' then null;
  end;
  perform pg_temp.legacy_claims('compat@example.invalid',true,'another-project');
  begin
    perform public.sync_catalog(expected||'{"after":0}');
    raise exception 'An unrelated Firebase project accessed a linked backup.';
  exception when sqlstate 'PT403' then null;
  end;
end;
$$;
reset role;

set local role authenticated;
do $$
declare result jsonb;
begin
  perform set_config('request.jwt.claims',jsonb_build_object(
    'sub','82000000-0000-4000-8000-000000000001','role','authenticated','aud','authenticated',
    'iss','https://fsaakkbvemeianmqcyzd.supabase.co/auth/v1',
    'exp',extract(epoch from now())::bigint+300
  )::text,true);
  result := public.sync_catalog('{"expectedUid":"82000000-0000-4000-8000-000000000001","after":0}');
  if result#>>'{records,0,id}' is distinct from 'workout:compat' then
    raise exception 'The Supabase client cannot restore the same backup.';
  end if;
end;
$$;
rollback;
