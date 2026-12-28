-- =========================================================================
-- 20261229000000_tasks_access_switch.sql
-- =========================================================================

-- ---------------------------------------------------------------------------
-- "Also in Maham Tasks": a switch beside each person on Maham One's Team page.
--
-- On puts somebody in Maham Tasks: an invite, which they accept by signing in
-- there, as from Maham Tasks' own Team page. Off locks them out at once and
-- keeps everything they did (their tasks, chats and notes), so on again gives
-- it back. Deleting a profile, which takes the team's side of their chats with
-- it, stays a line for the SQL editor (maham-tasks/README.md).
--
-- Only a Maham Tasks admin signed in with two-step sign-in turns it. Being the
-- owner or an admin of a company in Maham One gives no right here: any Maham
-- One account can make a company, and there is one Maham Tasks.
--
-- The same text stands at the end of 20261212000000_maham_tasks.sql, so that
-- running that file again doesn't bring back its older functions, which know
-- nothing of the switch. src/cloud/maham-tasks-sql.test.ts holds the two
-- together.
--
-- Run in the Supabase SQL editor after 20261212000000_maham_tasks.sql. Safe to
-- run more than once.
-- ---------------------------------------------------------------------------

alter table tasks.profiles add column if not exists access_off_at timestamptz;

comment on column tasks.profiles.access_off_at is
  'When a Maham Tasks admin turned this person''s access off; null while they are in. Set by set_teammate and add_teammate only.';

-- Changed by the functions below, which run as their owner; never by an
-- update through the API, whoever makes it. Not SECURITY DEFINER on purpose:
-- current_user is then who is really asking.
create or replace function tasks.guard_profile_access()
returns trigger
language plpgsql
set search_path = tasks, pg_temp
as $$
begin
  if new.access_off_at is distinct from old.access_off_at
    and current_user in ('authenticated', 'anon') then
    raise exception 'Access to Maham Tasks is changed on the Team page.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_guard_access on tasks.profiles;
create trigger profiles_guard_access
  before update on tasks.profiles
  for each row execute function tasks.guard_profile_access();

-- What every rule asks: a member is somebody with a profile whose access is on.
create or replace function tasks.is_member()
returns boolean
language sql
stable
security definer
set search_path = tasks, pg_temp
as $$
  select exists (
    select 1 from tasks.profiles p
     where p.id = auth.uid()
       and p.access_off_at is null
  );
$$;

create or replace function tasks.current_user_role()
returns tasks.user_role
language sql
stable
security definer
set search_path = tasks, pg_temp
as $$
  select case
           when tasks.second_step_pending() then 'member'::tasks.user_role
           else role
         end
    from tasks.profiles
   where id = auth.uid()
     and access_off_at is null;
$$;

-- An admin whose access is off is not somebody left to run Maham Tasks.
create or replace function tasks.prevent_last_admin_demotion()
returns trigger
language plpgsql
security definer
set search_path = tasks, pg_temp
as $$
declare
  remaining integer;
begin
  if old.role = 'admin' and old.access_off_at is null
    and (new.role is distinct from old.role or new.access_off_at is not null) then
    select count(*) into remaining
    from tasks.profiles
    where role = 'admin' and access_off_at is null and id <> old.id;

    if remaining = 0 then
      raise exception 'Cannot remove the last admin. Promote another member first.'
        using errcode = 'check_violation';
    end if;
  end if;

  return new;
end;
$$;

-- Nothing is sent to somebody whose access is off, whichever function asks:
-- the reminders and the bell both go through these two tables.
create or replace function tasks.skip_when_access_off()
returns trigger
language plpgsql
security definer
set search_path = tasks, pg_temp
as $$
begin
  if exists (
    select 1 from tasks.profiles p
     where p.id = new.user_id and p.access_off_at is not null
  ) then
    return null;
  end if;
  return new;
end;
$$;

drop trigger if exists notifications_skip_access_off on tasks.notifications;
create trigger notifications_skip_access_off
  before insert on tasks.notifications
  for each row execute function tasks.skip_when_access_off();

drop trigger if exists reminder_queue_skip_access_off on tasks.reminder_queue;
create trigger reminder_queue_skip_access_off
  before insert on tasks.reminder_queue
  for each row execute function tasks.skip_when_access_off();

