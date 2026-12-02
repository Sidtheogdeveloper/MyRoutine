create schema if not exists workout_ai;
revoke all on schema workout_ai from public, anon, authenticated;

create table workout_ai.quota (
  subject uuid primary key references auth.users(id) on delete cascade,
  minute_start timestamptz not null,
  minute_count integer not null,
  day_start date not null,
  day_count integer not null
);

alter table workout_ai.quota enable row level security;
revoke all on table workout_ai.quota from public, anon, authenticated;

create function public.workout_ai_take_quota(user_id uuid) returns boolean
language sql security definer set search_path = pg_catalog
as $$
  with bucket as (
    select date_trunc('minute', statement_timestamp()) as minute_start,
           (statement_timestamp() at time zone 'UTC')::date as day_start
    where user_id is not null
  ), taken as (
    insert into workout_ai.quota as usage
      (subject, minute_start, minute_count, day_start, day_count)
    select user_id, bucket.minute_start, 1, bucket.day_start, 1 from bucket
    on conflict (subject) do update set
      minute_start = excluded.minute_start,
      minute_count = case when usage.minute_start = excluded.minute_start
                          then usage.minute_count + 1 else 1 end,
      day_start = excluded.day_start,
      day_count = case when usage.day_start = excluded.day_start
                       then usage.day_count + 1 else 1 end
    where usage.minute_start <= excluded.minute_start
      and usage.day_start <= excluded.day_start
      and (usage.minute_start <> excluded.minute_start or usage.minute_count < 8)
      and (usage.day_start <> excluded.day_start or usage.day_count < 60)
    returning 1
  )
  select exists (select 1 from taken);
$$;

revoke all on function public.workout_ai_take_quota(uuid) from public, anon, authenticated;
grant execute on function public.workout_ai_take_quota(uuid) to service_role;
