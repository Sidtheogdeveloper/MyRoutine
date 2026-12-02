begin;

insert into auth.users (id, email, email_confirmed_at, is_anonymous) values
  ('94c846a3-58a3-4f07-b499-5fafdc39057a', 'ai-quota-a@example.test', now(), false),
  ('04853eef-0dd3-451b-ab48-b0b659790a39', 'ai-quota-b@example.test', now(), false);

do $$
begin
  if has_function_privilege('anon', 'public.workout_ai_take_quota(uuid)', 'EXECUTE') or
     has_function_privilege('authenticated', 'public.workout_ai_take_quota(uuid)', 'EXECUTE') then
    raise exception 'Client roles can allocate AI quota';
  end if;
end;
$$;

set local role service_role;
do $$
declare
  first_user constant uuid := '94c846a3-58a3-4f07-b499-5fafdc39057a';
  second_user constant uuid := '04853eef-0dd3-451b-ab48-b0b659790a39';
begin
  for attempt in 1..8 loop
    if not public.workout_ai_take_quota(first_user) then
      raise exception 'Quota closed early on attempt %', attempt;
    end if;
  end loop;
  if public.workout_ai_take_quota(first_user) then
    raise exception 'Minute limit did not apply';
  end if;
  if not public.workout_ai_take_quota(second_user) or public.workout_ai_take_quota(null) then
    raise exception 'Quota leaked across accounts or accepted an empty account';
  end if;
end;
$$;

reset role;
update workout_ai.quota set minute_start = minute_start - interval '1 minute', day_count = 60
where subject = '94c846a3-58a3-4f07-b499-5fafdc39057a';

set local role service_role;
do $$
begin
  if public.workout_ai_take_quota('94c846a3-58a3-4f07-b499-5fafdc39057a') then
    raise exception 'Daily limit did not apply after minute rollover';
  end if;
end;
$$;

rollback;