-- A new private chat needs both people in (start_direct_conversation runs as
-- its owner, so the rules on the table don't reach it).
create or replace function tasks.guard_conversation_access()
returns trigger
language plpgsql
security definer
set search_path = tasks, pg_temp
as $$
begin
  if exists (
    select 1 from tasks.profiles p
     where p.id in (new.member_low, new.member_high) and p.access_off_at is not null
  ) then
    raise exception 'that person is not on the team';
  end if;
  return new;
end;
$$;

drop trigger if exists conversations_guard_access on tasks.conversations;
create trigger conversations_guard_access
  before insert on tasks.conversations
  for each row execute function tasks.guard_conversation_access();

-- Signing in accepts an invite; it doesn't bring back access an admin turned off.
create or replace function tasks.join()
returns boolean
language plpgsql
security definer
set search_path = tasks, pg_temp
as $$
declare
  v_id     uuid := auth.uid();
  v_email  text;
  v_meta   jsonb;
  v_invite tasks.invites%rowtype;
begin
  if v_id is null then
    return false;
  end if;
  if exists (select 1 from tasks.profiles p where p.id = v_id) then
    return tasks.is_member();
  end if;
  select u.email, u.raw_user_meta_data
    into v_email, v_meta
    from auth.users u
   where u.id = v_id
     and u.email_confirmed_at is not null;
  if v_email is null then
    return false;
  end if;
  select * into v_invite
    from tasks.invites i
   where i.email = lower(btrim(v_email))
     and i.expires_at > now();
  if not found then
    return false;
  end if;
  insert into tasks.profiles (id, email, full_name, role)
  values (
    v_id,
    v_email,
    left(coalesce(v_invite.full_name, nullif(btrim(coalesce(v_meta ->> 'full_name', '')), '')), 120),
    v_invite.role
  )
  on conflict (id) do nothing;
  delete from tasks.invites i where i.email = v_invite.email;
  return true;
end;
$$;

-- As before, and somebody whose access is off is let back in, with the role
-- the admin chose now.
create or replace function tasks.add_teammate(
  p_email     text,
  p_full_name text default null,
  p_role      tasks.user_role default 'member'
)
returns jsonb
language plpgsql
security definer
set search_path = tasks, pg_temp
as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_name  text := nullif(btrim(coalesce(p_full_name, '')), '');
  v_back  uuid;
begin
  if not tasks.is_admin() then
    raise exception 'Only an admin adds teammates.' using errcode = '42501';
  end if;
  if coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2' then
    raise exception 'Turn on two-step sign-in to add people.' using errcode = '42501';
  end if;
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'Enter a valid email address.' using errcode = '22023';
  end if;
  if v_name is not null and length(v_name) > 120 then
    raise exception 'Keep the name to 120 characters.' using errcode = '22023';
  end if;

  update tasks.profiles p
     set access_off_at = null, role = p_role
   where lower(p.email) = v_email
     and p.access_off_at is not null
  returning p.id into v_back;
  if v_back is not null then
    return jsonb_build_object('status', 'invited');
  end if;

  if exists (select 1 from tasks.profiles p where lower(p.email) = v_email) then
    return jsonb_build_object('status', 'already');
  end if;

  insert into tasks.invites (email, full_name, role, invited_by)
  values (v_email, v_name, p_role, auth.uid())
  on conflict (email) do update
    set full_name = excluded.full_name,
        role = excluded.role,
        invited_by = excluded.invited_by,
        created_at = now(),
        expires_at = now() + interval '30 days';
  return jsonb_build_object('status', 'invited');
end;
$$;

-- What Maham One's Team page shows of Maham Tasks, to the person asking:
--   {"state": "none"}   not a Maham Tasks admin: no switch
--   {"state": "setup"}  an admin without two-step sign-in: set it up first
--   {"state": "code"}   has it, but signed in here with the password alone
--   {"state": "ready"}  may turn the switch
-- For an admin, with who is in ("people", which any member may read) and, once
-- ready, the emails invited and not joined yet ("invites").
create or replace function tasks.team_access()
returns jsonb
language plpgsql
stable
security definer
set search_path = tasks, pg_temp
as $$
declare
  v_state text;
begin
  if not exists (
    select 1 from tasks.profiles p
     where p.id = auth.uid() and p.role = 'admin' and p.access_off_at is null
  ) then
    return jsonb_build_object('state', 'none');
  end if;
  v_state := case
    when coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2' then 'ready'
    when tasks.second_step_pending() then 'code'
    else 'setup'
  end;
  return jsonb_build_object(
    'state', v_state,
    'people', coalesce(
      (select jsonb_agg(jsonb_build_object('id', p.id, 'email', lower(p.email)))
         from tasks.profiles p
        where p.access_off_at is null),
      '[]'::jsonb),
    'invites', case when v_state = 'ready' then coalesce(
      (select jsonb_agg(i.email) from tasks.invites i where i.expires_at > now()),
      '[]'::jsonb) else '[]'::jsonb end
  );
end;
$$;

comment on function tasks.team_access() is
  'For the switch on Maham One''s Team page: whether the caller may turn it, and who is in Maham Tasks.';

revoke all on function tasks.team_access() from public, anon;
grant execute on function tasks.team_access() to authenticated;

-- Turns the switch, for a person by their account (p_user) or, before they
-- have one, by email. Returns {status: 'in'}, 'invited' or 'off'. Somebody let
-- back in keeps the role they had.
create or replace function tasks.set_teammate(
  p_on        boolean,
  p_email     text,
  p_user      uuid default null,
  p_full_name text default null
)
returns jsonb
language plpgsql
security definer
set search_path = tasks, pg_temp
as $$
declare
  v_email  text := lower(btrim(coalesce(p_email, '')));
  v_person tasks.profiles%rowtype;
  v_added  jsonb;
begin
  if not tasks.is_admin() then
    raise exception 'Only a Maham Tasks admin changes who is in it.' using errcode = '42501';
  end if;
  if coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2' then
    raise exception 'Turn on two-step sign-in to manage the team.' using errcode = '42501';
  end if;
  if p_on is null then
    raise exception 'On or off?' using errcode = '22023';
  end if;

  if p_user is not null then
    select * into v_person from tasks.profiles p where p.id = p_user;
  else
    select * into v_person from tasks.profiles p where lower(p.email) = v_email;
  end if;

  if p_on then
    if v_person.id is not null then
      update tasks.profiles set access_off_at = null
       where id = v_person.id and access_off_at is not null;
      return jsonb_build_object('status', 'in');
    end if;
    -- Already invited, perhaps as a manager: that invite stands.
    if exists (select 1 from tasks.invites i where i.email = v_email and i.expires_at > now()) then
      return jsonb_build_object('status', 'invited');
    end if;
    v_added := tasks.add_teammate(p_email, left(btrim(p_full_name), 120), 'member');
    return jsonb_build_object(
      'status', case when v_added ->> 'status' = 'already' then 'in' else 'invited' end);
  end if;

  if v_person.id = auth.uid() then
    raise exception 'You cannot turn off your own access.' using errcode = '22023';
  end if;
  delete from tasks.invites i where i.email in (v_email, lower(v_person.email));
  if v_person.id is not null then
    update tasks.profiles set access_off_at = now()
     where id = v_person.id and access_off_at is null;
    -- What reaches them outside Maham Tasks: reminders waiting, their devices
    -- and their Telegram chat (which can add tasks). They connect these again
    -- if they come back.
    delete from tasks.reminder_queue q where q.user_id = v_person.id and q.status = 'pending';
    delete from tasks.push_subscriptions s where s.user_id = v_person.id;
    update tasks.notification_preferences np
       set telegram_enabled = false, telegram_chat_id = null, telegram_link_code = null
     where np.user_id = v_person.id;
  end if;
  return jsonb_build_object('status', 'off');
end;
$$;

comment on function tasks.set_teammate(boolean, text, uuid, text) is
  'The switch on Maham One''s Team page: in Maham Tasks, or locked out with everything kept. Maham Tasks admins with two-step sign-in only.';

revoke all on function tasks.set_teammate(boolean, text, uuid, text) from public, anon;
grant execute on function tasks.set_teammate(boolean, text, uuid, text) to authenticated;

-- Triggers' functions: nobody calls them.
revoke all on function tasks.guard_profile_access() from public, anon;
revoke all on function tasks.skip_when_access_off() from public, anon, authenticated;
revoke all on function tasks.guard_conversation_access() from public, anon, authenticated;

-- The Data API learns about the new functions at once.
notify pgrst, 'reload schema';
