-- =====================================================================
-- Orbyt portal database
-- Run once in Supabase: SQL Editor > New query > paste all > Run.
-- Safe to run again: it skips what already exists and refreshes the rules.
--
-- Who sees what (enforced by row-level security):
--   Admin (Ashleigh): everything.
--   Agents: projects they own or that are shared with them, the bids on
--     those projects, and the vendors introduced to them.
--   Vendors: their own profile and only their own bids, plus the basic
--     details of projects they were introduced to. Never other vendors'
--     bids, prices, clients or budgets.
--   Clients (sellers and buyers): no login. A private link shows one
--     read-only quote page through client_quotes().
-- Private business data (invoices, notes, time, spend, contacts) is
-- admin only.
-- =====================================================================

-- ---------- helpers that the rules use ----------------------------------
create or replace function public.jsonb_text_array(j jsonb)
returns text[] language sql immutable set search_path = '' as $$
  select coalesce(array(select jsonb_array_elements_text(
    case when jsonb_typeof(j) = 'array' then j else '[]'::jsonb end)), '{}'::text[])
$$;

-- ---------- people ----------------------------------------------------------
create table if not exists public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  role        text not null default 'agent' check (role in ('admin', 'agent', 'vendor')),
  status      text not null default 'pending' check (status in ('pending', 'active', 'declined')),
  full_name   text,
  email       text,
  phone       text,
  brokerage   text,
  areas       text[] not null default '{}',
  created_at  timestamptz not null default now(),
  approved_at timestamptz
);

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles
                 where id = auth.uid() and role = 'admin' and status = 'active')
$$;

create or replace function public.is_active()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and status = 'active')
$$;

create or replace function public.my_email()
returns text language sql stable set search_path = '' as $$
  select lower(coalesce(auth.jwt() ->> 'email', ''))
$$;

-- ---------- vendors ---------------------------------------------------------
-- vendors: what the vendor manages and agents may see
create table if not exists public.vendors (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid unique references auth.users (id) on delete set null,
  name              text not null,
  contact_name      text,
  email             text,
  phone             text,
  website           text,
  services          text[] not null default '{}',
  areas             text[] not null default '{}',
  area_note         text,
  years_in_business text,
  team_size         text,
  lead_time         text,
  works_with_agents text,
  portfolio_url     text,
  photo_paths       text[] not null default '{}',
  available         boolean not null default true,
  source            text,
  created_at        timestamptz not null default now()
);
-- vendor_admin: set only by Ashleigh (approval, promo, credentials)
create table if not exists public.vendor_admin (
  vendor_id    uuid primary key references public.vendors (id) on delete cascade,
  approved     boolean not null default false,
  featured     boolean not null default false,
  licensed     boolean not null default false,
  insured      boolean not null default false,
  repeat_jobs  integer not null default 0,
  approved_at  timestamptz
);
-- vendor_private: sign-up answers only the vendor and Ashleigh see
create table if not exists public.vendor_private (
  vendor_id        uuid primary key references public.vendors (id) on delete cascade,
  references_text  text,
  heard_about      text,
  signup_notes     text,
  promo_interest   text,
  insurance_paths  text[] not null default '{}'
);
-- vendor_notes: Ashleigh's private notes
create table if not exists public.vendor_notes (
  id          uuid primary key default gen_random_uuid(),
  vendor_id   uuid not null references public.vendors (id) on delete cascade,
  body        text not null,
  created_at  timestamptz not null default now()
);

create or replace function public.my_vendor_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select id from public.vendors where user_id = auth.uid() limit 1
$$;

-- ---------- projects --------------------------------------------------------
-- projects: what agents and introduced vendors may see
create table if not exists public.projects (
  id              uuid primary key default gen_random_uuid(),
  agent_id        uuid references public.profiles (id) on delete set null,
  agent_name      text not null,
  agent_email     text,
  agent_phone     text,
  brokerage       text,
  address         text not null,
  area            text,
  client_type     text not null default 'Seller' check (client_type in ('Seller', 'Buyer', 'Both')),
  target_date     date,
  categories      text[] not null default '{}',
  notes           text,
  added_services  jsonb not null default '{}',
  listed          boolean not null default false,
  listed_at       timestamptz,
  source          text,
  created_by      text,
  created_at      timestamptz not null default now()
);
-- project_private: agent and Ashleigh only (vendors never see these)
create table if not exists public.project_private (
  project_id       uuid primary key references public.projects (id) on delete cascade,
  client_name      text,
  budget           text check (budget in ('budget', 'mid', 'premium')),
  pm_interest      text,
  option_requests  jsonb not null default '{}'
);
-- project_admin: Ashleigh only (project management and close-out)
create table if not exists public.project_admin (
  project_id   uuid primary key references public.projects (id) on delete cascade,
  pm           boolean not null default false,
  pm_invoice   jsonb,
  completed    boolean not null default false,
  admin_notes  text
);
-- project_members: people a project is shared with
create table if not exists public.project_members (
  id            uuid primary key default gen_random_uuid(),
  project_id    uuid not null references public.projects (id) on delete cascade,
  user_id       uuid references auth.users (id) on delete set null,
  name          text not null,
  email         text not null,
  role          text not null default 'Team member',
  notify        boolean not null default false,
  from_default  boolean not null default false,
  added_by      uuid references auth.users (id) on delete set null,
  added_at      timestamptz not null default now(),
  unique (project_id, email)
);
-- default_shares: an agent's "Always share with" list
create table if not exists public.default_shares (
  id        uuid primary key default gen_random_uuid(),
  owner_id  uuid not null references public.profiles (id) on delete cascade,
  name      text not null,
  email     text not null,
  role      text not null default 'Assistant or coordinator',
  notify    boolean not null default false,
  added_at  timestamptz not null default now(),
  unique (owner_id, email)
);

create or replace function public.on_project(pid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_active() and (
    exists (select 1 from public.projects p where p.id = pid and p.agent_id = auth.uid())
    or exists (select 1 from public.project_members m
               where m.project_id = pid
                 and (m.user_id = auth.uid() or lower(m.email) = public.my_email())))
$$;

create or replace function public.owns_project(pid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_active() and exists (select 1 from public.projects p where p.id = pid and p.agent_id = auth.uid())
$$;

-- ---------- bids ------------------------------------------------------------
create table if not exists public.bids (
  id                  uuid primary key default gen_random_uuid(),
  project_id          uuid not null references public.projects (id) on delete cascade,
  category            text not null,
  vendor_id           uuid references public.vendors (id) on delete set null,
  vendor_name         text,           -- for a quote from someone not on the roster
  status              text not null default 'requested'
                      check (status in ('requested', 'submitted', 'changes', 'chosen', 'selected', 'passed', 'declined')),
  introduced_at       timestamptz,
  introduced_by       text,
  intro_note          text,
  avail_checked       boolean not null default false,
  suggest_rank        integer,
  requested_at        timestamptz not null default now(),
  amount              numeric(12, 2),
  days                integer,
  note                text,
  quote_path          text,           -- file in the "quotes" storage bucket
  quote_name          text,
  quote_is_image      boolean not null default false,
  submitted_at        timestamptz,
  rev                 integer not null default 0,
  prev_amount         numeric(12, 2),
  change_note         text,
  changes_at          timestamptz,
  changes_by          text,
  chosen_at           timestamptz,
  confirmed_at        timestamptz,
  start_date          date,
  confirm_note        text,
  decline_reason      text,
  decline_stage       text check (decline_stage in ('request', 'chosen')),
  decline_note        text,
  declined_at         timestamptz,
  step_agreement      boolean not null default false,
  step_paid           boolean not null default false,
  done                boolean not null default false,
  done_at             timestamptz,
  final_amount        numeric(12, 2),
  final_note          text,
  final_reported_by   text,
  final_reported_at   timestamptz,
  final_confirmed_at  timestamptz,
  final_dispute       jsonb,
  fee_type            text check (fee_type in ('first', 'repeat', 'waived')),
  created_at          timestamptz not null default now()
);

create or replace function public.vendor_on_project(pid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.bids b
                 where b.project_id = pid and b.vendor_id = public.my_vendor_id())
$$;


-- invoices: Orbyt's fee per booked job (Ashleigh manages; vendors can read their own)
create table if not exists public.invoices (
  bid_id      uuid primary key references public.bids (id) on delete cascade,
  status      text not null default 'ready' check (status in ('ready', 'invoiced', 'paid', 'waived')),
  number      text,
  fee         numeric(12, 2),
  invoiced_at timestamptz,
  paid_at     timestamptz,
  note        text
);

-- ---------- reviews, favorites, tasks ----------------------------------------
create table if not exists public.reviews (
  id          uuid primary key default gen_random_uuid(),
  bid_id      uuid unique references public.bids (id) on delete set null,
  vendor_id   uuid not null references public.vendors (id) on delete cascade,
  project_id  uuid references public.projects (id) on delete set null,
  agent_id    uuid references public.profiles (id) on delete set null,
  agent_name  text,
  rating      integer not null check (rating between 1 and 5),
  comment     text,
  approved    boolean not null default false,
  created_at  timestamptz not null default now()
);
create table if not exists public.favorites (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  vendor_id  uuid not null references public.vendors (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, vendor_id)
);
create or replace function public.can_see_vendor(vid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_admin()
      or vid = public.my_vendor_id()
      or exists (select 1 from public.bids b where b.vendor_id = vid and public.on_project(b.project_id))
      or exists (select 1 from public.favorites f where f.user_id = auth.uid() and f.vendor_id = vid)
$$;

-- task_checks: which tasks someone checked off (or nudged)
create table if not exists public.task_checks (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  task_id    text not null,
  checked_at timestamptz,
  nudged_at  timestamptz,
  primary key (user_id, task_id)
);

-- ---------- client links (no login) -----------------------------------------
create table if not exists public.client_links (
  id          uuid primary key default gen_random_uuid(),
  project_id  uuid not null references public.projects (id) on delete cascade,
  token       text not null unique default (replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')),
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  expires_at  timestamptz,
  revoked_at  timestamptz
);

-- ---------- Ashleigh's back office --------------------------------------------
create table if not exists public.my_tasks (
  id         uuid primary key default gen_random_uuid(),
  title      text not null,
  due        date,
  project_id uuid references public.projects (id) on delete set null,
  done       boolean not null default false,
  done_at    timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.time_logs (
  id          uuid primary key default gen_random_uuid(),
  project_id  uuid references public.projects (id) on delete set null,
  kind        text not null default 'matching',
  hours       numeric(6, 2) not null check (hours > 0),
  note        text,
  logged_on   date not null default current_date,
  created_at  timestamptz not null default now()
);
create table if not exists public.spend (
  id          uuid primary key default gen_random_uuid(),
  spent_on    date not null default current_date,
  amount      numeric(12, 2) not null,
  category    text,
  note        text,
  created_at  timestamptz not null default now()
);
create table if not exists public.contacts (
  id          uuid primary key default gen_random_uuid(),
  side        text not null check (side in ('agent', 'vendor')),
  name        text,
  email       text,
  phone       text,
  company     text,
  source      text,
  imported_at timestamptz not null default now()
);
create table if not exists public.market_requests (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid references auth.users (id) on delete set null,
  area        text not null,
  role        text,
  name        text,
  email       text,
  company     text,
  note        text,
  source      text,
  created_at  timestamptz not null default now()
);
create table if not exists public.settings (
  key        text primary key,
  value      jsonb,
  is_public  boolean not null default false
);
insert into public.settings (key, value, is_public)
values ('match_mode', '"hand"', true), ('pm_hire_rate', '0', false)
on conflict (key) do nothing;
insert into public.settings (key, value, is_public)
values ('main', '{"matching": "hand"}', true), ('config', '{}', false)
on conflict (key) do nothing;

-- fields added after the first version (safe to run again)
alter table public.bids           add column if not exists done_by      text;
alter table public.project_admin  add column if not exists completed_at timestamptz;
alter table public.vendor_private add column if not exists coi_url      text;
alter table public.contacts       add column if not exists area         text;
alter table public.spend          add column if not exists side         text;
alter table public.spend          add column if not exists channel      text;
alter table public.bids           add column if not exists available_from date;
alter table public.vendor_private add column if not exists pricing jsonb not null default '{}';
alter table public.projects       add column if not exists work_order jsonb;

-- ---------- indexes ---------------------------------------------------------
create index if not exists projects_agent_idx       on public.projects (agent_id);
create index if not exists members_project_idx      on public.project_members (project_id);
create index if not exists members_user_idx         on public.project_members (user_id);
create index if not exists members_email_idx        on public.project_members (lower(email));
create index if not exists bids_project_idx         on public.bids (project_id);
create index if not exists bids_vendor_idx          on public.bids (vendor_id);
create index if not exists reviews_vendor_idx       on public.reviews (vendor_id);
create index if not exists vendors_email_idx        on public.vendors (lower(email));
create index if not exists vendor_notes_vendor_idx  on public.vendor_notes (vendor_id);
create index if not exists client_links_project_idx on public.client_links (project_id);

-- =====================================================================
-- Sign-up: every new login gets a profile. Vendors also get a vendor
-- record, or are linked to the one already on the roster with their email.
-- People invited to a project skip the approval wait.
-- Nobody can make themselves an admin from the sign-up form.
-- =====================================================================
-- ---------- Terms of Use: agents and vendors agree with a checkbox, no signature ----------
create table if not exists public.terms_acceptances (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid references auth.users (id) on delete set null,
  email           text not null,
  role            text not null check (role in ('agent', 'vendor')),
  version         text not null,
  source          text not null default 'portal' check (source in ('signup', 'portal')),
  accepted_at     timestamptz not null default now(),
  ip              text,
  first_login_ip  text,
  user_agent      text
);
create index if not exists terms_acceptances_user_idx on public.terms_acceptances (user_id);
alter table public.terms_acceptances enable row level security;

drop policy if exists terms_acceptances_read on public.terms_acceptances;
-- people see their own record; Ashleigh sees everyone's. Records are only written by the functions below.
create policy terms_acceptances_read on public.terms_acceptances for select to authenticated
  using (public.is_admin() or user_id = auth.uid());
grant select on public.terms_acceptances to authenticated;
revoke all on public.terms_acceptances from anon;

-- the visitor's IP address, as passed along by Supabase's gateway
create or replace function public.request_ip()
returns text language sql stable set search_path = '' as $$
  select nullif(trim(split_part(coalesce(
    nullif(current_setting('request.headers', true), '')::json ->> 'x-forwarded-for',
    nullif(current_setting('request.headers', true), '')::json ->> 'x-real-ip', ''), ',', 1)), '')
$$;

-- agree in the portal (people who joined before the checkbox, or after the terms change)
create or replace function public.accept_terms(p_version text, p_user_agent text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r text; em text; new_id uuid;
begin
  select role, lower(email) into r, em from public.profiles where id = auth.uid();
  if r is null or r not in ('agent', 'vendor') then raise exception 'Only agents and vendors accept these terms'; end if;
  if p_version is null or p_version not like r || '-terms-%' then raise exception 'Those terms are not for this account'; end if;
  insert into public.terms_acceptances (user_id, email, role, version, source, ip, user_agent)
  values (auth.uid(), em, r, p_version, 'portal', public.request_ip(), left(p_user_agent, 300))
  returning id into new_id;
  return new_id;
end $$;

-- people who agreed on the sign-up form: note the IP address the first time they sign in
create or replace function public.note_terms_login()
returns void language sql security definer set search_path = '' as $$
  update public.terms_acceptances set first_login_ip = public.request_ip()
  where user_id = auth.uid() and source = 'signup' and first_login_ip is null
$$;

revoke execute on function public.accept_terms(text, text) from public, anon;
revoke execute on function public.note_terms_login() from public, anon;
grant execute on function public.accept_terms(text, text) to authenticated;
grant execute on function public.note_terms_login() to authenticated;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  m        jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  r        text  := case when m ->> 'role' = 'vendor' then 'vendor' else 'agent' end;
  em       text  := lower(new.email);
  invited  boolean;
  v_id     uuid;
begin
  -- agents who are already on a project (shared with them, or imported/added by Orbyt under their email)
  -- and vendors Orbyt already approved skip the approval wait
  invited := (r = 'agent' and (
    exists (select 1 from public.project_members where lower(email) = em)
    or exists (select 1 from public.default_shares where lower(email) = em)
    or exists (select 1 from public.projects where agent_id is null and lower(agent_email) = em)))
    or (r = 'vendor' and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                                 where v.user_id is null and lower(v.email) = em and a.approved));

  insert into public.profiles (id, role, status, full_name, email, phone, brokerage, areas, approved_at)
  values (new.id, r, case when invited then 'active' else 'pending' end,
          nullif(trim(m ->> 'full_name'), ''), em, m ->> 'phone', m ->> 'brokerage',
          public.jsonb_text_array(m -> 'areas'), case when invited then now() end)
  on conflict (id) do nothing;

  update public.project_members set user_id = new.id where user_id is null and lower(email) = em;
  if r = 'agent' then
    update public.projects set agent_id = new.id where agent_id is null and lower(agent_email) = em;
  end if;

  if r = 'vendor' then
    select id into v_id from public.vendors where user_id is null and lower(email) = em limit 1;
    if v_id is null then
      insert into public.vendors (user_id, name, contact_name, email, phone, website, services, areas,
                                  years_in_business, team_size, lead_time, works_with_agents, portfolio_url, source)
      values (new.id, coalesce(nullif(trim(m ->> 'company'), ''), nullif(trim(m ->> 'full_name'), ''), em),
              m ->> 'full_name', em, m ->> 'phone', m ->> 'website',
              public.jsonb_text_array(m -> 'services'), public.jsonb_text_array(m -> 'areas'),
              m ->> 'years_in_business', m ->> 'team_size', m ->> 'lead_time',
              m ->> 'works_with_agents', m ->> 'portfolio_url', 'Portal sign-up')
      returning id into v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    else
      update public.vendors set user_id = new.id where id = v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    end if;
    insert into public.vendor_private (vendor_id, references_text, heard_about, signup_notes, promo_interest)
    values (v_id, m ->> 'references', m ->> 'heard_about', m ->> 'signup_notes', m ->> 'promo_interest')
    on conflict (vendor_id) do update set
      references_text = coalesce(excluded.references_text, public.vendor_private.references_text),
      heard_about     = coalesce(excluded.heard_about,     public.vendor_private.heard_about),
      signup_notes    = coalesce(excluded.signup_notes,    public.vendor_private.signup_notes),
      promo_interest  = coalesce(excluded.promo_interest,  public.vendor_private.promo_interest);
  end if;
  -- Terms of Use accepted with the checkbox on the sign-up form
  if (m ->> 'terms_version') like r || '-terms-%' then
    insert into public.terms_acceptances (user_id, email, role, version, source, user_agent)
    values (new.id, em, r, m ->> 'terms_version', 'signup', left(m ->> 'user_agent', 300));
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- New projects get their private and admin rows automatically.
create or replace function public.project_rows()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.project_private (project_id) values (new.id) on conflict do nothing;
  insert into public.project_admin (project_id) values (new.id) on conflict do nothing;
  return new;
end $$;
drop trigger if exists project_rows on public.projects;
create trigger project_rows after insert on public.projects
  for each row execute function public.project_rows();

-- =====================================================================
-- Guards: rules about WHICH fields each person may change.
-- (auth.uid() is empty when Ashleigh runs SQL in the dashboard, which is allowed.)
-- =====================================================================
create or replace function public.profiles_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or public.is_admin() then return new; end if;
  if new.role is distinct from old.role or new.status is distinct from old.status
     or new.email is distinct from old.email or new.approved_at is distinct from old.approved_at then
    raise exception 'Only Orbyt can change your role, status or login email.';
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard on public.profiles;
create trigger profiles_guard before update on public.profiles
  for each row execute function public.profiles_guard();

create or replace function public.projects_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or public.is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    if new.agent_id is distinct from auth.uid() then
      raise exception 'You can only add projects under your own name.';
    end if;
    return new;
  end if;
  if new.agent_id is distinct from old.agent_id then
    raise exception 'Only Orbyt can move a project to another agent.';
  end if;
  return new;
end $$;
drop trigger if exists projects_guard on public.projects;
create trigger projects_guard before insert or update on public.projects
  for each row execute function public.projects_guard();

create or replace function public.bids_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  is_vendor boolean;
  is_agent  boolean;
begin
  -- changes made by the database itself (like reopening quotes) are allowed
  -- remove_project_service() closes open requests for agents too
  if auth.uid() is null or pg_trigger_depth() > 1 or public.is_admin()
     or current_setting('orbyt.service_removal', true) = 'on' then return new; end if;
  is_vendor := coalesce(old.vendor_id = public.my_vendor_id(), false);
  is_agent  := coalesce(public.on_project(old.project_id), false);

  if new.project_id is distinct from old.project_id or new.vendor_id is distinct from old.vendor_id
     or new.vendor_name is distinct from old.vendor_name or new.category is distinct from old.category
     or new.introduced_at is distinct from old.introduced_at or new.introduced_by is distinct from old.introduced_by
     or new.intro_note is distinct from old.intro_note or new.avail_checked is distinct from old.avail_checked
     or new.suggest_rank is distinct from old.suggest_rank or new.requested_at is distinct from old.requested_at
     or new.fee_type is distinct from old.fee_type then
    raise exception 'Only Orbyt can change that part of a bid.';
  end if;

  if is_vendor and not is_agent then
    if new.step_agreement is distinct from old.step_agreement or new.step_paid is distinct from old.step_paid
       or new.chosen_at is distinct from old.chosen_at or new.change_note is distinct from old.change_note
       or new.changes_at is distinct from old.changes_at or new.changes_by is distinct from old.changes_by
       -- a vendor can clear the agent's confirmation or dispute (by reporting a new final amount), never set them
       or (new.final_confirmed_at is distinct from old.final_confirmed_at and new.final_confirmed_at is not null)
       or (new.final_dispute is distinct from old.final_dispute and new.final_dispute is not null) then
      raise exception 'That change has to come from the agent.';
    end if;
    if new.status is distinct from old.status and not (
         (old.status in ('requested', 'changes') and new.status in ('submitted', 'declined'))
      or (old.status = 'chosen' and new.status in ('selected', 'declined'))) then
      raise exception 'A vendor can''t move a bid from % to %.', old.status, new.status;
    end if;
    return new;
  end if;

  if is_agent and not is_vendor then
    if new.amount is distinct from old.amount or new.days is distinct from old.days or new.note is distinct from old.note
       or new.quote_path is distinct from old.quote_path or new.quote_name is distinct from old.quote_name
       or new.quote_is_image is distinct from old.quote_is_image or new.submitted_at is distinct from old.submitted_at
       or new.rev is distinct from old.rev or new.prev_amount is distinct from old.prev_amount
       or new.final_amount is distinct from old.final_amount or new.final_note is distinct from old.final_note
       or new.final_reported_by is distinct from old.final_reported_by or new.final_reported_at is distinct from old.final_reported_at
       or new.decline_reason is distinct from old.decline_reason or new.decline_stage is distinct from old.decline_stage
       or new.declined_at is distinct from old.declined_at or new.confirm_note is distinct from old.confirm_note
       or new.available_from is distinct from old.available_from then
      raise exception 'That change has to come from the vendor.';
    end if;
    if new.status is distinct from old.status and not (
         (old.status = 'submitted' and new.status in ('chosen', 'passed', 'changes'))
      or (old.status in ('chosen', 'selected', 'passed') and new.status = 'submitted')) then
      raise exception 'An agent can''t move a bid from % to %.', old.status, new.status;
    end if;
    return new;
  end if;

  if is_agent and is_vendor then return new; end if;
  raise exception 'You don''t have access to this bid.';
end $$;
drop trigger if exists bids_guard on public.bids;
create trigger bids_guard before update on public.bids
  for each row execute function public.bids_guard();

-- When a booked vendor backs out, the other quotes for that service open up again.
create or replace function public.bids_reopen()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'declined' and old.status in ('chosen', 'selected') then
    update public.bids set status = 'submitted'
     where project_id = new.project_id and category = new.category and status = 'passed' and id <> new.id;
  end if;
  return new;
end $$;
drop trigger if exists bids_reopen on public.bids;
create trigger bids_reopen after update on public.bids
  for each row execute function public.bids_reopen();

-- =====================================================================
-- Actions that need more than a simple save
-- =====================================================================
-- Approve or decline a sign-up (Ashleigh only).
create or replace function public.admin_set_user_status(p_user uuid, p_status text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Only Orbyt can approve accounts.'; end if;
  if p_status not in ('pending', 'active', 'declined') then raise exception 'Unknown status %', p_status; end if;
  update public.profiles
     set status = p_status, approved_at = case when p_status = 'active' then now() else approved_at end
   where id = p_user;
  if p_status = 'active' then
    update public.vendor_admin set approved = true, approved_at = now()
     where vendor_id in (select id from public.vendors where user_id = p_user);
  end if;
end $$;

-- Read-only quote page for a seller or buyer, opened from a private link.
create or replace function public.client_quotes(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'address', p.address, 'agent', p.agent_name, 'agent_email', p.agent_email, 'agent_phone', p.agent_phone,
    'target_date', p.target_date, 'client_type', p.client_type,
    'services', coalesce((
      select jsonb_agg(jsonb_build_object('service', c, 'quotes', (
        select coalesce(jsonb_agg(jsonb_build_object(
                 'bid_id', b.id, 'vendor', coalesce(v.name, b.vendor_name), 'amount', b.amount, 'days', b.days, 'available_from', b.available_from,
                 'note', b.note, 'booked', b.status in ('chosen', 'selected'), 'quote_name', b.quote_name,
                 'rating', (select round(avg(r.rating)::numeric, 1) from public.reviews r where r.vendor_id = b.vendor_id and r.approved),
                 'review_count', (select count(*) from public.reviews r where r.vendor_id = b.vendor_id and r.approved))
               order by b.submitted_at), '[]'::jsonb)
          from public.bids b left join public.vendors v on v.id = b.vendor_id
         where b.project_id = p.id and b.category = c and b.amount is not null
           and b.status in ('submitted', 'changes', 'chosen', 'selected'))) order by c)
      from unnest(p.categories) as c), '[]'::jsonb))
    from public.client_links l join public.projects p on p.id = l.project_id
   where l.token = p_token and l.revoked_at is null and (l.expires_at is null or l.expires_at > now())
$$;

-- =====================================================================
-- Row-level security: who can see and change each table
-- =====================================================================
do $$
declare t text;
begin
  foreach t in array array['profiles','vendors','vendor_admin','vendor_private','vendor_notes','projects',
    'project_private','project_admin','project_members','default_shares','bids','invoices','reviews',
    'favorites','task_checks','client_links','my_tasks','time_logs','spend','contacts','market_requests','settings']
  loop
    execute format('alter table public.%I enable row level security', t);
    -- start clean so this script can be run again
    execute (select coalesce(string_agg(format('drop policy if exists %I on public.%I;', policyname, t), ' '), 'select 1')
               from pg_policies where schemaname = 'public' and tablename = t);
  end loop;
end $$;

-- profiles
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_admin());
create policy profiles_edit on public.profiles for update to authenticated
  using (id = auth.uid() or public.is_admin()) with check (id = auth.uid() or public.is_admin());

-- vendors and their side tables
create policy vendors_read on public.vendors for select to authenticated
  using (user_id = auth.uid() or public.can_see_vendor(id));
create policy vendors_add on public.vendors for insert to authenticated
  with check (public.is_admin());
create policy vendors_edit on public.vendors for update to authenticated
  using (user_id = auth.uid() or public.is_admin()) with check (user_id = auth.uid() or public.is_admin());
create policy vendors_remove on public.vendors for delete to authenticated
  using (public.is_admin());

create policy vendor_admin_read on public.vendor_admin for select to authenticated
  using (public.can_see_vendor(vendor_id));
create policy vendor_admin_write on public.vendor_admin for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy vendor_private_read on public.vendor_private for select to authenticated
  using (vendor_id = public.my_vendor_id() or public.is_admin());
create policy vendor_private_edit on public.vendor_private for update to authenticated
  using (vendor_id = public.my_vendor_id() or public.is_admin())
  with check (vendor_id = public.my_vendor_id() or public.is_admin());
create policy vendor_private_add on public.vendor_private for insert to authenticated
  with check (public.is_admin());

create policy vendor_notes_admin on public.vendor_notes for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- projects
create policy projects_read on public.projects for select to authenticated
  using (public.is_admin() or agent_id = auth.uid() or public.on_project(id) or public.vendor_on_project(id));
create policy projects_add on public.projects for insert to authenticated
  with check (public.is_admin() or (agent_id = auth.uid() and public.is_active()
              and exists (select 1 from public.profiles where id = auth.uid() and role = 'agent')));
create policy projects_edit on public.projects for update to authenticated
  using (public.is_admin() or public.on_project(id)) with check (public.is_admin() or public.on_project(id));
create policy projects_remove on public.projects for delete to authenticated
  using (public.is_admin());

create policy project_private_rw on public.project_private for all to authenticated
  using (public.is_admin() or public.on_project(project_id))
  with check (public.is_admin() or public.on_project(project_id));

create policy project_admin_rw on public.project_admin for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy members_read on public.project_members for select to authenticated
  using (public.is_admin() or public.on_project(project_id) or public.vendor_on_project(project_id));
create policy members_add on public.project_members for insert to authenticated
  with check (public.is_admin() or public.owns_project(project_id));
create policy members_edit on public.project_members for update to authenticated
  using (public.is_admin() or public.owns_project(project_id))
  with check (public.is_admin() or public.owns_project(project_id));
create policy members_remove on public.project_members for delete to authenticated
  using (public.is_admin() or public.owns_project(project_id));

create policy default_shares_rw on public.default_shares for all to authenticated
  using (owner_id = auth.uid() or public.is_admin())
  with check (owner_id = auth.uid() or public.is_admin());

-- bids
create policy bids_read on public.bids for select to authenticated
  using (public.is_admin() or vendor_id = public.my_vendor_id() or public.on_project(project_id));
create policy bids_add on public.bids for insert to authenticated
  with check (public.is_admin());
create policy bids_edit on public.bids for update to authenticated
  using (public.is_admin() or vendor_id = public.my_vendor_id() or public.on_project(project_id))
  with check (public.is_admin() or vendor_id = public.my_vendor_id() or public.on_project(project_id));
create policy bids_remove on public.bids for delete to authenticated
  using (public.is_admin());

-- invoices
create policy invoices_read on public.invoices for select to authenticated
  using (public.is_admin() or exists (select 1 from public.bids b
         where b.id = bid_id and b.vendor_id = public.my_vendor_id()));
create policy invoices_write on public.invoices for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- reviews
create policy reviews_read on public.reviews for select to authenticated
  using (public.is_admin() or agent_id = auth.uid() or (approved and public.can_see_vendor(vendor_id)));
create policy reviews_add on public.reviews for insert to authenticated
  with check (public.is_admin() or (
    agent_id = auth.uid() and approved = false and public.on_project(project_id)
    and exists (select 1 from public.bids b where b.id = bid_id and b.project_id = reviews.project_id
                and b.vendor_id = reviews.vendor_id and b.status = 'selected')));
create policy reviews_admin on public.reviews for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy reviews_remove on public.reviews for delete to authenticated
  using (public.is_admin());

-- favorites and task checks: each person's own
create policy favorites_own on public.favorites for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy task_checks_own on public.task_checks for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- client links
create policy client_links_rw on public.client_links for all to authenticated
  using (public.is_admin() or public.on_project(project_id))
  with check (public.is_admin() or public.on_project(project_id));

-- back office: Ashleigh only
create policy my_tasks_admin  on public.my_tasks  for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy time_logs_admin on public.time_logs for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy spend_admin     on public.spend     for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy contacts_admin  on public.contacts  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- new-area requests: anyone signed in can ask; only Ashleigh sees them all
create policy market_add on public.market_requests for insert to authenticated
  with check (user_id = auth.uid() or public.is_admin());
create policy market_read on public.market_requests for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
create policy market_admin on public.market_requests for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy market_remove on public.market_requests for delete to authenticated
  using (public.is_admin());

-- settings: some are shown in the portal (like how matching works)
create policy settings_read on public.settings for select to authenticated
  using (is_public or public.is_admin());
create policy settings_write on public.settings for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- =====================================================================
-- Permissions for the Data API ("Automatically expose new tables" is off)
-- Logged-out visitors get no table access at all.
-- =====================================================================
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on
  public.profiles, public.vendors, public.vendor_admin, public.vendor_private, public.vendor_notes,
  public.projects, public.project_private, public.project_admin, public.project_members, public.default_shares,
  public.bids, public.invoices, public.reviews, public.favorites, public.task_checks, public.client_links,
  public.my_tasks, public.time_logs, public.spend, public.contacts, public.market_requests, public.settings
  to authenticated;
revoke all on all tables in schema public from anon;

revoke execute on function public.admin_set_user_status(uuid, text) from public, anon;
grant execute on function public.admin_set_user_status(uuid, text) to authenticated;
revoke execute on function public.client_quotes(text) from public;
grant execute on function public.client_quotes(text) to anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- ---------- signed Vendor Network Agreements ----------
create table if not exists public.vendor_agreements (
  id             uuid primary key default gen_random_uuid(),
  vendor_id      uuid not null references public.vendors (id) on delete cascade,
  user_id        uuid references auth.users (id) on delete set null,
  version        text not null,
  legal_name     text not null,
  signer_name    text not null,
  signer_title   text,
  signer_email   text,
  details        jsonb not null default '{}',
  document_html  text not null,
  user_agent     text,
  signed_at      timestamptz not null default now()
);
create index if not exists vendor_agreements_vendor_idx on public.vendor_agreements (vendor_id);
alter table public.vendor_agreements enable row level security;

-- the signer and the time always come from the server, never from the browser
create or replace function public.vendor_agreements_stamp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.user_id := auth.uid();
  new.signed_at := now();
  return new;
end $$;
drop trigger if exists vendor_agreements_stamp on public.vendor_agreements;
create trigger vendor_agreements_stamp before insert on public.vendor_agreements
  for each row execute function public.vendor_agreements_stamp();

drop policy if exists vendor_agreements_read on public.vendor_agreements;
drop policy if exists vendor_agreements_sign on public.vendor_agreements;
drop policy if exists vendor_agreements_admin on public.vendor_agreements;
-- a vendor sees their own; Ashleigh sees all
create policy vendor_agreements_read on public.vendor_agreements for select to authenticated
  using (public.is_admin() or vendor_id = public.my_vendor_id());
-- only an approved vendor can sign, and only for their own business
create policy vendor_agreements_sign on public.vendor_agreements for insert to authenticated
  with check (vendor_id = public.my_vendor_id() and public.is_active());
-- signed agreements can't be edited; only Ashleigh can remove one
create policy vendor_agreements_admin on public.vendor_agreements for delete to authenticated
  using (public.is_admin());

grant select, insert, delete on public.vendor_agreements to authenticated;
revoke all on public.vendor_agreements from anon;
revoke execute on function public.vendor_agreements_stamp() from public, anon, authenticated;

-- =====================================================================
-- File storage (private buckets)
--   quotes/<bid id>/<file>          vendor uploads, agent on the project reads
--   vendor-files/<vendor id>/<file> insurance certificates: vendor and Ashleigh
--   vendor-photos/<vendor id>/<file> portfolio photos: anyone signed in can view
-- =====================================================================
insert into storage.buckets (id, name, public) values
  ('quotes', 'quotes', false), ('vendor-files', 'vendor-files', false), ('vendor-photos', 'vendor-photos', false)
on conflict (id) do nothing;

drop policy if exists orbyt_quotes_read   on storage.objects;
drop policy if exists orbyt_quotes_write  on storage.objects;
drop policy if exists orbyt_quotes_change on storage.objects;
drop policy if exists orbyt_quotes_remove on storage.objects;
drop policy if exists orbyt_vfiles_rw     on storage.objects;
drop policy if exists orbyt_photos_read   on storage.objects;
drop policy if exists orbyt_photos_write  on storage.objects;
drop policy if exists orbyt_photos_remove on storage.objects;

create policy orbyt_quotes_read on storage.objects for select to authenticated
  using (bucket_id = 'quotes' and exists (
    select 1 from public.bids b where b.id::text = (storage.foldername(name))[1]
      and (b.vendor_id = public.my_vendor_id() or public.on_project(b.project_id) or public.is_admin())));
create policy orbyt_quotes_write on storage.objects for insert to authenticated
  with check (bucket_id = 'quotes' and exists (
    select 1 from public.bids b where b.id::text = (storage.foldername(name))[1]
      and (b.vendor_id = public.my_vendor_id() or public.is_admin())));
create policy orbyt_quotes_change on storage.objects for update to authenticated
  using (bucket_id = 'quotes' and exists (
    select 1 from public.bids b where b.id::text = (storage.foldername(name))[1]
      and (b.vendor_id = public.my_vendor_id() or public.is_admin())));
create policy orbyt_quotes_remove on storage.objects for delete to authenticated
  using (bucket_id = 'quotes' and exists (
    select 1 from public.bids b where b.id::text = (storage.foldername(name))[1]
      and (b.vendor_id = public.my_vendor_id() or public.is_admin())));

create policy orbyt_vfiles_rw on storage.objects for all to authenticated
  using (bucket_id = 'vendor-files' and ((storage.foldername(name))[1] = public.my_vendor_id()::text or public.is_admin()))
  with check (bucket_id = 'vendor-files' and ((storage.foldername(name))[1] = public.my_vendor_id()::text or public.is_admin()));

create policy orbyt_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'vendor-photos');
create policy orbyt_photos_write on storage.objects for insert to authenticated
  with check (bucket_id = 'vendor-photos' and ((storage.foldername(name))[1] = public.my_vendor_id()::text or public.is_admin()));
create policy orbyt_photos_remove on storage.objects for delete to authenticated
  using (bucket_id = 'vendor-photos' and ((storage.foldername(name))[1] = public.my_vendor_id()::text or public.is_admin()));

-- =====================================================================
-- Notification emails (Resend), from update 4
-- =====================================================================
-- Before this works, store the Resend key once (a separate SQL snippet, with your real key):
--   select vault.create_secret('re_your_key_here', 'resend_api_key', 'Resend key for Orbyt notification emails');

create extension if not exists pg_net;

-- Settings for every email. Change portal_url here when the portal moves to portal.orbytconnect.com.
insert into public.settings (key, value, is_public)
values ('email', jsonb_build_object(
  'enabled', true,
  'portal_url', 'https://portal.orbytconnect.com',
  'from', 'Orbyt <ashleigh@orbytconnect.com>',
  'admin', 'ashleigh@orbytconnect.com',
  'logo', 'https://portal.orbytconnect.com/orbyt-logo-email.png'), false)
on conflict (key) do nothing;

-- A record of every notification, so you can see what went out (Table Editor, email_log).
create table if not exists public.email_log (
  id          bigint generated always as identity primary key,
  sent_at     timestamptz not null default now(),
  kind        text,
  to_email    text,
  subject     text,
  status      text,
  request_id  bigint
);
alter table public.email_log enable row level security;
drop policy if exists email_log_admin on public.email_log;
create policy email_log_admin on public.email_log for select to authenticated using (public.is_admin());
grant select on public.email_log to authenticated;
revoke all on public.email_log from anon;

-- ---------- building blocks ----------
create or replace function public.h(t text) returns text language sql immutable set search_path = '' as $$
  select replace(replace(replace(replace(coalesce(t, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;')
$$;
create or replace function public.ep(t text) returns text language sql immutable set search_path = '' as $$
  select '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">' || coalesce(t, '') || '</p>'
$$;
create or replace function public.first_name(t text) returns text language sql immutable set search_path = '' as $$
  select coalesce(nullif(split_part(trim(coalesce(t, '')), ' ', 1), ''), 'there')
$$;
create or replace function public.money_text(n numeric) returns text language sql immutable set search_path = '' as $$
  select case when n is null then '' else '$' || trim(to_char(n, 'FM999,999,990')) end
$$;
create or replace function public.date_text(d date) returns text language sql immutable set search_path = '' as $$
  select case when d is null then '' else trim(to_char(d, 'FMMonth FMDD')) end
$$;

-- Sends one branded email to each address in p_to.
create or replace function public.orbyt_email(p_to text[], p_subject text, p_heading text, p_body text, p_button text, p_kind text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  cfg  jsonb;
  k    text;
  addr text;
  html text;
  rid  bigint;
begin
  select value into cfg from public.settings where key = 'email';
  if cfg is null or coalesce((cfg ->> 'enabled')::boolean, false) = false then return; end if;
  html := '<div style="background:#F6F4EA;padding:32px 16px;font-family:Arial,Helvetica,sans-serif;color:#18314F">'
       || '<div style="max-width:520px;margin:0 auto;background:#ffffff;border-radius:12px;padding:32px">'
       || '<img src="' || (cfg ->> 'logo') || '" width="180" alt="Orbyt" style="display:block;width:180px;max-width:100%;height:auto;border:0;margin:0 0 24px">'
       || '<h1 style="font-size:22px;font-weight:500;margin:0 0 12px;color:#18314F">' || public.h(p_heading) || '</h1>'
       || p_body
       || '<p style="margin:20px 0 24px"><a href="' || (cfg ->> 'portal_url') || '" style="background:#18314F;color:#ffffff;text-decoration:none;padding:12px 24px;border-radius:999px;font-size:15px;display:inline-block">' || public.h(p_button) || '</a></p>'
       || '<p style="font-size:14px;line-height:1.6;color:#2C4260;margin:0">Questions? Just reply. Ashleigh at Orbyt</p>'
       || '</div></div>';
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  for addr in select distinct lower(trim(x)) from unnest(p_to) as x where x is not null and trim(x) like '%_@_%.%' loop
    begin
      if k is null then
        insert into public.email_log (kind, to_email, subject, status) values (p_kind, addr, p_subject, 'not sent: Resend key missing');
        continue;
      end if;
      select net.http_post(
        url     := 'https://api.resend.com/emails',
        headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
        body    := jsonb_build_object('from', cfg ->> 'from', 'to', jsonb_build_array(addr), 'reply_to', cfg ->> 'admin',
                                      'subject', p_subject, 'html', html)
      ) into rid;
      insert into public.email_log (kind, to_email, subject, status, request_id) values (p_kind, addr, p_subject, 'queued', rid);
    exception when others then
      raise warning 'Orbyt email not sent to %: %', addr, sqlerrm;
    end;
  end loop;
exception when others then
  raise warning 'Orbyt email not sent: %', sqlerrm;
end $$;

-- Who hears about a project: the agent, plus anyone shared on it with "Gets emails" on.
create or replace function public.project_recipients(pid uuid) returns text[] language sql stable security definer set search_path = '' as $$
  select array_remove(array[p.agent_email]
         || coalesce((select array_agg(m.email) from public.project_members m where m.project_id = pid and m.notify), '{}'), null)
    from public.projects p where p.id = pid
$$;
create or replace function public.vendor_email(vid uuid) returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select u.email from auth.users u where u.id = v.user_id), v.email) from public.vendors v where v.id = vid
$$;
create or replace function public.admin_email() returns text language sql stable security definer set search_path = '' as $$
  select value ->> 'admin' from public.settings where key = 'email'
$$;

-- ---------- bids: requests, bids, picks, confirmations, finished jobs ----------
create or replace function public.bids_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare
  p      public.projects%rowtype;
  v      public.vendors%rowtype;
  vname  text;
  cat    text := lower(new.category);
  place  text;
  team   text[];
begin
  select * into p from public.projects where id = new.project_id;
  if p.id is null then return new; end if;
  select * into v from public.vendors where id = new.vendor_id;
  vname := coalesce(v.name, new.vendor_name, 'A vendor');
  place := '<b>' || public.h(p.address) || '</b>';
  team  := public.project_recipients(p.id);

  -- a new introduction: the vendor gets a bid request
  if tg_op = 'INSERT' then
    if new.status = 'requested' and v.id is not null then
      perform public.orbyt_email(array[public.vendor_email(v.id)],
        'New bid request: ' || new.category || ' at ' || p.address, 'New bid request',
        public.ep('Hi ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || ', ' || public.h(p.agent_name) || ' needs ' || public.h(cat)
                  || ' at ' || place || case when p.target_date is not null then ', with a target date of ' || public.date_text(p.target_date) else '' end || '.')
        || case when coalesce(new.intro_note, '') <> '' then public.ep('A note from Ashleigh: &ldquo;' || public.h(new.intro_note) || '&rdquo;') else '' end
        || public.ep('Sign in to see the details and send your bid. A PDF or a clear photo of your quote works.'),
        'See the request', 'bid_request');
    elsif new.status = 'submitted' then
      perform public.orbyt_email(team, 'New ' || cat || ' bid for ' || p.address, 'A new bid is in',
        public.ep(public.h(vname) || ' sent a ' || public.h(cat) || ' bid for ' || place || ': ' || public.money_text(new.amount) || '.')
        || public.ep('Sign in to compare it with the others and add your pick to the team.'),
        'Compare bids', 'bid_in');
    end if;
    return new;
  end if;

  if new.status is distinct from old.status then
    if new.status = 'submitted' and old.status in ('requested', 'changes') then
      perform public.orbyt_email(team,
        case when old.status = 'changes' then 'Updated ' else 'New ' end || cat || ' bid for ' || p.address,
        case when old.status = 'changes' then 'An updated bid is in' else 'A new bid is in' end,
        public.ep(public.h(vname) || case when old.status = 'changes' then ' updated their ' else ' sent a ' end || public.h(cat) || ' bid for ' || place
                  || ': ' || public.money_text(new.amount) || case when new.available_from is not null then ', and they can start ' || public.date_text(new.available_from) else '' end || '.')
        || public.ep('Sign in to see their quote, compare it with the others and add your pick to the team.'),
        'Compare bids', 'bid_in');
    elsif new.status = 'changes' and v.id is not null then
      perform public.orbyt_email(array[public.vendor_email(v.id)], 'Changes requested on your ' || cat || ' bid', 'They asked for a change',
        public.ep('Hi ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || ', ' || public.h(coalesce(new.changes_by, p.agent_name)) || ' asked for a change to your ' || public.h(cat) || ' bid for ' || place || '.')
        || case when coalesce(new.change_note, '') <> '' then public.ep('&ldquo;' || public.h(new.change_note) || '&rdquo;') else '' end
        || public.ep('Sign in to send an updated bid.'),
        'Update my bid', 'changes');
    elsif new.status = 'chosen' and v.id is not null then
      perform public.orbyt_email(array[public.vendor_email(v.id)], 'You''re on the team for ' || p.address, 'You''re on the team',
        public.ep('Good news, ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || '. ' || public.h(p.agent_name) || ' picked you for the ' || public.h(cat) || ' at ' || place || '.')
        || public.ep('Sign in to confirm the job and propose a start date. Then reach out to ' || public.h(public.first_name(p.agent_name)) || ' to schedule, and share your agreement and payment details with the client directly.'),
        'Confirm the job', 'chosen');
    elsif new.status = 'passed' and old.status in ('submitted', 'changes') and v.id is not null then
      perform public.orbyt_email(array[public.vendor_email(v.id)], 'An update on your ' || cat || ' bid for ' || p.address, 'Thanks for bidding',
        public.ep('Hi ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || ', the client went with another vendor for the ' || public.h(cat) || ' at ' || place || ' this time.')
        || public.ep('Thanks for sending such a quick bid. I''ll keep introducing you to agents who need what you do.'),
        'See my requests', 'passed');
    elsif new.status = 'selected' then
      perform public.orbyt_email(team, vname || ' confirmed the ' || cat || ' at ' || p.address, 'Booked and confirmed',
        public.ep(public.h(vname) || ' confirmed the ' || public.h(cat) || ' at ' || place
                  || case when new.start_date is not null then ' and proposed starting ' || public.date_text(new.start_date) else '' end || '.')
        || case when coalesce(new.confirm_note, '') <> '' then public.ep('Their note: &ldquo;' || public.h(new.confirm_note) || '&rdquo;') else '' end
        || public.ep('They''ll reach out to schedule and send their agreement and payment details to your client.'),
        'See the project', 'confirmed');
    elsif new.status = 'declined' and old.status in ('chosen', 'selected') then
      perform public.orbyt_email(team || array[public.admin_email()], vname || ' can''t take the ' || cat || ' at ' || p.address, 'A vendor had to step back',
        public.ep(public.h(vname) || ' let us know they can''t do the ' || public.h(cat) || ' at ' || place
                  || case when coalesce(new.decline_reason, '') <> '' then ' (' || public.h(lower(new.decline_reason)) || ')' else '' end || '.')
        || public.ep('The other bids are open again, so you can pick someone else, or ask Ashleigh for another option.'),
        'See the project', 'stepped_back');
    end if;
  end if;

  -- the vendor reported the job done and the final amount
  if new.final_reported_at is distinct from old.final_reported_at and new.final_reported_by = 'vendor' and new.final_reported_at is not null then
    perform public.orbyt_email(team, 'Confirm the final amount for ' || p.address, vname || ' finished the job',
      public.ep(public.h(vname) || ' marked the ' || public.h(cat) || ' at ' || place || ' complete, with a final invoice of ' || public.money_text(new.final_amount) || '.')
      || public.ep('Sign in to confirm the amount, and leave a quick review. It helps other agents pick great vendors.'),
      'Confirm and review', 'job_done');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt bid email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists bids_notify on public.bids;
create trigger bids_notify after insert or update on public.bids
  for each row execute function public.bids_notify();

-- ---------- sign-ups and approvals ----------
create or replace function public.profiles_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare
  meta jsonb;
  who  text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'pending' then
      select raw_user_meta_data into meta from auth.users where id = new.id;
      who := coalesce(nullif(trim(meta ->> 'company'), ''), new.full_name, new.email);
      perform public.orbyt_email(array[public.admin_email()],
        'New ' || new.role || ' sign-up: ' || who, 'New ' || new.role || ' sign-up',
        public.ep('<b>' || public.h(who) || '</b>' || case when new.role = 'vendor' and coalesce(meta ->> 'full_name', '') <> '' then ' (' || public.h(meta ->> 'full_name') || ')' else '' end
                  || ' just joined as ' || case when new.role = 'vendor' then 'a vendor partner' else 'an agent' end || '. ' || public.h(new.email)
                  || case when coalesce(new.phone, '') <> '' then ', ' || public.h(new.phone) else '' end || '.')
        || case when coalesce(meta ->> 'services', '') <> '' then public.ep('Services: ' || public.h(array_to_string(public.jsonb_text_array(meta -> 'services'), ', '))) else '' end
        || case when cardinality(new.areas) > 0 then public.ep('Areas: ' || public.h(array_to_string(new.areas, ', '))) else '' end
        || case when coalesce(new.brokerage, '') <> '' then public.ep('Brokerage: ' || public.h(new.brokerage)) else '' end,
        'Review in Orbyt', 'admin_signup');
    end if;
    return new;
  end if;
  if new.status = 'active' and old.status = 'pending' then
    if new.role = 'vendor' then
      perform public.orbyt_email(array[new.email], 'You''re approved for the Orbyt network', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner.')
        || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'agent' then
      perform public.orbyt_email(array[new.email], 'You''re approved for Orbyt', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Your Orbyt account is ready. Add your first project with the address and what the home needs, and I''ll start lining up vendors matched to it.')
        || public.ep('You''ll get an email here as soon as bids come in.'),
        'Start a project', 'approved');
    end if;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt sign-up email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists profiles_notify on public.profiles;
create trigger profiles_notify after insert or update of status on public.profiles
  for each row execute function public.profiles_notify();

-- ---------- a project is shared with someone ----------
create or replace function public.members_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare
  p          public.projects%rowtype;
  has_login  boolean;
begin
  select * into p from public.projects where id = new.project_id;
  if p.id is null or lower(new.email) = lower(coalesce(p.agent_email, '')) then return new; end if;
  has_login := exists (select 1 from auth.users where lower(email) = lower(new.email));
  perform public.orbyt_email(array[new.email], p.agent_name || ' shared ' || p.address || ' with you', 'You''ve been added to a project',
    public.ep('Hi ' || public.h(public.first_name(new.name)) || ', ' || public.h(p.agent_name) || ' added you to <b>' || public.h(p.address) || '</b> on Orbyt as ' || public.h(lower(new.role)) || '.')
    || public.ep('You can see the vendors, compare bids and follow along as the team comes together.')
    || case when has_login then public.ep('Sign in with ' || public.h(new.email) || ' to see it.')
            else public.ep('Create your account with this email, ' || public.h(new.email) || ', and you''ll land right on the project. No approval wait.') end,
    case when has_login then 'See the project' else 'Create my account' end, 'shared');
  return new;
exception when others then
  raise warning 'Orbyt sharing email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists members_notify on public.project_members;
create trigger members_notify after insert on public.project_members
  for each row execute function public.members_notify();

-- ---------- for Ashleigh: new projects from agents, signed agreements ----------
create or replace function public.projects_notify() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() then return new; end if;
  perform public.orbyt_email(array[public.admin_email()], 'New project from ' || new.agent_name || ': ' || new.address, 'A new project needs matching',
    public.ep(public.h(new.agent_name) || ' added <b>' || public.h(new.address) || '</b>' || case when coalesce(new.area, '') <> '' then ' in ' || public.h(new.area) else '' end
              || case when new.target_date is not null then ', target date ' || public.date_text(new.target_date) else '' end || '.')
    || public.ep('Needs: ' || public.h(array_to_string(new.categories, ', ')))
    || case when coalesce(new.notes, '') <> '' then public.ep('Notes: ' || public.h(new.notes)) else '' end,
    'Start matching', 'admin_project');
  return new;
exception when others then
  raise warning 'Orbyt project email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists projects_notify on public.projects;
create trigger projects_notify after insert on public.projects
  for each row execute function public.projects_notify();

create or replace function public.agreements_notify() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.orbyt_email(array[public.admin_email()], new.legal_name || ' signed the vendor agreement', 'Vendor agreement signed',
    public.ep('<b>' || public.h(new.legal_name) || '</b> signed the Vendor Network Agreement. Signed by ' || public.h(new.signer_name)
              || case when coalesce(new.signer_title, '') <> '' then ', ' || public.h(new.signer_title) else '' end || '.')
    || public.ep('They''re ready for introductions. The signed copy is on their vendor card.'),
    'See their profile', 'admin_agreement');
  return new;
exception when others then
  raise warning 'Orbyt agreement email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists agreements_notify on public.vendor_agreements;
create trigger agreements_notify after insert on public.vendor_agreements
  for each row execute function public.agreements_notify();

-- these helpers are for the database only
revoke execute on function public.orbyt_email(text[], text, text, text, text, text) from public, anon, authenticated;
revoke execute on function public.project_recipients(uuid) from public, anon, authenticated;
revoke execute on function public.vendor_email(uuid) from public, anon, authenticated;
revoke execute on function public.admin_email() from public, anon, authenticated;
revoke execute on function public.bids_notify() from public, anon, authenticated;
revoke execute on function public.profiles_notify() from public, anon, authenticated;
revoke execute on function public.members_notify() from public, anon, authenticated;
revoke execute on function public.projects_notify() from public, anon, authenticated;
revoke execute on function public.agreements_notify() from public, anon, authenticated;

-- Done. Next: sign up in the portal as ashleigh@orbytconnect.com, then run
-- make-me-admin.sql once to turn that account into the admin account.

-- ---------- Insurance by trade group: vendors upload, Ashleigh verifies, reminders run daily ----------
-- vendor's current certificate: {path, name, expires, uploadedAt}
alter table public.vendor_private add column if not exists insurance jsonb not null default '{}';
-- Ashleigh's check (only she can write vendor_admin)
alter table public.vendor_admin add column if not exists insurance_verified_path text;
alter table public.vendor_admin add column if not exists insurance_verified_at   timestamptz;
alter table public.vendor_admin add column if not exists insurance_expires       date;
alter table public.vendor_admin add column if not exists insurance_note          text;
alter table public.vendor_admin add column if not exists insurance_note_at       timestamptz;

create table if not exists public.insurance_reminders (
  vendor_id  uuid not null references public.vendors (id) on delete cascade,
  kind       text not null,
  sent_at    timestamptz not null default now(),
  primary key (vendor_id, kind)
);
alter table public.insurance_reminders enable row level security;
drop policy if exists insurance_reminders_admin on public.insurance_reminders;
create policy insurance_reminders_admin on public.insurance_reminders for select to authenticated using (public.is_admin());
grant select on public.insurance_reminders to authenticated;
revoke all on public.insurance_reminders from anon;

-- Trade groups. Keep these lists in step with INS_GROUPS in the portal code (src/live.js).
create or replace function public.insurance_trades(services text[], grp text) returns text[]
language sql immutable set search_path = '' as $$
  select coalesce(array_agg(s order by s), '{}') from unnest(coalesce(services, '{}')) s
  where lower(trim(s)) = any (case grp
    when 'high' then array['general contractor / remodeling','roofing','plumbing','electric','hvac','concrete','flooring','drywall',
                           'fencing','garage doors','appliance repair','solar panel cleaning','pest control','tree service']
    when 'mid'  then array['handyman','pool services','moving','junk removal','gutter cleaning','pressure washing','window cleaning',
                           'staging','landscaping']
    else array[]::text[] end)
$$;
create or replace function public.insurance_group(services text[]) returns text
language sql immutable set search_path = '' as $$
  select case when cardinality(public.insurance_trades(services, 'high')) > 0 then 'high'
              when cardinality(public.insurance_trades(services, 'mid'))  > 0 then 'mid' else 'low' end
$$;

-- Emails when a certificate comes in, when Ashleigh asks for a fix, and when she confirms it
create or replace function public.insurance_upload_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare vname text;
begin
  if coalesce(new.insurance ->> 'path', '') <> '' and new.insurance ->> 'path' is distinct from old.insurance ->> 'path' then
    select name into vname from public.vendors where id = new.vendor_id;
    perform public.orbyt_email(array[public.admin_email()], vname || ' uploaded their insurance', 'Insurance to check',
      public.ep('<b>' || public.h(vname) || '</b> uploaded a certificate of insurance'
        || case when coalesce(new.insurance ->> 'expires', '') <> '' then ', good through ' || public.h(to_char((new.insurance ->> 'expires')::date, 'FMMonth FMDD, YYYY')) else '' end || '.')
      || public.ep('Open it from your dashboard, check that Orbyt LLC is listed, and click Verified.'),
      'Check it now', 'admin_insurance');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt insurance email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists insurance_upload_notify on public.vendor_private;
create trigger insurance_upload_notify after update of insurance on public.vendor_private
  for each row execute function public.insurance_upload_notify();

create or replace function public.insurance_check_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype;
begin
  select * into v from public.vendors where id = new.vendor_id;
  if new.insurance_note_at is distinct from old.insurance_note_at and coalesce(new.insurance_note, '') <> '' then
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'Your insurance certificate needs another look', 'One fix on your insurance',
      public.ep('Hi ' || public.h(public.first_name(v.contact_name)) || ', thanks for sending your certificate of insurance. It needs one change before I can mark it complete:')
      || public.ep('<i>' || public.h(new.insurance_note) || '</i>')
      || public.ep('Sign in to copy a ready-made request for your insurance agent, then upload the new certificate.'),
      'Upload a new certificate', 'insurance_fix');
  elsif new.insurance_verified_at is distinct from old.insurance_verified_at and new.insurance_verified_at is not null then
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'Your insurance is all set', 'Insurance confirmed',
      public.ep('Hi ' || public.h(public.first_name(v.contact_name)) || ', your certificate of insurance is confirmed'
        || case when new.insurance_expires is not null then ', good through ' || to_char(new.insurance_expires, 'FMMonth FMDD, YYYY') else '' end
        || '. I''ll remind you before it expires.'),
      'Go to Orbyt', 'insurance_ok');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt insurance email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists insurance_check_notify on public.vendor_admin;
create trigger insurance_check_notify after update of insurance_note_at, insurance_verified_at on public.vendor_admin
  for each row execute function public.insurance_check_notify();

-- Daily reminders: missing certificates, expiring soon, expired. Each one goes out once.
create or replace function public.insurance_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare
  r        record;
  grp      text;
  trades   text;
  cur      jsonb;
  has_file boolean;
  verified boolean;
  exp      date;
  due      date;
  n_up     integer;
  last_up  timestamptz;
  ask      text;
  sent     integer := 0;
begin
  for r in
    select v.id, v.name, v.services, v.contact_name, a.approved_at, a.insurance_verified_path, a.insurance_expires,
           a.insurance_note_at, coalesce(p.insurance, '{}'::jsonb) as insurance
      from public.vendors v
      join public.vendor_admin a on a.vendor_id = v.id and a.approved
      left join public.vendor_private p on p.vendor_id = v.id
      join public.profiles pr on pr.id = v.user_id and pr.status = 'active'
  loop
    grp := public.insurance_group(r.services);
    trades := lower(array_to_string(public.insurance_trades(r.services, grp), ', '));
    cur := r.insurance;
    has_file := coalesce(cur ->> 'path', '') <> ''
                and (r.insurance_note_at is null or r.insurance_note_at < coalesce((cur ->> 'uploadedAt')::timestamptz, '-infinity'));
    verified := has_file and r.insurance_verified_path = cur ->> 'path';
    exp := case when verified then r.insurance_expires else nullif(cur ->> 'expires', '')::date end;
    due := (coalesce(r.approved_at, now()) + interval '30 days')::date;

    if not has_file then
      -- up to four nudges, a week apart, starting two days after approval
      select count(*), max(sent_at) into n_up, last_up from public.insurance_reminders where vendor_id = r.id and kind like 'upload:%';
      if n_up < 4 and coalesce(r.approved_at, now()) < now() - interval '2 days' and (last_up is null or last_up < now() - interval '6 days') then
        ask := case grp
          when 'high' then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured before I can send you introductions.'
          when 'mid'  then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured by '
                           || to_char(due, 'FMMonth FMDD') || '. Introductions keep coming until then.'
          else 'Orbyt needs a current certificate of your general liability insurance' || ' by ' || to_char(due, 'FMMonth FMDD') || '.' end;
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your Orbyt insurance certificate', 'Quick insurance step',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', ' || ask)
          || public.ep('Sign in to copy a ready-made email to your insurance agent. They can usually send the certificate the same day. Then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_upload');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'upload:' || (n_up + 1)) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif exp is not null and exp < current_date then
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id and kind = 'expired:' || exp) then
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your insurance certificate has expired', 'Time for a new certificate',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt expired on '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '.'
            || case when grp <> 'low' then ' New introductions are paused until the renewed certificate is in.' else '' end)
          || public.ep('Ask your insurance agent for the renewed certificate (sign in to copy a ready-made request), then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_expired');
        perform public.orbyt_email(array[public.admin_email()], r.name || '''s insurance expired', 'Insurance expired',
          public.ep('<b>' || public.h(r.name) || '</b>''s certificate of insurance expired on ' || to_char(exp, 'FMMonth FMDD, YYYY') || '. They''ve been asked to upload the renewal.'),
          'See their profile', 'admin_insurance');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expired:' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif verified and exp is not null and exp <= current_date + 30 then
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id and kind = 'expiring:' || exp) then
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your insurance renews soon', 'Insurance renewal coming up',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt is good through '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '. Once your policy renews, please upload the new certificate so introductions keep coming.'),
          'Upload my certificate', 'insurance_expiring');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expiring:' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.insurance_reminders_run() from public, anon, authenticated;
revoke execute on function public.insurance_upload_notify() from public, anon, authenticated;
revoke execute on function public.insurance_check_notify() from public, anon, authenticated;

-- Run the reminders every morning (9:05am Pacific in summer, 8:05am in winter)
do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('orbyt-insurance-reminders', '5 16 * * *', 'select public.insurance_reminders_run()');
exception when others then
  raise warning 'Daily insurance reminders were not scheduled (%). In Supabase, turn on the pg_cron extension under Database, Extensions, then run this script again.', sqlerrm;
end $$;

-- ---------- Ashleigh can delete an agent or vendor (handy for test accounts) ----------
-- Removes the login and profile. For a vendor, also their vendor profile, bids, reviews and notes.
-- For an agent, their projects are deleted only when p_projects is true; otherwise they stay in Ashleigh's desk.
-- Terms of Use acceptance records are kept (with the email) as a record of what was agreed.
create or replace function public.admin_delete_account(p_user uuid default null, p_vendor uuid default null, p_projects boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare vid uuid := p_vendor;
begin
  if not public.is_admin() then raise exception 'Only Orbyt can delete accounts.'; end if;
  if p_user is not null and p_user = auth.uid() then raise exception 'You can''t delete your own account.'; end if;
  if p_user is not null and exists (select 1 from public.profiles where id = p_user and role = 'admin') then
    raise exception 'Admin accounts can''t be deleted here.';
  end if;
  if vid is null and p_user is not null then select id into vid from public.vendors where user_id = p_user; end if;
  if p_user is null and vid is not null then select user_id into p_user from public.vendors where id = vid; end if;
  if vid is not null then
    delete from public.bids where vendor_id = vid;
    delete from public.vendors where id = vid;
  end if;
  if p_user is not null then
    if p_projects then delete from public.projects where agent_id = p_user; end if;
    delete from auth.users where id = p_user;
  end if;
end $$;
revoke execute on function public.admin_delete_account(uuid, uuid, boolean) from public, anon;
grant execute on function public.admin_delete_account(uuid, uuid, boolean) to authenticated;

-- ---------- Keep projects and vendor records in step when someone updates their details ----------
create or replace function public.profiles_sync() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.role = 'agent' then
    update public.projects set
      agent_name  = case when new.full_name is distinct from old.full_name and coalesce(new.full_name, '') <> '' then new.full_name else agent_name end,
      agent_phone = case when new.phone is distinct from old.phone then new.phone else agent_phone end,
      brokerage   = case when new.brokerage is distinct from old.brokerage then new.brokerage else brokerage end,
      agent_email = case when new.email is distinct from old.email then new.email else agent_email end
    where agent_id = new.id;
  end if;
  if new.role = 'vendor' then
    update public.vendors set
      contact_name = case when new.full_name is distinct from old.full_name and coalesce(new.full_name, '') <> '' then new.full_name else contact_name end,
      phone        = case when new.phone is distinct from old.phone then new.phone else phone end,
      email        = case when new.email is distinct from old.email then new.email else email end
    where user_id = new.id;
  end if;
  if new.email is distinct from old.email then
    update public.project_members set email = new.email where user_id = new.id;
  end if;
  return new;
end $$;
drop trigger if exists profiles_sync on public.profiles;
create trigger profiles_sync after update of full_name, phone, brokerage, email on public.profiles
  for each row execute function public.profiles_sync();

-- When a login email changes (the person confirmed a new address, or Ashleigh changed it), update their profile too
create or replace function public.auth_email_sync() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email is distinct from old.email and new.email is not null then
    update public.profiles set email = lower(new.email) where id = new.id;
  end if;
  return new;
end $$;
drop trigger if exists on_auth_email_change on auth.users;
create trigger on_auth_email_change after update of email on auth.users
  for each row execute function public.auth_email_sync();

-- Ashleigh changes someone's login email for them (no confirmation step, so double-check the spelling)
create or replace function public.admin_set_email(p_user uuid, p_email text)
returns void language plpgsql security definer set search_path = '' as $$
declare em text := lower(trim(p_email));
begin
  if not public.is_admin() then raise exception 'Only Orbyt can change someone''s login email.'; end if;
  if em is null or em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That email doesn''t look right.'; end if;
  if exists (select 1 from auth.users where lower(email) = em and id <> p_user) then
    raise exception 'That email already has an Orbyt account.';
  end if;
  update auth.users set email = em, updated_at = now() where id = p_user;
  if to_regclass('auth.identities') is not null then
    execute 'update auth.identities set identity_data = identity_data || jsonb_build_object(''email'', $1), updated_at = now()
             where user_id = $2 and provider = ''email''' using em, p_user;
  end if;
end $$;
revoke execute on function public.admin_set_email(uuid, text) from public, anon;
grant execute on function public.admin_set_email(uuid, text) to authenticated;
revoke execute on function public.profiles_sync() from public, anon, authenticated;
revoke execute on function public.auth_email_sync() from public, anon, authenticated;

-- ---------- Bid request reminders: a nudge to the vendor after 2 days, and a daily heads-up to Ashleigh ----------
create table if not exists public.reminders_sent (
  key      text primary key,
  sent_at  timestamptz not null default now()
);
alter table public.reminders_sent enable row level security;
drop policy if exists reminders_sent_admin on public.reminders_sent;
create policy reminders_sent_admin on public.reminders_sent for select to authenticated using (public.is_admin());
grant select on public.reminders_sent to authenticated;
revoke all on public.reminders_sent from anon;

create or replace function public.bid_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare
  r      record;
  k      text;
  lines  text := '';
  n      integer := 0;
begin
  for r in
    select b.id, b.status, b.category, p.address, p.agent_name, p.target_date, v.id as vid, v.name as vname, v.contact_name,
           coalesce(case when b.status = 'changes' then b.changes_at end, b.introduced_at, b.requested_at) as since
      from public.bids b
      join public.projects p on p.id = b.project_id and not p.listed
      join public.vendors v on v.id = b.vendor_id
     where b.status in ('requested', 'changes')
  loop
    continue when r.since is null or r.since > now() - interval '2 days';
    k := 'bid:' || r.id || ':' || r.status || ':' || floor(extract(epoch from r.since))::bigint;
    continue when exists (select 1 from public.reminders_sent where key = k);
    perform public.orbyt_email(array[public.vendor_email(r.vid)],
      'Reminder: ' || r.category || ' bid for ' || r.address,
      case when r.status = 'changes' then 'A bid update is waiting' else 'A bid request is waiting' end,
      public.ep('Hi ' || public.h(public.first_name(coalesce(r.contact_name, r.vname))) || ', ' || public.h(r.agent_name)
        || case when r.status = 'changes' then ' is still waiting on the change to your ' else ' is still waiting on your ' end
        || public.h(lower(r.category)) || ' bid for <b>' || public.h(r.address) || '</b>'
        || case when r.target_date is not null then ', with a target date of ' || public.date_text(r.target_date) else '' end || '.')
      || public.ep('Sign in to send it. If you can''t take this one, let them know there so they can line up someone else.'),
      'Send my bid', 'bid_reminder');
    insert into public.reminders_sent (key) values (k) on conflict do nothing;
    lines := lines || '<li>' || public.h(r.vname) || ': ' || public.h(r.category) || ' at ' || public.h(r.address)
             || case when r.status = 'changes' then ' (change requested)' else '' end || '</li>';
    n := n + 1;
  end loop;
  if n > 0 then
    perform public.orbyt_email(array[public.admin_email()],
      n || case when n = 1 then ' bid request is' else ' bid requests are' end || ' waiting on vendors',
      'Bids waiting on vendors',
      public.ep('These have gone 2 days without a bid. Each vendor just got a reminder:')
      || '<ul style="font-size:15px;line-height:1.6;margin:0 0 16px;padding-left:20px">' || lines || '</ul>'
      || public.ep('If one stays quiet, you can nudge them from your dashboard or introduce someone else.'),
      'Open your dashboard', 'admin_bid_reminder');
  end if;
  return n;
end $$;
revoke execute on function public.bid_reminders_run() from public, anon, authenticated;

-- Run it every morning, alongside the insurance reminders
do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('orbyt-bid-reminders', '10 16 * * *', 'select public.bid_reminders_run()');
exception when others then
  raise warning 'Daily bid reminders were not scheduled (%). In Supabase, turn on the pg_cron extension under Database, Extensions, then run this script again.', sqlerrm;
end $$;

-- ---------- Vendor Review & Agree details (business name, authority, marketing opt-out) ----------
alter table public.vendor_private add column if not exists legal_name        text;
alter table public.vendor_private add column if not exists dba               text;
alter table public.vendor_private add column if not exists business_type     text;
alter table public.vendor_private add column if not exists signer_title      text;
alter table public.vendor_private add column if not exists marketing_opt_out boolean not null default false;

-- what each acceptance was agreed on behalf of
alter table public.terms_acceptances add column if not exists on_behalf_of        text;
alter table public.terms_acceptances add column if not exists signer_title        text;
alter table public.terms_acceptances add column if not exists authority_confirmed boolean not null default false;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  m        jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  r        text  := case when m ->> 'role' = 'vendor' then 'vendor' else 'agent' end;
  em       text  := lower(new.email);
  invited  boolean;
  v_id     uuid;
begin
  -- agents who are already on a project (shared with them, or imported/added by Orbyt under their email)
  -- and vendors Orbyt already approved skip the approval wait
  invited := (r = 'agent' and (
    exists (select 1 from public.project_members where lower(email) = em)
    or exists (select 1 from public.default_shares where lower(email) = em)
    or exists (select 1 from public.projects where agent_id is null and lower(agent_email) = em)))
    or (r = 'vendor' and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                                 where v.user_id is null and lower(v.email) = em and a.approved));

  insert into public.profiles (id, role, status, full_name, email, phone, brokerage, areas, approved_at)
  values (new.id, r, case when invited then 'active' else 'pending' end,
          nullif(trim(m ->> 'full_name'), ''), em, m ->> 'phone', m ->> 'brokerage',
          public.jsonb_text_array(m -> 'areas'), case when invited then now() end)
  on conflict (id) do nothing;

  update public.project_members set user_id = new.id where user_id is null and lower(email) = em;
  if r = 'agent' then
    update public.projects set agent_id = new.id where agent_id is null and lower(agent_email) = em;
  end if;

  if r = 'vendor' then
    select id into v_id from public.vendors where user_id is null and lower(email) = em limit 1;
    if v_id is null then
      insert into public.vendors (user_id, name, contact_name, email, phone, website, services, areas,
                                  years_in_business, team_size, lead_time, works_with_agents, portfolio_url, source)
      values (new.id, coalesce(nullif(trim(m ->> 'company'), ''), nullif(trim(m ->> 'full_name'), ''), em),
              m ->> 'full_name', em, m ->> 'phone', m ->> 'website',
              public.jsonb_text_array(m -> 'services'), public.jsonb_text_array(m -> 'areas'),
              m ->> 'years_in_business', m ->> 'team_size', m ->> 'lead_time',
              m ->> 'works_with_agents', m ->> 'portfolio_url', 'Portal sign-up')
      returning id into v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    else
      update public.vendors set user_id = new.id where id = v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    end if;
    insert into public.vendor_private (vendor_id, references_text, heard_about, signup_notes, promo_interest,
                                       legal_name, dba, business_type, signer_title, marketing_opt_out)
    values (v_id, m ->> 'references', m ->> 'heard_about', m ->> 'signup_notes', m ->> 'promo_interest',
            nullif(trim(m ->> 'legal_name'), ''), nullif(trim(m ->> 'dba'), ''), nullif(trim(m ->> 'business_type'), ''),
            nullif(trim(m ->> 'signer_title'), ''), coalesce((m ->> 'marketing_opt_out')::boolean, false))
    on conflict (vendor_id) do update set
      references_text   = coalesce(excluded.references_text, public.vendor_private.references_text),
      heard_about       = coalesce(excluded.heard_about,     public.vendor_private.heard_about),
      signup_notes      = coalesce(excluded.signup_notes,    public.vendor_private.signup_notes),
      promo_interest    = coalesce(excluded.promo_interest,  public.vendor_private.promo_interest),
      legal_name        = coalesce(excluded.legal_name,      public.vendor_private.legal_name),
      dba               = coalesce(excluded.dba,             public.vendor_private.dba),
      business_type     = coalesce(excluded.business_type,   public.vendor_private.business_type),
      signer_title      = coalesce(excluded.signer_title,    public.vendor_private.signer_title),
      marketing_opt_out = excluded.marketing_opt_out or public.vendor_private.marketing_opt_out;
  end if;
  -- Terms of Use accepted with the checkbox on the sign-up form
  if (m ->> 'terms_version') like r || '-terms-%' then
    insert into public.terms_acceptances (user_id, email, role, version, source, user_agent, on_behalf_of, signer_title, authority_confirmed)
    values (new.id, em, r, m ->> 'terms_version', 'signup', left(m ->> 'user_agent', 300),
            case when r = 'vendor' then nullif(trim(m ->> 'legal_name'), '') end,
            case when r = 'vendor' then nullif(trim(m ->> 'signer_title'), '') end,
            r = 'vendor' and coalesce((m ->> 'authority')::boolean, false));
  end if;
  return new;
end $$;

-- agree in the portal (people who joined before the checkbox, or after the terms change).
-- Vendors also confirm the business details and their authority to agree for it.
drop function if exists public.accept_terms(text, text);
create or replace function public.accept_terms(p_version text, p_user_agent text default null, p_details jsonb default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r text; em text; new_id uuid; vid uuid; d jsonb := coalesce(p_details, '{}'::jsonb); ln text;
begin
  select role, lower(email) into r, em from public.profiles where id = auth.uid();
  if r is null or r not in ('agent', 'vendor') then raise exception 'Only agents and vendors accept these terms'; end if;
  if p_version is null or p_version not like r || '-terms-%' then raise exception 'Those terms are not for this account'; end if;
  ln := nullif(trim(d ->> 'legal_name'), '');
  if r = 'vendor' and p_details is not null then
    if ln is null then raise exception 'You can only agree once the legal business name is filled in.'; end if;
    if coalesce((d ->> 'authority')::boolean, false) = false then raise exception 'You can only agree once you confirm you have authority for the business.'; end if;
    select id into vid from public.vendors where user_id = auth.uid();
    if vid is not null then
      insert into public.vendor_private (vendor_id) values (vid) on conflict do nothing;
      update public.vendor_private set
        legal_name    = ln,
        dba           = nullif(trim(d ->> 'dba'), ''),
        business_type = coalesce(nullif(trim(d ->> 'business_type'), ''), business_type),
        signer_title  = coalesce(nullif(trim(d ->> 'signer_title'), ''), signer_title)
      where vendor_id = vid;
    end if;
  end if;
  insert into public.terms_acceptances (user_id, email, role, version, source, ip, user_agent, on_behalf_of, signer_title, authority_confirmed)
  values (auth.uid(), em, r, p_version, 'portal', public.request_ip(), left(p_user_agent, 300),
          case when r = 'vendor' then ln end,
          case when r = 'vendor' then nullif(trim(d ->> 'signer_title'), '') end,
          r = 'vendor' and coalesce((d ->> 'authority')::boolean, false))
  returning id into new_id;
  return new_id;
end $$;
revoke execute on function public.accept_terms(text, text, jsonb) from public, anon;
grant execute on function public.accept_terms(text, text, jsonb) to authenticated;

-- ---------- Review requests to past clients ----------
-- reviews now say where they came from: a job booked through Orbyt, or a past client a vendor invited
alter table public.reviews add column if not exists source             text not null default 'booked';
alter table public.reviews add column if not exists reviewer_email     text;
alter table public.reviews add column if not exists reviewer_brokerage text;
alter table public.reviews add column if not exists work_when          text;
do $$ begin
  alter table public.reviews add constraint reviews_source_check check (source in ('booked', 'past_client'));
exception when duplicate_object then null; end $$;

create table if not exists public.review_requests (
  id            uuid primary key default gen_random_uuid(),
  vendor_id     uuid not null references public.vendors (id) on delete cascade,
  agent_name    text not null,
  agent_email   text not null,
  note          text,
  token         text not null unique default (replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')),
  created_at    timestamptz not null default now(),
  reminded_at   timestamptz,
  completed_at  timestamptz,
  review_id     uuid references public.reviews (id) on delete set null,
  submit_ip     text
);
create unique index if not exists review_requests_vendor_email_idx on public.review_requests (vendor_id, lower(agent_email));
alter table public.review_requests enable row level security;
-- nobody reads the table directly (the links are private). The functions below are the only way in.
revoke all on public.review_requests from anon, authenticated;

-- the most review requests one vendor can send
create or replace function public.review_request_limit() returns integer language sql immutable set search_path = '' as $$ select 10 $$;

-- Same branded email as orbyt_email, with the button pointing at a specific link
create or replace function public.orbyt_email_link(p_to text[], p_subject text, p_heading text, p_body text, p_button text, p_kind text, p_link text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  cfg  jsonb;
  k    text;
  addr text;
  html text;
  rid  bigint;
begin
  select value into cfg from public.settings where key = 'email';
  if cfg is null or coalesce((cfg ->> 'enabled')::boolean, false) = false then return; end if;
  html := '<div style="background:#F6F4EA;padding:32px 16px;font-family:Arial,Helvetica,sans-serif;color:#18314F">'
       || '<div style="max-width:520px;margin:0 auto;background:#ffffff;border-radius:12px;padding:32px">'
       || '<img src="' || (cfg ->> 'logo') || '" width="180" alt="Orbyt" style="display:block;width:180px;max-width:100%;height:auto;border:0;margin:0 0 24px">'
       || '<h1 style="font-size:22px;font-weight:500;margin:0 0 12px;color:#18314F">' || public.h(p_heading) || '</h1>'
       || p_body
       || '<p style="margin:20px 0 24px"><a href="' || public.h(coalesce(p_link, cfg ->> 'portal_url')) || '" style="background:#18314F;color:#ffffff;text-decoration:none;padding:12px 24px;border-radius:999px;font-size:15px;display:inline-block">' || public.h(p_button) || '</a></p>'
       || '<p style="font-size:14px;line-height:1.6;color:#2C4260;margin:0">Questions? Just reply. Ashleigh at Orbyt</p>'
       || '</div></div>';
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  for addr in select distinct lower(trim(x)) from unnest(p_to) as x where x is not null and trim(x) like '%_@_%.%' loop
    begin
      if k is null then
        insert into public.email_log (kind, to_email, subject, status) values (p_kind, addr, p_subject, 'not sent: Resend key missing');
        continue;
      end if;
      select net.http_post(
        url     := 'https://api.resend.com/emails',
        headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
        body    := jsonb_build_object('from', cfg ->> 'from', 'to', jsonb_build_array(addr), 'reply_to', cfg ->> 'admin',
                                      'subject', p_subject, 'html', html)
      ) into rid;
      insert into public.email_log (kind, to_email, subject, status, request_id) values (p_kind, addr, p_subject, 'queued', rid);
    exception when others then
      raise warning 'Orbyt email not sent to %: %', addr, sqlerrm;
    end;
  end loop;
exception when others then
  raise warning 'Orbyt email not sent: %', sqlerrm;
end $$;
revoke execute on function public.orbyt_email_link(text[], text, text, text, text, text, text) from public, anon, authenticated;

create or replace function public.review_link(p_token text) returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select value ->> 'portal_url' from public.settings where key = 'email'), 'https://portal.orbytconnect.com') || '/?review=' || p_token
$$;
revoke execute on function public.review_link(text) from public, anon, authenticated;

-- the email an invited agent gets (first send, or the reminder)
create or replace function public.review_request_email(p_id uuid, p_reminder boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare q public.review_requests%rowtype; v public.vendors%rowtype;
begin
  select * into q from public.review_requests where id = p_id;
  select * into v from public.vendors where id = q.vendor_id;
  perform public.orbyt_email_link(array[q.agent_email],
    case when p_reminder then 'Reminder: ' else '' end || v.name || ' asked for your review',
    'Would you review ' || v.name || '?',
    public.ep('Hi ' || public.h(public.first_name(q.agent_name)) || ',')
    || public.ep(public.h(v.name) || ' just joined Orbyt, a vendor network for San Diego agents, and mentioned you''ve worked together. Would you share a quick review of your experience? It takes about two minutes, and you don''t need an account.')
    || case when coalesce(trim(q.note), '') <> '' then
         '<p style="font-size:15px;line-height:1.6;margin:0 0 12px;padding:10px 14px;border-left:3px solid #E3DFD0;color:#2C4260"><i>'
         || public.h(q.note) || '</i><br><span style="font-size:13px">' || public.h(coalesce(v.contact_name, v.name)) || '</span></p>'
       else '' end
    || public.ep('Your review helps other agents find good people. Thanks for taking a minute.'),
    'Leave a review', case when p_reminder then 'review_reminder' else 'review_request' end, public.review_link(q.token));
end $$;
revoke execute on function public.review_request_email(uuid, boolean) from public, anon, authenticated;

-- Vendor sends invites: p_invites is a list of {"name": "...", "email": "..."}
create or replace function public.send_review_requests(p_invites jsonb, p_note text default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  vid    uuid := public.my_vendor_id();
  used   integer;
  x      jsonb;
  nm     text;
  em     text;
  own    text;
  new_id uuid;
  n      integer := 0;
begin
  if vid is null or not public.is_active() then raise exception 'You can only send review requests from an approved vendor account.'; end if;
  if not exists (select 1 from public.vendor_admin where vendor_id = vid and approved) then
    raise exception 'You can only send review requests once Ashleigh approves your account.';
  end if;
  if jsonb_typeof(p_invites) <> 'array' or jsonb_array_length(p_invites) = 0 then raise exception 'You can only send a request with at least one name and email.'; end if;
  select count(*) into used from public.review_requests where vendor_id = vid;
  if used + jsonb_array_length(p_invites) > public.review_request_limit() then
    raise exception 'You can only invite % agents in all. You have % left.', public.review_request_limit(), greatest(public.review_request_limit() - used, 0);
  end if;
  own := lower(coalesce(public.vendor_email(vid), ''));
  for x in select * from jsonb_array_elements(p_invites) loop
    nm := nullif(trim(x ->> 'name'), '');
    em := lower(trim(coalesce(x ->> 'email', '')));
    if nm is null then raise exception 'You can only send a request with a name for each agent.'; end if;
    if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'You can only send to a valid email. Check %.', coalesce(x ->> 'email', 'the email'); end if;
    if em = own or em = public.my_email() then raise exception 'You can only invite other people, not your own email.'; end if;
    if em = lower(coalesce(public.admin_email(), '')) then raise exception 'You can only invite agents you''ve worked with.'; end if;
    if exists (select 1 from public.review_requests where vendor_id = vid and lower(agent_email) = em) then
      raise exception 'You can only invite each agent once. % already has a request.', em;
    end if;
    insert into public.review_requests (vendor_id, agent_name, agent_email, note)
    values (vid, left(nm, 120), em, nullif(left(trim(coalesce(p_note, '')), 600), ''))
    returning id into new_id;
    perform public.review_request_email(new_id, false);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public.send_review_requests(jsonb, text) from public, anon;
grant execute on function public.send_review_requests(jsonb, text) to authenticated;

-- What the portal shows: a vendor sees their own requests, Ashleigh sees all. Never the private link.
create or replace function public.review_requests_list()
returns table (id uuid, vendor_id uuid, agent_name text, agent_email text, note text, created_at timestamptz,
               reminded_at timestamptz, completed_at timestamptz, review_id uuid)
language sql stable security definer set search_path = '' as $$
  select q.id, q.vendor_id, q.agent_name, q.agent_email, q.note, q.created_at, q.reminded_at, q.completed_at, q.review_id
    from public.review_requests q
   where public.is_admin() or (public.is_active() and q.vendor_id = public.my_vendor_id())
   order by q.created_at
$$;
revoke execute on function public.review_requests_list() from public, anon;
grant execute on function public.review_requests_list() to authenticated;

-- The review page behind the private link (no login)
create or replace function public.review_request_get(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('vendor', v.name, 'services', v.services, 'agent_name', q.agent_name,
                            'done', q.completed_at is not null)
    from public.review_requests q join public.vendors v on v.id = q.vendor_id
   where q.token = p_token and length(coalesce(p_token, '')) >= 32
$$;
revoke execute on function public.review_request_get(text) from public;
grant execute on function public.review_request_get(text) to anon, authenticated;

create or replace function public.review_request_submit(p_token text, p_rating integer, p_comment text, p_name text,
                                                        p_brokerage text, p_when text)
returns void language plpgsql security definer set search_path = '' as $$
declare q public.review_requests%rowtype; v public.vendors%rowtype; rid uuid;
begin
  select * into q from public.review_requests where token = p_token and length(coalesce(p_token, '')) >= 32 for update;
  if q.id is null then raise exception 'This review link isn''t active.'; end if;
  if q.completed_at is not null then raise exception 'This review has already been sent. Thank you!'; end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Pick a star rating from 1 to 5.'; end if;
  if coalesce(trim(p_comment), '') = '' then raise exception 'Add a few words about the work.'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Add your name.'; end if;
  if coalesce(trim(p_brokerage), '') = '' then raise exception 'Add your brokerage.'; end if;
  insert into public.reviews (vendor_id, agent_name, rating, comment, approved, source, reviewer_email, reviewer_brokerage, work_when)
  values (q.vendor_id, left(trim(p_name), 120), p_rating, left(trim(p_comment), 2000), false, 'past_client',
          q.agent_email, left(trim(p_brokerage), 160), nullif(left(trim(coalesce(p_when, '')), 40), ''))
  returning id into rid;
  update public.review_requests set completed_at = now(), review_id = rid, submit_ip = public.request_ip() where id = q.id;
  select * into v from public.vendors where id = q.vendor_id;
  perform public.orbyt_email(array[public.admin_email()],
    'New review to approve: ' || v.name, 'A past client reviewed ' || v.name,
    public.ep('<b>' || public.h(trim(p_name)) || '</b> (' || public.h(trim(p_brokerage)) || ', ' || public.h(q.agent_email) || ') gave '
      || public.h(v.name) || ' ' || p_rating || case when p_rating = 1 then ' star' else ' stars' end
      || case when coalesce(trim(p_when), '') <> '' then ' for work in ' || public.h(trim(p_when)) else '' end || '.')
    || public.ep('<i>' || public.h(left(trim(p_comment), 600)) || '</i>')
    || public.ep('Check that it''s a real agent, then approve it from your dashboard. Honest critical reviews get approved too.'),
    'Review it', 'admin_review');
end $$;
revoke execute on function public.review_request_submit(text, integer, text, text, text, text) from public;
grant execute on function public.review_request_submit(text, integer, text, text, text, text) to anon, authenticated;

-- One reminder, 5 days after the first email, if they haven't reviewed yet
create or replace function public.review_request_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0;
begin
  for r in select id from public.review_requests
            where completed_at is null and reminded_at is null and created_at <= now() - interval '5 days'
  loop
    perform public.review_request_email(r.id, true);
    update public.review_requests set reminded_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public.review_request_reminders_run() from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('orbyt-review-reminders', '15 16 * * *', 'select public.review_request_reminders_run()');
exception when others then
  raise warning 'Daily review reminders were not scheduled (%). In Supabase, turn on the pg_cron extension under Database, Extensions, then run this script again.', sqlerrm;
end $$;

-- ---------- Removing a service from a project ----------
-- Remove a service from a project (the client booked it on their own). Ashleigh or an agent on the project can do it,
-- as long as nobody is chosen or booked for it and the home isn't listed yet. Open requests close (vendors who already
-- bid get the usual "went another way" email). When an agent does it, Ashleigh gets an email.
create or replace function public.remove_project_service(p_project uuid, p_category text)
returns void language plpgsql security definer set search_path = '' as $$
declare p public.projects%rowtype; who text; n integer;
begin
  select * into p from public.projects where id = p_project for update;
  if p.id is null or not (public.is_admin() or public.on_project(p.id)) then
    raise exception 'You can only remove a service from a project you''re on.';
  end if;
  if p.listed then raise exception 'You can only remove a service before the home is listed.'; end if;
  if not (p_category = any (p.categories)) then return; end if;
  if exists (select 1 from public.bids where project_id = p.id and category = p_category and status in ('chosen', 'selected')) then
    raise exception 'You can only remove a service that nobody is booked for yet.';
  end if;
  perform set_config('orbyt.service_removal', 'on', true);
  update public.bids set status = 'passed'
   where project_id = p.id and category = p_category and status in ('requested', 'submitted', 'changes');
  get diagnostics n = row_count;
  perform set_config('orbyt.service_removal', 'off', true);
  update public.projects set categories = array_remove(categories, p_category) where id = p.id;
  if not public.is_admin() then
    select coalesce(nullif(full_name, ''), email) into who from public.profiles where id = auth.uid();
    perform public.orbyt_email(array[public.admin_email()],
      coalesce(who, 'An agent') || ' removed ' || lower(p_category) || ' from ' || p.address,
      'A service came off a project',
      public.ep('<b>' || public.h(coalesce(who, 'An agent')) || '</b> removed <b>' || public.h(lower(p_category)) || '</b> from '
        || public.h(p.address) || ', so the client is handling it on their own.')
      || public.ep(case when n = 0 then 'No vendor requests were open for it.'
                        when n = 1 then '1 open request closed.'
                        else n || ' open requests closed.' end),
      'Open your dashboard', 'admin_service_removed');
  end if;
end $$;
revoke execute on function public.remove_project_service(uuid, text) from public, anon;
grant execute on function public.remove_project_service(uuid, text) to authenticated;

-- ---------- update 12: portfolios, home details, referrals ----------

alter table public.vendors          add column if not exists instagram          text;
alter table public.vendors          add column if not exists portfolio_pdf      text;
alter table public.vendors          add column if not exists portfolio_pdf_name text;
alter table public.projects         add column if not exists sqft               integer check (sqft is null or sqft between 1 and 100000);
alter table public.project_private  add column if not exists list_price         numeric check (list_price is null or list_price >= 0);
alter table public.profiles         add column if not exists referred_by        uuid references public.profiles (id) on delete set null;

-- the referrer is set only from the sign-up link, never edited afterwards from the portal
create or replace function public.profiles_ref_guard() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null and not public.is_admin() and new.referred_by is distinct from old.referred_by then
    raise exception 'Only Orbyt can change who referred you.';
  end if;
  return new;
end $$;
drop trigger if exists profiles_ref_guard on public.profiles;
create trigger profiles_ref_guard before update of referred_by on public.profiles
  for each row execute function public.profiles_ref_guard();
revoke execute on function public.profiles_ref_guard() from public, anon, authenticated;

-- how many people joined from someone's link (anyone can see their own count)
create or replace function public.my_referral_count() returns integer language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.profiles where referred_by = auth.uid()
$$;
revoke execute on function public.my_referral_count() from public, anon;
grant execute on function public.my_referral_count() to authenticated;

-- sign-ups now save Instagram and the referral code
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  m        jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  r        text  := case when m ->> 'role' = 'vendor' then 'vendor' else 'agent' end;
  em       text  := lower(new.email);
  invited  boolean;
  v_id     uuid;
begin
  -- agents who are already on a project (shared with them, or imported/added by Orbyt under their email)
  -- and vendors Orbyt already approved skip the approval wait
  invited := (r = 'agent' and (
    exists (select 1 from public.project_members where lower(email) = em)
    or exists (select 1 from public.default_shares where lower(email) = em)
    or exists (select 1 from public.projects where agent_id is null and lower(agent_email) = em)))
    or (r = 'vendor' and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                                 where v.user_id is null and lower(v.email) = em and a.approved));

  insert into public.profiles (id, role, status, full_name, email, phone, brokerage, areas, approved_at)
  values (new.id, r, case when invited then 'active' else 'pending' end,
          nullif(trim(m ->> 'full_name'), ''), em, m ->> 'phone', m ->> 'brokerage',
          public.jsonb_text_array(m -> 'areas'), case when invited then now() end)
  on conflict (id) do nothing;

  -- who referred them: the ref code from their sign-up link is the first 8 characters of the referrer's account id
  if coalesce(m ->> 'ref', '') ~ '^[0-9a-f]{8}$' then
    update public.profiles set referred_by = (select p.id from public.profiles p where p.id::text like (m ->> 'ref') || '%' and p.id <> new.id limit 1)
     where id = new.id and referred_by is null;
  end if;

  update public.project_members set user_id = new.id where user_id is null and lower(email) = em;
  if r = 'agent' then
    update public.projects set agent_id = new.id where agent_id is null and lower(agent_email) = em;
  end if;

  if r = 'vendor' then
    select id into v_id from public.vendors where user_id is null and lower(email) = em limit 1;
    if v_id is null then
      insert into public.vendors (user_id, name, contact_name, email, phone, website, services, areas,
                                  years_in_business, team_size, lead_time, works_with_agents, portfolio_url, instagram, source)
      values (new.id, coalesce(nullif(trim(m ->> 'company'), ''), nullif(trim(m ->> 'full_name'), ''), em),
              m ->> 'full_name', em, m ->> 'phone', m ->> 'website',
              public.jsonb_text_array(m -> 'services'), public.jsonb_text_array(m -> 'areas'),
              m ->> 'years_in_business', m ->> 'team_size', m ->> 'lead_time',
              m ->> 'works_with_agents', nullif(trim(m ->> 'portfolio_url'), ''), nullif(trim(m ->> 'instagram'), ''), 'Portal sign-up')
      returning id into v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    else
      update public.vendors set user_id = new.id,
             website       = coalesce(website, nullif(trim(m ->> 'website'), '')),
             portfolio_url = coalesce(portfolio_url, nullif(trim(m ->> 'portfolio_url'), '')),
             instagram     = coalesce(instagram, nullif(trim(m ->> 'instagram'), ''))
       where id = v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    end if;
    insert into public.vendor_private (vendor_id, references_text, heard_about, signup_notes, promo_interest,
                                       legal_name, dba, business_type, signer_title, marketing_opt_out)
    values (v_id, m ->> 'references', m ->> 'heard_about', m ->> 'signup_notes', m ->> 'promo_interest',
            nullif(trim(m ->> 'legal_name'), ''), nullif(trim(m ->> 'dba'), ''), nullif(trim(m ->> 'business_type'), ''),
            nullif(trim(m ->> 'signer_title'), ''), coalesce((m ->> 'marketing_opt_out')::boolean, false))
    on conflict (vendor_id) do update set
      references_text   = coalesce(excluded.references_text, public.vendor_private.references_text),
      heard_about       = coalesce(excluded.heard_about,     public.vendor_private.heard_about),
      signup_notes      = coalesce(excluded.signup_notes,    public.vendor_private.signup_notes),
      promo_interest    = coalesce(excluded.promo_interest,  public.vendor_private.promo_interest),
      legal_name        = coalesce(excluded.legal_name,      public.vendor_private.legal_name),
      dba               = coalesce(excluded.dba,             public.vendor_private.dba),
      business_type     = coalesce(excluded.business_type,   public.vendor_private.business_type),
      signer_title      = coalesce(excluded.signer_title,    public.vendor_private.signer_title),
      marketing_opt_out = excluded.marketing_opt_out or public.vendor_private.marketing_opt_out;
  end if;
  -- Terms of Use accepted with the checkbox on the sign-up form
  if (m ->> 'terms_version') like r || '-terms-%' then
    insert into public.terms_acceptances (user_id, email, role, version, source, user_agent, on_behalf_of, signer_title, authority_confirmed)
    values (new.id, em, r, m ->> 'terms_version', 'signup', left(m ->> 'user_agent', 300),
            case when r = 'vendor' then nullif(trim(m ->> 'legal_name'), '') end,
            case when r = 'vendor' then nullif(trim(m ->> 'signer_title'), '') end,
            r = 'vendor' and coalesce((m ->> 'authority')::boolean, false));
  end if;
  return new;
end $$;

-- ---------- update 13: home team cards for buyers ----------

alter table public.project_private add column if not exists client_email text;
alter table public.project_private add column if not exists client_phone text;

-- one card per agent: the short link name and what's on the card
create table if not exists public.home_cards (
  agent_id    uuid primary key references public.profiles (id) on delete cascade,
  slug        text not null unique check (slug ~ '^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$'),
  settings    jsonb not null default '{}',
  logo        text,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
alter table public.home_cards enable row level security;
drop policy if exists home_cards_own on public.home_cards;
create policy home_cards_own on public.home_cards for select to authenticated
  using (agent_id = auth.uid() or public.is_admin());
drop policy if exists home_cards_admin on public.home_cards;
create policy home_cards_admin on public.home_cards for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.home_cards from anon;
grant select on public.home_cards to authenticated;

-- every request that comes in from a card (also used to slow down anyone sending too many)
create table if not exists public.home_card_requests (
  id           uuid primary key default gen_random_uuid(),
  agent_id     uuid references public.profiles (id) on delete cascade,
  project_id   uuid references public.projects (id) on delete set null,
  client_name  text,
  client_email text,
  client_phone text,
  ip           text,
  created_at   timestamptz not null default now()
);
alter table public.home_card_requests enable row level security;
drop policy if exists home_card_requests_read on public.home_card_requests;
create policy home_card_requests_read on public.home_card_requests for select to authenticated
  using (agent_id = auth.uid() or public.is_admin());
revoke all on public.home_card_requests from anon;
grant select on public.home_card_requests to authenticated;
alter table public.home_cards add column if not exists logo text;
alter table public.home_cards drop constraint if exists home_cards_logo_ok;
alter table public.home_cards add constraint home_cards_logo_ok
  check (logo is null or (logo ~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$' and length(logo) <= 400000));
create index if not exists home_card_requests_ip on public.home_card_requests (ip, created_at);
create index if not exists home_card_requests_agent on public.home_card_requests (agent_id, created_at);

-- save the card (agents save their own). p_logo: leave out to keep the logo, '' to remove it, or a small image. The short link name is picked the first time: first name,
-- then first and last name, then a number, whichever is free.
drop function if exists public.home_card_save(jsonb);
create or replace function public.home_card_save(p_settings jsonb, p_logo text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare me public.profiles%rowtype; s text; base text; full_base text; n int := 1;
begin
  select * into me from public.profiles where id = auth.uid();
  if me.id is null or me.role <> 'agent' or me.status <> 'active' then
    raise exception 'Only active agents can make a home team card.';
  end if;
  if p_settings is null or jsonb_typeof(p_settings) <> 'object' or length(p_settings::text) > 8000 then
    raise exception 'That card is too large to save.';
  end if;
  select slug into s from public.home_cards where agent_id = me.id;
  if s is null then
    full_base := trim(both '-' from regexp_replace(lower(coalesce(me.full_name, '')), '[^a-z0-9]+', '-', 'g'));
    base := split_part(full_base, '-', 1);
    if length(base) < 2 then base := 'agent'; end if;
    if length(full_base) < 2 then full_base := base; end if;
    full_base := left(full_base, 34);
    s := base;
    if exists (select 1 from public.home_cards where slug = s) then s := full_base; end if;
    while exists (select 1 from public.home_cards where slug = s) loop
      n := n + 1; s := full_base || '-' || n;
    end loop;
  end if;
  if p_logo is not null and p_logo <> '' and (p_logo !~ '^data:image/(png|jpeg|webp);base64,' or length(p_logo) > 400000) then
    raise exception 'That logo is too large. Try a PNG or JPG under 250 KB.';
  end if;
  insert into public.home_cards (agent_id, slug, settings, logo) values (me.id, s, p_settings, nullif(p_logo, ''))
  on conflict (agent_id) do update set settings = excluded.settings, updated_at = now(),
    logo = case when p_logo is null then public.home_cards.logo else nullif(p_logo, '') end;
  return s;
end $$;
revoke execute on function public.home_card_save(jsonb, text) from public, anon;
grant execute on function public.home_card_save(jsonb, text) to authenticated;

-- what the request page shows (no login): the agent's name and brokerage, and the services on their card.
-- Vendor names only, never vendor contact details.
create or replace function public.home_card_get(p_slug text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'agent', p.full_name, 'brokerage', p.brokerage, 'phone', p.phone, 'logo', c.logo,
    'priority', coalesce((c.settings ->> 'priority')::boolean, true),
    'featured', coalesce((select jsonb_agg(jsonb_build_object('c', f ->> 'c', 'name', v.name) order by o)
                            from jsonb_array_elements(case when jsonb_typeof(c.settings -> 'featured') = 'array' then c.settings -> 'featured' else '[]'::jsonb end)
                                 with ordinality as x(f, o)
                            left join public.vendors v on v.id::text = (f ->> 'v')
                           where coalesce(f ->> 'c', '') <> ''), '[]'::jsonb),
    'also', case when jsonb_typeof(c.settings -> 'also') = 'array' then c.settings -> 'also' else '[]'::jsonb end)
    from public.home_cards c join public.profiles p on p.id = c.agent_id
   where c.slug = lower(trim(coalesce(p_slug, ''))) and c.active and p.role = 'agent' and p.status = 'active'
$$;
revoke execute on function public.home_card_get(text) from public;
grant execute on function public.home_card_get(text) to anon, authenticated;

-- a client sends a request from the card's page
create or replace function public.home_card_request(p_slug text, p_name text, p_email text, p_phone text, p_address text,
                                                    p_services text[], p_when text, p_notes text, p_company text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  c     public.home_cards%rowtype;
  a     public.profiles%rowtype;
  v_ip  text := public.request_ip();
  nm    text := left(trim(coalesce(p_name, '')), 120);
  em    text := lower(left(trim(coalesce(p_email, '')), 200));
  ph    text := left(trim(coalesce(p_phone, '')), 40);
  addr  text := left(trim(coalesce(p_address, '')), 200);
  svcs  text[];
  picks text := '';
  f     jsonb;
  vname text;
  body  text;
  pid   uuid;
begin
  select * into c from public.home_cards where slug = lower(trim(coalesce(p_slug, ''))) and active;
  if c.agent_id is not null then select * into a from public.profiles where id = c.agent_id; end if;
  if a.id is null or a.role <> 'agent' or a.status <> 'active' then
    raise exception 'This page isn''t active. Reach out to your agent directly.';
  end if;
  -- the hidden "company" box is only ever filled in by bots: say thanks and do nothing
  if coalesce(trim(p_company), '') <> '' then return; end if;
  if nm = '' then raise exception 'Add your name.'; end if;
  if em = '' and ph = '' then raise exception 'Add an email or phone number so we can reach you.'; end if;
  if em <> '' and em !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then raise exception 'Check your email address.'; end if;
  if addr = '' then raise exception 'Add the home''s address.'; end if;
  select array_agg(s order by o) into svcs from (
    select left(trim(x), 40) as s, min(n) as o from unnest(coalesce(p_services, '{}'::text[])) with ordinality as u(x, n)
     where trim(coalesce(x, '')) <> '' group by 1 order by 2 limit 12) q;
  if svcs is null then raise exception 'Pick at least one thing you need.'; end if;
  -- slow down anyone sending lots of requests
  if v_ip is not null and (select count(*) from public.home_card_requests r where r.ip = v_ip and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'You''ve sent a few requests already. Give us a little time to reply, or reach out to your agent directly.';
  end if;
  if (select count(*) from public.home_card_requests where agent_id = a.id and created_at > now() - interval '1 day') >= 30 then
    raise exception 'This page has had a lot of requests today. Please reach out to your agent directly.';
  end if;

  -- which pro is on the card for each service asked for
  for f in select * from jsonb_array_elements(case when jsonb_typeof(c.settings -> 'featured') = 'array' then c.settings -> 'featured' else '[]'::jsonb end) loop
    if (f ->> 'c') = any (svcs) then
      select name into vname from public.vendors where id::text = (f ->> 'v');
      if vname is not null then picks := picks || case when picks = '' then '' else ', ' end || (f ->> 'c') || ': ' || vname; end if;
    end if;
  end loop;

  insert into public.projects (agent_id, agent_name, agent_email, agent_phone, brokerage, address, client_type, categories, notes, source, created_by)
  values (a.id, coalesce(a.full_name, a.email), a.email, a.phone, a.brokerage, addr, 'Buyer', svcs,
          nullif(concat_ws(E'\n',
            'Request from ' || nm || ' through ' || coalesce(split_part(a.full_name, ' ', 1), 'the agent') || '''s home team card.',
            case when coalesce(trim(p_when), '') <> '' then 'Timing: ' || left(trim(p_when), 60) end,
            case when picks <> '' then 'On the card: ' || picks end,
            case when coalesce(trim(p_notes), '') <> '' then 'From the client: ' || left(trim(p_notes), 1500) end), ''),
          'Home team card', nm)
  returning id into pid;
  update public.project_private set client_name = nm, client_email = nullif(em, ''), client_phone = nullif(ph, '') where project_id = pid;
  insert into public.home_card_requests (agent_id, project_id, client_name, client_email, client_phone, ip)
  values (a.id, pid, nm, nullif(em, ''), nullif(ph, ''), v_ip);

  body := public.ep('<b>' || public.h(nm) || '</b> needs <b>' || public.h(lower(array_to_string(svcs, ', '))) || '</b> at <b>' || public.h(addr) || '</b>.')
       || case when coalesce(trim(p_when), '') <> '' then public.ep('Timing: ' || public.h(left(trim(p_when), 60))) else '' end
       || case when picks <> '' then public.ep('On the card: ' || public.h(picks)) else '' end
       || case when coalesce(trim(p_notes), '') <> '' then public.ep('<i>' || public.h(left(trim(p_notes), 600)) || '</i>') else '' end
       || public.ep('Reach them at ' || public.h(concat_ws(' · ', nullif(ph, ''), nullif(em, ''))) || '.');
  perform public.orbyt_email(array[a.email], nm || ' asked for ' || lower(array_to_string(svcs, ', ')) || ' from your home team card',
    'Your client sent a request', body
    || public.ep('It''s in your portal as a project. I''ll set up the intros and quotes, and you''ll see them there as they come in.'),
    'Open the portal', 'card_request_agent');
  perform public.orbyt_email(array[public.admin_email()], 'Home team card request: ' || nm || ' (' || coalesce(a.full_name, a.email) || '''s client)',
    'A home team card request needs matching',
    public.ep('From ' || public.h(coalesce(a.full_name, a.email)) || '''s home team card.') || body,
    'Start matching', 'card_request_admin');
end $$;
revoke execute on function public.home_card_request(text, text, text, text, text, text[], text, text, text) from public;
grant execute on function public.home_card_request(text, text, text, text, text, text[], text, text, text) to anon, authenticated;

-- card requests send their own emails, so skip the general "new project" one for them
create or replace function public.projects_notify() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() or new.source = 'Home team card' then return new; end if;
  perform public.orbyt_email(array[public.admin_email()], 'New project from ' || new.agent_name || ': ' || new.address, 'A new project needs matching',
    public.ep(public.h(new.agent_name) || ' added <b>' || public.h(new.address) || '</b>' || case when coalesce(new.area, '') <> '' then ' in ' || public.h(new.area) else '' end
              || case when new.target_date is not null then ', target date ' || public.date_text(new.target_date) else '' end || '.')
    || public.ep('Needs: ' || public.h(array_to_string(new.categories, ', ')))
    || case when coalesce(new.notes, '') <> '' then public.ep('Notes: ' || public.h(new.notes)) else '' end,
    'Start matching', 'admin_project');
  return new;
exception when others then
  raise warning 'Orbyt project email skipped: %', sqlerrm;
  return new;
end $$;

-- which services the network covers (no vendor names), so the card maker can say which "also on call" services have a pro yet
create or replace function public.network_services() returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct s order by s), '{}') from public.vendors v join public.vendor_admin a on a.vendor_id = v.id, unnest(v.services) s
   where a.approved
$$;
revoke execute on function public.network_services() from public, anon;
grant execute on function public.network_services() to authenticated;

-- ---------- update 14: vendor business overview PDF ----------

alter table public.vendors add column if not exists overview_pdf      text;
alter table public.vendors add column if not exists overview_pdf_name text;

insert into storage.buckets (id, name, public) values ('vendor-public', 'vendor-public', true)
on conflict (id) do update set public = true;

drop policy if exists orbyt_vpublic_write  on storage.objects;
drop policy if exists orbyt_vpublic_remove on storage.objects;
create policy orbyt_vpublic_write on storage.objects for insert to authenticated
  with check (bucket_id = 'vendor-public' and ((storage.foldername(name))[1] = public.my_vendor_id()::text or public.is_admin()));
create policy orbyt_vpublic_remove on storage.objects for delete to authenticated
  using (bucket_id = 'vendor-public' and ((storage.foldername(name))[1] = public.my_vendor_id()::text or public.is_admin()));

-- the private quotes page now includes each vendor's overview PDF
create or replace function public.client_quotes(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'address', p.address, 'agent', p.agent_name, 'agent_email', p.agent_email, 'agent_phone', p.agent_phone,
    'target_date', p.target_date, 'client_type', p.client_type,
    'services', coalesce((
      select jsonb_agg(jsonb_build_object('service', c, 'quotes', (
        select coalesce(jsonb_agg(jsonb_build_object(
                 'bid_id', b.id, 'vendor', coalesce(v.name, b.vendor_name), 'amount', b.amount, 'days', b.days, 'available_from', b.available_from,
                 'note', b.note, 'booked', b.status in ('chosen', 'selected'), 'quote_name', b.quote_name,
                 'overview', v.overview_pdf, 'overview_name', v.overview_pdf_name,
                 'rating', (select round(avg(r.rating)::numeric, 1) from public.reviews r where r.vendor_id = b.vendor_id and r.approved),
                 'review_count', (select count(*) from public.reviews r where r.vendor_id = b.vendor_id and r.approved))
               order by b.submitted_at), '[]'::jsonb)
          from public.bids b left join public.vendors v on v.id = b.vendor_id
         where b.project_id = p.id and b.category = c and b.amount is not null
           and b.status in ('submitted', 'changes', 'chosen', 'selected'))) order by c)
      from unnest(p.categories) as c), '[]'::jsonb))
    from public.client_links l join public.projects p on p.id = l.project_id
   where l.token = p_token and l.revoked_at is null and (l.expires_at is null or l.expires_at > now())
$$;
revoke execute on function public.client_quotes(text) from public;
grant execute on function public.client_quotes(text) to anon, authenticated;

-- ---------- update 15: special offers (stored as featured placement) ----------

alter table public.vendors      add column if not exists promo_offer        text check (promo_offer is null or length(promo_offer) <= 90);
alter table public.vendors      add column if not exists promo_details      text check (promo_details is null or length(promo_details) <= 400);
alter table public.vendors      add column if not exists promo_requested_at timestamptz;
alter table public.vendor_admin add column if not exists featured_until     date;
alter table public.vendor_admin add column if not exists promo_reminded_for date;

-- a vendor asked for featured placement: tell Ashleigh
create or replace function public.vendors_promo_notify() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.promo_requested_at is not null and new.promo_requested_at is distinct from old.promo_requested_at then
    perform public.orbyt_email(array[public.admin_email()], 'Special offer request: ' || new.name,
      new.name || ' wants to run a special offer',
      public.ep(public.h(new.name) || ' asked to run a special offer for Orbyt clients, $20 for 30 days.')
      || case when coalesce(new.promo_offer, '') <> '' then public.ep('Their offer: <b>' || public.h(new.promo_offer) || '</b>'
           || case when coalesce(new.promo_details, '') <> '' then '<br>' || public.h(new.promo_details) else '' end) else '' end
      || public.ep('Send them a $20 payment link at ' || public.h(coalesce(new.email, 'their email')) || '. Once it''s paid, click Mark offer paid on their row in your Vendors tab.'),
      'Open your dashboard', 'admin_promo_request');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt promo email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists vendors_promo_notify on public.vendors;
create trigger vendors_promo_notify after update of promo_requested_at on public.vendors
  for each row execute function public.vendors_promo_notify();
revoke execute on function public.vendors_promo_notify() from public, anon, authenticated;

-- Ashleigh marked it paid (a new or later end date): tell the vendor
create or replace function public.vendor_admin_promo_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype;
begin
  if new.featured and new.featured_until is not null and new.featured_until is distinct from old.featured_until
     and new.featured_until >= current_date then
    select * into v from public.vendors where id = new.vendor_id;
    perform public.orbyt_email(array[public.vendor_email(new.vendor_id)], 'Your Orbyt special offer is live until ' || public.date_text(new.featured_until),
      'Your special offer is live',
      public.ep('Thanks! Your payment is in, and your special offer is live until <b>' || public.date_text(new.featured_until) || '</b>.')
      || public.ep('Agents see it next to your quotes and on your profile, so they can pass the deal on to their clients'
         || case when coalesce(v.promo_offer, '') <> '' then ': <b>' || public.h(v.promo_offer) || '</b>' else '' end || '.')
      || public.ep('You can change your offer anytime from your dashboard.'),
      'Open your dashboard', 'vendor_promo_on');
    update public.vendors set promo_requested_at = null where id = new.vendor_id and promo_requested_at is not null;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt promo email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists vendor_admin_promo_notify on public.vendor_admin;
create trigger vendor_admin_promo_notify after update of featured_until on public.vendor_admin
  for each row execute function public.vendor_admin_promo_notify();
revoke execute on function public.vendor_admin_promo_notify() from public, anon, authenticated;

-- every morning: renewal reminders 5 days out, and switch off promotions that have ended
create or replace function public.promo_run() returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0; ended text := '';
begin
  for r in select a.vendor_id, a.featured_until, v.name from public.vendor_admin a join public.vendors v on v.id = a.vendor_id
            where a.featured and a.featured_until = current_date + 5 and a.promo_reminded_for is distinct from a.featured_until loop
    perform public.orbyt_email(array[public.vendor_email(r.vendor_id)], 'Your Orbyt special offer ends ' || public.date_text(r.featured_until),
      'Your special offer ends soon',
      public.ep('Your special offer runs until <b>' || public.date_text(r.featured_until) || '</b>. Want another 30 days? Tap Renew on your dashboard and I''ll send a payment link.'),
      'Open your dashboard', 'vendor_promo_renew');
    update public.vendor_admin set promo_reminded_for = r.featured_until where vendor_id = r.vendor_id;
    n := n + 1;
  end loop;
  for r in select a.vendor_id, v.name from public.vendor_admin a join public.vendors v on v.id = a.vendor_id
            where a.featured and a.featured_until is not null and a.featured_until < current_date loop
    update public.vendor_admin set featured = false where vendor_id = r.vendor_id;
    ended := ended || '<li>' || public.h(r.name) || '</li>';
    n := n + 1;
  end loop;
  if ended <> '' then
    perform public.orbyt_email(array[public.admin_email()], 'Special offers ended', 'Special offers ended',
      public.ep('These special offers ran their 30 days and switched off:')
      || '<ul style="font-size:15px;line-height:1.6;margin:0 0 16px;padding-left:20px">' || ended || '</ul>',
      'Open your dashboard', 'admin_promo_ended');
  end if;
  return n;
end $$;
revoke execute on function public.promo_run() from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('orbyt-promo', '15 16 * * *', 'select public.promo_run()');
exception when others then
  raise warning 'Daily special offer checks were not scheduled (%). In Supabase, turn on the pg_cron extension under Database, Extensions, then run this script again.', sqlerrm;
end $$;

-- ---------- update 16: closing partners ----------

alter table public.vendors  add column if not exists kind           text not null default 'vendor';
alter table public.vendors  drop constraint if exists vendors_kind_ok;
alter table public.vendors  add constraint vendors_kind_ok check (kind in ('vendor', 'closing'));
alter table public.vendors  add column if not exists license_number text;
alter table public.projects add column if not exists closing        text[] not null default '{}';

-- one row per introduction of a closing partner to a project (the details partners need are copied in,
-- since partners can't open the project itself)
create table if not exists public.intros (
  id             uuid primary key default gen_random_uuid(),
  project_id     uuid not null references public.projects (id) on delete cascade,
  category       text not null,
  vendor_id      uuid not null references public.vendors (id) on delete cascade,
  note           text,
  agent_name     text,
  agent_email    text,
  agent_phone    text,
  brokerage      text,
  address        text,
  area           text,
  introduced_at  timestamptz not null default now(),
  reached_out_at timestamptz,
  unique (project_id, category, vendor_id)
);
alter table public.intros enable row level security;
drop policy if exists intros_read on public.intros;
create policy intros_read on public.intros for select to authenticated
  using (public.is_admin() or public.on_project(project_id) or vendor_id = public.my_vendor_id());
drop policy if exists intros_admin on public.intros;
create policy intros_admin on public.intros for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists intros_partner on public.intros;
create policy intros_partner on public.intros for update to authenticated
  using (vendor_id = public.my_vendor_id()) with check (vendor_id = public.my_vendor_id());
revoke all on public.intros from anon;
grant select, insert, update, delete on public.intros to authenticated;

-- partners can only mark that they reached out
create or replace function public.intros_guard() returns trigger language plpgsql security definer set search_path = '' as $$
declare p public.projects%rowtype;
begin
  if tg_op = 'INSERT' then
    select * into p from public.projects where id = new.project_id;
    new.agent_name := p.agent_name; new.agent_email := p.agent_email; new.agent_phone := p.agent_phone;
    new.brokerage := p.brokerage; new.address := p.address; new.area := p.area;
    return new;
  end if;
  if not public.is_admin() and (new.project_id, new.category, new.vendor_id, new.note, new.introduced_at)
       is distinct from (old.project_id, old.category, old.vendor_id, old.note, old.introduced_at) then
    raise exception 'Only Orbyt can change an introduction.';
  end if;
  return new;
end $$;
drop trigger if exists intros_guard on public.intros;
create trigger intros_guard before insert or update on public.intros for each row execute function public.intros_guard();
revoke execute on function public.intros_guard() from public, anon, authenticated;

-- emails for a new introduction: the partner gets the agent's details, the agent gets the partner's
create or replace function public.intros_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype; what text := lower(new.category);
begin
  select * into v from public.vendors where id = new.vendor_id;
  perform public.orbyt_email(array[public.vendor_email(new.vendor_id)],
    'New introduction: ' || coalesce(new.agent_name, 'an agent') || ' needs ' || what || ' help',
    'Meet ' || coalesce(public.first_name(new.agent_name), 'your agent'),
    public.ep('I''d like to introduce you to <b>' || public.h(coalesce(new.agent_name, 'an agent')) || '</b>'
      || case when coalesce(new.brokerage, '') <> '' then ' of ' || public.h(new.brokerage) else '' end
      || '. Their client needs ' || public.h(what) || ' help with <b>' || public.h(coalesce(new.address, 'a home')) || '</b>.')
    || case when coalesce(new.note, '') <> '' then public.ep('<i>' || public.h(new.note) || '</i>') else '' end
    || public.ep('Reach out to ' || public.h(coalesce(public.first_name(new.agent_name), 'them')) || ' at '
      || public.h(concat_ws(' · ', nullif(new.agent_phone, ''), nullif(new.agent_email, ''))) || '. They''ll connect you with their client.')
    || public.ep('Once you''ve been in touch, mark it on your dashboard.'),
    'Open your dashboard', 'partner_intro');
  perform public.orbyt_email(public.project_recipients(new.project_id),
    'Meet your ' || what || ' contact for ' || coalesce(new.address, 'your project') || ': ' || v.name,
    'Your ' || what || ' introduction',
    public.ep('I''ve introduced you to <b>' || public.h(v.name) || '</b>'
      || case when coalesce(v.contact_name, '') <> '' then ' (' || public.h(v.contact_name) || ')' else '' end
      || ' for ' || public.h(what) || ' at <b>' || public.h(coalesce(new.address, 'your project')) || '</b>. They''ll reach out to you.')
    || public.ep('You can reach them at ' || public.h(concat_ws(' · ', nullif(v.phone, ''), nullif(v.email, ''))) || '.')
    || case when coalesce(new.note, '') <> '' then public.ep('<i>' || public.h(new.note) || '</i>') else '' end
    || public.ep('Your client is always free to choose any provider. Orbyt isn''t paid for this introduction.'),
    'See the project', 'agent_intro');
  return new;
exception when others then
  raise warning 'Orbyt intro email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists intros_notify on public.intros;
create trigger intros_notify after insert on public.intros for each row execute function public.intros_notify();
revoke execute on function public.intros_notify() from public, anon, authenticated;

-- an agent adds a closing partner request to an existing project: tell Ashleigh
create or replace function public.projects_closing_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare added text[];
begin
  if public.is_admin() then return new; end if;
  select coalesce(array_agg(x), '{}') into added from unnest(new.closing) as x where not (x = any (coalesce(old.closing, '{}')));
  if cardinality(added) > 0 then
    perform public.orbyt_email(array[public.admin_email()], new.agent_name || ' asked for ' || lower(array_to_string(added, ', ')) || ': ' || new.address,
      'A closing partner request', public.ep(public.h(new.agent_name) || ' asked for <b>' || public.h(lower(array_to_string(added, ', '))) || '</b> at <b>' || public.h(new.address) || '</b>.'),
      'Introduce someone', 'admin_closing');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt closing email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists projects_closing_notify on public.projects;
create trigger projects_closing_notify after update of closing on public.projects for each row execute function public.projects_closing_notify();
revoke execute on function public.projects_closing_notify() from public, anon, authenticated;

-- agents can see closing partners introduced on their projects
CREATE OR REPLACE FUNCTION public.can_see_vendor(vid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
as $$
  select public.is_admin()
      or vid = public.my_vendor_id()
      or exists (select 1 from public.bids b where b.vendor_id = vid and public.on_project(b.project_id))
      or exists (select 1 from public.favorites f where f.user_id = auth.uid() and f.vendor_id = vid)
      or exists (select 1 from public.intros i where i.vendor_id = vid and public.on_project(i.project_id))
$$;

-- sign-ups save the closing partner type, license number, and Closing Partner Terms
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare
  m        jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  r        text  := case when m ->> 'role' = 'vendor' then 'vendor' else 'agent' end;
  em       text  := lower(new.email);
  invited  boolean;
  v_id     uuid;
begin
  -- agents who are already on a project (shared with them, or imported/added by Orbyt under their email)
  -- and vendors Orbyt already approved skip the approval wait
  invited := (r = 'agent' and (
    exists (select 1 from public.project_members where lower(email) = em)
    or exists (select 1 from public.default_shares where lower(email) = em)
    or exists (select 1 from public.projects where agent_id is null and lower(agent_email) = em)))
    or (r = 'vendor' and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                                 where v.user_id is null and lower(v.email) = em and a.approved));

  insert into public.profiles (id, role, status, full_name, email, phone, brokerage, areas, approved_at)
  values (new.id, r, case when invited then 'active' else 'pending' end,
          nullif(trim(m ->> 'full_name'), ''), em, m ->> 'phone', m ->> 'brokerage',
          public.jsonb_text_array(m -> 'areas'), case when invited then now() end)
  on conflict (id) do nothing;

  -- who referred them: the ref code from their sign-up link is the first 8 characters of the referrer's account id
  if coalesce(m ->> 'ref', '') ~ '^[0-9a-f]{8}$' then
    update public.profiles set referred_by = (select p.id from public.profiles p where p.id::text like (m ->> 'ref') || '%' and p.id <> new.id limit 1)
     where id = new.id and referred_by is null;
  end if;

  update public.project_members set user_id = new.id where user_id is null and lower(email) = em;
  if r = 'agent' then
    update public.projects set agent_id = new.id where agent_id is null and lower(agent_email) = em;
  end if;

  if r = 'vendor' then
    select id into v_id from public.vendors where user_id is null and lower(email) = em limit 1;
    if v_id is null then
      insert into public.vendors (user_id, name, contact_name, email, phone, website, services, areas,
                                  years_in_business, team_size, lead_time, works_with_agents, portfolio_url, instagram, source)
      values (new.id, coalesce(nullif(trim(m ->> 'company'), ''), nullif(trim(m ->> 'full_name'), ''), em),
              m ->> 'full_name', em, m ->> 'phone', m ->> 'website',
              public.jsonb_text_array(m -> 'services'), public.jsonb_text_array(m -> 'areas'),
              m ->> 'years_in_business', m ->> 'team_size', m ->> 'lead_time',
              m ->> 'works_with_agents', nullif(trim(m ->> 'portfolio_url'), ''), nullif(trim(m ->> 'instagram'), ''), 'Portal sign-up')
      returning id into v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    else
      update public.vendors set user_id = new.id,
             website       = coalesce(website, nullif(trim(m ->> 'website'), '')),
             portfolio_url = coalesce(portfolio_url, nullif(trim(m ->> 'portfolio_url'), '')),
             instagram     = coalesce(instagram, nullif(trim(m ->> 'instagram'), ''))
       where id = v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    end if;
    -- closing partners (lenders, title, escrow, insurance) sign up through their own form
    if m ->> 'partner_kind' = 'closing' then
      update public.vendors set kind = 'closing', license_number = coalesce(nullif(trim(m ->> 'license'), ''), license_number) where id = v_id;
    end if;
    insert into public.vendor_private (vendor_id, references_text, heard_about, signup_notes, promo_interest,
                                       legal_name, dba, business_type, signer_title, marketing_opt_out)
    values (v_id, m ->> 'references', m ->> 'heard_about', m ->> 'signup_notes', m ->> 'promo_interest',
            nullif(trim(m ->> 'legal_name'), ''), nullif(trim(m ->> 'dba'), ''), nullif(trim(m ->> 'business_type'), ''),
            nullif(trim(m ->> 'signer_title'), ''), coalesce((m ->> 'marketing_opt_out')::boolean, false))
    on conflict (vendor_id) do update set
      references_text   = coalesce(excluded.references_text, public.vendor_private.references_text),
      heard_about       = coalesce(excluded.heard_about,     public.vendor_private.heard_about),
      signup_notes      = coalesce(excluded.signup_notes,    public.vendor_private.signup_notes),
      promo_interest    = coalesce(excluded.promo_interest,  public.vendor_private.promo_interest),
      legal_name        = coalesce(excluded.legal_name,      public.vendor_private.legal_name),
      dba               = coalesce(excluded.dba,             public.vendor_private.dba),
      business_type     = coalesce(excluded.business_type,   public.vendor_private.business_type),
      signer_title      = coalesce(excluded.signer_title,    public.vendor_private.signer_title),
      marketing_opt_out = excluded.marketing_opt_out or public.vendor_private.marketing_opt_out;
  end if;
  -- Terms of Use accepted with the checkbox on the sign-up form
  if (m ->> 'terms_version') like r || '-terms-%' or (r = 'vendor' and (m ->> 'terms_version') like 'partner-terms-%') then
    insert into public.terms_acceptances (user_id, email, role, version, source, user_agent, on_behalf_of, signer_title, authority_confirmed)
    values (new.id, em, r, m ->> 'terms_version', 'signup', left(m ->> 'user_agent', 300),
            case when r = 'vendor' then nullif(trim(m ->> 'legal_name'), '') end,
            case when r = 'vendor' then nullif(trim(m ->> 'signer_title'), '') end,
            r = 'vendor' and coalesce((m ->> 'authority')::boolean, false));
  end if;
  return new;
end $$;

-- closing partners agree to the Closing Partner Terms in the portal too
CREATE OR REPLACE FUNCTION public.accept_terms(p_version text, p_user_agent text DEFAULT NULL::text, p_details jsonb DEFAULT NULL::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare r text; em text; new_id uuid; vid uuid; d jsonb := coalesce(p_details, '{}'::jsonb); ln text;
begin
  select role, lower(email) into r, em from public.profiles where id = auth.uid();
  if r is null or r not in ('agent', 'vendor') then raise exception 'Only agents and vendors accept these terms'; end if;
  if p_version is null or (p_version not like r || '-terms-%' and not (r = 'vendor' and p_version like 'partner-terms-%')) then raise exception 'Those terms are not for this account'; end if;
  ln := nullif(trim(d ->> 'legal_name'), '');
  if r = 'vendor' and p_details is not null then
    if ln is null then raise exception 'You can only agree once the legal business name is filled in.'; end if;
    if coalesce((d ->> 'authority')::boolean, false) = false then raise exception 'You can only agree once you confirm you have authority for the business.'; end if;
    select id into vid from public.vendors where user_id = auth.uid();
    if vid is not null then
      insert into public.vendor_private (vendor_id) values (vid) on conflict do nothing;
      update public.vendor_private set
        legal_name    = ln,
        dba           = nullif(trim(d ->> 'dba'), ''),
        business_type = coalesce(nullif(trim(d ->> 'business_type'), ''), business_type),
        signer_title  = coalesce(nullif(trim(d ->> 'signer_title'), ''), signer_title)
      where vendor_id = vid;
    end if;
  end if;
  insert into public.terms_acceptances (user_id, email, role, version, source, ip, user_agent, on_behalf_of, signer_title, authority_confirmed)
  values (auth.uid(), em, r, p_version, 'portal', public.request_ip(), left(p_user_agent, 300),
          case when r = 'vendor' then ln end,
          case when r = 'vendor' then nullif(trim(d ->> 'signer_title'), '') end,
          r = 'vendor' and coalesce((d ->> 'authority')::boolean, false))
  returning id into new_id;
  return new_id;
end $$;

-- the approval email for closing partners skips fees and insurance
CREATE OR REPLACE FUNCTION public.profiles_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare
  meta jsonb;
  who  text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'pending' then
      select raw_user_meta_data into meta from auth.users where id = new.id;
      who := coalesce(nullif(trim(meta ->> 'company'), ''), new.full_name, new.email);
      perform public.orbyt_email(array[public.admin_email()],
        'New ' || new.role || ' sign-up: ' || who, 'New ' || new.role || ' sign-up',
        public.ep('<b>' || public.h(who) || '</b>' || case when new.role = 'vendor' and coalesce(meta ->> 'full_name', '') <> '' then ' (' || public.h(meta ->> 'full_name') || ')' else '' end
                  || ' just joined as ' || case when new.role = 'vendor' then 'a vendor partner' else 'an agent' end || '. ' || public.h(new.email)
                  || case when coalesce(new.phone, '') <> '' then ', ' || public.h(new.phone) else '' end || '.')
        || case when coalesce(meta ->> 'services', '') <> '' then public.ep('Services: ' || public.h(array_to_string(public.jsonb_text_array(meta -> 'services'), ', '))) else '' end
        || case when cardinality(new.areas) > 0 then public.ep('Areas: ' || public.h(array_to_string(new.areas, ', '))) else '' end
        || case when coalesce(new.brokerage, '') <> '' then public.ep('Brokerage: ' || public.h(new.brokerage)) else '' end,
        'Review in Orbyt', 'admin_signup');
    end if;
    return new;
  end if;
  if new.status = 'active' and old.status = 'pending' then
    if new.role = 'vendor' and exists (select 1 from public.vendors where user_id = new.id and kind = 'closing') then
      perform public.orbyt_email(array[new.email], 'You''re approved as an Orbyt closing partner', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as a founding Orbyt closing partner, free of charge.')
        || public.ep('When an agent in the network asks for help you provide, I may introduce you. You''ll get an email with their details, and the introduction shows on your dashboard.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'vendor' then
      perform public.orbyt_email(array[new.email], 'You''re approved for the Orbyt network', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner.')
        || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'agent' then
      perform public.orbyt_email(array[new.email], 'You''re approved for Orbyt', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Your Orbyt account is ready. Add your first project with the address and what the home needs, and I''ll start lining up vendors matched to it.')
        || public.ep('You''ll get an email here as soon as bids come in.'),
        'Start a project', 'approved');
    end if;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt sign-up email skipped: %', sqlerrm;
  return new;
end $$;

-- insurance certificate reminders are for home service vendors only
CREATE OR REPLACE FUNCTION public.insurance_reminders_run()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare
  r        record;
  grp      text;
  trades   text;
  cur      jsonb;
  has_file boolean;
  verified boolean;
  exp      date;
  due      date;
  n_up     integer;
  last_up  timestamptz;
  ask      text;
  sent     integer := 0;
begin
  for r in
    select v.id, v.name, v.services, v.contact_name, a.approved_at, a.insurance_verified_path, a.insurance_expires,
           a.insurance_note_at, coalesce(p.insurance, '{}'::jsonb) as insurance
      from public.vendors v
      join public.vendor_admin a on a.vendor_id = v.id and a.approved and v.kind <> 'closing'
      left join public.vendor_private p on p.vendor_id = v.id
      join public.profiles pr on pr.id = v.user_id and pr.status = 'active'
  loop
    grp := public.insurance_group(r.services);
    trades := lower(array_to_string(public.insurance_trades(r.services, grp), ', '));
    cur := r.insurance;
    has_file := coalesce(cur ->> 'path', '') <> ''
                and (r.insurance_note_at is null or r.insurance_note_at < coalesce((cur ->> 'uploadedAt')::timestamptz, '-infinity'));
    verified := has_file and r.insurance_verified_path = cur ->> 'path';
    exp := case when verified then r.insurance_expires else nullif(cur ->> 'expires', '')::date end;
    due := (coalesce(r.approved_at, now()) + interval '30 days')::date;

    if not has_file then
      -- up to four nudges, a week apart, starting two days after approval
      select count(*), max(sent_at) into n_up, last_up from public.insurance_reminders where vendor_id = r.id and kind like 'upload:%';
      if n_up < 4 and coalesce(r.approved_at, now()) < now() - interval '2 days' and (last_up is null or last_up < now() - interval '6 days') then
        ask := case grp
          when 'high' then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured before I can send you introductions.'
          when 'mid'  then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured by '
                           || to_char(due, 'FMMonth FMDD') || '. Introductions keep coming until then.'
          else 'Orbyt needs a current certificate of your general liability insurance' || ' by ' || to_char(due, 'FMMonth FMDD') || '.' end;
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your Orbyt insurance certificate', 'Quick insurance step',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', ' || ask)
          || public.ep('Sign in to copy a ready-made email to your insurance agent. They can usually send the certificate the same day. Then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_upload');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'upload:' || (n_up + 1)) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif exp is not null and exp < current_date then
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id and kind = 'expired:' || exp) then
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your insurance certificate has expired', 'Time for a new certificate',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt expired on '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '.'
            || case when grp <> 'low' then ' New introductions are paused until the renewed certificate is in.' else '' end)
          || public.ep('Ask your insurance agent for the renewed certificate (sign in to copy a ready-made request), then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_expired');
        perform public.orbyt_email(array[public.admin_email()], r.name || '''s insurance expired', 'Insurance expired',
          public.ep('<b>' || public.h(r.name) || '</b>''s certificate of insurance expired on ' || to_char(exp, 'FMMonth FMDD, YYYY') || '. They''ve been asked to upload the renewal.'),
          'See their profile', 'admin_insurance');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expired:' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif verified and exp is not null and exp <= current_date + 30 then
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id and kind = 'expiring:' || exp) then
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your insurance renews soon', 'Insurance renewal coming up',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt is good through '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '. Once your policy renews, please upload the new certificate so introductions keep coming.'),
          'Upload my certificate', 'insurance_expiring');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expiring:' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    end if;
  end loop;
  return sent;
end $$;

-- new project emails list closing partner requests too
CREATE OR REPLACE FUNCTION public.projects_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
begin
  if public.is_admin() or new.source = 'Home team card' then return new; end if;
  perform public.orbyt_email(array[public.admin_email()], 'New project from ' || new.agent_name || ': ' || new.address, 'A new project needs matching',
    public.ep(public.h(new.agent_name) || ' added <b>' || public.h(new.address) || '</b>' || case when coalesce(new.area, '') <> '' then ' in ' || public.h(new.area) else '' end
              || case when new.target_date is not null then ', target date ' || public.date_text(new.target_date) else '' end || '.')
    || public.ep('Needs: ' || public.h(array_to_string(new.categories || coalesce(new.closing, '{}'), ', ')))
    || case when coalesce(new.notes, '') <> '' then public.ep('Notes: ' || public.h(new.notes)) else '' end,
    'Start matching', 'admin_project');
  return new;
exception when others then
  raise warning 'Orbyt project email skipped: %', sqlerrm;
  return new;
end $$;

-- the card's request page lists the closing partners too
CREATE OR REPLACE FUNCTION public.home_card_get(p_slug text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
as $$
  select jsonb_build_object(
    'agent', p.full_name, 'brokerage', p.brokerage, 'phone', p.phone, 'logo', c.logo,
    'priority', coalesce((c.settings ->> 'priority')::boolean, true),
    'featured', coalesce((select jsonb_agg(jsonb_build_object('c', f ->> 'c', 'name', v.name) order by o)
                            from jsonb_array_elements(case when jsonb_typeof(c.settings -> 'featured') = 'array' then c.settings -> 'featured' else '[]'::jsonb end)
                                 with ordinality as x(f, o)
                            left join public.vendors v on v.id::text = (f ->> 'v')
                           where coalesce(f ->> 'c', '') <> ''), '[]'::jsonb),
    'closing', coalesce((select jsonb_agg(jsonb_build_object('c', f ->> 'c', 'name', v.name) order by o)
                            from jsonb_array_elements(case when jsonb_typeof(c.settings -> 'closing') = 'array' then c.settings -> 'closing' else '[]'::jsonb end)
                                 with ordinality as x(f, o)
                            left join public.vendors v on v.id::text = (f ->> 'v')
                           where coalesce(f ->> 'c', '') <> ''), '[]'::jsonb),
    'also', case when jsonb_typeof(c.settings -> 'also') = 'array' then c.settings -> 'also' else '[]'::jsonb end)
    from public.home_cards c join public.profiles p on p.id = c.agent_id
   where c.slug = lower(trim(coalesce(p_slug, ''))) and c.active and p.role = 'agent' and p.status = 'active'
$$;

-- client requests for closing partners go to the project's closing list
CREATE OR REPLACE FUNCTION public.home_card_request(p_slug text, p_name text, p_email text, p_phone text, p_address text, p_services text[], p_when text, p_notes text, p_company text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare
  c     public.home_cards%rowtype;
  a     public.profiles%rowtype;
  v_ip  text := public.request_ip();
  nm    text := left(trim(coalesce(p_name, '')), 120);
  em    text := lower(left(trim(coalesce(p_email, '')), 200));
  ph    text := left(trim(coalesce(p_phone, '')), 40);
  addr  text := left(trim(coalesce(p_address, '')), 200);
  svcs  text[];
  picks text := '';
  f     jsonb;
  vname text;
  body  text;
  pid   uuid;
begin
  select * into c from public.home_cards where slug = lower(trim(coalesce(p_slug, ''))) and active;
  if c.agent_id is not null then select * into a from public.profiles where id = c.agent_id; end if;
  if a.id is null or a.role <> 'agent' or a.status <> 'active' then
    raise exception 'This page isn''t active. Reach out to your agent directly.';
  end if;
  -- the hidden "company" box is only ever filled in by bots: say thanks and do nothing
  if coalesce(trim(p_company), '') <> '' then return; end if;
  if nm = '' then raise exception 'Add your name.'; end if;
  if em = '' and ph = '' then raise exception 'Add an email or phone number so we can reach you.'; end if;
  if em <> '' and em !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then raise exception 'Check your email address.'; end if;
  if addr = '' then raise exception 'Add the home''s address.'; end if;
  select array_agg(s order by o) into svcs from (
    select left(trim(x), 40) as s, min(n) as o from unnest(coalesce(p_services, '{}'::text[])) with ordinality as u(x, n)
     where trim(coalesce(x, '')) <> '' group by 1 order by 2 limit 12) q;
  if svcs is null then raise exception 'Pick at least one thing you need.'; end if;
  -- slow down anyone sending lots of requests
  if v_ip is not null and (select count(*) from public.home_card_requests r where r.ip = v_ip and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'You''ve sent a few requests already. Give us a little time to reply, or reach out to your agent directly.';
  end if;
  if (select count(*) from public.home_card_requests where agent_id = a.id and created_at > now() - interval '1 day') >= 30 then
    raise exception 'This page has had a lot of requests today. Please reach out to your agent directly.';
  end if;

  -- which pro is on the card for each service asked for
  for f in select * from jsonb_array_elements((case when jsonb_typeof(c.settings -> 'featured') = 'array' then c.settings -> 'featured' else '[]'::jsonb end)
                            || (case when jsonb_typeof(c.settings -> 'closing') = 'array' then c.settings -> 'closing' else '[]'::jsonb end)) loop
    if (f ->> 'c') = any (svcs) then
      select name into vname from public.vendors where id::text = (f ->> 'v');
      if vname is not null then picks := picks || case when picks = '' then '' else ', ' end || (f ->> 'c') || ': ' || vname; end if;
    end if;
  end loop;

  insert into public.projects (agent_id, agent_name, agent_email, agent_phone, brokerage, address, client_type, categories, closing, notes, source, created_by)
  values (a.id, coalesce(a.full_name, a.email), a.email, a.phone, a.brokerage, addr, 'Buyer',
          coalesce((select array_agg(x order by o) from unnest(svcs) with ordinality as u(x, o) where not (x = any (array['Lender', 'Title', 'Escrow', 'Homeowners insurance']))), '{}'),
          coalesce((select array_agg(x order by o) from unnest(svcs) with ordinality as u(x, o) where x = any (array['Lender', 'Title', 'Escrow', 'Homeowners insurance'])), '{}'),
          nullif(concat_ws(E'\n',
            'Request from ' || nm || ' through ' || coalesce(split_part(a.full_name, ' ', 1), 'the agent') || '''s home team card.',
            case when coalesce(trim(p_when), '') <> '' then 'Timing: ' || left(trim(p_when), 60) end,
            case when picks <> '' then 'On the card: ' || picks end,
            case when coalesce(trim(p_notes), '') <> '' then 'From the client: ' || left(trim(p_notes), 1500) end), ''),
          'Home team card', nm)
  returning id into pid;
  update public.project_private set client_name = nm, client_email = nullif(em, ''), client_phone = nullif(ph, '') where project_id = pid;
  insert into public.home_card_requests (agent_id, project_id, client_name, client_email, client_phone, ip)
  values (a.id, pid, nm, nullif(em, ''), nullif(ph, ''), v_ip);

  body := public.ep('<b>' || public.h(nm) || '</b> needs <b>' || public.h(lower(array_to_string(svcs, ', '))) || '</b> at <b>' || public.h(addr) || '</b>.')
       || case when coalesce(trim(p_when), '') <> '' then public.ep('Timing: ' || public.h(left(trim(p_when), 60))) else '' end
       || case when picks <> '' then public.ep('On the card: ' || public.h(picks)) else '' end
       || case when coalesce(trim(p_notes), '') <> '' then public.ep('<i>' || public.h(left(trim(p_notes), 600)) || '</i>') else '' end
       || public.ep('Reach them at ' || public.h(concat_ws(' · ', nullif(ph, ''), nullif(em, ''))) || '.');
  perform public.orbyt_email(array[a.email], nm || ' asked for ' || lower(array_to_string(svcs, ', ')) || ' from your home team card',
    'Your client sent a request', body
    || public.ep('It''s in your portal as a project. I''ll set up the intros and quotes, and you''ll see them there as they come in.'),
    'Open the portal', 'card_request_agent');
  perform public.orbyt_email(array[public.admin_email()], 'Home team card request: ' || nm || ' (' || coalesce(a.full_name, a.email) || '''s client)',
    'A home team card request needs matching',
    public.ep('From ' || public.h(coalesce(a.full_name, a.email)) || '''s home team card.') || body,
    'Start matching', 'card_request_admin');
end $$;

-- ---------- update 17: why a quote did not win ----------

alter table public.bids add column if not exists lost_reason text;
alter table public.bids add column if not exists lost_note   text check (lost_note is null or length(lost_note) <= 500);
alter table public.bids add column if not exists lost_gap    text;
alter table public.bids add column if not exists lost_at     timestamptz;
alter table public.bids drop constraint if exists bids_lost_reason_ok;
alter table public.bids add constraint bids_lost_reason_ok
  check (lost_reason is null or lost_reason in ('price', 'timing', 'known', 'client', 'scope', 'speed', 'other'));

-- only the agent (or Ashleigh) shares the reason; the price range is worked out here, so no one sees another vendor's quote
create or replace function public.bids_lost() returns trigger language plpgsql security definer set search_path = '' as $$
declare won numeric; pct numeric;
begin
  if new.lost_reason is not distinct from old.lost_reason and new.lost_note is not distinct from old.lost_note then return new; end if;
  if auth.uid() is not null and not public.is_admin() and not coalesce(public.on_project(old.project_id), false) then
    raise exception 'Only the agent can share why they went another way.';
  end if;
  new.lost_at := case when new.lost_reason is null then null else now() end;
  new.lost_gap := null;
  if new.lost_reason = 'price' and new.amount is not null and new.amount > 0 then
    select b.amount into won from public.bids b
     where b.project_id = new.project_id and b.category = new.category and b.id <> new.id
       and b.status in ('chosen', 'selected') and b.amount is not null
     order by b.chosen_at desc nulls last limit 1;
    if won is not null and won < new.amount then
      pct := (new.amount - won) / new.amount * 100;
      new.lost_gap := case when pct < 10 then 'less than 10% lower' when pct < 25 then '10 to 25% lower' else 'more than 25% lower' end;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists bids_lost on public.bids;
create trigger bids_lost before update of lost_reason, lost_note on public.bids for each row execute function public.bids_lost();
revoke execute on function public.bids_lost() from public, anon, authenticated;

-- email the vendor the first time a reason is shared
create or replace function public.bids_lost_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare p public.projects%rowtype; v public.vendors%rowtype; why text;
begin
  if new.lost_reason is null or old.lost_reason is not null or new.vendor_id is null then return new; end if;
  select * into p from public.projects where id = new.project_id;
  select * into v from public.vendors where id = new.vendor_id;
  why := case new.lost_reason
    when 'price' then 'Another quote came in lower' || case when new.lost_gap is not null then ', ' || new.lost_gap || ' than yours' else '' end || '.'
    when 'timing' then 'The timing didn''t work for this one.'
    when 'known' then 'They went with a vendor they''ve worked with before.'
    when 'client' then 'The client chose another vendor.'
    when 'scope' then 'Another quote was a better fit for the scope.'
    when 'speed' then 'Another vendor got back sooner.'
    else 'They shared a note below.' end;
  perform public.orbyt_email(array[public.vendor_email(new.vendor_id)],
    'Feedback on your ' || lower(new.category) || ' quote for ' || coalesce(p.address, 'a project'),
    'Feedback on your quote',
    public.ep('Hi ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || ', ' || public.h(public.first_name(p.agent_name)) || ' shared why they went another way on the '
      || public.h(lower(new.category)) || ' at ' || public.h(coalesce(p.address, 'their project')) || ':')
    || public.ep('<b>' || public.h(why) || '</b>')
    || case when coalesce(new.lost_note, '') <> '' then public.ep('Their note: &ldquo;' || public.h(new.lost_note) || '&rdquo;') else '' end
    || public.ep('Feedback like this is rare, so I wanted you to have it. I''ll keep introducing you to agents who need what you do.'),
    'See my requests', 'lost_reason');
  return new;
exception when others then
  raise warning 'Orbyt feedback email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists bids_lost_notify on public.bids;
create trigger bids_lost_notify after update of lost_reason on public.bids for each row execute function public.bids_lost_notify();
revoke execute on function public.bids_lost_notify() from public, anon, authenticated;

-- ---------- update 18: push notifications ----------

create table if not exists public.push_subscriptions (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  endpoint    text not null unique check (endpoint ~ '^https://'),
  p256dh      text not null,
  auth        text not null,
  user_agent  text,
  created_at  timestamptz not null default now(),
  last_ok_at  timestamptz
);
alter table public.push_subscriptions enable row level security;
drop policy if exists push_subs_own on public.push_subscriptions;
create policy push_subs_own on public.push_subscriptions for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
revoke all on public.push_subscriptions from anon;
grant select, insert, update, delete on public.push_subscriptions to authenticated;

-- one row per batch of alerts; only the sender, holding the token, can read it
create table if not exists public.push_jobs (
  id          uuid primary key default gen_random_uuid(),
  token       text not null,
  title       text not null,
  body        text,
  url         text,
  tag         text,
  subs        jsonb not null,
  created_at  timestamptz not null default now(),
  claimed_at  timestamptz,
  done_at     timestamptz,
  sent        integer
);
alter table public.push_jobs enable row level security;
revoke all on public.push_jobs from anon, authenticated;

-- Ashleigh's one-time setup: the browser makes the key pair, the private half goes straight into the Vault
create or replace function public.push_setup(p_public text, p_private text) returns void
language plpgsql security definer set search_path = '' as $$
declare sid uuid;
begin
  if not public.is_admin() then raise exception 'Only Orbyt can set up notifications.'; end if;
  if p_public !~ '^[A-Za-z0-9_-]{80,100}$' or p_private !~ '^[A-Za-z0-9_-]{40,50}$' then raise exception 'Those keys don''t look right.'; end if;
  select id into sid from vault.decrypted_secrets where name = 'vapid_private' limit 1;
  if sid is null then perform vault.create_secret(p_private, 'vapid_private', 'Orbyt push notification signing key');
  else perform vault.update_secret(sid, p_private); end if;
  insert into public.settings (key, value, is_public)
  values ('push', jsonb_build_object('public_key', p_public, 'subject', 'mailto:ashleigh@orbytconnect.com',
                                     'sender', 'https://portal.orbytconnect.com/.netlify/functions/push'), true)
  on conflict (key) do update set value = public.settings.value || excluded.value, is_public = true;
  -- a new key means old subscriptions won't work any more
  delete from public.push_subscriptions where true;
end $$;
revoke execute on function public.push_setup(text, text) from public, anon;
grant execute on function public.push_setup(text, text) to authenticated;

-- queue alerts for the people an email is addressed to (called from orbyt_email)
create or replace function public.orbyt_push(p_to text[], p_title text, p_body text, p_kind text) returns void
language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; subs jsonb; tok text; jid uuid; txt text; url text;
begin
  select value into cfg from public.settings where key = 'push';
  if cfg is null or coalesce(cfg ->> 'public_key', '') = '' or coalesce(cfg ->> 'enabled', 'true') = 'false' then return; end if;
  select jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)) into subs
    from public.push_subscriptions s join public.profiles p on p.id = s.user_id
   where lower(p.email) in (select lower(trim(x)) from unnest(p_to) as x where x is not null);
  if subs is null then return; end if;
  txt := regexp_replace(regexp_replace(coalesce(p_body, ''), '<[^>]+>', ' ', 'g'), '\s+', ' ', 'g');
  txt := replace(replace(replace(replace(replace(replace(txt, '&amp;', '&'), '&ldquo;', '“'), '&rdquo;', '”'), '&#39;', ''''), '&quot;', '"'), '&nbsp;', ' ');
  txt := trim(txt);
  if length(txt) > 180 then txt := left(txt, 177) || '...'; end if;
  select coalesce((select value ->> 'portal_url' from public.settings where key = 'email'), 'https://portal.orbytconnect.com') into url;
  tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  delete from public.push_jobs where created_at < now() - interval '7 days';
  insert into public.push_jobs (token, title, body, url, tag, subs) values (tok, left(coalesce(p_title, 'Orbyt'), 120), txt, url, p_kind, subs)
  returning id into jid;
  perform net.http_post(url := cfg ->> 'sender', body := jsonb_build_object('id', jid, 'token', tok),
                        headers := jsonb_build_object('Content-Type', 'application/json'));
exception when others then
  raise warning 'Orbyt push not sent: %', sqlerrm;
end $$;
revoke execute on function public.orbyt_push(text[], text, text, text) from public, anon, authenticated;

-- the sender trades its one-time token for the job (and the signing key), within 10 minutes, once
create or replace function public.push_claim(p_id uuid, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare j public.push_jobs%rowtype; cfg jsonb; k text;
begin
  update public.push_jobs set claimed_at = now()
   where id = p_id and token = p_token and claimed_at is null and created_at > now() - interval '10 minutes'
  returning * into j;
  if j.id is null then return null; end if;
  select value into cfg from public.settings where key = 'push';
  select decrypted_secret into k from vault.decrypted_secrets where name = 'vapid_private' limit 1;
  if k is null then return null; end if;
  return jsonb_build_object('title', j.title, 'body', j.body, 'url', j.url, 'tag', j.tag, 'subs', j.subs,
                            'public_key', cfg ->> 'public_key', 'private_key', k, 'subject', cfg ->> 'subject');
end $$;
revoke execute on function public.push_claim(uuid, text) from public;
grant execute on function public.push_claim(uuid, text) to anon;

-- the sender reports back; devices that have turned notifications off are removed
create or replace function public.push_done(p_id uuid, p_token text, p_gone text[], p_sent integer) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.push_jobs set done_at = now(), sent = p_sent where id = p_id and token = p_token and claimed_at is not null and done_at is null;
  if not found then return; end if;
  delete from public.push_subscriptions where endpoint = any (coalesce(p_gone, '{}'))
    and endpoint in (select e ->> 'endpoint' from public.push_jobs j, jsonb_array_elements(j.subs) e where j.id = p_id);
  update public.push_subscriptions set last_ok_at = now()
   where endpoint in (select e ->> 'endpoint' from public.push_jobs j, jsonb_array_elements(j.subs) e where j.id = p_id)
     and not (endpoint = any (coalesce(p_gone, '{}')));
end $$;
revoke execute on function public.push_done(uuid, text, text[], integer) from public;
grant execute on function public.push_done(uuid, text, text[], integer) to anon;

-- every Orbyt email also goes out as a push notification
CREATE OR REPLACE FUNCTION public.orbyt_email(p_to text[], p_subject text, p_heading text, p_body text, p_button text, p_kind text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare
  cfg  jsonb;
  k    text;
  addr text;
  html text;
  rid  bigint;
begin
  -- the same message as a push notification, to anyone who turned notifications on
  begin perform public.orbyt_push(p_to, p_subject, p_body, p_kind); exception when others then raise warning 'Orbyt push skipped: %', sqlerrm; end;
  select value into cfg from public.settings where key = 'email';
  if cfg is null or coalesce((cfg ->> 'enabled')::boolean, false) = false then return; end if;
  html := '<div style="background:#F6F4EA;padding:32px 16px;font-family:Arial,Helvetica,sans-serif;color:#18314F">'
       || '<div style="max-width:520px;margin:0 auto;background:#ffffff;border-radius:12px;padding:32px">'
       || '<img src="' || (cfg ->> 'logo') || '" width="180" alt="Orbyt" style="display:block;width:180px;max-width:100%;height:auto;border:0;margin:0 0 24px">'
       || '<h1 style="font-size:22px;font-weight:500;margin:0 0 12px;color:#18314F">' || public.h(p_heading) || '</h1>'
       || p_body
       || '<p style="margin:20px 0 24px"><a href="' || (cfg ->> 'portal_url') || '" style="background:#18314F;color:#ffffff;text-decoration:none;padding:12px 24px;border-radius:999px;font-size:15px;display:inline-block">' || public.h(p_button) || '</a></p>'
       || '<p style="font-size:14px;line-height:1.6;color:#2C4260;margin:0">Questions? Just reply. Ashleigh at Orbyt</p>'
       || '</div></div>';
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  for addr in select distinct lower(trim(x)) from unnest(p_to) as x where x is not null and trim(x) like '%_@_%.%' loop
    begin
      if k is null then
        insert into public.email_log (kind, to_email, subject, status) values (p_kind, addr, p_subject, 'not sent: Resend key missing');
        continue;
      end if;
      select net.http_post(
        url     := 'https://api.resend.com/emails',
        headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
        body    := jsonb_build_object('from', cfg ->> 'from', 'to', jsonb_build_array(addr), 'reply_to', cfg ->> 'admin',
                                      'subject', p_subject, 'html', html)
      ) into rid;
      insert into public.email_log (kind, to_email, subject, status, request_id) values (p_kind, addr, p_subject, 'queued', rid);
    exception when others then
      raise warning 'Orbyt email not sent to %: %', addr, sqlerrm;
    end;
  end loop;
exception when others then
  raise warning 'Orbyt email not sent: %', sqlerrm;
end $$;


-- Orbyt update 19: closing partners become an open marketing directory
-- Closing partners (lenders, title, escrow, insurance) pay for marketing, never for referrals. So:
-- 1. Every active agent can see every listed closing partner (licensed, approved, and not paused). Orbyt no longer
--    hand-picks or introduces one, and there's no "closing partner request" email to Ashleigh.
-- 2. The approval email describes a marketing listing: free for 90 days, then $20 a month.
-- 3. Ashleigh can record that a listing is paid through a date.
-- Safe to run more than once.

alter table public.vendor_admin add column if not exists listing_paid_through date;

drop trigger if exists projects_closing_notify on public.projects;

-- agents see the whole directory of listed closing partners
CREATE OR REPLACE FUNCTION public.can_see_vendor(vid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
as $$
  select public.is_admin()
      or vid = public.my_vendor_id()
      or exists (select 1 from public.bids b where b.vendor_id = vid and public.on_project(b.project_id))
      or exists (select 1 from public.favorites f where f.user_id = auth.uid() and f.vendor_id = vid)
      or exists (select 1 from public.intros i where i.vendor_id = vid and public.on_project(i.project_id))
      -- listed closing partners are an open directory for every active agent
      or (exists (select 1 from public.profiles me where me.id = auth.uid() and me.role = 'agent' and me.status = 'active')
          and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                       where v.id = vid and v.kind = 'closing' and a.approved and coalesce(v.available, true)))
$$;

-- the approval email for closing partners
CREATE OR REPLACE FUNCTION public.profiles_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare
  meta jsonb;
  who  text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'pending' then
      select raw_user_meta_data into meta from auth.users where id = new.id;
      who := coalesce(nullif(trim(meta ->> 'company'), ''), new.full_name, new.email);
      perform public.orbyt_email(array[public.admin_email()],
        'New ' || new.role || ' sign-up: ' || who, 'New ' || new.role || ' sign-up',
        public.ep('<b>' || public.h(who) || '</b>' || case when new.role = 'vendor' and coalesce(meta ->> 'full_name', '') <> '' then ' (' || public.h(meta ->> 'full_name') || ')' else '' end
                  || ' just joined as ' || case when new.role = 'vendor' then 'a vendor partner' else 'an agent' end || '. ' || public.h(new.email)
                  || case when coalesce(new.phone, '') <> '' then ', ' || public.h(new.phone) else '' end || '.')
        || case when coalesce(meta ->> 'services', '') <> '' then public.ep('Services: ' || public.h(array_to_string(public.jsonb_text_array(meta -> 'services'), ', '))) else '' end
        || case when cardinality(new.areas) > 0 then public.ep('Areas: ' || public.h(array_to_string(new.areas, ', '))) else '' end
        || case when coalesce(new.brokerage, '') <> '' then public.ep('Brokerage: ' || public.h(new.brokerage)) else '' end,
        'Review in Orbyt', 'admin_signup');
    end if;
    return new;
  end if;
  if new.status = 'active' and old.status = 'pending' then
    if new.role = 'vendor' and exists (select 1 from public.vendors where user_id = new.id and kind = 'closing') then
      perform public.orbyt_email(array[new.email], 'Your Orbyt closing partner listing is live', 'You''re listed, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked your license. Your listing is now live in the Orbyt closing partner directory, where agents in the network can find you and your business overview.')
        || public.ep('Your first 90 days are free. After that, your marketing listing is $20 a month, and you can cancel anytime.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'vendor' then
      perform public.orbyt_email(array[new.email], 'You''re approved for the Orbyt network', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner.')
        || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'agent' then
      perform public.orbyt_email(array[new.email], 'You''re approved for Orbyt', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Your Orbyt account is ready. Add your first project with the address and what the home needs, and I''ll start lining up vendors matched to it.')
        || public.ep('You''ll get an email here as soon as bids come in.'),
        'Start a project', 'approved');
    end if;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt sign-up email skipped: %', sqlerrm;
  return new;
end $$;


-- Orbyt update 20: closing partner sign-ups and listing payments
-- 1. A closing partner sign-up now emails (and notifies) you as "New closing partner sign-up", with their license number,
--    instead of "New vendor sign-up".
-- 2. Listing payments: each $20 listing payment you record is kept here, so invoicing and reports can show listing fees
--    separately from vendor job fees. Recording or removing a payment updates the partner's paid-through date.
-- Needs update 19 first. Safe to run more than once.

create table if not exists public.listing_payments (
  id            uuid primary key default gen_random_uuid(),
  vendor_id     uuid not null references public.vendors (id) on delete cascade,
  amount        numeric(10,2) not null default 20 check (amount >= 0),
  period_start  date not null,
  period_end    date not null check (period_end >= period_start),
  paid_at       timestamptz not null default now(),
  note          text,
  created_at    timestamptz not null default now()
);
create index if not exists listing_payments_vendor on public.listing_payments (vendor_id);
alter table public.listing_payments enable row level security;
drop policy if exists listing_payments_admin on public.listing_payments;
create policy listing_payments_admin on public.listing_payments for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists listing_payments_own on public.listing_payments;
create policy listing_payments_own on public.listing_payments for select to authenticated
  using (vendor_id = public.my_vendor_id());
revoke all on public.listing_payments from anon;
grant select, insert, update, delete on public.listing_payments to authenticated;

-- the paid-through date always matches the latest payment on record
create or replace function public.listing_payments_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
declare vid uuid := coalesce(new.vendor_id, old.vendor_id);
begin
  update public.vendor_admin set listing_paid_through = (select max(period_end) from public.listing_payments where vendor_id = vid)
   where vendor_id = vid;
  return null;
end $$;
revoke execute on function public.listing_payments_sync() from public, anon, authenticated;
drop trigger if exists listing_payments_sync on public.listing_payments;
create trigger listing_payments_sync after insert or update or delete on public.listing_payments
  for each row execute function public.listing_payments_sync();

-- the sign-up email says "closing partner"
CREATE OR REPLACE FUNCTION public.profiles_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare
  meta jsonb;
  who  text;
  lbl  text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'pending' then
      select raw_user_meta_data into meta from auth.users where id = new.id;
      who := coalesce(nullif(trim(meta ->> 'company'), ''), new.full_name, new.email);
      lbl := case when new.role = 'vendor' and meta ->> 'partner_kind' = 'closing' then 'closing partner' else new.role end;
      perform public.orbyt_email(array[public.admin_email()],
        'New ' || lbl || ' sign-up: ' || who, 'New ' || lbl || ' sign-up',
        public.ep('<b>' || public.h(who) || '</b>' || case when new.role = 'vendor' and coalesce(meta ->> 'full_name', '') <> '' then ' (' || public.h(meta ->> 'full_name') || ')' else '' end
                  || ' just joined as ' || case when lbl = 'closing partner' then 'a closing partner' when new.role = 'vendor' then 'a vendor partner' else 'an agent' end || '. ' || public.h(new.email)
                  || case when coalesce(new.phone, '') <> '' then ', ' || public.h(new.phone) else '' end || '.')
        || case when coalesce(meta ->> 'services', '') <> '' then public.ep('Services: ' || public.h(array_to_string(public.jsonb_text_array(meta -> 'services'), ', '))) else '' end
        || case when cardinality(new.areas) > 0 then public.ep('Areas: ' || public.h(array_to_string(new.areas, ', '))) else '' end
        || case when lbl = 'closing partner' and coalesce(meta ->> 'license', '') <> '' then public.ep('License: ' || public.h(meta ->> 'license')) else '' end
        || case when coalesce(new.brokerage, '') <> '' then public.ep('Brokerage: ' || public.h(new.brokerage)) else '' end,
        'Review in Orbyt', 'admin_signup');
    end if;
    return new;
  end if;
  if new.status = 'active' and old.status = 'pending' then
    if new.role = 'vendor' and exists (select 1 from public.vendors where user_id = new.id and kind = 'closing') then
      perform public.orbyt_email(array[new.email], 'Your Orbyt closing partner listing is live', 'You''re listed, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked your license. Your listing is now live in the Orbyt closing partner directory, where agents in the network can find you and your business overview.')
        || public.ep('Your first 90 days are free. After that, your marketing listing is $20 a month, and you can cancel anytime.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'vendor' then
      perform public.orbyt_email(array[new.email], 'You''re approved for the Orbyt network', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner.')
        || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'agent' then
      perform public.orbyt_email(array[new.email], 'You''re approved for Orbyt', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Your Orbyt account is ready. Add your first project with the address and what the home needs, and I''ll start lining up vendors matched to it.')
        || public.ep('You''ll get an email here as soon as bids come in.'),
        'Start a project', 'approved');
    end if;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt sign-up email skipped: %', sqlerrm;
  return new;
end $$;



-- Orbyt update 21: card payments with Stripe
-- 1. Closing partners add a card when they sign up. Stripe charges $20 a month once their 90-day launch offer ends,
--    and every charge is recorded here automatically. They manage their card or cancel in Stripe's billing page.
-- 2. Vendors pay $20 by card to run a special offer, and it goes live for 30 days as soon as the payment clears.
-- 3. Payments are kept by kind (closing partner marketing fees, special offer fees), so reports keep them apart.
-- 4. Stripe tells the portal about payments through portal.orbytconnect.com/.netlify/functions/stripe-webhook.
--    That sender proves itself with a shared secret that Ashleigh creates once in her portal ("Set up card payments");
--    it lives only in Supabase's Vault and in Netlify's settings.
-- Needs updates 19 and 20 first. Safe to run more than once.

-- billing details for each business: only Orbyt and the business itself can read them, and only Stripe events change them
create table if not exists public.vendor_billing (
  vendor_id               uuid primary key references public.vendors (id) on delete cascade,
  stripe_customer_id      text,
  stripe_subscription_id  text,
  billing_status          text,
  billing_card_at         timestamptz,
  billing_cancel_at       date,
  updated_at              timestamptz not null default now()
);
alter table public.vendor_billing enable row level security;
drop policy if exists vendor_billing_read on public.vendor_billing;
create policy vendor_billing_read on public.vendor_billing for select to authenticated
  using (vendor_id = public.my_vendor_id() or public.is_admin());
revoke all on public.vendor_billing from anon;
revoke insert, update, delete on public.vendor_billing from authenticated;
grant select on public.vendor_billing to authenticated;

-- payments by kind, and where they came from
alter table public.listing_payments add column if not exists kind       text not null default 'listing';
alter table public.listing_payments add column if not exists source     text not null default 'manual';
alter table public.listing_payments add column if not exists stripe_ref text;
do $$ begin
  alter table public.listing_payments add constraint listing_payments_kind_check check (kind in ('listing', 'promo'));
exception when duplicate_object then null; end $$;
create unique index if not exists listing_payments_stripe_ref on public.listing_payments (stripe_ref) where stripe_ref is not null;

-- the paid-through date only follows listing payments
create or replace function public.listing_payments_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
declare vid uuid := coalesce(new.vendor_id, old.vendor_id);
begin
  update public.vendor_admin set listing_paid_through = (select max(period_end) from public.listing_payments where vendor_id = vid and kind = 'listing')
   where vendor_id = vid;
  return null;
end $$;
revoke execute on function public.listing_payments_sync() from public, anon, authenticated;

-- card payments start switched off until Ashleigh turns them on
insert into public.settings (key, value, is_public) values ('billing', '{"enabled": false}'::jsonb, true)
on conflict (key) do nothing;

-- Ashleigh's one-time setup: her browser makes the shared secret and it goes straight into the Vault
create or replace function public.billing_setup(p_secret text) returns void
language plpgsql security definer set search_path = '' as $$
declare sid uuid;
begin
  if not public.is_admin() then raise exception 'Only Orbyt can set up payments.'; end if;
  if p_secret !~ '^[a-f0-9]{48,128}$' then raise exception 'That secret doesn''t look right.'; end if;
  select id into sid from vault.decrypted_secrets where name = 'billing_secret' limit 1;
  if sid is null then perform vault.create_secret(p_secret, 'billing_secret', 'Shared secret for the Orbyt Stripe webhook');
  else perform vault.update_secret(sid, p_secret); end if;
  update public.settings set value = value || jsonb_build_object('secret_set_at', now()) where key = 'billing';
end $$;
revoke execute on function public.billing_setup(text) from public, anon;
grant execute on function public.billing_setup(text) to authenticated;

-- first day of a partner's paid listing: the day after their 90 days (from accepting the agreement) or the last paid month
create or replace function public.listing_start(vid uuid) returns date
language sql stable security definer set search_path = '' as $$
  select greatest(
    coalesce((select (min(t.accepted_at) at time zone 'America/Los_Angeles')::date + 91
                from public.terms_acceptances t join public.vendors v on v.user_id = t.user_id
               where v.id = vid and t.version >= 'partner-terms-2026-11-10'),
             (now() at time zone 'America/Los_Angeles')::date + 91),
    coalesce((select listing_paid_through + 1 from public.vendor_admin where vendor_id = vid), date '2000-01-01'))
$$;
revoke execute on function public.listing_start(uuid) from public, anon, authenticated;

-- what the checkout sender needs, for the signed-in business only
create or replace function public.billing_checkout_info(p_kind text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare vid uuid := public.my_vendor_id(); v public.vendors%rowtype; a public.vendor_admin%rowtype; bl public.vendor_billing%rowtype; start date; today date := (now() at time zone 'America/Los_Angeles')::date;
begin
  if vid is null then raise exception 'Sign in with your business account first.'; end if;
  select * into v from public.vendors where id = vid;
  select * into a from public.vendor_admin where vendor_id = vid;
  select * into bl from public.vendor_billing where vendor_id = vid;
  if p_kind = 'listing' then
    if v.kind <> 'closing' then raise exception 'Listings are for closing partners.'; end if;
    if coalesce(bl.billing_status, '') in ('trialing', 'active', 'past_due', 'incomplete') and bl.stripe_subscription_id is not null then
      raise exception 'Your card is already on file. Use Manage billing to change it.';
    end if;
    start := public.listing_start(vid);
    return jsonb_build_object('vendor_id', vid, 'name', v.name, 'email', public.vendor_email(vid), 'customer', bl.stripe_customer_id,
      'kind', 'listing', 'amount', 2000, 'trial_end', case when start > today + 2 then start end);
  elsif p_kind = 'promo' then
    if v.kind = 'closing' then raise exception 'Special offers are for vendor partners.'; end if;
    if coalesce(a.approved, false) = false then raise exception 'Your account needs to be approved first.'; end if;
    if coalesce(trim(v.promo_offer), '') = '' then raise exception 'Add your offer first.'; end if;
    return jsonb_build_object('vendor_id', vid, 'name', v.name, 'email', public.vendor_email(vid), 'customer', bl.stripe_customer_id,
      'kind', 'promo', 'amount', 2000, 'offer', v.promo_offer);
  end if;
  raise exception 'Unknown payment.';
end $$;
revoke execute on function public.billing_checkout_info(text) from public, anon;
grant execute on function public.billing_checkout_info(text) to authenticated;

create or replace function public.billing_portal_info() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c text;
begin
  select stripe_customer_id into c from public.vendor_billing where vendor_id = public.my_vendor_id();
  if c is null then raise exception 'There''s no card on file yet.'; end if;
  return jsonb_build_object('customer', c);
end $$;
revoke execute on function public.billing_portal_info() from public, anon;
grant execute on function public.billing_portal_info() to authenticated;

-- the signed-in business's own billing state (pending accounts can't load the full portal yet)
create or replace function public.billing_mine() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('kind', v.kind, 'has_card', b.stripe_subscription_id is not null and b.billing_status is distinct from 'canceled',
                            'status', b.billing_status, 'start', public.listing_start(v.id),
                            'enabled', coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false))
    from public.vendors v left join public.vendor_billing b on b.vendor_id = v.id where v.id = public.my_vendor_id()
$$;
revoke execute on function public.billing_mine() from public, anon;
grant execute on function public.billing_mine() to authenticated;

-- Stripe events, passed on by the webhook sender with the shared secret
create or replace function public.billing_apply(p_secret text, p_event jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  k text; typ text := p_event ->> 'type'; o jsonb := p_event -> 'data' -> 'object';
  vid uuid; cust text; meta jsonb; n integer; s date; e date; amt numeric; v public.vendors%rowtype; a public.vendor_admin%rowtype;
  today date := (now() at time zone 'America/Los_Angeles')::date; sub text; line jsonb;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'billing_secret' limit 1;
  if k is null or p_secret is null or p_secret <> k then raise exception 'Not allowed'; end if;
  cust := coalesce(o ->> 'customer', case when typ like 'customer.%' and o ->> 'object' = 'customer' then o ->> 'id' end);
  meta := coalesce(o -> 'metadata', '{}'::jsonb)
       || coalesce(o -> 'subscription_details' -> 'metadata', '{}'::jsonb)
       || coalesce(o -> 'parent' -> 'subscription_details' -> 'metadata', '{}'::jsonb);
  begin vid := nullif(meta ->> 'vendor_id', '')::uuid; exception when others then vid := null; end;
  if vid is null and cust is not null then select vendor_id into vid from public.vendor_billing where stripe_customer_id = cust limit 1; end if;
  if vid is null or not exists (select 1 from public.vendors where id = vid) then return 'ignored: no matching business'; end if;
  select * into v from public.vendors where id = vid;
  insert into public.vendor_billing (vendor_id) values (vid) on conflict (vendor_id) do nothing;
  if cust is not null then update public.vendor_billing set stripe_customer_id = cust, updated_at = now() where vendor_id = vid and stripe_customer_id is distinct from cust; end if;

  if typ = 'checkout.session.completed' then
    if o ->> 'mode' = 'subscription' then
      update public.vendor_billing set stripe_subscription_id = coalesce(o ->> 'subscription', stripe_subscription_id), billing_card_at = now(), updated_at = now(),
             billing_status = case when billing_status is null or billing_status = 'canceled' then 'trialing' else billing_status end, billing_cancel_at = null
       where vendor_id = vid;
      return 'card saved';
    elsif o ->> 'mode' = 'payment' and o ->> 'payment_status' = 'paid' and coalesce(meta ->> 'kind', '') = 'promo' then
      select * into a from public.vendor_admin where vendor_id = vid;
      s := greatest(today, case when a.featured and a.featured_until >= today then a.featured_until + 1 else today end);
      e := s + 29;
      amt := coalesce((o ->> 'amount_total')::numeric, 2000) / 100;
      insert into public.listing_payments (vendor_id, amount, period_start, period_end, kind, source, stripe_ref, note)
      values (vid, amt, s, e, 'promo', 'stripe', o ->> 'id', left(v.promo_offer, 200))
      on conflict (stripe_ref) where stripe_ref is not null do nothing;
      get diagnostics n = row_count;
      if n = 0 then return 'already recorded'; end if;
      update public.vendor_admin set featured = true, featured_until = e where vendor_id = vid;
      perform public.orbyt_email(array[public.admin_email()], 'Special offer paid: ' || v.name, 'A special offer is live',
        public.ep('<b>' || public.h(v.name) || '</b> paid ' || to_char(amt, 'FM$999,990.00') || ' by card. Their special offer is live until <b>' || public.date_text(e) || '</b>.')
        || case when coalesce(v.promo_offer, '') <> '' then public.ep('Offer: ' || public.h(v.promo_offer)) else '' end
        || public.ep('If it doesn''t fit, end it from their card in your portal and refund them in Stripe.'),
        'Open your portal', 'admin_promo_paid');
      return 'special offer live';
    end if;
    return 'ignored';
  end if;

  if typ = 'invoice.paid' then
    amt := coalesce((o ->> 'amount_paid')::numeric, 0) / 100;
    if amt <= 0 then return 'ignored: nothing charged'; end if;
    line := o -> 'lines' -> 'data' -> 0;
    s := (to_timestamp(coalesce((line -> 'period' ->> 'start')::bigint, (o ->> 'period_start')::bigint)) at time zone 'America/Los_Angeles')::date;
    e := (to_timestamp(coalesce((line -> 'period' ->> 'end')::bigint, (o ->> 'period_end')::bigint)) at time zone 'America/Los_Angeles')::date - 1;
    if e < s then e := s; end if;
    insert into public.listing_payments (vendor_id, amount, period_start, period_end, kind, source, stripe_ref)
    values (vid, amt, s, e, 'listing', 'stripe', o ->> 'id')
    on conflict (stripe_ref) where stripe_ref is not null do nothing;
    update public.vendor_billing set billing_status = 'active', updated_at = now() where vendor_id = vid and billing_status is distinct from 'canceled';
    return 'payment recorded';
  end if;

  if typ = 'invoice.payment_failed' then
    update public.vendor_billing set billing_status = 'past_due', updated_at = now() where vendor_id = vid;
    perform public.orbyt_email(array[public.admin_email()], 'Card declined: ' || v.name, 'A closing partner payment didn''t go through',
      public.ep('Stripe couldn''t charge <b>' || public.h(v.name) || '</b> for their $20 listing. Stripe will retry, and they can update their card from Manage billing in their portal.'),
      'Open your portal', 'admin_billing_failed');
    return 'payment failed';
  end if;

  if typ in ('customer.subscription.created', 'customer.subscription.updated', 'customer.subscription.deleted') then
    sub := o ->> 'id';
    update public.vendor_billing set
      updated_at = now(),
      stripe_subscription_id = sub,
      billing_status = case when typ = 'customer.subscription.deleted' then 'canceled' else o ->> 'status' end,
      billing_cancel_at = case when typ = 'customer.subscription.deleted' then today
                               when (o ->> 'cancel_at') is not null then (to_timestamp((o ->> 'cancel_at')::bigint) at time zone 'America/Los_Angeles')::date
                               else null end
     where vendor_id = vid;
    if typ = 'customer.subscription.deleted' then
      perform public.orbyt_email(array[public.admin_email()], 'Listing canceled: ' || v.name, 'A closing partner listing ended',
        public.ep('<b>' || public.h(v.name) || '</b>''s closing partner listing was canceled in Stripe, so it no longer shows in the directory.'),
        'Open your portal', 'admin_billing_canceled');
    end if;
    return 'subscription ' || coalesce(o ->> 'status', 'updated');
  end if;
  return 'ignored';
end $$;
revoke execute on function public.billing_apply(text, jsonb) from public;
grant execute on function public.billing_apply(text, jsonb) to anon;

-- canceled listings drop out of the directory
CREATE OR REPLACE FUNCTION public.can_see_vendor(vid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
as $$
  select public.is_admin()
      or vid = public.my_vendor_id()
      or exists (select 1 from public.bids b where b.vendor_id = vid and public.on_project(b.project_id))
      or exists (select 1 from public.favorites f where f.user_id = auth.uid() and f.vendor_id = vid)
      or exists (select 1 from public.intros i where i.vendor_id = vid and public.on_project(i.project_id))
      -- listed closing partners are an open directory for every active agent
      or (exists (select 1 from public.profiles me where me.id = auth.uid() and me.role = 'agent' and me.status = 'active')
          and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                       where v.id = vid and v.kind = 'closing' and a.approved and coalesce(v.available, true)
                         and not exists (select 1 from public.vendor_billing b where b.vendor_id = v.id and b.billing_status = 'canceled')))
$$;

-- the renewal reminder points to the Renew button, which now takes a card
create or replace function public.promo_run() returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0; ended text := ''; card boolean := coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false);
begin
  for r in select a.vendor_id, a.featured_until, v.name from public.vendor_admin a join public.vendors v on v.id = a.vendor_id
            where a.featured and a.featured_until = current_date + 5 and a.promo_reminded_for is distinct from a.featured_until loop
    perform public.orbyt_email(array[public.vendor_email(r.vendor_id)], 'Your Orbyt special offer ends ' || public.date_text(r.featured_until),
      'Your special offer ends soon',
      public.ep('Your special offer runs until <b>' || public.date_text(r.featured_until) || '</b>. Want another 30 days? '
        || case when card then 'Tap Renew on your dashboard to pay $20 by card, and it keeps running.' else 'Tap Renew on your dashboard and I''ll send a payment link.' end),
      'Open your dashboard', 'vendor_promo_renew');
    update public.vendor_admin set promo_reminded_for = r.featured_until where vendor_id = r.vendor_id;
    n := n + 1;
  end loop;
  for r in select a.vendor_id, v.name from public.vendor_admin a join public.vendors v on v.id = a.vendor_id
            where a.featured and a.featured_until is not null and a.featured_until < current_date loop
    update public.vendor_admin set featured = false where vendor_id = r.vendor_id;
    ended := ended || '<li>' || public.h(r.name) || '</li>';
    n := n + 1;
  end loop;
  if ended <> '' then
    perform public.orbyt_email(array[public.admin_email()], 'Special offers ended', 'Special offers ended',
      public.ep('These special offers ran their 30 days and switched off:')
      || '<ul style="font-size:15px;line-height:1.6;margin:0 0 16px;padding-left:20px">' || ended || '</ul>',
      'Open your dashboard', 'admin_promo_ended');
  end if;
  return n;
end $$;
revoke execute on function public.promo_run() from public, anon, authenticated;

-- the sign-up page (before anyone signs in) only needs to know whether card payments are on
create or replace function public.billing_enabled() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false)
$$;
grant execute on function public.billing_enabled() to anon, authenticated;


-- Orbyt update 22: a backup for card payments
-- When someone comes back from Stripe, the portal confirms the checkout with Stripe directly, so a late or failed
-- webhook can't leave a partner stuck on "Add my card". This function tells that check which business is signed in.
-- Needs update 21 first. Safe to run more than once.
create or replace function public.billing_whoami() returns uuid
language sql stable security definer set search_path = '' as $$ select public.my_vendor_id() $$;
revoke execute on function public.billing_whoami() from public, anon;
grant execute on function public.billing_whoami() to authenticated;


-- Orbyt update 23: agents can delete their own projects
-- 1. The agent who created a project can delete it. Teammates can still edit it but not delete it.
-- 2. A project with a booked vendor (chosen or confirmed) can't be deleted by an agent, since the job and Orbyt's fee
--    depend on it. Ashleigh can still delete any project.
-- 3. Vendors who were still quoting get a short email that the project was canceled, and Ashleigh gets a note.
-- Safe to run more than once.

drop policy if exists projects_remove on public.projects;
create policy projects_remove on public.projects for delete to authenticated
  using (public.is_admin() or agent_id = auth.uid());

create or replace function public.projects_delete_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record; who text;
begin
  if not public.is_admin() and exists (select 1 from public.bids b where b.project_id = old.id and b.status in ('chosen', 'selected')) then
    raise exception 'This project has a booked vendor, so it can''t be deleted. Email ashleigh@orbytconnect.com if the job fell through.';
  end if;
  -- vendors still quoting hear that it's canceled
  for r in select distinct b.vendor_id, b.category from public.bids b
            where b.project_id = old.id and b.status in ('requested', 'submitted', 'changes') loop
    perform public.orbyt_email(array[public.vendor_email(r.vendor_id)],
      'Project canceled: ' || coalesce(old.address, 'a home'), 'This project was canceled',
      public.ep('The agent canceled the project at <b>' || public.h(coalesce(old.address, 'this home')) || '</b>, so there''s nothing more to do on your '
        || public.h(lower(coalesce(r.category, 'request'))) || ' request. Thanks for your time on it.'),
      'Open your dashboard', 'vendor_project_canceled');
  end loop;
  if not public.is_admin() then
    select coalesce(full_name, email) into who from public.profiles where id = auth.uid();
    perform public.orbyt_email(array[public.admin_email()], 'Project deleted: ' || coalesce(old.address, 'a project'), 'An agent deleted a project',
      public.ep('<b>' || public.h(coalesce(who, 'An agent')) || '</b> deleted the project at <b>' || public.h(coalesce(old.address, '')) || '</b>.'),
      'Open your portal', 'admin_project_deleted');
  end if;
  return old;
end $$;
revoke execute on function public.projects_delete_guard() from public, anon, authenticated;
drop trigger if exists projects_delete_guard on public.projects;
create trigger projects_delete_guard before delete on public.projects
  for each row execute function public.projects_delete_guard();


-- Orbyt update 24: messages between agents and vendors
-- 1. Each vendor on a project has one thread with the agent's side (the agent and anyone the project is shared with),
--    labeled with the property address. Closing partners aren't part of messaging.
-- 2. Every message sends a push notification right away to the other side. Nothing is grouped.
-- 3. Email is the backup: if a message is still unread after 15 minutes, the person gets one email covering
--    everything unread, checked every 5 minutes. Reading in the app means no email.
-- 4. Ashleigh can read every thread but doesn't post, and gets no notifications for them.
-- Needs update 18 first. Safe to run more than once.

create table if not exists public.message_threads (
  id               uuid primary key default gen_random_uuid(),
  project_id       uuid not null references public.projects (id) on delete cascade,
  vendor_id        uuid not null references public.vendors (id) on delete cascade,
  created_at       timestamptz not null default now(),
  last_message_at  timestamptz,
  unique (project_id, vendor_id)
);
create table if not exists public.messages (
  id            uuid primary key default gen_random_uuid(),
  thread_id     uuid not null references public.message_threads (id) on delete cascade,
  sender_id     uuid references auth.users (id) on delete set null,
  sender_email  text,
  sender_name   text,
  sender_side   text not null check (sender_side in ('agent', 'vendor')),
  body          text not null check (length(trim(body)) between 1 and 4000),
  created_at    timestamptz not null default now()
);
create index if not exists messages_thread on public.messages (thread_id, created_at);
-- what each person has read, and when they were last emailed about a thread
create table if not exists public.message_reads (
  thread_id        uuid not null references public.message_threads (id) on delete cascade,
  email            text not null,
  last_read_at     timestamptz,
  last_emailed_at  timestamptz,
  primary key (thread_id, email)
);

-- who can see a thread: Ashleigh, the agent's side of the project, and the vendor
create or replace function public.can_see_thread(tid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.message_threads t where t.id = tid
                  and (public.is_admin() or public.on_project(t.project_id) or t.vendor_id = public.my_vendor_id()))
$$;

alter table public.message_threads enable row level security;
alter table public.messages enable row level security;
alter table public.message_reads enable row level security;
drop policy if exists message_threads_read on public.message_threads;
create policy message_threads_read on public.message_threads for select to authenticated using (public.can_see_thread(id));
drop policy if exists messages_read on public.messages;
create policy messages_read on public.messages for select to authenticated using (public.can_see_thread(thread_id));
drop policy if exists message_reads_own on public.message_reads;
create policy message_reads_own on public.message_reads for select to authenticated using (email = public.my_email());
revoke all on public.message_threads, public.messages, public.message_reads from anon;
revoke insert, update, delete on public.message_threads, public.messages, public.message_reads from authenticated;
grant select on public.message_threads, public.messages, public.message_reads to authenticated;

-- everyone on a thread, by email: the agent, people the project is shared with, and the vendor
create or replace function public.thread_members(tid uuid) returns table (email text, side text)
language sql stable security definer set search_path = '' as $$
  select distinct lower(x.email), x.side from (
    select p.agent_email as email, 'agent' as side from public.message_threads t join public.projects p on p.id = t.project_id where t.id = tid
    union all
    select m.email, 'agent' from public.message_threads t join public.project_members m on m.project_id = t.project_id where t.id = tid
    union all
    select public.vendor_email(t.vendor_id), 'vendor' from public.message_threads t where t.id = tid
  ) x where coalesce(x.email, '') like '%_@_%'
$$;
revoke execute on function public.thread_members(uuid) from public, anon, authenticated;

-- push notifications can now link straight to a thread, and can be skipped (for the email digest)
create or replace function public.orbyt_push(p_to text[], p_title text, p_body text, p_kind text, p_url text) returns void
language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; subs jsonb; tok text; jid uuid; txt text; url text;
begin
  if coalesce(current_setting('orbyt.no_push', true), '') = 'on' then return; end if;
  select value into cfg from public.settings where key = 'push';
  if cfg is null or coalesce(cfg ->> 'public_key', '') = '' or coalesce(cfg ->> 'enabled', 'true') = 'false' then return; end if;
  select jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)) into subs
    from public.push_subscriptions s join public.profiles p on p.id = s.user_id
   where lower(p.email) in (select lower(trim(x)) from unnest(p_to) as x where x is not null);
  if subs is null then return; end if;
  txt := regexp_replace(regexp_replace(coalesce(p_body, ''), '<[^>]+>', ' ', 'g'), '\s+', ' ', 'g');
  txt := replace(replace(replace(replace(replace(replace(txt, '&amp;', '&'), '&ldquo;', '“'), '&rdquo;', '”'), '&#39;', ''''), '&quot;', '"'), '&nbsp;', ' ');
  txt := trim(txt);
  if length(txt) > 180 then txt := left(txt, 177) || '...'; end if;
  url := coalesce(p_url, (select value ->> 'portal_url' from public.settings where key = 'email'), 'https://portal.orbytconnect.com');
  tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  delete from public.push_jobs where created_at < now() - interval '7 days';
  insert into public.push_jobs (token, title, body, url, tag, subs) values (tok, left(coalesce(p_title, 'Orbyt'), 120), txt, url, p_kind, subs)
  returning id into jid;
  perform net.http_post(url := cfg ->> 'sender', body := jsonb_build_object('id', jid, 'token', tok),
                        headers := jsonb_build_object('Content-Type', 'application/json'));
exception when others then
  raise warning 'Orbyt push not sent: %', sqlerrm;
end $$;
revoke execute on function public.orbyt_push(text[], text, text, text, text) from public, anon, authenticated;
create or replace function public.orbyt_push(p_to text[], p_title text, p_body text, p_kind text) returns void
language sql security definer set search_path = '' as $$ select public.orbyt_push(p_to, p_title, p_body, p_kind, null) $$;
revoke execute on function public.orbyt_push(text[], text, text, text) from public, anon, authenticated;

-- send a message: the agent's side to a vendor on their project, or a vendor to the agent's side
create or replace function public.message_send(p_project uuid, p_vendor uuid, p_body text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare side text; tid uuid; mid uuid; me_email text := public.my_email(); me_name text; p public.projects%rowtype; v public.vendors%rowtype;
        base text; recips text[];
begin
  if length(trim(coalesce(p_body, ''))) = 0 then raise exception 'Write a message first.'; end if;
  if length(p_body) > 4000 then raise exception 'That message is too long. Keep it under 4,000 characters.'; end if;
  select * into p from public.projects where id = p_project;
  select * into v from public.vendors where id = p_vendor;
  if p.id is null or v.id is null then raise exception 'That project or vendor isn''t available.'; end if;
  if v.kind = 'closing' then raise exception 'Messages are between agents and vendor partners.'; end if;
  if not exists (select 1 from public.bids b where b.project_id = p.id and b.vendor_id = v.id) then
    raise exception 'You can message a vendor once they''re on the project.';
  end if;
  if public.on_project(p.id) then side := 'agent';
  elsif v.id = public.my_vendor_id() and public.is_active() then side := 'vendor';
  else raise exception 'Only the agent and the vendor on this project can send messages here.'; end if;
  select coalesce(nullif(trim(full_name), ''), email) into me_name from public.profiles where id = auth.uid();
  if side = 'vendor' then me_name := coalesce(v.name, me_name); end if;
  insert into public.message_threads (project_id, vendor_id) values (p.id, v.id)
  on conflict (project_id, vendor_id) do update set project_id = excluded.project_id
  returning id into tid;
  insert into public.messages (thread_id, sender_id, sender_email, sender_name, sender_side, body)
  values (tid, auth.uid(), me_email, me_name, side, trim(p_body)) returning id into mid;
  update public.message_threads set last_message_at = now() where id = tid;
  insert into public.message_reads (thread_id, email, last_read_at) values (tid, me_email, now())
  on conflict (thread_id, email) do update set last_read_at = now();
  -- a push to everyone else on the thread, right away
  select array_agg(m.email) into recips from public.thread_members(tid) m where m.email <> me_email;
  base := coalesce((select value ->> 'portal_url' from public.settings where key = 'email'), 'https://portal.orbytconnect.com');
  if recips is not null then
    perform public.orbyt_push(recips, me_name || ' · ' || coalesce(p.address, 'Orbyt'), trim(p_body), 'message', base || '/?thread=' || tid);
  end if;
  return tid;
end $$;
revoke execute on function public.message_send(uuid, uuid, text) from public, anon;
grant execute on function public.message_send(uuid, uuid, text) to authenticated;

-- mark a thread read for the signed-in person (Ashleigh's reading isn't tracked)
create or replace function public.message_read(p_thread uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() or not public.can_see_thread(p_thread) then return; end if;
  insert into public.message_reads (thread_id, email, last_read_at) values (p_thread, public.my_email(), now())
  on conflict (thread_id, email) do update set last_read_at = now();
end $$;
revoke execute on function public.message_read(uuid) from public, anon;
grant execute on function public.message_read(uuid) to authenticated;

-- the email backup: one email per person for messages still unread after 15 minutes
create or replace function public.messages_digest_run() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0; rows text; base text;
begin
  base := coalesce((select value ->> 'portal_url' from public.settings where key = 'email'), 'https://portal.orbytconnect.com');
  perform set_config('orbyt.no_push', 'on', true);
  for r in
    with pending as (
      select tm.email, t.id as thread_id, p.address, v.name as vendor_name, tm.side,
             count(*) as cnt, max(m.created_at) as last_at,
             (array_agg(m.sender_name order by m.created_at desc))[1] as last_from,
             (array_agg(m.body order by m.created_at desc))[1] as last_body
        from public.message_threads t
        join public.projects p on p.id = t.project_id
        join public.vendors v on v.id = t.vendor_id
        cross join lateral public.thread_members(t.id) tm
        join public.messages m on m.thread_id = t.id and lower(coalesce(m.sender_email, '')) <> tm.email
        left join public.message_reads rd on rd.thread_id = t.id and rd.email = tm.email
       where t.last_message_at > now() - interval '7 days'
         and m.created_at > greatest(coalesce(rd.last_read_at, '-infinity'), coalesce(rd.last_emailed_at, '-infinity'))
       group by tm.email, t.id, p.address, v.name, tm.side
      having min(m.created_at) <= now() - interval '15 minutes')
    select email, jsonb_agg(jsonb_build_object('thread', thread_id, 'address', address, 'vendor', vendor_name, 'side', side, 'n', cnt,
                                                'from', last_from, 'body', last_body) order by last_at desc) as threads,
           sum(cnt) as total
      from pending group by email
  loop
    select string_agg(
             '<div style="border-left:3px solid #A8871F;padding:4px 0 4px 12px;margin:0 0 14px">'
          || '<div style="font-size:15px;color:#18314F"><b>' || public.h(coalesce(x ->> 'address', 'A project')) || '</b>'
          || case when x ->> 'side' = 'agent' then ' · ' || public.h(coalesce(x ->> 'vendor', '')) else '' end || '</div>'
          || '<div style="font-size:14px;color:#2C4260;margin-top:4px">' || public.h(coalesce(x ->> 'from', 'Someone')) || ': '
          || public.h(left(coalesce(x ->> 'body', ''), 240)) || case when length(coalesce(x ->> 'body', '')) > 240 then '...' else '' end || '</div>'
          || case when (x ->> 'n')::int > 1 then '<div style="font-size:13px;color:#5A6B80;margin-top:2px">' || (x ->> 'n') || ' unread messages</div>' else '' end
          || '</div>', '')
      into rows from jsonb_array_elements(r.threads) x;
    perform public.orbyt_email(array[r.email],
      case when r.total = 1 then 'New message in Orbyt' else r.total || ' new messages in Orbyt' end,
      case when r.total = 1 then 'You have a new message' else 'You have ' || r.total || ' new messages' end,
      rows || public.ep('Reply in Orbyt so everything about the job stays in one place.'),
      'Read and reply', 'message_digest');
    insert into public.message_reads (thread_id, email, last_emailed_at)
    select (x ->> 'thread')::uuid, r.email, now() from jsonb_array_elements(r.threads) x
    on conflict (thread_id, email) do update set last_emailed_at = now();
    n := n + 1;
  end loop;
  perform set_config('orbyt.no_push', '', true);
  return n;
end $$;
revoke execute on function public.messages_digest_run() from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('orbyt-message-digest', '*/5 * * * *', 'select public.messages_digest_run()');
exception when others then
  raise warning 'Message emails were not scheduled (%). In Supabase, turn on the pg_cron extension under Database, Extensions, then run this script again.', sqlerrm;
end $$;

-- new messages show up live in an open thread
do $$
begin
  alter publication supabase_realtime add table public.messages;
exception when others then null;
end $$;


-- Orbyt update 25: promotion codes
-- Stripe checkout now shows a "Promotion code" box. A code that covers the whole $20 makes the payment $0, which Stripe
-- marks "no payment required"; a special offer bought that way now goes live just like a paid one.
-- Needs update 21 first. Safe to run more than once.
do $$
declare def text;
begin
  select pg_get_functiondef('public.billing_apply(text, jsonb)'::regprocedure) into def;
  if position('''no_payment_required''' in def) = 0 then
    def := replace(def, $q$o ->> 'payment_status' = 'paid' and$q$, $q$o ->> 'payment_status' in ('paid', 'no_payment_required') and$q$);
    execute def;
  end if;
end $$;


-- Orbyt update 26: special offers can run for fewer than 30 days
-- 1. When a vendor pays $20 for a special offer, they pick the end date, up to 30 days. Checkout passes it along,
--    and the offer runs from today (or the day after their current offer ends) through that date.
-- 2. While an offer is live, the vendor can end it sooner. They can't extend it without paying again.
-- Needs update 21 first. Safe to run more than once.
do $$
declare def text;
begin
  select pg_get_functiondef('public.billing_apply(text, jsonb)'::regprocedure) into def;
  if position('promo_end' in def) = 0 then
    def := replace(def, $q$      e := s + 29;$q$,
      $q$      e := s + 29;
      begin
        if (meta ->> 'promo_end') ~ '^\d{4}-\d{2}-\d{2}$' and (meta ->> 'promo_end')::date between s and s + 29 then e := (meta ->> 'promo_end')::date; end if;
      exception when others then null;
      end;$q$);
    execute def;
  end if;
end $$;

-- a vendor ends their live offer sooner (today at the earliest)
create or replace function public.promo_set_end(p_end date) returns date
language plpgsql security definer set search_path = '' as $$
declare vid uuid := public.my_vendor_id(); cur date; today date := (now() at time zone 'America/Los_Angeles')::date;
begin
  if vid is null then raise exception 'Sign in with your business account first.'; end if;
  select featured_until into cur from public.vendor_admin where vendor_id = vid and featured;
  if cur is null or cur < today then raise exception 'You don''t have a special offer running.'; end if;
  if p_end is null or p_end < today then raise exception 'Pick today or a later date.'; end if;
  if p_end > cur then raise exception 'Your offer is paid through %. To run it longer, renew it when it ends.', to_char(cur, 'Mon FMDD'); end if;
  update public.vendor_admin set featured_until = p_end, promo_reminded_for = null where vendor_id = vid;
  return p_end;
end $$;
revoke execute on function public.promo_set_end(date) from public, anon;
grant execute on function public.promo_set_end(date) to authenticated;

-- the "your offer is live" email only goes out for a new or longer offer, not when a vendor ends one sooner
do $$
declare def text;
begin
  select pg_get_functiondef('public.vendor_admin_promo_notify()'::regprocedure) into def;
  if position('new.featured_until > old.featured_until' in def) = 0 then
    def := replace(def, $q$new.featured_until is distinct from old.featured_until$q$,
                        $q$(old.featured_until is null or new.featured_until > old.featured_until)$q$);
    execute def;
  end if;
end $$;


-- Orbyt update 27: messages with Ashleigh
-- 1. Every agent, vendor and closing partner has one conversation with Ashleigh at Orbyt, not tied to a property.
--    Either side can start it. Ashleigh can start one with anyone from her Messages tab.
-- 2. These are Ashleigh's own conversations, so she gets a push for each message and the 15-minute email backup,
--    and so does the other person. Agent and vendor job threads stay read only for her, with no notifications.
-- Needs update 24 first. Safe to run more than once.

alter table public.message_threads alter column project_id drop not null;
alter table public.message_threads alter column vendor_id drop not null;
alter table public.message_threads add column if not exists orbyt_user uuid references auth.users (id) on delete cascade;
create unique index if not exists message_threads_orbyt_user on public.message_threads (orbyt_user) where orbyt_user is not null;
do $$ begin
  alter table public.message_threads add constraint message_threads_shape check
    ((orbyt_user is null and project_id is not null and vendor_id is not null) or (orbyt_user is not null and project_id is null and vendor_id is null));
exception when duplicate_object then null; end $$;
alter table public.messages drop constraint if exists messages_sender_side_check;
alter table public.messages add constraint messages_sender_side_check check (sender_side in ('agent', 'vendor', 'orbyt', 'member'));

create or replace function public.can_see_thread(tid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.message_threads t where t.id = tid
                  and (public.is_admin() or t.orbyt_user = auth.uid()
                       or (t.orbyt_user is null and (public.on_project(t.project_id) or t.vendor_id = public.my_vendor_id()))))
$$;

create or replace function public.thread_members(tid uuid) returns table (email text, side text)
language sql stable security definer set search_path = '' as $$
  select distinct lower(x.email), x.side from (
    select p.agent_email as email, 'agent' as side from public.message_threads t join public.projects p on p.id = t.project_id where t.id = tid
    union all
    select m.email, 'agent' from public.message_threads t join public.project_members m on m.project_id = t.project_id where t.id = tid
    union all
    select public.vendor_email(t.vendor_id), 'vendor' from public.message_threads t where t.id = tid and t.vendor_id is not null
    union all
    select u.email, 'member' from public.message_threads t join public.profiles u on u.id = t.orbyt_user where t.id = tid
    union all
    select public.admin_email(), 'orbyt' from public.message_threads t where t.id = tid and t.orbyt_user is not null
  ) x where coalesce(x.email, '') like '%_@_%'
$$;
revoke execute on function public.thread_members(uuid) from public, anon, authenticated;

-- send to or from Ashleigh: she names the person; anyone else writes in their own conversation
create or replace function public.orbyt_message_send(p_user uuid, p_body text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare uid uuid; side text; tid uuid; me_email text := public.my_email(); me_name text; recips text[]; base text; who public.profiles%rowtype;
begin
  if length(trim(coalesce(p_body, ''))) = 0 then raise exception 'Write a message first.'; end if;
  if length(p_body) > 4000 then raise exception 'That message is too long. Keep it under 4,000 characters.'; end if;
  if public.is_admin() then uid := p_user; side := 'orbyt'; me_name := 'Ashleigh at Orbyt';
  else uid := auth.uid(); side := 'member'; end if;
  select * into who from public.profiles where id = uid;
  if who.id is null then raise exception 'That account isn''t available.'; end if;
  if uid = auth.uid() and public.is_admin() then raise exception 'Pick someone to message.'; end if;
  if side = 'member' then
    me_name := coalesce((select v.name from public.vendors v where v.user_id = uid limit 1), nullif(trim(who.full_name), ''), who.email);
  end if;
  insert into public.message_threads (orbyt_user) values (uid)
  on conflict (orbyt_user) where orbyt_user is not null do update set orbyt_user = excluded.orbyt_user
  returning id into tid;
  insert into public.messages (thread_id, sender_id, sender_email, sender_name, sender_side, body)
  values (tid, auth.uid(), me_email, me_name, side, trim(p_body));
  update public.message_threads set last_message_at = now() where id = tid;
  insert into public.message_reads (thread_id, email, last_read_at) values (tid, me_email, now())
  on conflict (thread_id, email) do update set last_read_at = now();
  select array_agg(m.email) into recips from public.thread_members(tid) m where m.email <> me_email;
  base := coalesce((select value ->> 'portal_url' from public.settings where key = 'email'), 'https://portal.orbytconnect.com');
  if recips is not null then
    perform public.orbyt_push(recips, me_name, trim(p_body), 'message', base || '/?thread=' || tid);
  end if;
  return tid;
end $$;
revoke execute on function public.orbyt_message_send(uuid, text) from public, anon;
grant execute on function public.orbyt_message_send(uuid, text) to authenticated;

-- reading: Ashleigh's reading counts in her own conversations, not in agent and vendor threads
create or replace function public.message_read(p_thread uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.can_see_thread(p_thread) then return; end if;
  if public.is_admin() and not exists (select 1 from public.message_threads where id = p_thread and orbyt_user is not null) then return; end if;
  insert into public.message_reads (thread_id, email, last_read_at) values (p_thread, public.my_email(), now())
  on conflict (thread_id, email) do update set last_read_at = now();
end $$;

-- the email backup covers conversations with Ashleigh too
create or replace function public.messages_digest_run() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0; rows text;
begin
  perform set_config('orbyt.no_push', 'on', true);
  for r in
    with pending as (
      select tm.email, t.id as thread_id,
             case when t.orbyt_user is null then p.address
                  when tm.side = 'orbyt' then coalesce((select v2.name from public.vendors v2 where v2.user_id = t.orbyt_user limit 1), u.full_name, u.email)
                  else 'Ashleigh at Orbyt' end as address,
             v.name as vendor_name, tm.side,
             count(*) as cnt, max(m.created_at) as last_at,
             (array_agg(m.sender_name order by m.created_at desc))[1] as last_from,
             (array_agg(m.body order by m.created_at desc))[1] as last_body
        from public.message_threads t
        left join public.projects p on p.id = t.project_id
        left join public.vendors v on v.id = t.vendor_id
        left join public.profiles u on u.id = t.orbyt_user
        cross join lateral public.thread_members(t.id) tm
        join public.messages m on m.thread_id = t.id and lower(coalesce(m.sender_email, '')) <> tm.email
        left join public.message_reads rd on rd.thread_id = t.id and rd.email = tm.email
       where t.last_message_at > now() - interval '7 days'
         and m.created_at > greatest(coalesce(rd.last_read_at, '-infinity'), coalesce(rd.last_emailed_at, '-infinity'))
       group by tm.email, t.id, t.orbyt_user, p.address, v.name, u.full_name, u.email, tm.side
      having min(m.created_at) <= now() - interval '15 minutes')
    select email, jsonb_agg(jsonb_build_object('thread', thread_id, 'address', address, 'vendor', vendor_name, 'side', side, 'n', cnt,
                                                'from', last_from, 'body', last_body) order by last_at desc) as threads,
           sum(cnt) as total
      from pending group by email
  loop
    select string_agg(
             '<div style="border-left:3px solid #A8871F;padding:4px 0 4px 12px;margin:0 0 14px">'
          || '<div style="font-size:15px;color:#18314F"><b>' || public.h(coalesce(x ->> 'address', 'A conversation')) || '</b>'
          || case when x ->> 'side' = 'agent' then ' · ' || public.h(coalesce(x ->> 'vendor', '')) else '' end || '</div>'
          || '<div style="font-size:14px;color:#2C4260;margin-top:4px">' || public.h(coalesce(x ->> 'from', 'Someone')) || ': '
          || public.h(left(coalesce(x ->> 'body', ''), 240)) || case when length(coalesce(x ->> 'body', '')) > 240 then '...' else '' end || '</div>'
          || case when (x ->> 'n')::int > 1 then '<div style="font-size:13px;color:#5A6B80;margin-top:2px">' || (x ->> 'n') || ' unread messages</div>' else '' end
          || '</div>', '')
      into rows from jsonb_array_elements(r.threads) x;
    perform public.orbyt_email(array[r.email],
      case when r.total = 1 then 'New message in Orbyt' else r.total || ' new messages in Orbyt' end,
      case when r.total = 1 then 'You have a new message' else 'You have ' || r.total || ' new messages' end,
      rows || public.ep('Reply in Orbyt so everything stays in one place.'),
      'Read and reply', 'message_digest');
    insert into public.message_reads (thread_id, email, last_emailed_at)
    select (x ->> 'thread')::uuid, r.email, now() from jsonb_array_elements(r.threads) x
    on conflict (thread_id, email) do update set last_emailed_at = now();
    n := n + 1;
  end loop;
  perform set_config('orbyt.no_push', '', true);
  return n;
end $$;
revoke execute on function public.messages_digest_run() from public, anon, authenticated;


-- Orbyt update 28: closing partner ads
-- Closing partners write their own ad for their directory listing: a headline, a short pitch, and an optional logo
-- or photo (stored in the public vendor-public folder, like the business overview PDF). Agents see it on the listing.
-- Safe to run more than once.
alter table public.vendors add column if not exists ad_headline text;
alter table public.vendors add column if not exists ad_body text;
alter table public.vendors add column if not exists ad_image text;
do $$ begin
  alter table public.vendors add constraint vendors_ad_len check (length(coalesce(ad_headline, '')) <= 80 and length(coalesce(ad_body, '')) <= 400);
exception when duplicate_object then null; end $$;


-- ===== update 29 =====
-- Orbyt update 29: two-step vendor sign-up
-- Vendors create their account first (step 1), then finish their profile (step 2: years in business,
-- team size, lead time, agent references) while they wait for approval.
-- This adds automatic reminders for vendors who haven't finished (after about 1, 4 and 7 days, then weekly until they do), plus a "Send a reminder now" button for Ashleigh.
-- Safe to run more than once.

alter table public.vendor_admin add column if not exists setup_reminders   integer not null default 0;
alter table public.vendor_admin add column if not exists setup_reminded_at timestamptz;

-- what a vendor still needs before review (empty when done, and always empty for closing partners)
create or replace function public.vendor_setup_missing(p_vendor uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select case when v.kind = 'closing' then array[]::text[] else array_remove(array[
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce(v.team_size, '') = '' then 'team size' end,
    case when coalesce(v.lead_time, '') = '' then 'typical lead time' end,
    case when length(trim(coalesce(p.references_text, ''))) < 10 then 'agent references' end], null) end
  from public.vendors v left join public.vendor_private p on p.vendor_id = v.id
  where v.id = p_vendor
$$;
revoke execute on function public.vendor_setup_missing(uuid) from public, anon, authenticated;

-- send one reminder email (internal)
create or replace function public.vendor_setup_send(p_vendor uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype; miss text[]; confirmed boolean; first text; body text; n integer;
begin
  select * into v from public.vendors where id = p_vendor;
  if v.id is null or v.user_id is null then return false; end if;
  miss := public.vendor_setup_missing(p_vendor);
  if coalesce(array_length(miss, 1), 0) = 0 then return false; end if;
  select email_confirmed_at is not null into confirmed from auth.users where id = v.user_id;
  select coalesce(setup_reminders, 0) into n from public.vendor_admin where vendor_id = v.id;
  first := split_part(coalesce(nullif(v.contact_name, ''), ''), ' ', 1);
  body := '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">Hi' || case when first <> '' then ' ' || public.h(first) else '' end || ',</p>'
       || '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">Thanks for starting your Orbyt sign-up for ' || public.h(v.name)
       || '. Before I can review your profile and introduce you to agents, I need a few more details:</p>'
       || '<ul style="font-size:15px;line-height:1.6;margin:0 0 12px;padding-left:20px">'
       || (select string_agg('<li>' || public.h(upper(left(m, 1)) || substr(m, 2)) || '</li>', '') from unnest(miss) m)
       || '</ul><p style="font-size:15px;line-height:1.6;margin:0 0 12px">It takes about 2 minutes. Sign in and you''ll land right on the form.</p>'
       || case when not coalesce(confirmed, false) then
            '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">First, confirm your email with the link I sent when you signed up. Can''t find it? Just reply and I''ll help.</p>' else '' end;
  perform public.orbyt_email_link(array[v.email],
    case when n = 0 then 'Finish your Orbyt profile' else 'Still want agent introductions? Finish your Orbyt profile' end,
    'You''re almost in', body, 'Finish my profile', 'vendor_setup_reminder', null);
  update public.vendor_admin set setup_reminders = coalesce(setup_reminders, 0) + 1, setup_reminded_at = now() where vendor_id = v.id;
  return true;
end $$;
revoke execute on function public.vendor_setup_send(uuid) from public, anon, authenticated;

-- daily: reminders after about 1, 4 and 7 days, then weekly until they finish (stops if declined)
create or replace function public.vendor_setup_reminders_run() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; sent integer := 0;
begin
  for r in
    select v.id from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
    left join public.profiles pr on pr.id = v.user_id
    where a.approved = false and coalesce(v.kind, '') <> 'closing' and v.user_id is not null
      and coalesce(pr.status, 'pending') <> 'declined'
      and v.created_at < now() - interval '20 hours'
      and (a.setup_reminded_at is null
           or a.setup_reminded_at < now() - case when coalesce(a.setup_reminders, 0) < 3 then interval '68 hours' else interval '164 hours' end)
      and coalesce(array_length(public.vendor_setup_missing(v.id), 1), 0) > 0
  loop
    if public.vendor_setup_send(r.id) then sent := sent + 1; end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.vendor_setup_reminders_run() from public, anon, authenticated;

-- Ashleigh: send one now
create or replace function public.vendor_setup_remind(p_vendor uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Only Orbyt can send reminders'; end if;
  return public.vendor_setup_send(p_vendor);
end $$;
revoke execute on function public.vendor_setup_remind(uuid) from public, anon;
grant execute on function public.vendor_setup_remind(uuid) to authenticated;

-- Ashleigh: who confirmed their email, and reminders sent so far
create or replace function public.vendor_setup_status()
returns table (vendor_id uuid, email_confirmed boolean, reminders integer, reminded_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then return; end if;
  return query
    select v.id, (u.email_confirmed_at is not null), coalesce(a.setup_reminders, 0), a.setup_reminded_at
    from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
    left join auth.users u on u.id = v.user_id
    where a.approved = false;
end $$;
revoke execute on function public.vendor_setup_status() from public, anon;
grant execute on function public.vendor_setup_status() to authenticated;

-- 8:20am Pacific (16:20 UTC), daily
do $$ begin
  begin perform cron.unschedule('orbyt-setup-reminders'); exception when others then null; end;
  perform cron.schedule('orbyt-setup-reminders', '20 16 * * *', 'select public.vendor_setup_reminders_run()');
exception when others then raise notice 'pg_cron not available here: %', sqlerrm;
end $$;

notify pgrst, 'reload schema';


-- ===== update 30 =====
-- Orbyt update 30: two-step closing partner sign-up
-- Closing partners now create their account first, then add their license number and years in business
-- (and their card, when card payments are on) while they wait for approval.
-- They get the same reminders as vendors: about 1, 4 and 7 days after sign-up, then weekly until they finish.
-- Run update 29 first. Safe to run more than once.

create or replace function public.vendor_setup_missing(p_vendor uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select case when v.kind = 'closing' then array_remove(array[
    case when length(trim(coalesce(v.license_number, ''))) < 3 then 'license number' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false)
          and not exists (select 1 from public.vendor_billing b where b.vendor_id = v.id and b.stripe_subscription_id is not null and coalesce(b.billing_status, '') <> 'canceled')
         then 'card on file' end], null)
  else array_remove(array[
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce(v.team_size, '') = '' then 'team size' end,
    case when coalesce(v.lead_time, '') = '' then 'typical lead time' end,
    case when length(trim(coalesce(p.references_text, ''))) < 10 then 'agent references' end], null) end
  from public.vendors v left join public.vendor_private p on p.vendor_id = v.id
  where v.id = p_vendor
$$;
revoke execute on function public.vendor_setup_missing(uuid) from public, anon, authenticated;

create or replace function public.vendor_setup_send(p_vendor uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype; miss text[]; confirmed boolean; first text; body text; n integer; cp boolean;
begin
  select * into v from public.vendors where id = p_vendor;
  if v.id is null or v.user_id is null then return false; end if;
  miss := public.vendor_setup_missing(p_vendor);
  if coalesce(array_length(miss, 1), 0) = 0 then return false; end if;
  cp := coalesce(v.kind, '') = 'closing';
  select email_confirmed_at is not null into confirmed from auth.users where id = v.user_id;
  select coalesce(setup_reminders, 0) into n from public.vendor_admin where vendor_id = v.id;
  first := split_part(coalesce(nullif(v.contact_name, ''), ''), ' ', 1);
  body := '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">Hi' || case when first <> '' then ' ' || public.h(first) else '' end || ',</p>'
       || '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">Thanks for starting your Orbyt sign-up for ' || public.h(v.name)
       || case when cp then '. Before I can check your license and publish your listing in the closing partner directory, I need a few more details:</p>'
               else '. Before I can review your profile and introduce you to agents, I need a few more details:</p>' end
       || '<ul style="font-size:15px;line-height:1.6;margin:0 0 12px;padding-left:20px">'
       || (select string_agg('<li>' || public.h(upper(left(m, 1)) || substr(m, 2))
                  || case when m = 'card on file' then ' (nothing is charged during your 90-day launch offer)' else '' end || '</li>', '') from unnest(miss) m)
       || '</ul><p style="font-size:15px;line-height:1.6;margin:0 0 12px">It takes about 2 minutes. Sign in and you''ll land right on the form.</p>'
       || case when not coalesce(confirmed, false) then
            '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">First, confirm your email with the link I sent when you signed up. Can''t find it? Just reply and I''ll help.</p>' else '' end;
  perform public.orbyt_email_link(array[v.email],
    case when cp then case when n = 0 then 'Finish your Orbyt listing' else 'Still want to be listed? Finish your Orbyt listing' end
         else case when n = 0 then 'Finish your Orbyt profile' else 'Still want agent introductions? Finish your Orbyt profile' end end,
    'You''re almost in', body, case when cp then 'Finish my listing' else 'Finish my profile' end, 'vendor_setup_reminder', null);
  update public.vendor_admin set setup_reminders = coalesce(setup_reminders, 0) + 1, setup_reminded_at = now() where vendor_id = v.id;
  return true;
end $$;
revoke execute on function public.vendor_setup_send(uuid) from public, anon, authenticated;

-- daily: about 1, 4 and 7 days after sign-up, then weekly until they finish (stops if declined); vendors and closing partners
create or replace function public.vendor_setup_reminders_run() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; sent integer := 0;
begin
  for r in
    select v.id from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
    left join public.profiles pr on pr.id = v.user_id
    where a.approved = false and v.user_id is not null
      and coalesce(pr.status, 'pending') <> 'declined'
      and v.created_at < now() - interval '20 hours'
      and (a.setup_reminded_at is null
           or a.setup_reminded_at < now() - case when coalesce(a.setup_reminders, 0) < 3 then interval '68 hours' else interval '164 hours' end)
      and coalesce(array_length(public.vendor_setup_missing(v.id), 1), 0) > 0
  loop
    if public.vendor_setup_send(r.id) then sent := sent + 1; end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.vendor_setup_reminders_run() from public, anon, authenticated;

notify pgrst, 'reload schema';


-- ===== update 31 =====
-- Orbyt update 31
-- 1. Changing a project's list date: vendors quoting or booked on the project get an email and a push with the new date.
-- 2. Project IDs: every project gets a short ID like CA-1001, shown with the address and searchable.
-- 3. Insurance: renewal heads-ups about a month, 2 weeks and 1 week before a certificate expires.
-- 4. Email buttons: makes sure every email's button points to https://portal.orbytconnect.com.
-- Safe to run more than once.

create or replace function public.projects_date_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record; who text; fmt text;
begin
  if new.target_date is null or new.listed or new.target_date is not distinct from old.target_date then return new; end if;
  select split_part(coalesce(nullif(full_name, ''), 'The agent'), ' ', 1) into who from public.profiles where id = new.agent_id;
  fmt := trim(to_char(new.target_date, 'FMMonth FMDD'));
  for r in select distinct b.vendor_id, string_agg(distinct lower(b.category), ' and ') cats,
                  bool_or(b.status in ('chosen', 'selected')) booked
             from public.bids b
            where b.project_id = new.id and b.status in ('requested', 'submitted', 'changes', 'chosen', 'selected') and not b.done
            group by b.vendor_id loop
    perform public.orbyt_email(array[public.vendor_email(r.vendor_id)],
      'New list date for ' || coalesce(new.address, 'a home') || ': ' || fmt, 'The list date moved',
      public.ep(public.h(coalesce(who, 'The agent')) || ' moved the list date for <b>' || public.h(coalesce(new.address, 'this home')) || '</b>'
        || case when old.target_date is not null then ' from ' || trim(to_char(old.target_date, 'FMMonth FMDD')) else '' end
        || ' to <b>' || fmt || '</b>.')
      || public.ep(case when r.booked then 'Please check that your ' || public.h(r.cats) || ' work still fits the new timeline, and message ' || public.h(coalesce(who, 'the agent')) || ' in Orbyt if anything needs to shift.'
                        else 'If it changes your ' || public.h(r.cats) || ' quote or timing, update it in Orbyt.' end),
      'Open your dashboard', 'vendor_list_date_changed');
    perform public.orbyt_push(array[public.vendor_email(r.vendor_id)], 'New list date: ' || fmt,
      coalesce(new.address, 'A project') || ' now lists ' || fmt || '.', 'vendor_list_date_changed');
  end loop;
  return new;
end $$;
revoke execute on function public.projects_date_notify() from public, anon, authenticated;
drop trigger if exists projects_date_notify on public.projects;
create trigger projects_date_notify after update of target_date on public.projects
  for each row execute function public.projects_date_notify();

-- ---------- 2. Project IDs ----------
alter table public.projects add column if not exists ref_code text;
create unique index if not exists projects_ref_code_key on public.projects (ref_code);
create sequence if not exists public.project_ref_seq start 1001;

create or replace function public.project_ref_for(p_address text) returns text
language sql volatile security definer set search_path = '' as $$
  select coalesce(substring(coalesce(p_address, '') from ',\s*([A-Z]{2})\s*\d{5}'), 'CA') || '-' || nextval('public.project_ref_seq')
$$;
revoke execute on function public.project_ref_for(text) from public, anon, authenticated;

create or replace function public.projects_ref() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.ref_code is not null then new.ref_code := old.ref_code; end if;   -- IDs never change once set
  if new.ref_code is null then new.ref_code := public.project_ref_for(new.address); end if;
  return new;
end $$;
revoke execute on function public.projects_ref() from public, anon, authenticated;
drop trigger if exists projects_ref on public.projects;
create trigger projects_ref before insert or update on public.projects for each row execute function public.projects_ref();

-- give existing projects an ID, oldest first
do $$ declare r record; begin
  for r in select id, address from public.projects where ref_code is null order by created_at loop
    update public.projects set ref_code = public.project_ref_for(r.address) where id = r.id and ref_code is null;
  end loop;
end $$;

-- ---------- 3. Insurance renewal heads-ups (30, 14 and 7 days) ----------
create or replace function public.insurance_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare
  r        record;
  grp      text;
  trades   text;
  cur      jsonb;
  has_file boolean;
  verified boolean;
  exp      date;
  due      date;
  n_up     integer;
  last_up  timestamptz;
  ask      text;
  sent     integer := 0;
begin
  for r in
    select v.id, v.name, v.services, v.contact_name, a.approved_at, a.insurance_verified_path, a.insurance_expires,
           a.insurance_note_at, coalesce(p.insurance, '{}'::jsonb) as insurance
      from public.vendors v
      join public.vendor_admin a on a.vendor_id = v.id and a.approved
      left join public.vendor_private p on p.vendor_id = v.id
      join public.profiles pr on pr.id = v.user_id and pr.status = 'active'
  loop
    grp := public.insurance_group(r.services);
    trades := lower(array_to_string(public.insurance_trades(r.services, grp), ', '));
    cur := r.insurance;
    has_file := coalesce(cur ->> 'path', '') <> ''
                and (r.insurance_note_at is null or r.insurance_note_at < coalesce((cur ->> 'uploadedAt')::timestamptz, '-infinity'));
    verified := has_file and r.insurance_verified_path = cur ->> 'path';
    exp := case when verified then r.insurance_expires else nullif(cur ->> 'expires', '')::date end;
    due := (coalesce(r.approved_at, now()) + interval '30 days')::date;

    if not has_file then
      -- up to four nudges, a week apart, starting two days after approval
      select count(*), max(sent_at) into n_up, last_up from public.insurance_reminders where vendor_id = r.id and kind like 'upload:%';
      if n_up < 4 and coalesce(r.approved_at, now()) < now() - interval '2 days' and (last_up is null or last_up < now() - interval '6 days') then
        ask := case grp
          when 'high' then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured before I can send you introductions.'
          when 'mid'  then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured by '
                           || to_char(due, 'FMMonth FMDD') || '. Introductions keep coming until then.'
          else 'Orbyt needs a current certificate of your general liability insurance' || ' by ' || to_char(due, 'FMMonth FMDD') || '.' end;
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your Orbyt insurance certificate', 'Quick insurance step',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', ' || ask)
          || public.ep('Sign in to copy a ready-made email to your insurance agent. They can usually send the certificate the same day. Then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_upload');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'upload:' || (n_up + 1)) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif exp is not null and exp < current_date then
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id and kind = 'expired:' || exp) then
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your insurance certificate has expired', 'Time for a new certificate',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt expired on '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '.'
            || case when grp <> 'low' then ' New introductions are paused until the renewed certificate is in.' else '' end)
          || public.ep('Ask your insurance agent for the renewed certificate (sign in to copy a ready-made request), then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_expired');
        perform public.orbyt_email(array[public.admin_email()], r.name || '''s insurance expired', 'Insurance expired',
          public.ep('<b>' || public.h(r.name) || '</b>''s certificate of insurance expired on ' || to_char(exp, 'FMMonth FMDD, YYYY') || '. They''ve been asked to upload the renewal.'),
          'See their profile', 'admin_insurance');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expired:' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif verified and exp is not null and exp <= current_date + 30 then
      -- three heads-ups before it expires: about a month, 2 weeks and 1 week out
      ask := case when exp <= current_date + 7 then '7' when exp <= current_date + 14 then '14' else '30' end;
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id
                     and kind in ('expiring' || ask || ':' || exp, case when ask = '30' then 'expiring:' || exp end)) then
        perform public.orbyt_email(array[public.vendor_email(r.id)],
          case ask when '7' then 'Your insurance certificate expires in a week' when '14' then 'Your insurance certificate expires in 2 weeks' else 'Your insurance renews next month' end,
          'Insurance renewal coming up',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt is good through '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '. Once your policy renews, please upload the new certificate so introductions keep coming.')
          || case when ask <> '30' then public.ep('Ask your insurance agent for the renewed certificate now (sign in to copy a ready-made request), so there''s no gap.') else '' end,
          'Upload my certificate', 'insurance_expiring');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expiring' || ask || ':' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.insurance_reminders_run() from public, anon, authenticated;

-- ---------- 4. Email button link ----------
update public.settings set value = value || jsonb_build_object('portal_url', 'https://portal.orbytconnect.com')
 where key = 'email' and coalesce(value ->> 'portal_url', '') <> 'https://portal.orbytconnect.com';

notify pgrst, 'reload schema';
-- Orbyt update 32: vendors and closing partners get their dashboard right away
-- 1. New vendors and closing partners can sign in to their dashboard as soon as they confirm their email.
--    Ashleigh still approves them (after checking references, license and insurance) before any introductions or listing.
-- 2. Anyone waiting on approval today gets their dashboard now. Nothing changes for agents.
-- 3. The "You're approved" and "Your listing is live" emails now go out when Ashleigh approves them.
-- 4. Vendors whose services need insurance before their first introduction see it in their setup list and reminders.
-- Needs updates 29 to 31 first. Safe to run more than once.

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m        jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  r        text  := case when m ->> 'role' = 'vendor' then 'vendor' else 'agent' end;
  em       text  := lower(new.email);
  invited  boolean;
  v_id     uuid;
begin
  -- agents who are already on a project (shared with them, or imported/added by Orbyt under their email)
  -- and vendors Orbyt already approved skip the approval wait
  invited := (r = 'agent' and (
    exists (select 1 from public.project_members where lower(email) = em)
    or exists (select 1 from public.default_shares where lower(email) = em)
    or exists (select 1 from public.projects where agent_id is null and lower(agent_email) = em)))
    or (r = 'vendor' and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                                 where v.user_id is null and lower(v.email) = em and a.approved));

  insert into public.profiles (id, role, status, full_name, email, phone, brokerage, areas, approved_at)
  values (new.id, r, case when invited or r = 'vendor' then 'active' else 'pending' end,
          nullif(trim(m ->> 'full_name'), ''), em, m ->> 'phone', m ->> 'brokerage',
          public.jsonb_text_array(m -> 'areas'), case when invited then now() end)
  on conflict (id) do nothing;

  -- who referred them: the ref code from their sign-up link is the first 8 characters of the referrer's account id
  if coalesce(m ->> 'ref', '') ~ '^[0-9a-f]{8}$' then
    update public.profiles set referred_by = (select p.id from public.profiles p where p.id::text like (m ->> 'ref') || '%' and p.id <> new.id limit 1)
     where id = new.id and referred_by is null;
  end if;

  update public.project_members set user_id = new.id where user_id is null and lower(email) = em;
  if r = 'agent' then
    update public.projects set agent_id = new.id where agent_id is null and lower(agent_email) = em;
  end if;

  if r = 'vendor' then
    select id into v_id from public.vendors where user_id is null and lower(email) = em limit 1;
    if v_id is null then
      insert into public.vendors (user_id, name, contact_name, email, phone, website, services, areas,
                                  years_in_business, team_size, lead_time, works_with_agents, portfolio_url, instagram, source)
      values (new.id, coalesce(nullif(trim(m ->> 'company'), ''), nullif(trim(m ->> 'full_name'), ''), em),
              m ->> 'full_name', em, m ->> 'phone', m ->> 'website',
              public.jsonb_text_array(m -> 'services'), public.jsonb_text_array(m -> 'areas'),
              m ->> 'years_in_business', m ->> 'team_size', m ->> 'lead_time',
              m ->> 'works_with_agents', nullif(trim(m ->> 'portfolio_url'), ''), nullif(trim(m ->> 'instagram'), ''), 'Portal sign-up')
      returning id into v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    else
      update public.vendors set user_id = new.id,
             website       = coalesce(website, nullif(trim(m ->> 'website'), '')),
             portfolio_url = coalesce(portfolio_url, nullif(trim(m ->> 'portfolio_url'), '')),
             instagram     = coalesce(instagram, nullif(trim(m ->> 'instagram'), ''))
       where id = v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    end if;
    -- closing partners (lenders, title, escrow, insurance) sign up through their own form
    if m ->> 'partner_kind' = 'closing' then
      update public.vendors set kind = 'closing', license_number = coalesce(nullif(trim(m ->> 'license'), ''), license_number) where id = v_id;
    end if;
    insert into public.vendor_private (vendor_id, references_text, heard_about, signup_notes, promo_interest,
                                       legal_name, dba, business_type, signer_title, marketing_opt_out)
    values (v_id, m ->> 'references', m ->> 'heard_about', m ->> 'signup_notes', m ->> 'promo_interest',
            nullif(trim(m ->> 'legal_name'), ''), nullif(trim(m ->> 'dba'), ''), nullif(trim(m ->> 'business_type'), ''),
            nullif(trim(m ->> 'signer_title'), ''), coalesce((m ->> 'marketing_opt_out')::boolean, false))
    on conflict (vendor_id) do update set
      references_text   = coalesce(excluded.references_text, public.vendor_private.references_text),
      heard_about       = coalesce(excluded.heard_about,     public.vendor_private.heard_about),
      signup_notes      = coalesce(excluded.signup_notes,    public.vendor_private.signup_notes),
      promo_interest    = coalesce(excluded.promo_interest,  public.vendor_private.promo_interest),
      legal_name        = coalesce(excluded.legal_name,      public.vendor_private.legal_name),
      dba               = coalesce(excluded.dba,             public.vendor_private.dba),
      business_type     = coalesce(excluded.business_type,   public.vendor_private.business_type),
      signer_title      = coalesce(excluded.signer_title,    public.vendor_private.signer_title),
      marketing_opt_out = excluded.marketing_opt_out or public.vendor_private.marketing_opt_out;
  end if;
  -- Terms of Use accepted with the checkbox on the sign-up form
  if (m ->> 'terms_version') like r || '-terms-%' or (r = 'vendor' and (m ->> 'terms_version') like 'partner-terms-%') then
    insert into public.terms_acceptances (user_id, email, role, version, source, user_agent, on_behalf_of, signer_title, authority_confirmed)
    values (new.id, em, r, m ->> 'terms_version', 'signup', left(m ->> 'user_agent', 300),
            case when r = 'vendor' then nullif(trim(m ->> 'legal_name'), '') end,
            case when r = 'vendor' then nullif(trim(m ->> 'signer_title'), '') end,
            r = 'vendor' and coalesce((m ->> 'authority')::boolean, false));
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.profiles_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  meta jsonb;
  who  text;
  lbl  text;
begin
  if tg_op = 'INSERT' then
    -- vendors and closing partners start active (they see their dashboard right away), so Ashleigh still hears about them
    if new.status = 'pending' or (new.role = 'vendor' and not exists (
         select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id where lower(v.email) = lower(new.email) and a.approved)) then
      select raw_user_meta_data into meta from auth.users where id = new.id;
      who := coalesce(nullif(trim(meta ->> 'company'), ''), new.full_name, new.email);
      lbl := case when new.role = 'vendor' and meta ->> 'partner_kind' = 'closing' then 'closing partner' else new.role end;
      perform public.orbyt_email(array[public.admin_email()],
        'New ' || lbl || ' sign-up: ' || who, 'New ' || lbl || ' sign-up',
        public.ep('<b>' || public.h(who) || '</b>' || case when new.role = 'vendor' and coalesce(meta ->> 'full_name', '') <> '' then ' (' || public.h(meta ->> 'full_name') || ')' else '' end
                  || ' just joined as ' || case when lbl = 'closing partner' then 'a closing partner' when new.role = 'vendor' then 'a vendor partner' else 'an agent' end || '. ' || public.h(new.email)
                  || case when coalesce(new.phone, '') <> '' then ', ' || public.h(new.phone) else '' end || '.')
        || case when coalesce(meta ->> 'services', '') <> '' then public.ep('Services: ' || public.h(array_to_string(public.jsonb_text_array(meta -> 'services'), ', '))) else '' end
        || case when cardinality(new.areas) > 0 then public.ep('Areas: ' || public.h(array_to_string(new.areas, ', '))) else '' end
        || case when lbl = 'closing partner' and coalesce(meta ->> 'license', '') <> '' then public.ep('License: ' || public.h(meta ->> 'license')) else '' end
        || case when coalesce(new.brokerage, '') <> '' then public.ep('Brokerage: ' || public.h(new.brokerage)) else '' end,
        'Review in Orbyt', 'admin_signup');
    end if;
    return new;
  end if;
  if new.status = 'active' and old.status = 'pending' then
    if new.role = 'vendor' then
      null;  -- sent by vendor_admin_approved_notify when Ashleigh approves them
    elsif new.role = 'vendor' and exists (select 1 from public.vendors where user_id = new.id and kind = 'closing') then
      perform public.orbyt_email(array[new.email], 'Your Orbyt closing partner listing is live', 'You''re listed, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked your license. Your listing is now live in the Orbyt closing partner directory, where agents in the network can find you and your business overview.')
        || public.ep('Your first 90 days are free. After that, your marketing listing is $20 a month, and you can cancel anytime.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'vendor' then
      perform public.orbyt_email(array[new.email], 'You''re approved for the Orbyt network', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner.')
        || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'agent' then
      perform public.orbyt_email(array[new.email], 'You''re approved for Orbyt', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Your Orbyt account is ready. Add your first project with the address and what the home needs, and I''ll start lining up vendors matched to it.')
        || public.ep('You''ll get an email here as soon as bids come in.'),
        'Start a project', 'approved');
    end if;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt sign-up email skipped: %', sqlerrm;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.vendor_setup_missing(p_vendor uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when v.kind = 'closing' then array_remove(array[
    case when length(trim(coalesce(v.license_number, ''))) < 3 then 'license number' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false)
          and not exists (select 1 from public.vendor_billing b where b.vendor_id = v.id and b.stripe_subscription_id is not null and coalesce(b.billing_status, '') <> 'canceled')
         then 'card on file' end], null)
  else array_remove(array[
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce(v.team_size, '') = '' then 'team size' end,
    case when coalesce(v.lead_time, '') = '' then 'typical lead time' end,
    case when length(trim(coalesce(p.references_text, ''))) < 10 then 'agent references' end,
    case when public.insurance_group(v.services) = 'high' and coalesce(p.insurance ->> 'path', '') = '' then 'certificate of insurance' end], null) end
  from public.vendors v left join public.vendor_private p on p.vendor_id = v.id
  where v.id = p_vendor
$function$;

CREATE OR REPLACE FUNCTION public.vendor_setup_send(p_vendor uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.vendors%rowtype; miss text[]; confirmed boolean; first text; body text; n integer; cp boolean;
begin
  select * into v from public.vendors where id = p_vendor;
  if v.id is null or v.user_id is null then return false; end if;
  miss := public.vendor_setup_missing(p_vendor);
  if coalesce(array_length(miss, 1), 0) = 0 then return false; end if;
  cp := coalesce(v.kind, '') = 'closing';
  select email_confirmed_at is not null into confirmed from auth.users where id = v.user_id;
  select coalesce(setup_reminders, 0) into n from public.vendor_admin where vendor_id = v.id;
  first := split_part(coalesce(nullif(v.contact_name, ''), ''), ' ', 1);
  body := '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">Hi' || case when first <> '' then ' ' || public.h(first) else '' end || ',</p>'
       || '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">Thanks for starting your Orbyt sign-up for ' || public.h(v.name)
       || case when cp then '. Before I can check your license and publish your listing in the closing partner directory, I need a few more details:</p>'
               else '. Your dashboard is open, and before I can approve you and start introducing you to agents, I need a few more details:</p>' end
       || '<ul style="font-size:15px;line-height:1.6;margin:0 0 12px;padding-left:20px">'
       || (select string_agg('<li>' || public.h(upper(left(m, 1)) || substr(m, 2))
                  || case when m = 'card on file' then ' (nothing is charged during your 90-day launch offer)' else '' end || '</li>', '') from unnest(miss) m)
       || '</ul><p style="font-size:15px;line-height:1.6;margin:0 0 12px">It takes a few minutes. Sign in and you''ll find it all under Get approved at the top of your dashboard.</p>'
       || case when not coalesce(confirmed, false) then
            '<p style="font-size:15px;line-height:1.6;margin:0 0 12px">First, confirm your email with the link I sent when you signed up. Can''t find it? Just reply and I''ll help.</p>' else '' end;
  perform public.orbyt_email_link(array[v.email],
    case when cp then case when n = 0 then 'Finish your Orbyt listing' else 'Still want to be listed? Finish your Orbyt listing' end
         else case when n = 0 then 'Finish your Orbyt profile' else 'Still want agent introductions? Finish your Orbyt profile' end end,
    'Almost approved', body, case when cp then 'Finish my listing' else 'Finish my profile' end, 'vendor_setup_reminder', null);
  update public.vendor_admin set setup_reminders = coalesce(setup_reminders, 0) + 1, setup_reminded_at = now() where vendor_id = v.id;
  return true;
end $function$;

create or replace function public.vendor_admin_approved_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype; first text;
begin
  if not (new.approved and not coalesce(old.approved, false)) then return new; end if;
  select * into v from public.vendors where id = new.vendor_id;
  if v.id is null or v.user_id is null or coalesce(v.email, '') = '' then return new; end if;
  first := public.first_name(coalesce(nullif(v.contact_name, ''), (select full_name from public.profiles where id = v.user_id)));
  if coalesce(v.kind, '') = 'closing' then
    perform public.orbyt_email(array[v.email], 'Your Orbyt closing partner listing is live', 'You''re listed, ' || first,
      public.ep('Thanks for your patience while I checked your license. Your listing is now live in the Orbyt closing partner directory, where agents in the network can find you and your business overview.')
      || public.ep('Your first 90 days are free. After that, your marketing listing is $20 a month, and you can cancel anytime.'),
      'Sign in to Orbyt', 'approved');
  else
    perform public.orbyt_email(array[v.email], 'You''re approved for the Orbyt network', 'You''re in, ' || first,
      public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner, so I can start introducing you to agents.')
      || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
      'Sign in to Orbyt', 'approved');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt approval email skipped: %', sqlerrm;
  return new;
end $$;
revoke execute on function public.vendor_admin_approved_notify() from public, anon, authenticated;
drop trigger if exists vendor_admin_approved_notify on public.vendor_admin;
create trigger vendor_admin_approved_notify after update of approved on public.vendor_admin
  for each row execute function public.vendor_admin_approved_notify();

-- everyone waiting on approval today gets their dashboard (they stay unapproved for introductions)
update public.profiles set status = 'active' where role = 'vendor' and status = 'pending';
-- Orbyt update 33: batch 3
-- 1. Structured reviews: agents rate quality of work, on time, communication and value for the price,
--    and say whether they'd hire the vendor again. Profiles show the averages once there are 3 or more.
-- 2. Special offers can be tied to some of a vendor's services.
-- 3. The 3-level service list: vendors and closing partners save the specific services they offer.
-- Needs update 32 first. Safe to run more than once.

alter table public.reviews add column if not exists scores jsonb;
alter table public.reviews add column if not exists book_again boolean;
alter table public.vendors add column if not exists promo_services text[];
alter table public.vendors add column if not exists service_details text[] not null default '{}';

-- only the four areas, each a whole number from 1 to 5
create or replace function public.review_scores_clean(p jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  select nullif(coalesce(jsonb_object_agg(k, (p ->> k)::int) filter (where (p ->> k) ~ '^[1-5]$'), '{}'::jsonb), '{}'::jsonb)
  from unnest(array['quality', 'timeliness', 'communication', 'value']) k
$$;
create or replace function public.reviews_scores_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.scores := public.review_scores_clean(new.scores);
  return new;
end $$;
drop trigger if exists reviews_scores_guard on public.reviews;
create trigger reviews_scores_guard before insert or update of scores on public.reviews
  for each row execute function public.reviews_scores_guard();

drop function if exists public.review_request_submit(text, integer, text, text, text, text);
CREATE OR REPLACE FUNCTION public.review_request_submit(p_token text, p_rating integer, p_comment text, p_name text, p_brokerage text, p_when text, p_scores jsonb DEFAULT NULL::jsonb, p_again boolean DEFAULT NULL::boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare q public.review_requests%rowtype; v public.vendors%rowtype; rid uuid;
begin
  select * into q from public.review_requests where token = p_token and length(coalesce(p_token, '')) >= 32 for update;
  if q.id is null then raise exception 'This review link isn''t active.'; end if;
  if q.completed_at is not null then raise exception 'This review has already been sent. Thank you!'; end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Pick a star rating from 1 to 5.'; end if;
  if coalesce(trim(p_comment), '') = '' then raise exception 'Add a few words about the work.'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Add your name.'; end if;
  if coalesce(trim(p_brokerage), '') = '' then raise exception 'Add your brokerage.'; end if;
  insert into public.reviews (vendor_id, agent_name, rating, comment, approved, source, reviewer_email, reviewer_brokerage, work_when, scores, book_again)
  values (q.vendor_id, left(trim(p_name), 120), p_rating, left(trim(p_comment), 2000), false, 'past_client',
          q.agent_email, left(trim(p_brokerage), 160), nullif(left(trim(coalesce(p_when, '')), 40), ''), public.review_scores_clean(p_scores), p_again)
  returning id into rid;
  update public.review_requests set completed_at = now(), review_id = rid, submit_ip = public.request_ip() where id = q.id;
  select * into v from public.vendors where id = q.vendor_id;
  perform public.orbyt_email(array[public.admin_email()],
    'New review to approve: ' || v.name, 'A past client reviewed ' || v.name,
    public.ep('<b>' || public.h(trim(p_name)) || '</b> (' || public.h(trim(p_brokerage)) || ', ' || public.h(q.agent_email) || ') gave '
      || public.h(v.name) || ' ' || p_rating || case when p_rating = 1 then ' star' else ' stars' end
      || case when p_again is not null then case when p_again then ', and would hire them again' else ', and would not hire them again' end else '' end
      || case when coalesce(trim(p_when), '') <> '' then ' for work in ' || public.h(trim(p_when)) else '' end || '.')
    || public.ep('<i>' || public.h(left(trim(p_comment), 600)) || '</i>')
    || public.ep('Check that it''s a real agent, then approve it from your dashboard. Honest critical reviews get approved too.'),
    'Review it', 'admin_review');
end $function$;
grant execute on function public.review_request_submit(text, integer, text, text, text, text, jsonb, boolean) to anon, authenticated;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m        jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  r        text  := case when m ->> 'role' = 'vendor' then 'vendor' else 'agent' end;
  em       text  := lower(new.email);
  invited  boolean;
  v_id     uuid;
begin
  -- agents who are already on a project (shared with them, or imported/added by Orbyt under their email)
  -- and vendors Orbyt already approved skip the approval wait
  invited := (r = 'agent' and (
    exists (select 1 from public.project_members where lower(email) = em)
    or exists (select 1 from public.default_shares where lower(email) = em)
    or exists (select 1 from public.projects where agent_id is null and lower(agent_email) = em)))
    or (r = 'vendor' and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                                 where v.user_id is null and lower(v.email) = em and a.approved));

  insert into public.profiles (id, role, status, full_name, email, phone, brokerage, areas, approved_at)
  values (new.id, r, case when invited or r = 'vendor' then 'active' else 'pending' end,
          nullif(trim(m ->> 'full_name'), ''), em, m ->> 'phone', m ->> 'brokerage',
          public.jsonb_text_array(m -> 'areas'), case when invited then now() end)
  on conflict (id) do nothing;

  -- who referred them: the ref code from their sign-up link is the first 8 characters of the referrer's account id
  if coalesce(m ->> 'ref', '') ~ '^[0-9a-f]{8}$' then
    update public.profiles set referred_by = (select p.id from public.profiles p where p.id::text like (m ->> 'ref') || '%' and p.id <> new.id limit 1)
     where id = new.id and referred_by is null;
  end if;

  update public.project_members set user_id = new.id where user_id is null and lower(email) = em;
  if r = 'agent' then
    update public.projects set agent_id = new.id where agent_id is null and lower(agent_email) = em;
  end if;

  if r = 'vendor' then
    select id into v_id from public.vendors where user_id is null and lower(email) = em limit 1;
    if v_id is null then
      insert into public.vendors (user_id, name, contact_name, email, phone, website, services, areas,
                                  years_in_business, team_size, lead_time, works_with_agents, portfolio_url, instagram, source, service_details)
      values (new.id, coalesce(nullif(trim(m ->> 'company'), ''), nullif(trim(m ->> 'full_name'), ''), em),
              m ->> 'full_name', em, m ->> 'phone', m ->> 'website',
              public.jsonb_text_array(m -> 'services'), public.jsonb_text_array(m -> 'areas'),
              m ->> 'years_in_business', m ->> 'team_size', m ->> 'lead_time',
              m ->> 'works_with_agents', nullif(trim(m ->> 'portfolio_url'), ''), nullif(trim(m ->> 'instagram'), ''), 'Portal sign-up',
              public.jsonb_text_array(m -> 'service_details'))
      returning id into v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    else
      update public.vendors set user_id = new.id,
             website       = coalesce(website, nullif(trim(m ->> 'website'), '')),
             portfolio_url = coalesce(portfolio_url, nullif(trim(m ->> 'portfolio_url'), '')),
             instagram     = coalesce(instagram, nullif(trim(m ->> 'instagram'), '')),
             service_details = case when cardinality(service_details) > 0 then service_details else public.jsonb_text_array(m -> 'service_details') end
       where id = v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    end if;
    -- closing partners (lenders, title, escrow, insurance) sign up through their own form
    if m ->> 'partner_kind' = 'closing' then
      update public.vendors set kind = 'closing', license_number = coalesce(nullif(trim(m ->> 'license'), ''), license_number) where id = v_id;
    end if;
    insert into public.vendor_private (vendor_id, references_text, heard_about, signup_notes, promo_interest,
                                       legal_name, dba, business_type, signer_title, marketing_opt_out)
    values (v_id, m ->> 'references', m ->> 'heard_about', m ->> 'signup_notes', m ->> 'promo_interest',
            nullif(trim(m ->> 'legal_name'), ''), nullif(trim(m ->> 'dba'), ''), nullif(trim(m ->> 'business_type'), ''),
            nullif(trim(m ->> 'signer_title'), ''), coalesce((m ->> 'marketing_opt_out')::boolean, false))
    on conflict (vendor_id) do update set
      references_text   = coalesce(excluded.references_text, public.vendor_private.references_text),
      heard_about       = coalesce(excluded.heard_about,     public.vendor_private.heard_about),
      signup_notes      = coalesce(excluded.signup_notes,    public.vendor_private.signup_notes),
      promo_interest    = coalesce(excluded.promo_interest,  public.vendor_private.promo_interest),
      legal_name        = coalesce(excluded.legal_name,      public.vendor_private.legal_name),
      dba               = coalesce(excluded.dba,             public.vendor_private.dba),
      business_type     = coalesce(excluded.business_type,   public.vendor_private.business_type),
      signer_title      = coalesce(excluded.signer_title,    public.vendor_private.signer_title),
      marketing_opt_out = excluded.marketing_opt_out or public.vendor_private.marketing_opt_out;
  end if;
  -- Terms of Use accepted with the checkbox on the sign-up form
  if (m ->> 'terms_version') like r || '-terms-%' or (r = 'vendor' and (m ->> 'terms_version') like 'partner-terms-%') then
    insert into public.terms_acceptances (user_id, email, role, version, source, user_agent, on_behalf_of, signer_title, authority_confirmed)
    values (new.id, em, r, m ->> 'terms_version', 'signup', left(m ->> 'user_agent', 300),
            case when r = 'vendor' then nullif(trim(m ->> 'legal_name'), '') end,
            case when r = 'vendor' then nullif(trim(m ->> 'signer_title'), '') end,
            r = 'vendor' and coalesce((m ->> 'authority')::boolean, false));
  end if;
  return new;
end $function$;

-- let the API see the new columns right away
notify pgrst, 'reload schema';
-- Orbyt update 34: sign-up asks for the kind of work only; exact services come next, on the dashboard
-- New vendors and closing partners pick their exact services under Get approved, and setup reminders
-- list "specific services" until they do. Needs update 33 first. Safe to run more than once.

CREATE OR REPLACE FUNCTION public.vendor_setup_missing(p_vendor uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when v.kind = 'closing' then array_remove(array[
    case when cardinality(v.service_details) = 0 then 'specific services' end,
    case when length(trim(coalesce(v.license_number, ''))) < 3 then 'license number' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false)
          and not exists (select 1 from public.vendor_billing b where b.vendor_id = v.id and b.stripe_subscription_id is not null and coalesce(b.billing_status, '') <> 'canceled')
         then 'card on file' end], null)
  else array_remove(array[
    case when cardinality(v.service_details) = 0 then 'specific services' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce(v.team_size, '') = '' then 'team size' end,
    case when coalesce(v.lead_time, '') = '' then 'typical lead time' end,
    case when length(trim(coalesce(p.references_text, ''))) < 10 then 'agent references' end,
    case when public.insurance_group(v.services) = 'high' and coalesce(p.insurance ->> 'path', '') = '' then 'certificate of insurance' end], null) end
  from public.vendors v left join public.vendor_private p on p.vendor_id = v.id
  where v.id = p_vendor
$function$;
-- Orbyt update 35: vendor team members
-- 1. A vendor can invite people on their team. Each gets their own login to help with quotes, messages and jobs.
--    Team members can't change the profile, billing, insurance or references, and don't see Orbyt fees.
-- 2. A vendor (or a team member) can tag who's handling a request or job, and that person gets an email.
-- Needs update 34 first. Safe to run more than once.

create table if not exists public.vendor_members (
  id          uuid primary key default gen_random_uuid(),
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  email       text not null,
  name        text,
  user_id     uuid references auth.users(id) on delete set null,
  token       text not null unique default (replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')),
  invited_by  uuid,
  invited_at  timestamptz not null default now(),
  accepted_at timestamptz,
  removed_at  timestamptz
);
create unique index if not exists vendor_members_one on public.vendor_members (vendor_id, lower(email)) where removed_at is null;
create index if not exists vendor_members_user on public.vendor_members (user_id) where removed_at is null;
alter table public.vendor_members enable row level security;
alter table public.bids add column if not exists assigned_to uuid references auth.users(id) on delete set null;

-- the vendor this person works for: their own business, or the team they were invited to
create or replace function public.my_vendor_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select id from public.vendors where user_id = auth.uid() limit 1),
    (select m.vendor_id from public.vendor_members m where m.user_id = auth.uid() and m.removed_at is null order by m.accepted_at limit 1))
$$;
-- only the owner of the vendor account
create or replace function public.my_owned_vendor_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.vendors where user_id = auth.uid() limit 1
$$;
grant execute on function public.my_vendor_id() to authenticated;
grant execute on function public.my_owned_vendor_id() to authenticated;

drop policy if exists vendor_members_read on public.vendor_members;
create policy vendor_members_read on public.vendor_members for select
  using (public.is_admin() or vendor_id = public.my_vendor_id());

-- the owner keeps the business side to themselves
drop policy if exists vendor_private_read on public.vendor_private;
create policy vendor_private_read on public.vendor_private for select using (vendor_id = public.my_owned_vendor_id() or public.is_admin());
drop policy if exists vendor_private_edit on public.vendor_private;
create policy vendor_private_edit on public.vendor_private for update
  using (vendor_id = public.my_owned_vendor_id() or public.is_admin()) with check (vendor_id = public.my_owned_vendor_id() or public.is_admin());
drop policy if exists vendor_agreements_sign on public.vendor_agreements;
create policy vendor_agreements_sign on public.vendor_agreements for insert with check (vendor_id = public.my_owned_vendor_id() and public.is_active());
drop policy if exists vendor_billing_read on public.vendor_billing;
create policy vendor_billing_read on public.vendor_billing for select using (vendor_id = public.my_owned_vendor_id() or public.is_admin());
drop policy if exists listing_payments_own on public.listing_payments;
create policy listing_payments_own on public.listing_payments for select using (vendor_id = public.my_owned_vendor_id());
drop policy if exists invoices_read on public.invoices;
create policy invoices_read on public.invoices for select
  using (public.is_admin() or exists (select 1 from public.bids b where b.id = invoices.bid_id and b.vendor_id = public.my_owned_vendor_id()));

-- the team, for the owner's Profile tab and the "Handled by" picker
create or replace function public.vendor_team() returns table (user_id uuid, member_id uuid, name text, email text, owner boolean, joined boolean, invited_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select v.user_id, null::uuid, coalesce(nullif(v.contact_name, ''), p.full_name, v.email), coalesce(p.email, v.email), true, true, null::timestamptz
    from public.vendors v left join public.profiles p on p.id = v.user_id
   where v.id = public.my_vendor_id() and v.user_id is not null
  union all
  select m.user_id, m.id, coalesce(nullif(m.name, ''), m.email), m.email, false, m.user_id is not null, m.invited_at
    from public.vendor_members m where m.vendor_id = public.my_vendor_id() and m.removed_at is null
$$;
grant execute on function public.vendor_team() to authenticated;

create or replace function public.vendor_member_send(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare m public.vendor_members%rowtype; v public.vendors%rowtype; url text; boss text;
begin
  select * into m from public.vendor_members where id = p_id;
  select * into v from public.vendors where id = m.vendor_id;
  url := coalesce((select value ->> 'portal_url' from public.settings where key = 'email'), 'https://portal.orbytconnect.com') || '/?team=' || m.token;
  boss := coalesce(nullif(v.contact_name, ''), v.name);
  perform public.orbyt_email_link(array[m.email], boss || ' added you to the ' || v.name || ' team on Orbyt',
    'Join ' || v.name || ' on Orbyt',
    public.ep(public.h(boss) || ' added you to the ' || public.h(v.name) || ' team on Orbyt, where real estate agents send bid requests for their listings.')
    || public.ep('With your own login, you can send quotes, message agents and keep jobs moving. It takes about a minute to set up.'),
    'Set up my login', 'team_invite', url);
end $$;
revoke execute on function public.vendor_member_send(uuid) from public, anon, authenticated;

create or replace function public.vendor_member_invite(p_name text, p_email text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare vid uuid := public.my_owned_vendor_id(); em text := lower(trim(coalesce(p_email, ''))); mid uuid;
begin
  if vid is null then raise exception 'Only the account owner can invite team members.'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Enter a valid email.'; end if;
  if em = lower(coalesce((select email from public.profiles where id = auth.uid()), '')) then raise exception 'That''s your own email.'; end if;
  if (select count(*) from public.vendor_members where vendor_id = vid and removed_at is null) >= 25 then raise exception 'You can have up to 25 team members.'; end if;
  select id into mid from public.vendor_members where vendor_id = vid and lower(email) = em and removed_at is null;
  if mid is not null then raise exception 'They''re already on your team.'; end if;
  insert into public.vendor_members (vendor_id, email, name, invited_by) values (vid, em, nullif(left(trim(coalesce(p_name, '')), 80), ''), auth.uid())
  returning id into mid;
  -- someone who already has an Orbyt login joins right away
  update public.vendor_members m set user_id = p.id, accepted_at = now()
    from public.profiles p where m.id = mid and lower(p.email) = em and p.role = 'vendor'
     and not exists (select 1 from public.vendors x where x.user_id = p.id);
  perform public.vendor_member_send(mid);
  return mid;
end $$;
grant execute on function public.vendor_member_invite(text, text) to authenticated;

create or replace function public.vendor_member_resend(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.vendor_members where id = p_id and vendor_id = public.my_owned_vendor_id() and removed_at is null) then
    raise exception 'Only the account owner can do that.'; end if;
  perform public.vendor_member_send(p_id);
end $$;
grant execute on function public.vendor_member_resend(uuid) to authenticated;

create or replace function public.vendor_member_remove(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid;
begin
  update public.vendor_members set removed_at = now() where id = p_id and vendor_id = public.my_owned_vendor_id() and removed_at is null
  returning user_id into u;
  if not found then raise exception 'Only the account owner can do that.'; end if;
  if u is not null then update public.bids set assigned_to = null where assigned_to = u; end if;
end $$;
grant execute on function public.vendor_member_remove(uuid) to authenticated;

-- the join page: who invited them
create or replace function public.team_invite_info(p_token text) returns table (vendor_name text, email text, name text, used boolean)
language sql stable security definer set search_path = '' as $$
  select v.name, m.email, m.name, m.user_id is not null
    from public.vendor_members m join public.vendors v on v.id = m.vendor_id
   where m.token = p_token and m.removed_at is null
$$;
grant execute on function public.team_invite_info(text) to anon, authenticated;

-- someone already signed in (with the invited email) accepts
create or replace function public.team_accept(p_token text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare m public.vendor_members%rowtype;
begin
  select * into m from public.vendor_members where token = p_token and removed_at is null;
  if m.id is null then raise exception 'That invite is no longer active. Ask for a new one.'; end if;
  if lower(m.email) <> lower(coalesce((select email from public.profiles where id = auth.uid()), '')) then
    raise exception 'This invite was sent to %. Sign in with that email to accept it.', m.email; end if;
  if exists (select 1 from public.vendors where user_id = auth.uid()) then raise exception 'You already have your own vendor account on Orbyt.'; end if;
  update public.vendor_members set user_id = auth.uid(), accepted_at = coalesce(accepted_at, now()) where id = m.id;
  update public.profiles set role = 'vendor', status = 'active' where id = auth.uid() and role <> 'orbyt';
  return m.vendor_id;
end $$;
grant execute on function public.team_accept(text) to authenticated;

-- tag who's handling a request or job; they get an email
create or replace function public.bid_assign(p_bid uuid, p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare b public.bids%rowtype; p public.projects%rowtype; v public.vendors%rowtype; em text; who text;
begin
  select * into b from public.bids where id = p_bid;
  if b.id is null or b.vendor_id is distinct from public.my_vendor_id() then raise exception 'That isn''t one of your requests.'; end if;
  select * into v from public.vendors where id = b.vendor_id;
  if p_user is not null and p_user is distinct from v.user_id
     and not exists (select 1 from public.vendor_members where vendor_id = v.id and user_id = p_user and removed_at is null) then
    raise exception 'They aren''t on your team.'; end if;
  update public.bids set assigned_to = p_user where id = p_bid;
  if p_user is not null and p_user <> auth.uid() then
    select * into p from public.projects where id = b.project_id;
    select email into em from public.profiles where id = p_user;
    who := coalesce((select full_name from public.profiles where id = auth.uid()), 'Your team');
    if em is not null then
      perform public.orbyt_email(array[em], who || ' tagged you on ' || b.category || ' for ' || p.address,
        'You''re handling this one', public.ep(public.h(who) || ' tagged you on the <b>' || public.h(lower(b.category)) || '</b> request for <b>' || public.h(p.address) || '</b>. Sign in to see the details, send the quote or message the agent.'),
        'Open it in Orbyt', 'assigned');
      perform public.orbyt_push(array[em], 'You''re handling this one', b.category || ' for ' || p.address, 'assigned');
    end if;
  end if;
end $$;
grant execute on function public.bid_assign(uuid, uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m        jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  r        text  := case when m ->> 'role' = 'vendor' then 'vendor' else 'agent' end;
  em       text  := lower(new.email);
  invited  boolean;
  v_id     uuid;
  tm       public.vendor_members%rowtype;
begin
  -- a team member joining from their invite link: an account on the vendor's team, not a new vendor
  if coalesce(m ->> 'team_token', '') <> '' then
    select * into tm from public.vendor_members
     where token = m ->> 'team_token' and lower(email) = lower(new.email) and removed_at is null and user_id is null;
    if tm.id is not null then
      insert into public.profiles (id, role, status, full_name, email, phone, approved_at)
      values (new.id, 'vendor', 'active', coalesce(nullif(trim(m ->> 'full_name'), ''), tm.name), lower(new.email), m ->> 'phone', now())
      on conflict (id) do nothing;
      update public.vendor_members set user_id = new.id, accepted_at = now(),
             name = coalesce(nullif(trim(m ->> 'full_name'), ''), name) where id = tm.id;
      if (m ->> 'terms_version') like 'vendor-terms-%' then
        insert into public.terms_acceptances (user_id, email, role, version, source, user_agent, authority_confirmed)
        values (new.id, lower(new.email), 'vendor', m ->> 'terms_version', 'signup', left(m ->> 'user_agent', 300), false);
      end if;
      return new;
    end if;
  end if;
  -- agents who are already on a project (shared with them, or imported/added by Orbyt under their email)
  -- and vendors Orbyt already approved skip the approval wait
  invited := (r = 'agent' and (
    exists (select 1 from public.project_members where lower(email) = em)
    or exists (select 1 from public.default_shares where lower(email) = em)
    or exists (select 1 from public.projects where agent_id is null and lower(agent_email) = em)))
    or (r = 'vendor' and exists (select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
                                 where v.user_id is null and lower(v.email) = em and a.approved));

  insert into public.profiles (id, role, status, full_name, email, phone, brokerage, areas, approved_at)
  values (new.id, r, case when invited or r = 'vendor' then 'active' else 'pending' end,
          nullif(trim(m ->> 'full_name'), ''), em, m ->> 'phone', m ->> 'brokerage',
          public.jsonb_text_array(m -> 'areas'), case when invited then now() end)
  on conflict (id) do nothing;

  -- who referred them: the ref code from their sign-up link is the first 8 characters of the referrer's account id
  if coalesce(m ->> 'ref', '') ~ '^[0-9a-f]{8}$' then
    update public.profiles set referred_by = (select p.id from public.profiles p where p.id::text like (m ->> 'ref') || '%' and p.id <> new.id limit 1)
     where id = new.id and referred_by is null;
  end if;

  update public.project_members set user_id = new.id where user_id is null and lower(email) = em;
  if r = 'agent' then
    update public.projects set agent_id = new.id where agent_id is null and lower(agent_email) = em;
  end if;

  if r = 'vendor' then
    select id into v_id from public.vendors where user_id is null and lower(email) = em limit 1;
    if v_id is null then
      insert into public.vendors (user_id, name, contact_name, email, phone, website, services, areas,
                                  years_in_business, team_size, lead_time, works_with_agents, portfolio_url, instagram, source, service_details)
      values (new.id, coalesce(nullif(trim(m ->> 'company'), ''), nullif(trim(m ->> 'full_name'), ''), em),
              m ->> 'full_name', em, m ->> 'phone', m ->> 'website',
              public.jsonb_text_array(m -> 'services'), public.jsonb_text_array(m -> 'areas'),
              m ->> 'years_in_business', m ->> 'team_size', m ->> 'lead_time',
              m ->> 'works_with_agents', nullif(trim(m ->> 'portfolio_url'), ''), nullif(trim(m ->> 'instagram'), ''), 'Portal sign-up',
              public.jsonb_text_array(m -> 'service_details'))
      returning id into v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    else
      update public.vendors set user_id = new.id,
             website       = coalesce(website, nullif(trim(m ->> 'website'), '')),
             portfolio_url = coalesce(portfolio_url, nullif(trim(m ->> 'portfolio_url'), '')),
             instagram     = coalesce(instagram, nullif(trim(m ->> 'instagram'), '')),
             service_details = case when cardinality(service_details) > 0 then service_details else public.jsonb_text_array(m -> 'service_details') end
       where id = v_id;
      insert into public.vendor_admin (vendor_id) values (v_id) on conflict do nothing;
    end if;
    -- closing partners (lenders, title, escrow, insurance) sign up through their own form
    if m ->> 'partner_kind' = 'closing' then
      update public.vendors set kind = 'closing', license_number = coalesce(nullif(trim(m ->> 'license'), ''), license_number) where id = v_id;
    end if;
    insert into public.vendor_private (vendor_id, references_text, heard_about, signup_notes, promo_interest,
                                       legal_name, dba, business_type, signer_title, marketing_opt_out)
    values (v_id, m ->> 'references', m ->> 'heard_about', m ->> 'signup_notes', m ->> 'promo_interest',
            nullif(trim(m ->> 'legal_name'), ''), nullif(trim(m ->> 'dba'), ''), nullif(trim(m ->> 'business_type'), ''),
            nullif(trim(m ->> 'signer_title'), ''), coalesce((m ->> 'marketing_opt_out')::boolean, false))
    on conflict (vendor_id) do update set
      references_text   = coalesce(excluded.references_text, public.vendor_private.references_text),
      heard_about       = coalesce(excluded.heard_about,     public.vendor_private.heard_about),
      signup_notes      = coalesce(excluded.signup_notes,    public.vendor_private.signup_notes),
      promo_interest    = coalesce(excluded.promo_interest,  public.vendor_private.promo_interest),
      legal_name        = coalesce(excluded.legal_name,      public.vendor_private.legal_name),
      dba               = coalesce(excluded.dba,             public.vendor_private.dba),
      business_type     = coalesce(excluded.business_type,   public.vendor_private.business_type),
      signer_title      = coalesce(excluded.signer_title,    public.vendor_private.signer_title),
      marketing_opt_out = excluded.marketing_opt_out or public.vendor_private.marketing_opt_out;
  end if;
  -- Terms of Use accepted with the checkbox on the sign-up form
  if (m ->> 'terms_version') like r || '-terms-%' or (r = 'vendor' and (m ->> 'terms_version') like 'partner-terms-%') then
    insert into public.terms_acceptances (user_id, email, role, version, source, user_agent, on_behalf_of, signer_title, authority_confirmed)
    values (new.id, em, r, m ->> 'terms_version', 'signup', left(m ->> 'user_agent', 300),
            case when r = 'vendor' then nullif(trim(m ->> 'legal_name'), '') end,
            case when r = 'vendor' then nullif(trim(m ->> 'signer_title'), '') end,
            r = 'vendor' and coalesce((m ->> 'authority')::boolean, false));
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.profiles_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  meta jsonb;
  who  text;
  lbl  text;
begin
  if tg_op = 'INSERT' then
    -- vendors and closing partners start active (they see their dashboard right away), so Ashleigh still hears about them
    if (new.status = 'pending' or (new.role = 'vendor' and not exists (
         select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id where lower(v.email) = lower(new.email) and a.approved)))
       -- a vendor's team member joining from their invite isn't a new vendor
       and not exists (select 1 from public.vendor_members mm where mm.user_id = new.id) then
      select raw_user_meta_data into meta from auth.users where id = new.id;
      who := coalesce(nullif(trim(meta ->> 'company'), ''), new.full_name, new.email);
      lbl := case when new.role = 'vendor' and meta ->> 'partner_kind' = 'closing' then 'closing partner' else new.role end;
      perform public.orbyt_email(array[public.admin_email()],
        'New ' || lbl || ' sign-up: ' || who, 'New ' || lbl || ' sign-up',
        public.ep('<b>' || public.h(who) || '</b>' || case when new.role = 'vendor' and coalesce(meta ->> 'full_name', '') <> '' then ' (' || public.h(meta ->> 'full_name') || ')' else '' end
                  || ' just joined as ' || case when lbl = 'closing partner' then 'a closing partner' when new.role = 'vendor' then 'a vendor partner' else 'an agent' end || '. ' || public.h(new.email)
                  || case when coalesce(new.phone, '') <> '' then ', ' || public.h(new.phone) else '' end || '.')
        || case when coalesce(meta ->> 'services', '') <> '' then public.ep('Services: ' || public.h(array_to_string(public.jsonb_text_array(meta -> 'services'), ', '))) else '' end
        || case when cardinality(new.areas) > 0 then public.ep('Areas: ' || public.h(array_to_string(new.areas, ', '))) else '' end
        || case when lbl = 'closing partner' and coalesce(meta ->> 'license', '') <> '' then public.ep('License: ' || public.h(meta ->> 'license')) else '' end
        || case when coalesce(new.brokerage, '') <> '' then public.ep('Brokerage: ' || public.h(new.brokerage)) else '' end,
        'Review in Orbyt', 'admin_signup');
    end if;
    return new;
  end if;
  if new.status = 'active' and old.status = 'pending' then
    if new.role = 'vendor' then
      null;  -- sent by vendor_admin_approved_notify when Ashleigh approves them
    elsif new.role = 'vendor' and exists (select 1 from public.vendors where user_id = new.id and kind = 'closing') then
      perform public.orbyt_email(array[new.email], 'Your Orbyt closing partner listing is live', 'You''re listed, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked your license. Your listing is now live in the Orbyt closing partner directory, where agents in the network can find you and your business overview.')
        || public.ep('Your first 90 days are free. After that, your marketing listing is $20 a month, and you can cancel anytime.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'vendor' then
      perform public.orbyt_email(array[new.email], 'You''re approved for the Orbyt network', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner.')
        || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'agent' then
      perform public.orbyt_email(array[new.email], 'You''re approved for Orbyt', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Your Orbyt account is ready. Add your first project with the address and what the home needs, and I''ll start lining up vendors matched to it.')
        || public.ep('You''ll get an email here as soon as bids come in.'),
        'Start a project', 'approved');
    end if;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt sign-up email skipped: %', sqlerrm;
  return new;
end $function$;

notify pgrst, 'reload schema';
-- Orbyt update 36: approve vendors once everything's in
-- 1. Approval waits until setup is complete (insurance timing follows the Vendor Terms, Schedule 3).
-- 2. When a vendor or closing partner finishes setting up, Ashleigh gets one email: "ready for your review".
-- Needs update 35 first. Safe to run more than once.

alter table public.vendor_admin add column if not exists ready_notified_at timestamptz;

CREATE OR REPLACE FUNCTION public.vendor_setup_missing(p_vendor uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when v.kind = 'closing' then array_remove(array[
    case when cardinality(v.service_details) = 0 then 'specific services' end,
    case when length(trim(coalesce(v.license_number, ''))) < 3 then 'license number' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false)
          and not exists (select 1 from public.vendor_billing b where b.vendor_id = v.id and b.stripe_subscription_id is not null and coalesce(b.billing_status, '') <> 'canceled')
         then 'card on file' end], null)
  else array_remove(array[
    case when cardinality(v.service_details) = 0 then 'specific services' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce(v.team_size, '') = '' then 'team size' end,
    case when coalesce(v.lead_time, '') = '' then 'typical lead time' end,
    case when length(trim(coalesce(p.references_text, ''))) < 10 then 'agent references' end,
    case when public.insurance_group(v.services) = 'high' and coalesce(p.insurance ->> 'path', '') = '' then 'certificate of insurance' end], null) end
  from public.vendors v left join public.vendor_private p on p.vendor_id = v.id
  where v.id = p_vendor
$function$;

create or replace function public.vendor_ready_check(p_vendor uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype; a public.vendor_admin%rowtype; url text;
begin
  select * into a from public.vendor_admin where vendor_id = p_vendor;
  if a.vendor_id is null or a.approved or a.ready_notified_at is not null then return; end if;
  if cardinality(coalesce(public.vendor_setup_missing(p_vendor), '{}')) > 0 then return; end if;
  select * into v from public.vendors where id = p_vendor;
  if v.user_id is null then return; end if;
  update public.vendor_admin set ready_notified_at = now() where vendor_id = p_vendor;
  perform public.orbyt_email(array[public.admin_email()], v.name || ' is ready for your review',
    'Ready to approve: ' || public.h(v.name),
    public.ep(public.h(v.name) || case when v.kind = 'closing' then ' (closing partner)' else '' end || ' finished setting up: '
      || case when v.kind = 'closing' then 'license, years in business and services are in.' else 'references, business details and services are in.' end)
    || public.ep('Check them, then approve from their card in the vendor list.'),
    'Review in Orbyt', 'ready_review');
exception when others then
  raise warning 'Orbyt ready email skipped: %', sqlerrm;
end $$;
revoke execute on function public.vendor_ready_check(uuid) from public, anon, authenticated;

create or replace function public.vendor_ready_trg() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.vendor_ready_check(coalesce((to_jsonb(new) ->> 'vendor_id')::uuid, (to_jsonb(new) ->> 'id')::uuid));
  return new;
end $$;
revoke execute on function public.vendor_ready_trg() from public, anon, authenticated;
drop trigger if exists vendor_ready_v on public.vendors;
create trigger vendor_ready_v after update on public.vendors for each row execute function public.vendor_ready_trg();
drop trigger if exists vendor_ready_p on public.vendor_private;
create trigger vendor_ready_p after insert or update on public.vendor_private for each row execute function public.vendor_ready_trg();
drop trigger if exists vendor_ready_b on public.vendor_billing;
create trigger vendor_ready_b after insert or update on public.vendor_billing for each row execute function public.vendor_ready_trg();

-- Orbyt update 37: insurance timing matches the Vendor Terms (Schedule 3)
-- Higher-risk trades upload their certificate (naming Orbyt LLC) before approval, since it's needed before the first introduction.
-- Everyone else uploads within 30 days after approval, so insurance isn't on their setup list.
-- Run after update 36. Safe to run more than once.

CREATE OR REPLACE FUNCTION public.vendor_setup_missing(p_vendor uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when v.kind = 'closing' then array_remove(array[
    case when cardinality(v.service_details) = 0 then 'specific services' end,
    case when length(trim(coalesce(v.license_number, ''))) < 3 then 'license number' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false)
          and not exists (select 1 from public.vendor_billing b where b.vendor_id = v.id and b.stripe_subscription_id is not null and coalesce(b.billing_status, '') <> 'canceled')
         then 'card on file' end], null)
  else array_remove(array[
    case when cardinality(v.service_details) = 0 then 'specific services' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce(v.team_size, '') = '' then 'team size' end,
    case when coalesce(v.lead_time, '') = '' then 'typical lead time' end,
    case when length(trim(coalesce(p.references_text, ''))) < 10 then 'agent references' end,
    case when public.insurance_group(v.services) = 'high' and coalesce(p.insurance ->> 'path', '') = '' then 'certificate of insurance' end], null) end
  from public.vendors v left join public.vendor_private p on p.vendor_id = v.id
  where v.id = p_vendor
$function$;
-- Orbyt update 38: email log
-- Every email the portal sends is already recorded in email_log as "queued". This checks Resend's reply every
-- 5 minutes and marks each one sent or failed (with the reason), so the Email log on your dashboard is accurate.
-- Safe to run more than once.

alter table public.email_log add column if not exists resend_id text;
alter table public.email_log add column if not exists error text;
create index if not exists email_log_sent on public.email_log (sent_at desc);

create or replace function public.email_log_settle() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if to_regclass('net._http_response') is null then return; end if;
  execute $q$
    update public.email_log l set
      status    = case when r.status_code between 200 and 299 then 'sent'
                       when r.status_code is null then 'failed'
                       else 'failed' end,
      resend_id = case when r.status_code between 200 and 299 then (case when r.content ~ '^\s*\{' then r.content::jsonb ->> 'id' end) end,
      error     = case when r.status_code between 200 and 299 then null
                       else left(coalesce(case when r.content ~ '^\s*\{' then nullif(r.content::jsonb ->> 'message', '') end, r.error_msg, 'HTTP ' || r.status_code::text), 300) end
    from net._http_response r
    where r.id = l.request_id and l.status = 'queued'
  $q$;
  -- pg_net keeps replies for a few hours; anything older with no reply is unknown
  update public.email_log set status = 'no reply' where status = 'queued' and sent_at < now() - interval '1 day';
exception when others then
  raise warning 'email log check skipped: %', sqlerrm;
end $$;
revoke execute on function public.email_log_settle() from public, anon, authenticated;

do $$ begin
  begin perform cron.unschedule('orbyt-email-log'); exception when others then null; end;
  perform cron.schedule('orbyt-email-log', '*/5 * * * *', 'select public.email_log_settle()');
exception when others then
  raise notice 'Turn on pg_cron to check email results automatically: %', sqlerrm;
end $$;

select public.email_log_settle();
notify pgrst, 'reload schema';
-- Orbyt update 39: email delivery and clicks from Resend
-- Resend tells the portal when each email is delivered, bounces, is marked as spam, or a link in it is clicked.
-- These show in the Email log on your dashboard. Needs update 38 first. Safe to run more than once.

alter table public.email_log add column if not exists delivered_at timestamptz;
alter table public.email_log add column if not exists clicked_at timestamptz;
alter table public.email_log add column if not exists clicks int not null default 0;
alter table public.email_log add column if not exists opened_at timestamptz;
alter table public.email_log add column if not exists bounced_at timestamptz;
alter table public.email_log add column if not exists complained_at timestamptz;
create index if not exists email_log_resend on public.email_log (resend_id);

-- called by the Netlify resend-webhook function, with the same shared secret as card payments
create or replace function public.email_event_apply(p_secret text, p_event jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare k text; eid text := p_event -> 'data' ->> 'email_id'; t text := p_event ->> 'type';
  at timestamptz := coalesce((p_event ->> 'created_at')::timestamptz, now()); n int;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'billing_secret' limit 1;
  if k is null or p_secret is null or p_secret <> k then raise exception 'Not allowed'; end if;
  if eid is null then return 'no email id'; end if;
  -- the email may still be waiting for its sent/failed check
  if not exists (select 1 from public.email_log where resend_id = eid) then perform public.email_log_settle(); end if;
  update public.email_log set
    status        = case t when 'email.bounced' then 'bounced' when 'email.complained' then 'spam report'
                           when 'email.delivered' then case when status in ('queued', 'sent', 'delayed') then 'delivered' else status end
                           when 'email.delivery_delayed' then case when status in ('queued', 'sent') then 'delayed' else status end
                           else status end,
    delivered_at  = case when t = 'email.delivered' then coalesce(delivered_at, at) else delivered_at end,
    bounced_at    = case when t = 'email.bounced' then coalesce(bounced_at, at) else bounced_at end,
    complained_at = case when t = 'email.complained' then coalesce(complained_at, at) else complained_at end,
    opened_at     = case when t = 'email.opened' then coalesce(opened_at, at) else opened_at end,
    clicked_at    = case when t = 'email.clicked' then coalesce(clicked_at, at) else clicked_at end,
    clicks        = clicks + case when t = 'email.clicked' then 1 else 0 end,
    error         = case when t = 'email.bounced' then left(coalesce(p_event -> 'data' -> 'bounce' ->> 'message', 'Bounced'), 300) else error end
  where resend_id = eid;
  get diagnostics n = row_count;
  return case when n > 0 then 'recorded' else 'no matching email' end;
end $$;
revoke execute on function public.email_event_apply(text, jsonb) from public;
grant execute on function public.email_event_apply(text, jsonb) to anon, authenticated;

notify pgrst, 'reload schema';
-- Orbyt update 40: text message consent (TCPA)
-- An optional, unchecked box at sign-up, and a setting in My details, record whether someone agreed to texts.
-- Each change is kept as its own row (who, phone, the exact wording they saw, when, and their browser), so there's a record of consent and opt-outs.
-- Safe to run more than once.

create table if not exists public.sms_consents (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid references auth.users (id) on delete set null,
  email       text,
  phone       text,
  granted     boolean not null,
  wording     text,
  version     text,
  source      text not null default 'portal' check (source in ('signup', 'portal', 'admin')),
  created_at  timestamptz not null default now(),
  user_agent  text
);
create index if not exists sms_consents_user_idx on public.sms_consents (user_id, created_at desc);
alter table public.sms_consents enable row level security;
drop policy if exists sms_consents_read on public.sms_consents;
-- people see their own record; Ashleigh sees everyone's. Rows are only written by the functions below.
create policy sms_consents_read on public.sms_consents for select to authenticated
  using (public.is_admin() or user_id = auth.uid());
grant select on public.sms_consents to authenticated;

-- at sign-up: record the box only if it was checked
create or replace function public.sms_consent_signup()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  if coalesce((m ->> 'sms_consent')::boolean, false) then
    insert into public.sms_consents (user_id, email, phone, granted, wording, version, source, user_agent)
    values (new.id, lower(new.email), nullif(trim(m ->> 'phone'), ''), true,
            left(m ->> 'sms_consent_text', 2000), left(m ->> 'sms_consent_version', 60), 'signup', left(m ->> 'user_agent', 300));
  end if;
  return new;
exception when others then
  raise warning 'sms_consent_signup: %', sqlerrm;  -- never block a sign-up over this
  return new;
end $$;
revoke execute on function public.sms_consent_signup() from public, anon, authenticated;
drop trigger if exists on_auth_user_sms_consent on auth.users;
create trigger on_auth_user_sms_consent after insert on auth.users
  for each row execute function public.sms_consent_signup();

-- later: turn texts on or off from My details
create or replace function public.sms_consent_set(p_granted boolean, p_phone text, p_wording text, p_version text, p_user_agent text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  insert into public.sms_consents (user_id, email, phone, granted, wording, version, source, user_agent)
  values (auth.uid(), (select lower(email) from auth.users where id = auth.uid()), nullif(trim(p_phone), ''), p_granted,
          left(p_wording, 2000), left(p_version, 60), 'portal', left(p_user_agent, 300));
end $$;
revoke execute on function public.sms_consent_set(boolean, text, text, text, text) from public, anon;
grant execute on function public.sms_consent_set(boolean, text, text, text, text) to authenticated;

-- Ashleigh records an opt-out someone sent by text (they replied STOP to your phone)
create or replace function public.sms_consent_admin_optout(p_user uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not allowed'; end if;
  insert into public.sms_consents (user_id, email, phone, granted, wording, source)
  select p_user, lower(u.email), p.phone, false, 'Opted out by text (recorded by Orbyt)', 'admin'
    from auth.users u left join public.profiles p on p.id = u.id where u.id = p_user;
end $$;
revoke execute on function public.sms_consent_admin_optout(uuid) from public, anon;
grant execute on function public.sms_consent_admin_optout(uuid) to authenticated;

notify pgrst, 'reload schema';
-- Orbyt update 41: optional E&O insurance flag for closing partners
-- Partners can tick "We carry errors and omissions (E&O) insurance". It's self-reported and shows on their directory listing.
-- Not a requirement, and Orbyt doesn't verify it. Safe to run more than once.
alter table public.vendors add column if not exists eo_insurance boolean not null default false;
notify pgrst, 'reload schema';

-- Orbyt update 42: quote expiration dates
-- Vendors can set a date their quote is good until. Quotes without one say "Quote does not expire."
-- An agent can't pick a quote after it expires (Ashleigh can). Only the vendor (or Ashleigh) can change the date.
-- Safe to run more than once.

alter table public.bids add column if not exists expires_on date;

create or replace function public.bids_expiry_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or pg_trigger_depth() > 1 or public.is_admin() then return new; end if;
  if new.expires_on is distinct from old.expires_on and not coalesce(old.vendor_id = public.my_vendor_id(), false) then
    raise exception 'Only the vendor can change when their quote expires.';
  end if;
  if new.status = 'chosen' and old.status is distinct from 'chosen' and old.expires_on is not null
     and old.expires_on < (now() at time zone 'America/Los_Angeles')::date then
    raise exception 'This quote expired on %. Ask the vendor for an updated quote.', to_char(old.expires_on, 'Mon DD, YYYY');
  end if;
  return new;
end $$;
revoke execute on function public.bids_expiry_guard() from public, anon, authenticated;
drop trigger if exists bids_expiry_guard on public.bids;
create trigger bids_expiry_guard before update on public.bids
  for each row execute function public.bids_expiry_guard();

-- the client quotes page shows each quote's expiration too
create or replace function public.client_quotes(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'address', p.address, 'agent', p.agent_name, 'agent_email', p.agent_email, 'agent_phone', p.agent_phone,
    'target_date', p.target_date, 'client_type', p.client_type,
    'services', coalesce((
      select jsonb_agg(jsonb_build_object('service', c, 'quotes', (
        select coalesce(jsonb_agg(jsonb_build_object(
                 'bid_id', b.id, 'vendor', coalesce(v.name, b.vendor_name), 'amount', b.amount, 'days', b.days, 'available_from', b.available_from, 'expires_on', b.expires_on,
                 'note', b.note, 'booked', b.status in ('chosen', 'selected'), 'quote_name', b.quote_name,
                 'overview', v.overview_pdf, 'overview_name', v.overview_pdf_name,
                 'rating', (select round(avg(r.rating)::numeric, 1) from public.reviews r where r.vendor_id = b.vendor_id and r.approved),
                 'review_count', (select count(*) from public.reviews r where r.vendor_id = b.vendor_id and r.approved))
               order by b.submitted_at), '[]'::jsonb)
          from public.bids b left join public.vendors v on v.id = b.vendor_id
         where b.project_id = p.id and b.category = c and b.amount is not null
           and b.status in ('submitted', 'changes', 'chosen', 'selected'))) order by c)
      from unnest(p.categories) as c), '[]'::jsonb))
    from public.client_links l join public.projects p on p.id = l.project_id
   where l.token = p_token and l.revoked_at is null and (l.expires_at is null or l.expires_at > now())
$$;
revoke execute on function public.client_quotes(text) from public;
grant execute on function public.client_quotes(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- Orbyt update 43: updated terms (Matt's v2): acceptance books the vendor, price changes as updated quotes
-- When an agent accepts a quote on an introduction made after the terms were posted, for a vendor on the updated terms
-- (accepted them, or from the effective date for everyone), the vendor is booked right away. Older jobs keep the confirm step.
-- The vendor gets a "Quote accepted" email. Accepted jobs can record price changes, with emails both ways.
-- Keep the dates in public.vendor_on_new_terms in sync with TERMS_UPDATE in the portal. Safe to run more than once.

alter table public.bids add column if not exists price_changed_at  timestamptz;
alter table public.bids add column if not exists price_change_note text;

create or replace function public.vendor_on_new_terms(p_vendor uuid, p_intro timestamptz, p_at timestamptz default now())
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((p_intro at time zone 'America/Los_Angeles')::date > date '2026-12-01', false)
     and ((p_at at time zone 'America/Los_Angeles')::date >= date '2026-12-31'
          or exists (select 1 from public.terms_acceptances t join public.vendors v on v.user_id = t.user_id
                      where v.id = p_vendor and t.version = 'vendor-terms-2026-12-01' and t.accepted_at <= p_at))
$$;
revoke execute on function public.vendor_on_new_terms(uuid, timestamptz, timestamptz) from public, anon, authenticated;

create or replace function public.bids_award()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'chosen' and old.status is distinct from 'chosen'
     and public.vendor_on_new_terms(new.vendor_id, coalesce(new.requested_at, new.introduced_at), now()) then
    new.status       := 'selected';
    new.chosen_at    := coalesce(new.chosen_at, now());
    new.confirmed_at := coalesce(new.confirmed_at, now());
  end if;
  return new;
end $$;
revoke execute on function public.bids_award() from public, anon, authenticated;
-- named to run after bids_guard and bids_expiry_guard, which check the agent's step first
drop trigger if exists bids_zaward on public.bids;
create trigger bids_zaward before update on public.bids
  for each row execute function public.bids_award();

create or replace function public.bids_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare
  p      public.projects%rowtype;
  v      public.vendors%rowtype;
  vname  text;
  cat    text := lower(new.category);
  place  text;
  team   text[];
begin
  select * into p from public.projects where id = new.project_id;
  if p.id is null then return new; end if;
  select * into v from public.vendors where id = new.vendor_id;
  vname := coalesce(v.name, new.vendor_name, 'A vendor');
  place := '<b>' || public.h(p.address) || '</b>';
  team  := public.project_recipients(p.id);

  -- a new introduction: the vendor gets a bid request
  if tg_op = 'INSERT' then
    if new.status = 'requested' and v.id is not null then
      perform public.orbyt_email(array[public.vendor_email(v.id)],
        'New bid request: ' || new.category || ' at ' || p.address, 'New bid request',
        public.ep('Hi ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || ', ' || public.h(p.agent_name) || ' needs ' || public.h(cat)
                  || ' at ' || place || case when p.target_date is not null then ', with a target date of ' || public.date_text(p.target_date) else '' end || '.')
        || case when coalesce(new.intro_note, '') <> '' then public.ep('A note from Ashleigh: &ldquo;' || public.h(new.intro_note) || '&rdquo;') else '' end
        || public.ep('Sign in to see the details and send your bid. A PDF or a clear photo of your quote works.'),
        'See the request', 'bid_request');
    elsif new.status = 'submitted' then
      perform public.orbyt_email(team, 'New ' || cat || ' bid for ' || p.address, 'A new bid is in',
        public.ep(public.h(vname) || ' sent a ' || public.h(cat) || ' bid for ' || place || ': ' || public.money_text(new.amount) || '.')
        || public.ep('Sign in to compare it with the others and add your pick to the team.'),
        'Compare bids', 'bid_in');
    end if;
    return new;
  end if;

  if new.status is distinct from old.status then
    if new.status = 'submitted' and old.status in ('requested', 'changes') then
      perform public.orbyt_email(team,
        case when old.status = 'changes' then 'Updated ' else 'New ' end || cat || ' bid for ' || p.address,
        case when old.status = 'changes' then 'An updated bid is in' else 'A new bid is in' end,
        public.ep(public.h(vname) || case when old.status = 'changes' then ' updated their ' else ' sent a ' end || public.h(cat) || ' bid for ' || place
                  || ': ' || public.money_text(new.amount) || case when new.available_from is not null then ', and they can start ' || public.date_text(new.available_from) else '' end || '.')
        || public.ep('Sign in to see their quote, compare it with the others and add your pick to the team.'),
        'Compare bids', 'bid_in');
    elsif new.status = 'changes' and v.id is not null then
      perform public.orbyt_email(array[public.vendor_email(v.id)], 'Changes requested on your ' || cat || ' bid', 'They asked for a change',
        public.ep('Hi ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || ', ' || public.h(coalesce(new.changes_by, p.agent_name)) || ' asked for a change to your ' || public.h(cat) || ' bid for ' || place || '.')
        || case when coalesce(new.change_note, '') <> '' then public.ep('&ldquo;' || public.h(new.change_note) || '&rdquo;') else '' end
        || public.ep('Sign in to send an updated bid.'),
        'Update my bid', 'changes');
    elsif new.status = 'chosen' and v.id is not null then
      perform public.orbyt_email(array[public.vendor_email(v.id)], 'You''re on the team for ' || p.address, 'You''re on the team',
        public.ep('Good news, ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || '. ' || public.h(p.agent_name) || ' picked you for the ' || public.h(cat) || ' at ' || place || '.')
        || public.ep('Sign in to confirm the job and propose a start date. Then reach out to ' || public.h(public.first_name(p.agent_name)) || ' to schedule, and share your agreement and payment details with the client directly.'),
        'Confirm the job', 'chosen');
    elsif new.status = 'passed' and old.status in ('submitted', 'changes') and v.id is not null then
      perform public.orbyt_email(array[public.vendor_email(v.id)], 'An update on your ' || cat || ' bid for ' || p.address, 'Thanks for bidding',
        public.ep('Hi ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || ', the client went with another vendor for the ' || public.h(cat) || ' at ' || place || ' this time.')
        || public.ep('Thanks for sending such a quick bid. I''ll keep introducing you to agents who need what you do.'),
        'See my requests', 'passed');
    elsif new.status = 'selected' and old.status in ('submitted', 'changes') and v.id is not null then
      -- updated terms: the agent accepting the quote books the vendor, with no confirm step
      perform public.orbyt_email(array[public.vendor_email(v.id)], 'Your quote for ' || p.address || ' was accepted', 'Quote accepted',
        public.ep('Good news, ' || public.h(public.first_name(coalesce(v.contact_name, v.name))) || '. ' || public.h(p.agent_name) || ' accepted your quote of '
                  || public.money_text(new.amount) || ' for the ' || public.h(cat) || ' at ' || place || ', so the job is yours.')
        || public.ep('Reach out to ' || public.h(public.first_name(p.agent_name)) || ' to schedule, and set up your agreement and any deposit or payment with the client directly. If you agree a price change, update your quote in the portal within 1 business day.'),
        'See the job', 'booked');
    elsif new.status = 'selected' then
      perform public.orbyt_email(team, vname || ' confirmed the ' || cat || ' at ' || p.address, 'Booked and confirmed',
        public.ep(public.h(vname) || ' confirmed the ' || public.h(cat) || ' at ' || place
                  || case when new.start_date is not null then ' and proposed starting ' || public.date_text(new.start_date) else '' end || '.')
        || case when coalesce(new.confirm_note, '') <> '' then public.ep('Their note: &ldquo;' || public.h(new.confirm_note) || '&rdquo;') else '' end
        || public.ep('They''ll reach out to schedule and send their agreement and payment details to your client.'),
        'See the project', 'confirmed');
    elsif new.status = 'declined' and old.status in ('chosen', 'selected') then
      perform public.orbyt_email(team || array[public.admin_email()], vname || ' can''t take the ' || cat || ' at ' || p.address, 'A vendor had to step back',
        public.ep(public.h(vname) || ' let us know they can''t do the ' || public.h(cat) || ' at ' || place
                  || case when coalesce(new.decline_reason, '') <> '' then ' (' || public.h(lower(new.decline_reason)) || ')' else '' end || '.')
        || public.ep('The other bids are open again, so you can pick someone else, or ask Ashleigh for another option.'),
        'See the project', 'stepped_back');
    end if;
  end if;

  -- a price change on a booked job (updated terms: reported as an updated quote)
  if new.status = 'selected' and new.price_changed_at is distinct from old.price_changed_at and new.price_changed_at is not null then
    perform public.orbyt_email(team || array[public.admin_email()], 'Updated price for the ' || cat || ' at ' || p.address, vname || ' updated their quote',
      public.ep(public.h(vname) || ' updated the price for the ' || public.h(cat) || ' at ' || place || ' from ' || public.money_text(old.amount) || ' to ' || public.money_text(new.amount) || '.')
      || case when coalesce(new.price_change_note, '') <> '' then public.ep('Their note: &ldquo;' || public.h(new.price_change_note) || '&rdquo;') else '' end,
      'See the project', 'price_change');
  elsif new.status = 'selected' and new.changes_at is distinct from old.changes_at and new.changes_at is not null and v.id is not null then
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'Please update your price for ' || p.address, 'Update your quote',
      public.ep(public.h(coalesce(new.changes_by, p.agent_name)) || ' says the price for the ' || public.h(cat) || ' at ' || place || ' changed.'
                || case when coalesce(new.change_note, '') <> '' then ' Their note: &ldquo;' || public.h(new.change_note) || '&rdquo;' else '' end)
      || public.ep('Please update your quote in the portal within 1 business day so the records match what you agreed.'),
      'Update my quote', 'price_change_request');
  end if;

  -- the vendor reported the job done and the final amount
  if new.final_reported_at is distinct from old.final_reported_at and new.final_reported_by = 'vendor' and new.final_reported_at is not null then
    perform public.orbyt_email(team, 'Confirm the final amount for ' || p.address, vname || ' finished the job',
      public.ep(public.h(vname) || ' marked the ' || public.h(cat) || ' at ' || place || ' complete, with a final invoice of ' || public.money_text(new.final_amount) || '.')
      || public.ep('Sign in to confirm the amount, and leave a quick review. It helps other agents pick great vendors.'),
      'Confirm and review', 'job_done');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt bid email skipped: %', sqlerrm;
  return new;
end $$;
drop trigger if exists bids_notify on public.bids;
create trigger bids_notify after insert or update on public.bids
  for each row execute function public.bids_notify();

notify pgrst, 'reload schema';

-- the person agreeing types their full name as their signature; it's saved with each acceptance
alter table public.terms_acceptances add column if not exists signer_name text;

create or replace function public.accept_terms(p_version text, p_user_agent text default null, p_details jsonb default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r text; em text; new_id uuid; vid uuid; d jsonb := coalesce(p_details, '{}'::jsonb); ln text;
begin
  select role, lower(email) into r, em from public.profiles where id = auth.uid();
  if r is null or r not in ('agent', 'vendor') then raise exception 'Only agents and vendors accept these terms'; end if;
  if p_version is null or p_version not like r || '-terms-%' then raise exception 'Those terms are not for this account'; end if;
  ln := nullif(trim(d ->> 'legal_name'), '');
  if p_details ? 'signer_name' and nullif(trim(d ->> 'signer_name'), '') is null then raise exception 'Type your full name to sign.'; end if;
  if r = 'vendor' and p_details is not null then
    if ln is null then raise exception 'You can only agree once the legal business name is filled in.'; end if;
    if coalesce((d ->> 'authority')::boolean, false) = false then raise exception 'You can only agree once you confirm you have authority for the business.'; end if;
    select id into vid from public.vendors where user_id = auth.uid();
    if vid is not null then
      insert into public.vendor_private (vendor_id) values (vid) on conflict do nothing;
      update public.vendor_private set
        legal_name    = ln,
        dba           = nullif(trim(d ->> 'dba'), ''),
        business_type = coalesce(nullif(trim(d ->> 'business_type'), ''), business_type),
        signer_title  = coalesce(nullif(trim(d ->> 'signer_title'), ''), signer_title)
      where vendor_id = vid;
    end if;
  end if;
  insert into public.terms_acceptances (user_id, email, role, version, source, ip, user_agent, on_behalf_of, signer_title, authority_confirmed, signer_name)
  values (auth.uid(), em, r, p_version, 'portal', public.request_ip(), left(p_user_agent, 300),
          case when r = 'vendor' then ln end,
          case when r = 'vendor' then nullif(trim(d ->> 'signer_title'), '') end,
          r = 'vendor' and coalesce((d ->> 'authority')::boolean, false),
          left(nullif(trim(d ->> 'signer_name'), ''), 200))
  returning id into new_id;
  return new_id;
end $$;
revoke execute on function public.accept_terms(text, text, jsonb) from public, anon;
grant execute on function public.accept_terms(text, text, jsonb) to authenticated;

-- ===== orbyt-update-44.sql =====
-- Orbyt update 44: service area regions, license expiration dates, signing for yourself or your company
-- 1. Service areas are now five regions. Every saved area (vendors, agents, projects, contacts, intros) is moved to its region.
--    Keep the word list in sync with AREA_WORDS in the portal.
-- 2. License expiration dates for vendors, closing partners and agents (and a DRE number for agents),
--    with a daily email 30 days before and on expiry, copied to Orbyt when one lapses.
-- 3. Signing up for yourself (for example, a loan officer at a larger lender) no longer needs authority for a company.
--    Anyone with a license on file but no expiration date (and agents with no DRE number) gets a one-time email asking for it.
-- Safe to run more than once.

-- 1. regions ---------------------------------------------------------------
create or replace function public.area_regions(t text) returns text[] language plpgsql immutable set search_path = '' as $$
declare x text := ' ' || lower(coalesce(t, '')) || ' '; w record; i int; found text[] := '{}';
  regions text[] := array['North County Coastal','North County Inland','Central San Diego','South County','East County'];
begin
  if trim(x) = '' then return '{}'; end if;
  if x ~ '(all of (san diego|sd)|county[- ]wide|countywide|anywhere in san diego|all san diego)' then return regions; end if;
  for w in select * from (values
    ('carmel valley / torrey highlands','North County Coastal'),
    ('rancho bernardo / poway / 4s','North County Inland'),
    ('rancho santa fe / fairbanks','North County Coastal'),
    ('clairemont / mission valley','Central San Diego'),
    ('solana beach / del mar','North County Coastal'),
    ('point loma / coronado','Central San Diego'),
    ('oceanside / carlsbad','North County Coastal'),
    ('north county coastal','North County Coastal'),
    ('coastal north county','North County Coastal'),
    ('encinitas / cardiff','North County Coastal'),
    ('inland north county','North County Inland'),
    ('north county inland','North County Inland'),
    ('university heights','Central San Diego'),
    ('central san diego','Central San Diego'),
    ('torrey highlands','North County Coastal'),
    ('rancho san diego','East County'),
    ('del mar heights','North County Coastal'),
    ('rancho santa fe','North County Coastal'),
    ('rancho bernardo','North County Inland'),
    ('university city','Central San Diego'),
    ('la jolla / utc','Central San Diego'),
    ('normal heights','Central San Diego'),
    ('mission valley','Central San Diego'),
    ('imperial beach','South County'),
    ('carmel valley','North County Coastal'),
    ('valley center','North County Inland'),
    ('scripps ranch','North County Inland'),
    ('pacific beach','Central San Diego'),
    ('mission beach','Central San Diego'),
    ('mission hills','Central San Diego'),
    ('spring valley','East County'),
    ('national city','South County'),
    ('torrey hills','North County Coastal'),
    ('inland north','North County Inland'),
    ('torrey pines','Central San Diego'),
    ('little italy','Central San Diego'),
    ('city heights','Central San Diego'),
    ('south county','South County'),
    ('penasquitos','North County Inland'),
    ('peñasquitos','North County Inland'),
    ('ocean beach','Central San Diego'),
    ('golden hill','Central San Diego'),
    ('kearny mesa','Central San Diego'),
    ('linda vista','Central San Diego'),
    ('tierrasanta','Central San Diego'),
    ('east county','East County'),
    ('lemon grove','East County'),
    ('chula vista','South County'),
    ('olivenhain','North County Coastal'),
    ('san marcos','North County Inland'),
    ('point loma','Central San Diego'),
    ('north park','Central San Diego'),
    ('south park','Central San Diego'),
    ('kensington','Central San Diego'),
    ('clairemont','Central San Diego'),
    ('san ysidro','South County'),
    ('oceanside','North County Coastal'),
    ('encinitas','North County Coastal'),
    ('fairbanks','North County Coastal'),
    ('escondido','North County Inland'),
    ('fallbrook','North County Inland'),
    ('hillcrest','Central San Diego'),
    ('south bay','South County'),
    ('carlsbad','North County Coastal'),
    ('leucadia','North County Coastal'),
    ('temecula','North County Inland'),
    ('la jolla','Central San Diego'),
    ('coronado','Central San Diego'),
    ('downtown','Central San Diego'),
    ('bay park','Central San Diego'),
    ('el cajon','East County'),
    ('lakeside','East County'),
    ('eastlake','South County'),
    ('cardiff','North County Coastal'),
    ('del mar','North County Coastal'),
    ('central','Central San Diego'),
    ('beaches','Central San Diego'),
    ('la mesa','East County'),
    ('solana','North County Coastal'),
    ('ramona','North County Inland'),
    ('santee','East County'),
    ('alpine','East County'),
    ('bonita','South County'),
    ('vista','North County Inland'),
    ('poway','North County Inland'),
    ('jamul','East County'),
    ('otay','South County'),
    ('utc','Central San Diego'),
    ('4s','North County Inland')
  ) as v(word, region) order by length(word) desc loop
    i := strpos(x, w.word);
    if i > 0 then
      if not (w.region = any(found)) then found := found || w.region; end if;
      x := overlay(x placing repeat(' ', length(w.word)) from i for length(w.word));
    end if;
  end loop;
  if cardinality(found) = 0 then return array[trim(t)]; end if;
  return array(select r from unnest(regions) r where r = any(found));
end $$;

create or replace function public.areas_to_regions(a text[]) returns text[] language sql immutable set search_path = '' as $$
  select coalesce(array(
    select r from (select r, min(ord) o from unnest(coalesce(a, '{}')) with ordinality as u(x, ord), unnest(public.area_regions(x)) r group by r) q
    order by array_position(array['North County Coastal','North County Inland','Central San Diego','South County','East County'], r) nulls last, o), '{}')
$$;

update public.vendors  set areas = public.areas_to_regions(areas) where areas is distinct from public.areas_to_regions(areas);
update public.profiles set areas = public.areas_to_regions(areas) where areas is distinct from public.areas_to_regions(areas);
update public.projects set area = (public.area_regions(area))[1] where area is not null and area <> '' and area is distinct from (public.area_regions(area))[1];
update public.contacts set area = (public.area_regions(area))[1] where area is not null and area <> '' and area is distinct from (public.area_regions(area))[1];
update public.intros   set area = (public.area_regions(area))[1] where area is not null and area <> '' and area is distinct from (public.area_regions(area))[1];

-- 2. license expiration -----------------------------------------------------
alter table public.vendors  add column if not exists license_expires date;
alter table public.profiles add column if not exists license_number  text;
alter table public.profiles add column if not exists license_expires date;

-- sign-up forms send these in the account details; copy them onto the new profile or vendor row
create or replace function public.license_from_signup() returns trigger language plpgsql security definer set search_path = '' as $$
declare m jsonb; uid uuid := (to_jsonb(new) ->> case when tg_table_name = 'profiles' then 'id' else 'user_id' end)::uuid;
begin
  if uid is null then return new; end if;
  select raw_user_meta_data into m from auth.users where id = uid;
  if m is null then return new; end if;
  if tg_table_name = 'profiles' and coalesce(m ->> 'role', '') <> 'agent' then return new; end if;
  if nullif(trim(m ->> 'license_number'), '') is not null and new.license_number is null then
    new.license_number := left(trim(m ->> 'license_number'), 80);
  end if;
  if coalesce(m ->> 'license_expires', '') ~ '^\d{4}-\d{2}-\d{2}$' and new.license_expires is null then
    new.license_expires := (m ->> 'license_expires')::date;
  end if;
  return new;
end $$;
drop trigger if exists license_from_signup on public.profiles;
create trigger license_from_signup before insert on public.profiles for each row execute function public.license_from_signup();
drop trigger if exists license_from_signup on public.vendors;
create trigger license_from_signup before insert on public.vendors for each row execute function public.license_from_signup();

create table if not exists public.license_reminders (
  subject_id uuid not null,
  kind       text not null,
  sent_at    timestamptz not null default now(),
  primary key (subject_id, kind)
);
alter table public.license_reminders enable row level security;
drop policy if exists license_reminders_admin on public.license_reminders;
create policy license_reminders_admin on public.license_reminders for select to authenticated using (public.is_admin());

create or replace function public.license_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare r record; sent integer := 0; d text;
begin
  for r in
    select 'vendor' as who, v.id, v.name, v.contact_name as person, public.vendor_email(v.id) as email, v.license_expires as exp
      from public.vendors v left join public.vendor_admin a on a.vendor_id = v.id
     where v.user_id is not null and v.license_expires is not null and coalesce(a.approved, false)
    union all
    select 'agent', p.id, p.full_name, p.full_name, p.email, p.license_expires
      from public.profiles p
     where p.role = 'agent' and p.status = 'active' and p.license_expires is not null
  loop
    d := to_char(r.exp, 'FMMonth FMDD, YYYY');
    if r.exp < current_date then
      if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'expired:' || r.exp) then
        perform public.orbyt_email(array[r.email], 'Your license date has passed', 'Is your license renewed?',
          public.ep('Hi ' || public.h(public.first_name(r.person)) || ', the license on file with Orbyt shows an expiration date of ' || d
            || '. If you''ve renewed, please add your new expiration date in My details so your account stays current.'),
          'Update my license', 'license_expired');
        perform public.orbyt_email(array[public.admin_email()], r.name || '''s license date has passed', 'License expired',
          public.ep('<b>' || public.h(r.name) || '</b> (' || r.who || ') has a license expiration date of ' || d || '. They''ve been asked to add their renewal.'),
          'Open the portal', 'license_expired');
        insert into public.license_reminders (subject_id, kind) values (r.id, 'expired:' || r.exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif r.exp <= current_date + 30 then
      if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'expiring:' || r.exp) then
        perform public.orbyt_email(array[r.email], 'Your license renews soon', 'License renewal coming up',
          public.ep('Hi ' || public.h(public.first_name(r.person)) || ', the license on file with Orbyt expires on ' || d
            || '. Once you renew, please add your new expiration date in My details.'),
          'Update my license', 'license_expiring');
        insert into public.license_reminders (subject_id, kind) values (r.id, 'expiring:' || r.exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    end if;
  end loop;
  -- one-time ask for a missing expiration date (the portal also shows a prompt until it's added)
  for r in
    select 'vendor' as who, v.id, v.contact_name as person, public.vendor_email(v.id) as email, v.license_number as num
      from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
     where v.user_id is not null and a.approved and nullif(trim(v.license_number), '') is not null and v.license_expires is null
    union all
    select 'agent', p.id, p.full_name, p.email, p.license_number
      from public.profiles p
     where p.role = 'agent' and p.status = 'active' and p.license_expires is null
  loop
    if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'missing') then
      perform public.orbyt_email(array[r.email], 'Add your license expiration date', 'One quick detail',
        public.ep('Hi ' || public.h(public.first_name(r.person)) || ', '
          || case when r.num is null then 'please add your DRE license number and its expiration date'
                  else 'your license number is on file with Orbyt, but not when it expires. Please add the expiration date' end
          || ' in the portal. It takes a few seconds, and I''ll send you a reminder 30 days before it''s due.'),
        'Add my license date', 'license_missing');
      insert into public.license_reminders (subject_id, kind) values (r.id, 'missing') on conflict do nothing;
      sent := sent + 1;
    end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.license_reminders_run() from public, anon, authenticated;
revoke execute on function public.license_from_signup() from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('orbyt-license-reminders', '25 16 * * *', 'select public.license_reminders_run()');
exception when others then
  raise warning 'Daily license reminders were not scheduled (%). In Supabase, turn on the pg_cron extension under Database, Extensions, then run this script again.', sqlerrm;
end $$;

-- 3. signing for yourself or your company ------------------------------------
alter table public.terms_acceptances add column if not exists signing_as text;

-- sign-up acceptances: record whether the person signed for themselves or for their company
create or replace function public.terms_signing_as() returns trigger language plpgsql security definer set search_path = '' as $$
declare m jsonb;
begin
  if new.source <> 'signup' or new.signing_as is not null then return new; end if;
  select raw_user_meta_data into m from auth.users where id = new.user_id;
  if m ->> 'signing_as' = 'self' then
    new.signing_as := 'self';
    new.authority_confirmed := false;
    new.on_behalf_of := coalesce(nullif(trim(m ->> 'full_name'), ''), new.on_behalf_of);
  elsif m ->> 'signing_as' = 'company' then
    new.signing_as := 'company';
  end if;
  return new;
end $$;
revoke execute on function public.terms_signing_as() from public, anon, authenticated;
drop trigger if exists terms_signing_as on public.terms_acceptances;
create trigger terms_signing_as before insert on public.terms_acceptances for each row execute function public.terms_signing_as();

create or replace function public.accept_terms(p_version text, p_user_agent text default null, p_details jsonb default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r text; em text; nm text; new_id uuid; vid uuid; d jsonb := coalesce(p_details, '{}'::jsonb); ln text; self boolean;
begin
  select role, lower(email), full_name into r, em, nm from public.profiles where id = auth.uid();
  if r is null or r not in ('agent', 'vendor') then raise exception 'Only agents and vendors accept these terms'; end if;
  if p_version is null or p_version not like r || '-terms-%' then raise exception 'Those terms are not for this account'; end if;
  ln := nullif(trim(d ->> 'legal_name'), '');
  self := d ->> 'signing_as' = 'self';
  if p_details ? 'signer_name' and nullif(trim(d ->> 'signer_name'), '') is null then raise exception 'Type your full name to sign.'; end if;
  if r = 'vendor' and p_details is not null then
    if ln is null then raise exception 'You can only agree once the company name is filled in.'; end if;
    if not self and coalesce((d ->> 'authority')::boolean, false) = false then raise exception 'You can only agree once you confirm you can sign for the company.'; end if;
    select id into vid from public.vendors where user_id = auth.uid();
    if vid is not null then
      insert into public.vendor_private (vendor_id) values (vid) on conflict do nothing;
      update public.vendor_private set
        legal_name    = ln,
        dba           = nullif(trim(d ->> 'dba'), ''),
        business_type = coalesce(nullif(trim(d ->> 'business_type'), ''), business_type),
        signer_title  = coalesce(nullif(trim(d ->> 'signer_title'), ''), signer_title)
      where vendor_id = vid;
    end if;
  end if;
  insert into public.terms_acceptances (user_id, email, role, version, source, ip, user_agent, on_behalf_of, signer_title, authority_confirmed, signer_name, signing_as)
  values (auth.uid(), em, r, p_version, 'portal', public.request_ip(), left(p_user_agent, 300),
          case when r = 'vendor' then case when self then coalesce(nullif(trim(d ->> 'signer_name'), ''), nm) else ln end end,
          case when r = 'vendor' then nullif(trim(d ->> 'signer_title'), '') end,
          r = 'vendor' and not self and coalesce((d ->> 'authority')::boolean, false),
          left(nullif(trim(d ->> 'signer_name'), ''), 200),
          case when r = 'vendor' then case when self then 'self' else 'company' end end)
  returning id into new_id;
  return new_id;
end $$;
revoke execute on function public.accept_terms(text, text, jsonb) from public, anon;
grant execute on function public.accept_terms(text, text, jsonb) to authenticated;

-- ===== orbyt-update-45.sql =====
-- Orbyt update 45: closing partners can accept their agreement again.
-- Updates 43 and 44 accidentally dropped the rule that lets a closing partner (a vendor account) accept the
-- Closing Partner Agreement, so signing failed with "Those terms are not for this account". Safe to run more than once.

create or replace function public.accept_terms(p_version text, p_user_agent text default null, p_details jsonb default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r text; em text; nm text; new_id uuid; vid uuid; d jsonb := coalesce(p_details, '{}'::jsonb); ln text; self boolean;
begin
  select role, lower(email), full_name into r, em, nm from public.profiles where id = auth.uid();
  if r is null or r not in ('agent', 'vendor') then raise exception 'Only agents and vendors accept these terms'; end if;
  if p_version is null or (p_version not like r || '-terms-%' and not (r = 'vendor' and p_version like 'partner-terms-%')) then raise exception 'Those terms are not for this account'; end if;
  ln := nullif(trim(d ->> 'legal_name'), '');
  self := d ->> 'signing_as' = 'self';
  if p_details ? 'signer_name' and nullif(trim(d ->> 'signer_name'), '') is null then raise exception 'Type your full name to sign.'; end if;
  if r = 'vendor' and p_details is not null then
    if ln is null then raise exception 'You can only agree once the company name is filled in.'; end if;
    if not self and coalesce((d ->> 'authority')::boolean, false) = false then raise exception 'You can only agree once you confirm you can sign for the company.'; end if;
    select id into vid from public.vendors where user_id = auth.uid();
    if vid is not null then
      insert into public.vendor_private (vendor_id) values (vid) on conflict do nothing;
      update public.vendor_private set
        legal_name    = ln,
        dba           = nullif(trim(d ->> 'dba'), ''),
        business_type = coalesce(nullif(trim(d ->> 'business_type'), ''), business_type),
        signer_title  = coalesce(nullif(trim(d ->> 'signer_title'), ''), signer_title)
      where vendor_id = vid;
    end if;
  end if;
  insert into public.terms_acceptances (user_id, email, role, version, source, ip, user_agent, on_behalf_of, signer_title, authority_confirmed, signer_name, signing_as)
  values (auth.uid(), em, r, p_version, 'portal', public.request_ip(), left(p_user_agent, 300),
          case when r = 'vendor' then case when self then coalesce(nullif(trim(d ->> 'signer_name'), ''), nm) else ln end end,
          case when r = 'vendor' then nullif(trim(d ->> 'signer_title'), '') end,
          r = 'vendor' and not self and coalesce((d ->> 'authority')::boolean, false),
          left(nullif(trim(d ->> 'signer_name'), ''), 200),
          case when r = 'vendor' then case when self then 'self' else 'company' end end)
  returning id into new_id;
  return new_id;
end $$;
revoke execute on function public.accept_terms(text, text, jsonb) from public, anon;
grant execute on function public.accept_terms(text, text, jsonb) to authenticated;

-- ===== orbyt-update-46.sql =====
-- Orbyt update 46: clients can mark their pick on the private quotes page
-- One pick per service (or "not sure yet"), with an optional note. A pick doesn't book anything:
-- the agent still accepts the quote. The agent gets an email and sees the pick in the project.
-- Safe to run more than once.

create table if not exists public.client_picks (
  project_id  uuid not null references public.projects (id) on delete cascade,
  category    text not null,
  bid_id      uuid references public.bids (id) on delete set null,
  status      text not null default 'pick' check (status in ('pick', 'unsure')),
  note        text,
  updated_at  timestamptz not null default now(),
  primary key (project_id, category)
);
alter table public.client_picks enable row level security;
drop policy if exists client_picks_read on public.client_picks;
create policy client_picks_read on public.client_picks for select to authenticated
  using (public.is_admin() or public.on_project(project_id));
grant select on public.client_picks to authenticated;

create or replace function public.client_pick(p_token text, p_service text, p_bid uuid, p_status text default 'pick', p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare p record; vname text; old record; nm text; st text := coalesce(nullif(p_status, ''), 'pick'); nt text := left(nullif(trim(p_note), ''), 600);
begin
  select pr.* into p from public.client_links l join public.projects pr on pr.id = l.project_id
   where l.token = p_token and l.revoked_at is null and (l.expires_at is null or l.expires_at > now());
  if p.id is null then raise exception 'This link isn''t active.'; end if;
  if not (p_service = any(p.categories)) then raise exception 'That service isn''t on this project.'; end if;
  if st not in ('pick', 'unsure') then raise exception 'Unknown choice.'; end if;
  if exists (select 1 from public.bids where project_id = p.id and category = p_service and status in ('chosen', 'selected')) then
    raise exception 'Your agent has already accepted a quote for %.', lower(p_service);
  end if;
  if st = 'pick' then
    select coalesce(v.name, b.vendor_name) into vname from public.bids b left join public.vendors v on v.id = b.vendor_id
     where b.id = p_bid and b.project_id = p.id and b.category = p_service and b.amount is not null and b.status in ('submitted', 'changes');
    if vname is null then raise exception 'That quote isn''t available.'; end if;
  else
    p_bid := null;
  end if;
  select * into old from public.client_picks where project_id = p.id and category = p_service;
  insert into public.client_picks (project_id, category, bid_id, status, note, updated_at)
  values (p.id, p_service, p_bid, st, nt, now())
  on conflict (project_id, category) do update set bid_id = excluded.bid_id, status = excluded.status, note = excluded.note, updated_at = now();
  -- tell the agent, unless nothing changed
  if old.project_id is null or old.bid_id is distinct from p_bid or old.status is distinct from st or old.note is distinct from nt then
    select nullif(trim(client_name), '') into nm from public.project_private where project_id = p.id;
    if p.agent_email is not null then
      perform public.orbyt_email(array[p.agent_email],
        coalesce(public.first_name(nm), 'Your client') || case when st = 'pick' then ' picked ' || vname || ' for ' || lower(p_service) else ' isn''t sure yet about ' || lower(p_service) end,
        case when st = 'pick' then 'Your client made a pick' else 'Your client has a question' end,
        public.ep(public.h(coalesce(nm, 'Your client')) || case when st = 'pick' then ' picked <b>' || public.h(vname) || '</b> for ' || public.h(lower(p_service)) else ' isn''t sure yet about ' || public.h(lower(p_service)) end
          || ' at ' || public.h(p.address) || '.')
        || case when nt is not null then public.ep('"' || public.h(nt) || '"') else '' end
        || public.ep(case when st = 'pick' then 'When you''re ready, accept the quote in the portal to book it.' else 'You may want to check in with them.' end),
        'Open the project', 'client_pick');
    end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.client_pick(text, text, uuid, text, text) from public;
grant execute on function public.client_pick(text, text, uuid, text, text) to anon, authenticated;

-- the quotes page now includes each service's current pick
create or replace function public.client_quotes(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'address', p.address, 'agent', p.agent_name, 'agent_email', p.agent_email, 'agent_phone', p.agent_phone,
    'target_date', p.target_date, 'client_type', p.client_type,
    'services', coalesce((
      select jsonb_agg(jsonb_build_object('service', c,
        'pick', (select jsonb_build_object('bid_id', cp.bid_id, 'status', cp.status, 'note', cp.note, 'updated_at', cp.updated_at)
                   from public.client_picks cp where cp.project_id = p.id and cp.category = c),
        'quotes', (
        select coalesce(jsonb_agg(jsonb_build_object(
                 'bid_id', b.id, 'vendor', coalesce(v.name, b.vendor_name), 'amount', b.amount, 'days', b.days, 'available_from', b.available_from, 'expires_on', b.expires_on,
                 'note', b.note, 'booked', b.status in ('chosen', 'selected'), 'quote_name', b.quote_name,
                 'overview', v.overview_pdf, 'overview_name', v.overview_pdf_name,
                 'rating', (select round(avg(r.rating)::numeric, 1) from public.reviews r where r.vendor_id = b.vendor_id and r.approved),
                 'review_count', (select count(*) from public.reviews r where r.vendor_id = b.vendor_id and r.approved))
               order by b.submitted_at), '[]'::jsonb)
          from public.bids b left join public.vendors v on v.id = b.vendor_id
         where b.project_id = p.id and b.category = c and b.amount is not null
           and b.status in ('submitted', 'changes', 'chosen', 'selected'))) order by c)
      from unnest(p.categories) as c), '[]'::jsonb))
    from public.client_links l join public.projects p on p.id = l.project_id
   where l.token = p_token and l.revoked_at is null and (l.expires_at is null or l.expires_at > now())
$$;
revoke execute on function public.client_quotes(text) from public;
grant execute on function public.client_quotes(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== orbyt-update-47.sql =====
-- Orbyt update 47: automatic reference checks for vendors
-- When a vendor (not a closing partner) adds agent references with email addresses, each reference gets an email
-- asking for a quick, private reference, with a link to a 3-question form and an invitation to join Orbyt.
-- References added before this update aren't emailed automatically: use Email references on the vendor's card.
-- One reminder goes out after 3 days. Answers show on the vendor's card in the admin view, and Ashleigh gets an email.
-- Safe to run more than once.

create table if not exists public.vendor_references (
  id           uuid primary key default gen_random_uuid(),
  vendor_id    uuid not null references public.vendors (id) on delete cascade,
  name         text,
  email        text not null,
  token        text not null unique default (replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')),
  created_at   timestamptz not null default now(),
  sent_at      timestamptz,
  reminded_at  timestamptz,
  answered_at  timestamptz,
  worked       text,
  again        text check (again in ('yes', 'probably', 'no')),
  notes        text
);
create unique index if not exists vendor_references_vendor_email on public.vendor_references (vendor_id, lower(email));
alter table public.vendor_references enable row level security;
drop policy if exists vendor_references_admin on public.vendor_references;
create policy vendor_references_admin on public.vendor_references for select to authenticated using (public.is_admin());
grant select on public.vendor_references to authenticated;

-- the email to one reference (first ask or the reminder)
create or replace function public.vendor_reference_email(p_ref uuid, p_reminder boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.vendor_references%rowtype; v public.vendors%rowtype; base text; who text; co text;
begin
  select * into r from public.vendor_references where id = p_ref;
  select * into v from public.vendors where id = r.vendor_id;
  if r.id is null or v.id is null or r.answered_at is not null then return; end if;
  select rtrim(coalesce(value ->> 'portal_url', 'https://portal.orbytconnect.com'), '/') into base from public.settings where key = 'email';
  base := coalesce(base, 'https://portal.orbytconnect.com');
  co := public.h(v.name);
  who := case when nullif(trim(v.contact_name), '') is not null and lower(trim(v.contact_name)) <> lower(trim(v.name))
              then public.h(trim(v.contact_name)) || ' at ' || co else co end;
  perform public.orbyt_email_link(array[r.email],
    case when p_reminder then 'Following up: quick reference for ' || v.name || '?' else 'Quick reference for ' || v.name || '?' end,
    'Quick reference for ' || v.name,
    public.ep('Hi ' || public.h(coalesce(public.first_name(r.name), 'there')) || ',')
    || public.ep(case when p_reminder then 'Just following up in case this got buried. ' else '' end
         || who || ' listed you as a reference while applying to join Orbyt, a vetted network of home service vendors for San Diego agents. Would you share a quick reference? It''s three questions and takes about a minute.')
    || '<ol style="font-size:15px;line-height:1.6;color:#18314F;margin:0 0 12px;padding-left:20px">'
    || '<li>How have you worked with them, and on what kind of jobs?</li><li>Would you hire them again?</li><li>Anything else we should know, good or bad?</li></ol>'
    || public.ep('Your answers stay private and are only used to review their application.')
    || public.ep('<b>A little about Orbyt:</b> agents request quotes from vetted local vendors for whatever a listing or a buyer''s new home needs, all in one place. It''s free for agents. If you''d like to try it, you can <a href="' || public.h(base || '/join/agent') || '" style="color:#3F7266">join here</a>.')
    || public.ep('Thanks so much for your help,<br>Ashleigh Stumler<br>Founder, Orbyt'),
    'Share a reference', 'vendor_reference', base || '/?ref=' || r.token);
  if p_reminder then update public.vendor_references set reminded_at = now() where id = r.id;
  else update public.vendor_references set sent_at = now() where id = r.id; end if;
end $$;
revoke execute on function public.vendor_reference_email(uuid, boolean) from public, anon, authenticated;

-- read the references text ("Name · email · phone", one per line) and email any new reference
create or replace function public.vendor_references_sync(p_vendor uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare txt text; ln text; em text; nm text; rid uuid; n integer := 0; v public.vendors%rowtype; ok boolean;
begin
  select * into v from public.vendors where id = p_vendor;
  if v.id is null or v.kind = 'closing' then return 0; end if;
  select coalesce(a.approved, false) into ok from public.vendor_admin a where a.vendor_id = p_vendor;
  if coalesce(ok, false) then return 0; end if;
  select references_text into txt from public.vendor_private where vendor_id = p_vendor;
  for ln in select x from regexp_split_to_table(coalesce(txt, ''), E'[\\n;]+') as x loop
    for em in select lower(m[1]) from regexp_matches(ln, '([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})', 'g') as m loop
      if em = lower(coalesce(public.vendor_email(p_vendor), '')) then continue; end if;
      nm := nullif(trim(both ' ,·-:|()<>' from regexp_replace(regexp_replace(split_part(ln, em, 1), '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '', 'gi'), '[+()0-9 .-]{7,}', ' ', 'g')), '');
      if nm is null or length(nm) > 80 then nm := null; end if;
      insert into public.vendor_references (vendor_id, name, email) values (p_vendor, nm, em)
        on conflict (vendor_id, lower(email)) do nothing returning id into rid;
      if rid is not null then perform public.vendor_reference_email(rid, false); n := n + 1; rid := null; end if;
    end loop;
  end loop;
  return n;
end $$;
revoke execute on function public.vendor_references_sync(uuid) from public, anon, authenticated;

create or replace function public.vendor_references_trigger()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' or new.references_text is distinct from old.references_text then
    perform public.vendor_references_sync(new.vendor_id);
  end if;
  return new;
end $$;
revoke execute on function public.vendor_references_trigger() from public, anon, authenticated;
drop trigger if exists vendor_references_send on public.vendor_private;
create trigger vendor_references_send after insert or update of references_text on public.vendor_private
  for each row execute function public.vendor_references_trigger();

-- the reference form (no login)
create or replace function public.vendor_reference_get(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('vendor', v.name, 'contact', v.contact_name, 'services', v.services, 'name', r.name, 'done', r.answered_at is not null)
    from public.vendor_references r join public.vendors v on v.id = r.vendor_id
   where r.token = p_token and length(coalesce(p_token, '')) >= 32
$$;
revoke execute on function public.vendor_reference_get(text) from public;
grant execute on function public.vendor_reference_get(text) to anon, authenticated;

create or replace function public.vendor_reference_submit(p_token text, p_worked text, p_again text, p_notes text, p_name text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.vendor_references%rowtype; v public.vendors%rowtype;
begin
  select * into r from public.vendor_references where token = p_token and length(coalesce(p_token, '')) >= 32 for update;
  if r.id is null then raise exception 'This reference link isn''t active.'; end if;
  if r.answered_at is not null then raise exception 'Your reference is already in. Thank you!'; end if;
  if coalesce(trim(p_worked), '') = '' then raise exception 'Tell us a little about how you''ve worked with them.'; end if;
  if p_again not in ('yes', 'probably', 'no') then raise exception 'Choose whether you''d hire them again.'; end if;
  update public.vendor_references set worked = left(trim(p_worked), 2000), again = p_again, notes = left(nullif(trim(p_notes), ''), 2000),
         name = coalesce(nullif(trim(p_name), ''), name), answered_at = now()
   where id = r.id;
  select * into v from public.vendors where id = r.vendor_id;
  perform public.orbyt_email(array[public.admin_email()], 'Reference in for ' || v.name, 'A reference came in',
    public.ep('<b>' || public.h(coalesce(nullif(trim(p_name), ''), r.name, r.email)) || '</b> sent a reference for <b>' || public.h(v.name) || '</b>.')
    || public.ep('Would hire again: <b>' || case p_again when 'yes' then 'Yes' when 'probably' then 'Probably' else 'No' end || '</b>')
    || public.ep('"' || public.h(left(trim(p_worked), 600)) || '"')
    || case when nullif(trim(p_notes), '') is not null then public.ep('Anything else: "' || public.h(left(trim(p_notes), 600)) || '"') else '' end,
    'Open the vendor', 'vendor_reference_in');
end $$;
revoke execute on function public.vendor_reference_submit(text, text, text, text, text) from public;
grant execute on function public.vendor_reference_submit(text, text, text, text, text) to anon, authenticated;

-- one reminder after 3 days
create or replace function public.vendor_reference_reminders_run()
returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0;
begin
  for r in select x.id from public.vendor_references x left join public.vendor_admin a on a.vendor_id = x.vendor_id
            where x.answered_at is null and x.reminded_at is null and x.sent_at < now() - interval '3 days' and not coalesce(a.approved, false)
  loop
    perform public.vendor_reference_email(r.id, true); n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public.vendor_reference_reminders_run() from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('orbyt-reference-reminders', '35 17 * * *', 'select public.vendor_reference_reminders_run()');
exception when others then
  raise warning 'Reference reminders were not scheduled (%). Turn on pg_cron under Database, Extensions, then run this again.', sqlerrm;
end $$;

create or replace function public.vendor_references_sync_all(p_vendor uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer := 0; r record; txt text; ln text; em text; nm text;
begin
  select references_text into txt from public.vendor_private where vendor_id = p_vendor;
  for ln in select x from regexp_split_to_table(coalesce(txt, ''), E'[\\n;]+') as x loop
    for em in select lower(m[1]) from regexp_matches(ln, '([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})', 'g') as m loop
      nm := nullif(trim(both ' ,·-:|()<>' from regexp_replace(regexp_replace(split_part(ln, em, 1), '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '', 'gi'), '[+()0-9 .-]{7,}', ' ', 'g')), '');
      if nm is null or length(nm) > 80 then nm := null; end if;
      insert into public.vendor_references (vendor_id, name, email) values (p_vendor, nm, em) on conflict (vendor_id, lower(email)) do nothing;
    end loop;
  end loop;
  for r in select id from public.vendor_references where vendor_id = p_vendor and sent_at is null and answered_at is null loop
    perform public.vendor_reference_email(r.id, false); n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public.vendor_references_sync_all(uuid) from public, anon, authenticated;

-- admin: send (or resend the first ask to) a vendor's references now, for references added before this update
create or replace function public.vendor_references_send(p_vendor uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n integer;
begin
  if not public.is_admin() then raise exception 'Only Orbyt can do this.'; end if;
  n := public.vendor_references_sync_all(p_vendor);
  return n;
end $$;
notify pgrst, 'reload schema';
revoke execute on function public.vendor_references_send(uuid) from public, anon;
grant execute on function public.vendor_references_send(uuid) to authenticated;

-- ===== orbyt-update-48.sql =====
-- Orbyt update 48: the join link in reference emails reads portal.orbytconnect.com/join,
-- and Alex Freiburg's (Lucid Photos) three references get their requests now.
-- Safe to run more than once: a reference already emailed isn't emailed again.

create or replace function public.vendor_reference_email(p_ref uuid, p_reminder boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.vendor_references%rowtype; v public.vendors%rowtype; base text; who text; co text;
begin
  select * into r from public.vendor_references where id = p_ref;
  select * into v from public.vendors where id = r.vendor_id;
  if r.id is null or v.id is null or r.answered_at is not null then return; end if;
  select rtrim(coalesce(value ->> 'portal_url', 'https://portal.orbytconnect.com'), '/') into base from public.settings where key = 'email';
  base := coalesce(base, 'https://portal.orbytconnect.com');
  co := public.h(v.name);
  who := case when nullif(trim(v.contact_name), '') is not null and lower(trim(v.contact_name)) <> lower(trim(v.name))
              then public.h(trim(v.contact_name)) || ' at ' || co else co end;
  perform public.orbyt_email_link(array[r.email],
    case when p_reminder then 'Following up: quick reference for ' || v.name || '?' else 'Quick reference for ' || v.name || '?' end,
    'Quick reference for ' || v.name,
    public.ep('Hi ' || public.h(coalesce(public.first_name(r.name), 'there')) || ',')
    || public.ep(case when p_reminder then 'Just following up in case this got buried. ' else '' end
         || who || ' listed you as a reference while applying to join Orbyt, a vetted network of home service vendors for San Diego agents. Would you share a quick reference? It''s three questions and takes about a minute.')
    || '<ol style="font-size:15px;line-height:1.6;color:#18314F;margin:0 0 12px;padding-left:20px">'
    || '<li>How have you worked with them, and on what kind of jobs?</li><li>Would you hire them again?</li><li>Anything else we should know, good or bad?</li></ol>'
    || public.ep('Your answers stay private and are only used to review their application.')
    || public.ep('<b>A little about Orbyt:</b> agents request quotes from vetted local vendors for whatever a listing or a buyer''s new home needs, all in one place. It''s free for agents. If you''d like to try it, you can join here: <a href="https://portal.orbytconnect.com/join" style="color:#3F7266">portal.orbytconnect.com/join</a>')
    || public.ep('Thanks so much for your help,<br>Ashleigh Stumler<br>Founder, Orbyt'),
    'Share a reference', 'vendor_reference', base || '/?ref=' || r.token);
  if p_reminder then update public.vendor_references set reminded_at = now() where id = r.id;
  else update public.vendor_references set sent_at = now() where id = r.id; end if;
end $$;
revoke execute on function public.vendor_reference_email(uuid, boolean) from public, anon, authenticated;

do $$
declare vid uuid; r record; n int := 0;
begin
  select id into vid from public.vendors where name ilike 'Lucid Photos' order by created_at limit 1;
  if vid is null then raise exception 'Couldn''t find the vendor Lucid Photos.'; end if;
  insert into public.vendor_references (vendor_id, name, email) values
    (vid, 'Monique Motley', 'monique@moniquemotley.com'),
    (vid, 'Jerry Linney',   'jl@jerrylinney.com'),
    (vid, 'Scott Ryan',     'scottryan@compass.com')
  on conflict (vendor_id, lower(email)) do nothing;
  for r in select id from public.vendor_references
            where vendor_id = vid and sent_at is null and answered_at is null
              and lower(email) in ('monique@moniquemotley.com', 'jl@jerrylinney.com', 'scottryan@compass.com') loop
    perform public.vendor_reference_email(r.id, false); n := n + 1;
  end loop;
  raise notice 'Reference requests sent: %', n;
end $$;

-- ===== orbyt-update-49.sql =====
-- Orbyt update 49: closing partner insurance and licenses that don't expire
-- 1. Closing partners can upload a certificate of insurance (optional). They no longer get "upload your certificate"
--    reminders, only renewal reminders once one is on file.
-- 2. Vendors and closing partners can mark a license or certification that doesn't expire
--    (for example, an inspector's InterNACHI membership). Keen Eye Property Inspections is marked that way.
-- Safe to run more than once.

alter table public.vendors add column if not exists license_no_expiry boolean not null default false;

update public.vendors set license_no_expiry = true, license_expires = null
 where name ilike 'Keen Eye Property Inspections%';

create or replace function public.insurance_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare
  r        record;
  grp      text;
  trades   text;
  cur      jsonb;
  has_file boolean;
  verified boolean;
  exp      date;
  due      date;
  n_up     integer;
  last_up  timestamptz;
  ask      text;
  sent     integer := 0;
begin
  for r in
    select v.id, v.name, v.kind, v.services, v.contact_name, a.approved_at, a.insurance_verified_path, a.insurance_expires,
           a.insurance_note_at, coalesce(p.insurance, '{}'::jsonb) as insurance
      from public.vendors v
      join public.vendor_admin a on a.vendor_id = v.id and a.approved
      left join public.vendor_private p on p.vendor_id = v.id
      join public.profiles pr on pr.id = v.user_id and pr.status = 'active'
  loop
    grp := public.insurance_group(r.services);
    trades := lower(array_to_string(public.insurance_trades(r.services, grp), ', '));
    cur := r.insurance;
    has_file := coalesce(cur ->> 'path', '') <> ''
                and (r.insurance_note_at is null or r.insurance_note_at < coalesce((cur ->> 'uploadedAt')::timestamptz, '-infinity'));
    -- insurance is optional for closing partners: no upload reminders, only renewal ones once they've uploaded
    if r.kind = 'closing' and not has_file then continue; end if;
    verified := has_file and r.insurance_verified_path = cur ->> 'path';
    exp := case when verified then r.insurance_expires else nullif(cur ->> 'expires', '')::date end;
    due := (coalesce(r.approved_at, now()) + interval '30 days')::date;

    if not has_file then
      -- up to four nudges, a week apart, starting two days after approval
      select count(*), max(sent_at) into n_up, last_up from public.insurance_reminders where vendor_id = r.id and kind like 'upload:%';
      if n_up < 4 and coalesce(r.approved_at, now()) < now() - interval '2 days' and (last_up is null or last_up < now() - interval '6 days') then
        ask := case grp
          when 'high' then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured before I can send you introductions.'
          when 'mid'  then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured by '
                           || to_char(due, 'FMMonth FMDD') || '. Introductions keep coming until then.'
          else 'Orbyt needs a current certificate of your general liability insurance' || ' by ' || to_char(due, 'FMMonth FMDD') || '.' end;
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your Orbyt insurance certificate', 'Quick insurance step',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', ' || ask)
          || public.ep('Sign in to copy a ready-made email to your insurance agent. They can usually send the certificate the same day. Then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_upload');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'upload:' || (n_up + 1)) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif exp is not null and exp < current_date then
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id and kind = 'expired:' || exp) then
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your insurance certificate has expired', 'Time for a new certificate',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt expired on '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '.'
            || case when grp <> 'low' then ' New introductions are paused until the renewed certificate is in.' else '' end)
          || public.ep('Ask your insurance agent for the renewed certificate (sign in to copy a ready-made request), then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_expired');
        perform public.orbyt_email(array[public.admin_email()], r.name || '''s insurance expired', 'Insurance expired',
          public.ep('<b>' || public.h(r.name) || '</b>''s certificate of insurance expired on ' || to_char(exp, 'FMMonth FMDD, YYYY') || '. They''ve been asked to upload the renewal.'),
          'See their profile', 'admin_insurance');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expired:' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif verified and exp is not null and exp <= current_date + 30 then
      -- three heads-ups before it expires: about a month, 2 weeks and 1 week out
      ask := case when exp <= current_date + 7 then '7' when exp <= current_date + 14 then '14' else '30' end;
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id
                     and kind in ('expiring' || ask || ':' || exp, case when ask = '30' then 'expiring:' || exp end)) then
        perform public.orbyt_email(array[public.vendor_email(r.id)],
          case ask when '7' then 'Your insurance certificate expires in a week' when '14' then 'Your insurance certificate expires in 2 weeks' else 'Your insurance renews next month' end,
          'Insurance renewal coming up',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt is good through '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '. Once your policy renews, please upload the new certificate so introductions keep coming.')
          || case when ask <> '30' then public.ep('Ask your insurance agent for the renewed certificate now (sign in to copy a ready-made request), so there''s no gap.') else '' end,
          'Upload my certificate', 'insurance_expiring');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expiring' || ask || ':' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.insurance_reminders_run() from public, anon, authenticated;

-- the one-time "add your license date" ask skips licenses that don't expire
create or replace function public.license_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare r record; sent integer := 0; d text;
begin
  for r in
    select 'vendor' as who, v.id, v.name, v.contact_name as person, public.vendor_email(v.id) as email, v.license_expires as exp
      from public.vendors v left join public.vendor_admin a on a.vendor_id = v.id
     where v.user_id is not null and v.license_expires is not null and coalesce(a.approved, false)
    union all
    select 'agent', p.id, p.full_name, p.full_name, p.email, p.license_expires
      from public.profiles p
     where p.role = 'agent' and p.status = 'active' and p.license_expires is not null
  loop
    d := to_char(r.exp, 'FMMonth FMDD, YYYY');
    if r.exp < current_date then
      if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'expired:' || r.exp) then
        perform public.orbyt_email(array[r.email], 'Your license date has passed', 'Is your license renewed?',
          public.ep('Hi ' || public.h(public.first_name(r.person)) || ', the license on file with Orbyt shows an expiration date of ' || d
            || '. If you''ve renewed, please add your new expiration date in My details so your account stays current.'),
          'Update my license', 'license_expired');
        perform public.orbyt_email(array[public.admin_email()], r.name || '''s license date has passed', 'License expired',
          public.ep('<b>' || public.h(r.name) || '</b> (' || r.who || ') has a license expiration date of ' || d || '. They''ve been asked to add their renewal.'),
          'Open the portal', 'license_expired');
        insert into public.license_reminders (subject_id, kind) values (r.id, 'expired:' || r.exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif r.exp <= current_date + 30 then
      if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'expiring:' || r.exp) then
        perform public.orbyt_email(array[r.email], 'Your license renews soon', 'License renewal coming up',
          public.ep('Hi ' || public.h(public.first_name(r.person)) || ', the license on file with Orbyt expires on ' || d
            || '. Once you renew, please add your new expiration date in My details.'),
          'Update my license', 'license_expiring');
        insert into public.license_reminders (subject_id, kind) values (r.id, 'expiring:' || r.exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    end if;
  end loop;
  -- one-time ask for a missing expiration date (the portal also shows a prompt until it's added)
  for r in
    select 'vendor' as who, v.id, v.contact_name as person, public.vendor_email(v.id) as email, v.license_number as num
      from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
     where v.user_id is not null and a.approved and nullif(trim(v.license_number), '') is not null and v.license_expires is null and not v.license_no_expiry
    union all
    select 'agent', p.id, p.full_name, p.email, p.license_number
      from public.profiles p
     where p.role = 'agent' and p.status = 'active' and p.license_expires is null
  loop
    if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'missing') then
      perform public.orbyt_email(array[r.email], 'Add your license expiration date', 'One quick detail',
        public.ep('Hi ' || public.h(public.first_name(r.person)) || ', '
          || case when r.num is null then 'please add your DRE license number and its expiration date'
                  else 'your license number is on file with Orbyt, but not when it expires. Please add the expiration date' end
          || ' in the portal. It takes a few seconds, and I''ll send you a reminder 30 days before it''s due.'),
        'Add my license date', 'license_missing');
      insert into public.license_reminders (subject_id, kind) values (r.id, 'missing') on conflict do nothing;
      sent := sent + 1;
    end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.license_reminders_run() from public, anon, authenticated;

notify pgrst, 'reload schema';

-- ===== orbyt-update-50.sql =====
-- Orbyt update 50: faster vendor approvals
-- 1. Agent references are part of vendor sign-up again. At least one agent reference with an email is required (two is ideal).
--    Vendors who signed up without one see it in their reminders, with the other missing details.
-- 2. Reference requests wait until the vendor confirms their email, then go out right away.
-- 3. Reference emails have one-tap answers (Yes / Probably / No); the rest of the form is optional.
-- 4. Vendors can see whether each reference has answered (never what they said).
-- Safe to run more than once.

CREATE OR REPLACE FUNCTION public.vendor_setup_missing(p_vendor uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when v.kind = 'closing' then array_remove(array[
    case when cardinality(v.service_details) = 0 then 'specific services' end,
    case when length(trim(coalesce(v.license_number, ''))) < 3 then 'license number' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce((select (value ->> 'enabled')::boolean from public.settings where key = 'billing'), false)
          and not exists (select 1 from public.vendor_billing b where b.vendor_id = v.id and b.stripe_subscription_id is not null and coalesce(b.billing_status, '') <> 'canceled')
         then 'card on file' end], null)
  else array_remove(array[
    case when cardinality(v.service_details) = 0 then 'specific services' end,
    case when coalesce(v.years_in_business, '') = '' then 'years in business' end,
    case when coalesce(v.team_size, '') = '' then 'team size' end,
    case when coalesce(v.lead_time, '') = '' then 'typical lead time' end,
    case when coalesce(p.references_text, '') !~ '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' then 'at least one agent reference with their email' end,
    case when public.insurance_group(v.services) = 'high' and coalesce(p.insurance ->> 'path', '') = '' then 'certificate of insurance' end], null) end
  from public.vendors v left join public.vendor_private p on p.vendor_id = v.id
  where v.id = p_vendor
$function$;

create or replace function public.vendor_reference_email(p_ref uuid, p_reminder boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.vendor_references%rowtype; v public.vendors%rowtype; base text; who text; co text;
begin
  select * into r from public.vendor_references where id = p_ref;
  select * into v from public.vendors where id = r.vendor_id;
  if r.id is null or v.id is null or r.answered_at is not null then return; end if;
  select rtrim(coalesce(value ->> 'portal_url', 'https://portal.orbytconnect.com'), '/') into base from public.settings where key = 'email';
  base := coalesce(base, 'https://portal.orbytconnect.com');
  co := public.h(v.name);
  who := case when nullif(trim(v.contact_name), '') is not null and lower(trim(v.contact_name)) <> lower(trim(v.name))
              then public.h(trim(v.contact_name)) || ' at ' || co else co end;
  perform public.orbyt_email_link(array[r.email],
    case when p_reminder then 'Following up: quick reference for ' || v.name || '?' else 'Quick reference for ' || v.name || '?' end,
    'Quick reference for ' || v.name,
    public.ep('Hi ' || public.h(coalesce(public.first_name(r.name), 'there')) || ',')
    || public.ep(case when p_reminder then 'Just following up in case this got buried. ' else '' end
         || who || ' listed you as a reference while applying to join Orbyt, a vetted network of home service vendors for San Diego agents. Would you share a quick reference? It''s three questions and takes about a minute.')
    || '<ol style="font-size:15px;line-height:1.6;color:#18314F;margin:0 0 12px;padding-left:20px">'
    || '<li>How have you worked with them, and on what kind of jobs?</li><li>Would you hire them again?</li><li>Anything else we should know, good or bad?</li></ol>'
    || public.ep('<b>Short on time?</b> Tap one to answer the most important question, and add more if you like:')
    || '<p style="margin:0 0 14px">'
    || (select string_agg('<a href="' || public.h(base || '/?ref=' || r.token || '&again=' || k) || '" style="display:inline-block;margin:0 8px 8px 0;padding:9px 16px;border:1px solid #18314F;border-radius:999px;color:#18314F;text-decoration:none;font-size:14px">' || l || '</a>', '' order by o)
          from (values (1, 'yes', 'Yes, I''d hire them again'), (2, 'probably', 'Probably'), (3, 'no', 'No')) as x(o, k, l))
    || '</p>'
    || public.ep('Your answers stay private and are only used to review their application.')
    || public.ep('<b>A little about Orbyt:</b> agents request quotes from vetted local vendors for whatever a listing or a buyer''s new home needs, all in one place. It''s free for agents. If you''d like to try it, you can join here: <a href="https://portal.orbytconnect.com/join" style="color:#3F7266">portal.orbytconnect.com/join</a>')
    || public.ep('Thanks so much for your help,<br>Ashleigh Stumler<br>Founder, Orbyt'),
    'Share a reference', 'vendor_reference', base || '/?ref=' || r.token);
  if p_reminder then update public.vendor_references set reminded_at = now() where id = r.id;
  else update public.vendor_references set sent_at = now() where id = r.id; end if;
end $$;
revoke execute on function public.vendor_reference_email(uuid, boolean) from public, anon, authenticated;

create or replace function public.vendor_references_sync(p_vendor uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare txt text; ln text; em text; nm text; rid uuid; n integer := 0; v public.vendors%rowtype; ok boolean;
begin
  select * into v from public.vendors where id = p_vendor;
  if v.id is null or v.kind = 'closing' then return 0; end if;
  select coalesce(a.approved, false) into ok from public.vendor_admin a where a.vendor_id = p_vendor;
  if coalesce(ok, false) then return 0; end if;
  -- wait until the vendor has confirmed their email, so a fake sign-up can't email agents
  if v.user_id is not null and not exists (select 1 from auth.users u where u.id = v.user_id and u.email_confirmed_at is not null) then return 0; end if;
  select references_text into txt from public.vendor_private where vendor_id = p_vendor;
  for ln in select x from regexp_split_to_table(coalesce(txt, ''), E'[\\n;]+') as x loop
    for em in select lower(m[1]) from regexp_matches(ln, '([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})', 'g') as m loop
      if em = lower(coalesce(public.vendor_email(p_vendor), '')) then continue; end if;
      nm := nullif(trim(both ' ,·-:|()<>' from regexp_replace(regexp_replace(split_part(ln, em, 1), '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '', 'gi'), '[+()0-9 .-]{7,}', ' ', 'g')), '');
      if nm is null or length(nm) > 80 then nm := null; end if;
      insert into public.vendor_references (vendor_id, name, email) values (p_vendor, nm, em)
        on conflict (vendor_id, lower(email)) do nothing returning id into rid;
      if rid is not null then perform public.vendor_reference_email(rid, false); n := n + 1; rid := null; end if;
    end loop;
  end loop;
  return n;
end $$;
revoke execute on function public.vendor_references_sync(uuid) from public, anon, authenticated;

-- when a vendor confirms their email, send any reference requests that were waiting
create or replace function public.vendor_references_on_confirm() returns trigger language plpgsql security definer set search_path = '' as $$
declare vid uuid;
begin
  if new.email_confirmed_at is not null and old.email_confirmed_at is null then
    for vid in select id from public.vendors where user_id = new.id loop
      perform public.vendor_references_sync(vid);
    end loop;
  end if;
  return new;
exception when others then
  raise warning 'reference requests on confirm: %', sqlerrm;
  return new;
end $$;
revoke execute on function public.vendor_references_on_confirm() from public, anon, authenticated;
drop trigger if exists vendor_references_on_confirm on auth.users;
create trigger vendor_references_on_confirm after update of email_confirmed_at on auth.users
  for each row execute function public.vendor_references_on_confirm();

create or replace function public.vendor_reference_submit(p_token text, p_worked text, p_again text, p_notes text, p_name text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.vendor_references%rowtype; v public.vendors%rowtype;
begin
  select * into r from public.vendor_references where token = p_token and length(coalesce(p_token, '')) >= 32 for update;
  if r.id is null then raise exception 'This reference link isn''t active.'; end if;
  if r.answered_at is not null then raise exception 'Your reference is already in. Thank you!'; end if;
  if p_again not in ('yes', 'probably', 'no') then raise exception 'Choose whether you''d hire them again.'; end if;
  update public.vendor_references set worked = left(nullif(trim(p_worked), ''), 2000), again = p_again, notes = left(nullif(trim(p_notes), ''), 2000),
         name = coalesce(nullif(trim(p_name), ''), name), answered_at = now()
   where id = r.id;
  select * into v from public.vendors where id = r.vendor_id;
  perform public.orbyt_email(array[public.admin_email()], 'Reference in for ' || v.name, 'A reference came in',
    public.ep('<b>' || public.h(coalesce(nullif(trim(p_name), ''), r.name, r.email)) || '</b> sent a reference for <b>' || public.h(v.name) || '</b>.')
    || public.ep('Would hire again: <b>' || case p_again when 'yes' then 'Yes' when 'probably' then 'Probably' else 'No' end || '</b>')
    || case when nullif(trim(p_worked), '') is not null then public.ep('"' || public.h(left(trim(p_worked), 600)) || '"') else '' end
    || case when nullif(trim(p_notes), '') is not null then public.ep('Anything else: "' || public.h(left(trim(p_notes), 600)) || '"') else '' end,
    'Open the vendor', 'vendor_reference_in');
end $$;
revoke execute on function public.vendor_reference_submit(text, text, text, text, text) from public;
grant execute on function public.vendor_reference_submit(text, text, text, text, text) to anon, authenticated;

-- a vendor sees whether each of their references has answered, but not the answers
create or replace function public.my_reference_status()
returns table (name text, email text, sent_at timestamptz, reminded_at timestamptz, answered boolean)
language sql stable security definer set search_path = '' as $$
  select r.name, r.email, r.sent_at, r.reminded_at, r.answered_at is not null
    from public.vendor_references r join public.vendors v on v.id = r.vendor_id
   where v.user_id = auth.uid()
   order by r.created_at
$$;
revoke execute on function public.my_reference_status() from public, anon;
grant execute on function public.my_reference_status() to authenticated;

notify pgrst, 'reload schema';

-- ===== orbyt-update-51.sql =====
-- Orbyt update 51: portal emails show "Ashleigh at Orbyt" as the sender instead of "Orbyt".
-- Same address (ashleigh@orbytconnect.com), so replies still come to you. Applies to every email the portal sends.
update public.settings
   set value = jsonb_set(value, '{from}', to_jsonb('Ashleigh at Orbyt <ashleigh@orbytconnect.com>'::text))
 where key = 'email';
select value ->> 'from' as sender from public.settings where key = 'email';

-- ===== orbyt-update-52.sql =====
-- Orbyt update 52: after sending a private reference, the agent can choose to leave a public review too.
-- The review goes into the usual review queue (as a "Past client" review) for Ashleigh to approve before it shows.
-- Safe to run more than once.

alter table public.vendor_references add column if not exists review_id uuid references public.reviews (id) on delete set null;

create or replace function public.vendor_reference_get(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('vendor', v.name, 'contact', v.contact_name, 'services', v.services, 'name', r.name,
                            'done', r.answered_at is not null, 'reviewed', r.review_id is not null)
    from public.vendor_references r join public.vendors v on v.id = r.vendor_id
   where r.token = p_token and length(coalesce(p_token, '')) >= 32
$$;
revoke execute on function public.vendor_reference_get(text) from public;
grant execute on function public.vendor_reference_get(text) to anon, authenticated;

create or replace function public.vendor_reference_review(p_token text, p_rating integer, p_comment text, p_name text, p_brokerage text, p_when text)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.vendor_references%rowtype; v public.vendors%rowtype; rid uuid;
begin
  select * into r from public.vendor_references where token = p_token and length(coalesce(p_token, '')) >= 32 for update;
  if r.id is null then raise exception 'This link isn''t active.'; end if;
  if r.answered_at is null then raise exception 'Send your reference first.'; end if;
  if r.review_id is not null then raise exception 'Your review is already in. Thank you!'; end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Pick a star rating from 1 to 5.'; end if;
  if coalesce(trim(p_comment), '') = '' then raise exception 'Add a few words about the work.'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Add your name.'; end if;
  if coalesce(trim(p_brokerage), '') = '' then raise exception 'Add your brokerage.'; end if;
  insert into public.reviews (vendor_id, agent_name, rating, comment, approved, source, reviewer_email, reviewer_brokerage, work_when)
  values (r.vendor_id, left(trim(p_name), 120), p_rating, left(trim(p_comment), 2000), false, 'past_client',
          r.email, left(trim(p_brokerage), 160), nullif(left(trim(coalesce(p_when, '')), 40), ''))
  returning id into rid;
  update public.vendor_references set review_id = rid where id = r.id;
  select * into v from public.vendors where id = r.vendor_id;
  perform public.orbyt_email(array[public.admin_email()],
    'New review to approve: ' || v.name, 'A reference also left a public review',
    public.ep('<b>' || public.h(trim(p_name)) || '</b> (' || public.h(trim(p_brokerage)) || ', ' || public.h(r.email) || ') gave '
      || public.h(v.name) || ' ' || p_rating || case when p_rating = 1 then ' star' else ' stars' end || '.')
    || public.ep('<i>' || public.h(left(trim(p_comment), 600)) || '</i>')
    || public.ep('Approve it from your dashboard and it shows on their profile.'),
    'Review it', 'admin_review');
end $$;
revoke execute on function public.vendor_reference_review(text, integer, text, text, text, text) from public;
grant execute on function public.vendor_reference_review(text, integer, text, text, text, text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== orbyt-update-53.sql =====
-- Orbyt update 53: quicker reviews with tap-to-pick tags (like "On time" or "Great communication")
-- Picking tags is enough; the written review becomes optional. Tags show on the vendor's profile.
-- Keep the tag list in sync with REVIEW_TAGS in the portal. Safe to run more than once.

alter table public.reviews add column if not exists tags text[] not null default '{}';

create or replace function public.review_tags_clean(p text[]) returns text[] language sql immutable set search_path = '' as $$
  select coalesce(array(select distinct t from unnest(coalesce(p, '{}')) t where t = any(array['On time','Great communication','Quality work','Fair price','Easy to schedule','Clean and respectful','Listing-ready results','Client loved it','Went above and beyond','Late or missed time','Hard to reach','Quality issues','Over budget','Left a mess']) order by t), '{}')
$$;

drop function if exists public.review_request_submit(text, integer, text, text, text, text, jsonb, boolean);
CREATE OR REPLACE FUNCTION public.review_request_submit(p_token text, p_rating integer, p_comment text, p_name text, p_brokerage text, p_when text, p_scores jsonb DEFAULT NULL::jsonb, p_again boolean DEFAULT NULL::boolean, p_tags text[] DEFAULT NULL::text[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare q public.review_requests%rowtype; v public.vendors%rowtype; rid uuid;
begin
  select * into q from public.review_requests where token = p_token and length(coalesce(p_token, '')) >= 32 for update;
  if q.id is null then raise exception 'This review link isn''t active.'; end if;
  if q.completed_at is not null then raise exception 'This review has already been sent. Thank you!'; end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Pick a star rating from 1 to 5.'; end if;
  if coalesce(trim(p_comment), '') = '' and cardinality(public.review_tags_clean(p_tags)) = 0 then raise exception 'Pick what stood out, or add a few words about the work.'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Add your name.'; end if;
  if coalesce(trim(p_brokerage), '') = '' then raise exception 'Add your brokerage.'; end if;
  insert into public.reviews (vendor_id, agent_name, rating, comment, approved, source, reviewer_email, reviewer_brokerage, work_when, scores, book_again, tags)
  values (q.vendor_id, left(trim(p_name), 120), p_rating, left(nullif(trim(p_comment), ''), 2000), false, 'past_client',
          q.agent_email, left(trim(p_brokerage), 160), nullif(left(trim(coalesce(p_when, '')), 40), ''), public.review_scores_clean(p_scores), p_again, public.review_tags_clean(p_tags))
  returning id into rid;
  update public.review_requests set completed_at = now(), review_id = rid, submit_ip = public.request_ip() where id = q.id;
  select * into v from public.vendors where id = q.vendor_id;
  perform public.orbyt_email(array[public.admin_email()],
    'New review to approve: ' || v.name, 'A past client reviewed ' || v.name,
    public.ep('<b>' || public.h(trim(p_name)) || '</b> (' || public.h(trim(p_brokerage)) || ', ' || public.h(q.agent_email) || ') gave '
      || public.h(v.name) || ' ' || p_rating || case when p_rating = 1 then ' star' else ' stars' end
      || case when p_again is not null then case when p_again then ', and would hire them again' else ', and would not hire them again' end else '' end
      || case when coalesce(trim(p_when), '') <> '' then ' for work in ' || public.h(trim(p_when)) else '' end || '.')
    || case when cardinality(public.review_tags_clean(p_tags)) > 0 then public.ep('Tags: ' || public.h(array_to_string(public.review_tags_clean(p_tags), ', '))) else '' end
    || case when nullif(trim(p_comment), '') is not null then public.ep('<i>' || public.h(left(trim(p_comment), 600)) || '</i>') else '' end
    || public.ep('Check that it''s a real agent, then approve it from your dashboard. Honest critical reviews get approved too.'),
    'Review it', 'admin_review');
end $function$;
revoke execute on function public.review_request_submit(text, integer, text, text, text, text, jsonb, boolean, text[]) from public;
grant execute on function public.review_request_submit(text, integer, text, text, text, text, jsonb, boolean, text[]) to anon, authenticated;

drop function if exists public.vendor_reference_review(text, integer, text, text, text, text);
create or replace function public.vendor_reference_review(p_token text, p_rating integer, p_comment text, p_name text, p_brokerage text, p_when text, p_tags text[] default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.vendor_references%rowtype; v public.vendors%rowtype; rid uuid;
begin
  select * into r from public.vendor_references where token = p_token and length(coalesce(p_token, '')) >= 32 for update;
  if r.id is null then raise exception 'This link isn''t active.'; end if;
  if r.answered_at is null then raise exception 'Send your reference first.'; end if;
  if r.review_id is not null then raise exception 'Your review is already in. Thank you!'; end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Pick a star rating from 1 to 5.'; end if;
  if coalesce(trim(p_comment), '') = '' and cardinality(public.review_tags_clean(p_tags)) = 0 then raise exception 'Pick what stood out, or add a few words about the work.'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Add your name.'; end if;
  if coalesce(trim(p_brokerage), '') = '' then raise exception 'Add your brokerage.'; end if;
  insert into public.reviews (vendor_id, agent_name, rating, comment, approved, source, reviewer_email, reviewer_brokerage, work_when, tags)
  values (r.vendor_id, left(trim(p_name), 120), p_rating, left(nullif(trim(p_comment), ''), 2000), false, 'past_client',
          r.email, left(trim(p_brokerage), 160), nullif(left(trim(coalesce(p_when, '')), 40), ''), public.review_tags_clean(p_tags))
  returning id into rid;
  update public.vendor_references set review_id = rid where id = r.id;
  select * into v from public.vendors where id = r.vendor_id;
  perform public.orbyt_email(array[public.admin_email()],
    'New review to approve: ' || v.name, 'A reference also left a public review',
    public.ep('<b>' || public.h(trim(p_name)) || '</b> (' || public.h(trim(p_brokerage)) || ', ' || public.h(r.email) || ') gave '
      || public.h(v.name) || ' ' || p_rating || case when p_rating = 1 then ' star' else ' stars' end || '.')
    || case when cardinality(public.review_tags_clean(p_tags)) > 0 then public.ep('Tags: ' || public.h(array_to_string(public.review_tags_clean(p_tags), ', '))) else '' end
    || case when nullif(trim(p_comment), '') is not null then public.ep('<i>' || public.h(left(trim(p_comment), 600)) || '</i>') else '' end
    || public.ep('Approve it from your dashboard and it shows on their profile.'),
    'Review it', 'admin_review');
end $$;
revoke execute on function public.vendor_reference_review(text, integer, text, text, text, text, text[]) from public;
grant execute on function public.vendor_reference_review(text, integer, text, text, text, text, text[]) to anon, authenticated;

-- agents' own reviews from the portal: keep only known tags
create or replace function public.reviews_tags_guard() returns trigger language plpgsql set search_path = '' as $$
begin new.tags := public.review_tags_clean(new.tags); return new; end $$;
drop trigger if exists reviews_tags_guard on public.reviews;
create trigger reviews_tags_guard before insert or update of tags on public.reviews for each row execute function public.reviews_tags_guard();

notify pgrst, 'reload schema';

-- ===== orbyt-update-54.sql =====
-- Orbyt update 54: nudge vendors when their agent references haven't answered
-- Two days after the reminder to references, if none have answered, the vendor gets one email asking them to text
-- their references, with a message they can copy. Ashleigh can also send it any time from the vendor's card.
-- Safe to run more than once.

alter table public.vendor_private add column if not exists refs_nudged_at timestamptz;

create or replace function public.vendor_refs_nudge_email(p_vendor uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype; names text; first text; base text; who text;
begin
  select * into v from public.vendors where id = p_vendor;
  if v.id is null then return; end if;
  select string_agg(coalesce(nullif(trim(name), ''), email), ', ' order by created_at), min(coalesce(public.first_name(name), 'there'))
    into names, first from public.vendor_references where vendor_id = p_vendor and answered_at is null and sent_at is not null;
  if names is null then return; end if;
  select rtrim(coalesce(value ->> 'portal_url', 'https://portal.orbytconnect.com'), '/') into base from public.settings where key = 'email';
  who := coalesce(public.first_name(v.contact_name), 'there');
  perform public.orbyt_email(array[public.vendor_email(p_vendor)],
    'Quick favor: a nudge for your references', 'Your references haven''t replied yet',
    public.ep('Hi ' || public.h(who) || ', I emailed your agent references a few days ago and haven''t heard back from <b>' || public.h(names)
      || '</b> yet. Their reply is the last step before I can approve ' || public.h(v.name) || '.')
    || public.ep('A quick text from you usually does it. Something like:')
    || '<p style="margin:0 0 14px;padding:12px 14px;background:#F6F3EC;border-radius:10px;font-size:15px;line-height:1.5;color:#18314F">'
    || 'Hi ' || public.h(first) || ', I listed you as a reference for Orbyt, a vetted vendor network for San Diego agents. Could you look for an email from Ashleigh at Orbyt? It takes about a minute. Thank you!</p>'
    || public.ep('If someone isn''t likely to reply, you can add another agent you''ve worked with in your Orbyt profile, and I''ll email them right away.'),
    'Open my profile', 'vendor_refs_nudge');
  update public.vendor_private set refs_nudged_at = now() where vendor_id = p_vendor;
end $$;
revoke execute on function public.vendor_refs_nudge_email(uuid) from public, anon, authenticated;

-- admin: send the nudge now
create or replace function public.vendor_refs_nudge(p_vendor uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Only Orbyt can do this.'; end if;
  perform public.vendor_refs_nudge_email(p_vendor);
end $$;
revoke execute on function public.vendor_refs_nudge(uuid) from public, anon;
grant execute on function public.vendor_refs_nudge(uuid) to authenticated;

create or replace function public.vendor_reference_reminders_run()
returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0;
begin
  for r in select x.id from public.vendor_references x left join public.vendor_admin a on a.vendor_id = x.vendor_id
            where x.answered_at is null and x.reminded_at is null and x.sent_at < now() - interval '3 days' and not coalesce(a.approved, false)
  loop
    perform public.vendor_reference_email(r.id, true); n := n + 1;
  end loop;
  -- 2 days after the reminder, if nobody has answered, ask the vendor to give their references a nudge (once)
  for r in select x.vendor_id from public.vendor_references x
             join public.vendors v on v.id = x.vendor_id
             left join public.vendor_admin a on a.vendor_id = x.vendor_id
             left join public.vendor_private p on p.vendor_id = x.vendor_id
            where not coalesce(a.approved, false) and p.refs_nudged_at is null
            group by x.vendor_id
           having count(*) filter (where x.answered_at is not null) = 0
              and bool_and(x.reminded_at is not null and x.reminded_at < now() - interval '2 days')
  loop
    perform public.vendor_refs_nudge_email(r.vendor_id); n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public.vendor_reference_reminders_run() from public, anon, authenticated;

notify pgrst, 'reload schema';
-- Orbyt update 55: automatic certificate of insurance checks
-- When a certificate is uploaded, the portal asks a Netlify function (coi-check) to read it with Claude
-- and check it against the vendor's insurance group. The result shows on the vendor's card in Ashleigh's
-- admin view. Nothing is approved or sent to the vendor automatically; Ashleigh still clicks Verified.
-- The function proves itself with the same shared secret used for card payments and email tracking.

-- One row per vendor: the latest check. Only Ashleigh can read it (agents can see vendor_admin, so it isn't kept there).
create table if not exists public.coi_checks (
  vendor_id  uuid primary key references public.vendors (id) on delete cascade,
  path       text not null,
  result     jsonb not null default '{}'::jsonb,
  checked_at timestamptz not null default now()
);
alter table public.coi_checks enable row level security;
drop policy if exists coi_checks_admin on public.coi_checks;
create policy coi_checks_admin on public.coi_checks for select to authenticated using (public.is_admin());

-- What the checker needs to know about the vendor whose certificate is on file
create or replace function public.coi_ai_target(p_secret text, p_vendor uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare k text; v public.vendors%rowtype; p public.vendor_private%rowtype;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'billing_secret' limit 1;
  if k is null or p_secret is null or p_secret <> k then raise exception 'Not allowed'; end if;
  select * into v from public.vendors where id = p_vendor;
  if v.id is null then return null; end if;
  select * into p from public.vendor_private where vendor_id = p_vendor;
  if coalesce(p.insurance ->> 'path', '') = '' then return null; end if;
  return jsonb_build_object(
    'path', p.insurance ->> 'path',
    'business', v.name,
    'legal_name', p.legal_name,
    'dba', p.dba,
    'contact', v.contact_name,
    'partner', v.kind = 'closing',
    'group', public.insurance_group(v.services),
    'trades', to_jsonb(public.insurance_trades(v.services, public.insurance_group(v.services))),
    'expires_entered', p.insurance ->> 'expires');
end $$;
revoke execute on function public.coi_ai_target(text, uuid) from public;
grant execute on function public.coi_ai_target(text, uuid) to anon, authenticated;

-- Save a result, only for the certificate that's still on file
create or replace function public.coi_ai_save(p_secret text, p_vendor uuid, p_path text, p_result jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare k text; cur text;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'billing_secret' limit 1;
  if k is null or p_secret is null or p_secret <> k then raise exception 'Not allowed'; end if;
  select insurance ->> 'path' into cur from public.vendor_private where vendor_id = p_vendor;
  if cur is null or cur <> p_path then return 'stale'; end if;
  insert into public.coi_checks (vendor_id, path, result, checked_at) values (p_vendor, p_path, coalesce(p_result, '{}'::jsonb), now())
  on conflict (vendor_id) do update set path = excluded.path, result = excluded.result, checked_at = excluded.checked_at;
  return 'saved';
end $$;
revoke execute on function public.coi_ai_save(text, uuid, text, jsonb) from public;
grant execute on function public.coi_ai_save(text, uuid, text, jsonb) to anon, authenticated;
-- Orbyt update 56: let the portal read automatic certificate check results (Ashleigh only, by the policy in update 55)
grant select on public.coi_checks to authenticated;
-- Orbyt update 57: friendlier insurance note when coverage is fine and Orbyt just needs to be added
-- Ashleigh's "Something's not right" note now records whether it's a real fix or just adding Orbyt.
-- When it's only adding Orbyt, the email reads "One quick add to your insurance certificate" instead of "needs another look".
alter table public.vendor_admin add column if not exists insurance_note_kind text;

create or replace function public.insurance_check_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype;
begin
  select * into v from public.vendors where id = new.vendor_id;
  if new.insurance_note_at is distinct from old.insurance_note_at and coalesce(new.insurance_note, '') <> '' and new.insurance_note_kind = 'add' then
    -- coverage is fine; they just need Orbyt added to the certificate
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'One quick add to your insurance certificate', 'One quick add',
      public.ep('Hi ' || public.h(public.first_name(v.contact_name)) || ', thanks for sending your certificate of insurance.')
      || public.ep(public.h(new.insurance_note))
      || public.ep('Sign in to copy a ready-made request for your insurance agent, then upload the new certificate.'),
      'Upload the new certificate', 'insurance_fix');
  elsif new.insurance_note_at is distinct from old.insurance_note_at and coalesce(new.insurance_note, '') <> '' then
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'Your insurance certificate needs another look', 'One fix on your insurance',
      public.ep('Hi ' || public.h(public.first_name(v.contact_name)) || ', thanks for sending your certificate of insurance. It needs one change before I can mark it complete:')
      || public.ep('<i>' || public.h(new.insurance_note) || '</i>')
      || public.ep('Sign in to copy a ready-made request for your insurance agent, then upload the new certificate.'),
      'Upload a new certificate', 'insurance_fix');
  elsif new.insurance_verified_at is distinct from old.insurance_verified_at and new.insurance_verified_at is not null then
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'Your insurance is all set', 'Insurance confirmed',
      public.ep('Hi ' || public.h(public.first_name(v.contact_name)) || ', your certificate of insurance is confirmed'
        || case when new.insurance_expires is not null then ', good through ' || to_char(new.insurance_expires, 'FMMonth FMDD, YYYY') else '' end
        || '. I''ll remind you before it expires.'),
      'Go to Orbyt', 'insurance_ok');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt insurance email skipped: %', sqlerrm;
  return new;
end $$;

revoke execute on function public.insurance_check_notify() from public, anon, authenticated;
-- Orbyt update 58: designed welcome email for new members
-- When someone confirms their email, they get the welcome email for their side (vendor, closing partner or agent)
-- from Ashleigh at Orbyt, with their first name, a link to their portal tour, next steps and the referral box.
-- Each person gets it once. People who joined before this update don't get it (they got the holiday newsletter).

create table if not exists public.email_templates (
  key        text primary key,
  subject    text not null,
  html       text not null,
  updated_at timestamptz not null default now()
);
alter table public.email_templates enable row level security;
drop policy if exists email_templates_admin on public.email_templates;
create policy email_templates_admin on public.email_templates for select to authenticated using (public.is_admin());

create table if not exists public.welcome_sent (
  user_id uuid primary key,
  kind    text,
  sent_at timestamptz not null default now()
);
alter table public.welcome_sent enable row level security;
drop policy if exists welcome_sent_admin on public.welcome_sent;
create policy welcome_sent_admin on public.welcome_sent for select to authenticated using (public.is_admin());
grant select on public.welcome_sent to authenticated;

-- Everyone already on Orbyt counts as welcomed, so only new sign-ups get it
insert into public.welcome_sent (user_id, kind) select id, 'existing' from auth.users where email_confirmed_at is not null
on conflict (user_id) do nothing;

insert into public.email_templates (key, subject, html) values ('welcome_vendor', 'Welcome to Orbyt: your quick portal tour', $wel$<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><title>Welcome to Orbyt: your quick portal tour</title>
<link href="https://fonts.googleapis.com/css2?family=Jost:wght@300;400;500&display=swap" rel="stylesheet">
<style>body{margin:0;padding:0;background:#F6F4EA}a{color:#18314F}@media (max-width:620px){.wrap{width:100%!important}.pad{padding-left:22px!important;padding-right:22px!important}.col{display:block!important;width:100%!important;padding:0 0 14px!important}h1{font-size:27px!important}}</style></head>
<body style="margin:0;padding:0;background:#F6F4EA">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">Your next steps, plus a 2 minute tour of your portal.</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#F6F4EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" class="wrap" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:600px">
 <tr><td align="center" style="padding:6px 0 26px"><img src="https://portal.orbytconnect.com/email/orbyt-logo.png" width="170" alt="Orbyt" style="display:block;width:170px;height:auto;border:0"></td></tr>
 <tr><td style="background:#ffffff;border:1px solid #E3DFD0;border-radius:14px;overflow:hidden">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
   <tr><td class="pad" style="padding:38px 44px 8px">
     <p style="margin:0 0 12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F;font-weight:400">Welcome to Orbyt</p>
     <h1 style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:32px;line-height:1.18;font-weight:500;color:#18314F">You&#x27;re in. Here&#x27;s your portal in one short video</h1>
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Hi {{first_name}},</p>
     <p style="margin:0 0 24px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Thanks for joining Orbyt! This short video walks you through your portal, start to finish. It takes about 2 minutes.</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><a href="https://drive.google.com/file/d/1ZmorULJD2j91teDbvRLh6CFTi1UqKI76/view" style="display:block;text-decoration:none"><img src="https://portal.orbytconnect.com/email/email-tour-vendor.jpg" width="512" alt="Watch the vendor portal tour (about 2 minutes)" style="display:block;width:100%;max-width:512px;height:auto;border:0;border-radius:10px"></a></td></tr>
   <tr><td align="center" style="padding:24px 44px 34px"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://drive.google.com/file/d/1ZmorULJD2j91teDbvRLh6CFTi1UqKI76/view" style="display:inline-block;padding:14px 32px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Watch the tour &nbsp;&#9654;</a></td></tr></table>
     <p style="margin:10px 0 0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:13px;color:#2C4260;opacity:.8">About 2 minutes</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><div style="height:1px;background:#E3DFD0;line-height:1px;font-size:1px">&nbsp;</div></td></tr>
   <tr><td class="pad" style="padding:30px 44px 12px">
     <p style="margin:0 0 20px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Your next steps</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">1</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Finish getting approved</span><br>Add your services, business details, agent references and insurance. Your checklist shows what&#x27;s left.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">2</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Build out your profile</span><br>Upload your marketing materials and invite up to 10 agents you&#x27;ve worked with to review you.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">3</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Send your first quote</span><br>When a request comes in, you&#x27;ll see the home, the agent&#x27;s notes and Orbyt&#x27;s fee before you send.</td></tr></table></td></tr></table></td></tr>
   <tr><td style="padding:6px 0 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#18314F"><tr><td class="pad" style="padding:30px 44px">
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#CAAC4B">Get Orbyt on your phone</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:20px;line-height:1.35;font-weight:500;color:#ffffff">Add it to your home screen and turn on notifications, so new quote requests reach you right away.</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
      <td class="col" width="50%" valign="top" style="padding-right:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">iPhone</span><br>Open portal.orbytconnect.com in Safari, tap Share, then Add to Home Screen.</td>
      <td class="col" width="50%" valign="top" style="padding-left:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">Android</span><br>Open it in Chrome, tap the menu, then Add app to Home screen.</td></tr></table>
   </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#F6F4EA" style="background-color:#F6F4EA;border:1px solid #E3DFD0;border-radius:12px"><tr><td bgcolor="#F6F4EA" style="background-color:#F6F4EA;padding:26px 28px;border-radius:12px">
     <p style="margin:0 0 14px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Help grow the network</p>
     <p style="margin:0 0 10px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:21px;line-height:1.3;font-weight:500;color:#18314F">Bring someone good with you</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;line-height:1.6;color:#2C4260">Know a great vendor, or an agent who&#x27;d use Orbyt? The Spread the word box in your portal has your own sign-up link to share.</p>
     <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://portal.orbytconnect.com" style="display:inline-block;padding:13px 28px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Share your link</a></td></tr></table>
    </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 36px"><p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Once your references are in, I&#x27;ll review your profile and approve you, usually within a day or two.</p>
     <p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Questions? Email me at <a href="mailto:ashleigh@orbytconnect.com" style="color:#18314F">ashleigh@orbytconnect.com</a>.</p>
     <p style="margin:0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.5;color:#18314F">Ashleigh<br><span style="color:#2C4260;font-size:14px">Founder, Orbyt</span></p></td></tr>
  </table></td></tr>
 <tr><td align="center" style="padding:22px 20px 8px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;line-height:1.6;color:#2C4260;opacity:.75">Orbyt LLC · 711 S Nardo Ave, Solana Beach, CA<br>You're getting this because you just joined Orbyt.</td></tr>
</table></td></tr></table></body></html>$wel$)
on conflict (key) do update set subject = excluded.subject, html = excluded.html, updated_at = now();

insert into public.email_templates (key, subject, html) values ('welcome_partner', 'Welcome to Orbyt: your quick portal tour', $wel$<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><title>Welcome to Orbyt: your quick portal tour</title>
<link href="https://fonts.googleapis.com/css2?family=Jost:wght@300;400;500&display=swap" rel="stylesheet">
<style>body{margin:0;padding:0;background:#F6F4EA}a{color:#18314F}@media (max-width:620px){.wrap{width:100%!important}.pad{padding-left:22px!important;padding-right:22px!important}.col{display:block!important;width:100%!important;padding:0 0 14px!important}h1{font-size:27px!important}}</style></head>
<body style="margin:0;padding:0;background:#F6F4EA">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">Your next steps, plus a short tour of your portal.</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#F6F4EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" class="wrap" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:600px">
 <tr><td align="center" style="padding:6px 0 26px"><img src="https://portal.orbytconnect.com/email/orbyt-logo.png" width="170" alt="Orbyt" style="display:block;width:170px;height:auto;border:0"></td></tr>
 <tr><td style="background:#ffffff;border:1px solid #E3DFD0;border-radius:14px;overflow:hidden">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
   <tr><td class="pad" style="padding:38px 44px 8px">
     <p style="margin:0 0 12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F;font-weight:400">Welcome to the Closing Partner Directory</p>
     <h1 style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:32px;line-height:1.18;font-weight:500;color:#18314F">You&#x27;re in. Here&#x27;s your portal in one short video</h1>
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Hi {{first_name}},</p>
     <p style="margin:0 0 24px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Thanks for joining the Closing Partner Directory! This short video walks you through your portal. It takes under 2 minutes.</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><a href="https://drive.google.com/file/d/1EY7zzYf5qAosHNXllSqmrL3lVdP-18xq/view" style="display:block;text-decoration:none"><img src="https://portal.orbytconnect.com/email/email-tour-partner.jpg" width="512" alt="Watch the closing partner portal tour (under 2 minutes)" style="display:block;width:100%;max-width:512px;height:auto;border:0;border-radius:10px"></a></td></tr>
   <tr><td align="center" style="padding:24px 44px 34px"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://drive.google.com/file/d/1EY7zzYf5qAosHNXllSqmrL3lVdP-18xq/view" style="display:inline-block;padding:14px 32px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Watch the tour &nbsp;&#9654;</a></td></tr></table>
     <p style="margin:10px 0 0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:13px;color:#2C4260;opacity:.8">Under 2 minutes</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><div style="height:1px;background:#E3DFD0;line-height:1px;font-size:1px">&nbsp;</div></td></tr>
   <tr><td class="pad" style="padding:30px 44px 12px">
     <p style="margin:0 0 20px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Your next steps</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">1</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Finish getting listed</span><br>Add your services, license and details. Your checklist shows what&#x27;s left.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">2</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Write your ad</span><br>A short ad about your business shows right on your marketing listing.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">3</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">See where agents find you</span><br>Agents browse the Closing Partner Directory by service and area, and your listing shows on their clients&#x27; projects.</td></tr></table></td></tr></table></td></tr>
   <tr><td style="padding:6px 0 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#18314F"><tr><td class="pad" style="padding:30px 44px">
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#CAAC4B">Get Orbyt on your phone</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:20px;line-height:1.35;font-weight:500;color:#ffffff">Add it to your home screen and turn on notifications, so listing updates reach you right away.</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
      <td class="col" width="50%" valign="top" style="padding-right:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">iPhone</span><br>Open portal.orbytconnect.com in Safari, tap Share, then Add to Home Screen.</td>
      <td class="col" width="50%" valign="top" style="padding-left:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">Android</span><br>Open it in Chrome, tap the menu, then Add app to Home screen.</td></tr></table>
   </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#F6F4EA" style="background-color:#F6F4EA;border:1px solid #E3DFD0;border-radius:12px"><tr><td bgcolor="#F6F4EA" style="background-color:#F6F4EA;padding:26px 28px;border-radius:12px">
     <p style="margin:0 0 14px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Help grow the network</p>
     <p style="margin:0 0 10px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:21px;line-height:1.3;font-weight:500;color:#18314F">Bring someone good with you</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;line-height:1.6;color:#2C4260">Know a great lender, title or escrow pro, or an agent who&#x27;d use Orbyt? The Spread the word box in your portal has your own sign-up link to share.</p>
     <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://portal.orbytconnect.com" style="display:inline-block;padding:13px 28px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Share your link</a></td></tr></table>
    </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 36px"><p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Once your details are in, I&#x27;ll check your license and publish your listing, usually within a day.</p>
     <p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Questions? Email me at <a href="mailto:ashleigh@orbytconnect.com" style="color:#18314F">ashleigh@orbytconnect.com</a>.</p>
     <p style="margin:0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.5;color:#18314F">Ashleigh<br><span style="color:#2C4260;font-size:14px">Founder, Orbyt</span></p></td></tr>
  </table></td></tr>
 <tr><td align="center" style="padding:22px 20px 8px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;line-height:1.6;color:#2C4260;opacity:.75">Orbyt LLC · 711 S Nardo Ave, Solana Beach, CA<br>You're getting this because you just joined Orbyt.</td></tr>
</table></td></tr></table></body></html>$wel$)
on conflict (key) do update set subject = excluded.subject, html = excluded.html, updated_at = now();

insert into public.email_templates (key, subject, html) values ('welcome_agent', 'Welcome to Orbyt: your quick tour', $wel$<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><title>Welcome to Orbyt: your quick tour</title>
<link href="https://fonts.googleapis.com/css2?family=Jost:wght@300;400;500&display=swap" rel="stylesheet">
<style>body{margin:0;padding:0;background:#F6F4EA}a{color:#18314F}@media (max-width:620px){.wrap{width:100%!important}.pad{padding-left:22px!important;padding-right:22px!important}.col{display:block!important;width:100%!important;padding:0 0 14px!important}h1{font-size:27px!important}}</style></head>
<body style="margin:0;padding:0;background:#F6F4EA">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">How Orbyt works from your side, in under 3 minutes.</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#F6F4EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" class="wrap" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:600px">
 <tr><td align="center" style="padding:6px 0 26px"><img src="https://portal.orbytconnect.com/email/orbyt-logo.png" width="170" alt="Orbyt" style="display:block;width:170px;height:auto;border:0"></td></tr>
 <tr><td style="background:#ffffff;border:1px solid #E3DFD0;border-radius:14px;overflow:hidden">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
   <tr><td class="pad" style="padding:38px 44px 8px">
     <p style="margin:0 0 12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F;font-weight:400">Welcome to Orbyt</p>
     <h1 style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:32px;line-height:1.18;font-weight:500;color:#18314F">You&#x27;re in. Here&#x27;s Orbyt in one short video</h1>
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Hi {{first_name}},</p>
     <p style="margin:0 0 24px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Thanks for joining Orbyt! This short video shows how it works from your side, start to finish. It takes under 3 minutes.</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><a href="https://drive.google.com/file/d/1yveDg-dA4B1cIMBsh_ScCcirmkb-pmod/view" style="display:block;text-decoration:none"><img src="https://portal.orbytconnect.com/email/email-tour-agent.jpg" width="512" alt="Watch the agent portal tour (under 3 minutes)" style="display:block;width:100%;max-width:512px;height:auto;border:0;border-radius:10px"></a></td></tr>
   <tr><td align="center" style="padding:24px 44px 34px"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://drive.google.com/file/d/1yveDg-dA4B1cIMBsh_ScCcirmkb-pmod/view" style="display:inline-block;padding:14px 32px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Watch the tour &nbsp;&#9654;</a></td></tr></table>
     <p style="margin:10px 0 0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:13px;color:#2C4260;opacity:.8">Under 3 minutes</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><div style="height:1px;background:#E3DFD0;line-height:1px;font-size:1px">&nbsp;</div></td></tr>
   <tr><td class="pad" style="padding:30px 44px 12px">
     <p style="margin:0 0 20px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">How it works</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">1</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Start a project</span><br>For a seller&#x27;s listing or a buyer client. Tick what the home needs and the date you&#x27;re working toward.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">2</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Compare, share and book</span><br>Quotes come back side by side. Share them with your client, see their pick, and accept the one you want.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">3</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Closing partners and reviews</span><br>Find lenders, title, escrow and more in the directory, and leave a quick review when the work is done.</td></tr></table></td></tr></table></td></tr>
   <tr><td style="padding:6px 0 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#18314F"><tr><td class="pad" style="padding:30px 44px">
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#CAAC4B">Get Orbyt on your phone</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:20px;line-height:1.35;font-weight:500;color:#ffffff">Add it to your home screen and turn on notifications, so new quotes and project updates reach you right away.</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
      <td class="col" width="50%" valign="top" style="padding-right:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">iPhone</span><br>Open portal.orbytconnect.com in Safari, tap Share, then Add to Home Screen.</td>
      <td class="col" width="50%" valign="top" style="padding-left:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">Android</span><br>Open it in Chrome, tap the menu, then Add app to Home screen.</td></tr></table>
   </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#F6F4EA" style="background-color:#F6F4EA;border:1px solid #E3DFD0;border-radius:12px"><tr><td bgcolor="#F6F4EA" style="background-color:#F6F4EA;padding:26px 28px;border-radius:12px">
     <p style="margin:0 0 14px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Help grow the network</p>
     <p style="margin:0 0 10px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:21px;line-height:1.3;font-weight:500;color:#18314F">Bring someone good with you</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;line-height:1.6;color:#2C4260">Know an agent who&#x27;d like a deeper bench, or a vendor who does great work? The Spread the word box in your portal has your own sign-up link to share.</p>
     <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://portal.orbytconnect.com" style="display:inline-block;padding:13px 28px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Share your link</a></td></tr></table>
    </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 36px"><p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">When you&#x27;re ready, start your first project. I&#x27;ll introduce local vendors who are licensed and insured, and checked before they join.</p>
     <p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Questions? Email me at <a href="mailto:ashleigh@orbytconnect.com" style="color:#18314F">ashleigh@orbytconnect.com</a>.</p>
     <p style="margin:0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.5;color:#18314F">Ashleigh<br><span style="color:#2C4260;font-size:14px">Founder, Orbyt</span></p></td></tr>
  </table></td></tr>
 <tr><td align="center" style="padding:22px 20px 8px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;line-height:1.6;color:#2C4260;opacity:.75">Orbyt LLC · 711 S Nardo Ave, Solana Beach, CA<br>You're getting this because you just joined Orbyt.</td></tr>
</table></td></tr></table></body></html>$wel$)
on conflict (key) do update set subject = excluded.subject, html = excluded.html, updated_at = now();

-- Send a full designed email (the template carries its own layout), same sender, reply-to and Email log as other portal emails
create or replace function public.orbyt_email_html(p_to text, p_subject text, p_html text, p_kind text)
returns void language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; k text; addr text := lower(trim(p_to)); rid bigint;
begin
  select value into cfg from public.settings where key = 'email';
  if cfg is null or coalesce((cfg ->> 'enabled')::boolean, false) = false then return; end if;
  if addr is null or addr not like '%_@_%.%' then return; end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  if k is null then
    insert into public.email_log (kind, to_email, subject, status) values (p_kind, addr, p_subject, 'not sent: Resend key missing');
    return;
  end if;
  select net.http_post(
    url     := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
    body    := jsonb_build_object('from', cfg ->> 'from', 'to', jsonb_build_array(addr), 'reply_to', cfg ->> 'admin', 'subject', p_subject, 'html', p_html)
  ) into rid;
  insert into public.email_log (kind, to_email, subject, status, request_id) values (p_kind, addr, p_subject, 'queued', rid);
exception when others then
  raise warning 'Orbyt email not sent to %: %', addr, sqlerrm;
end $$;
revoke execute on function public.orbyt_email_html(text, text, text, text) from public, anon, authenticated;

create or replace function public.welcome_send(p_user uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u auth.users%rowtype; v public.vendors%rowtype; pr public.profiles%rowtype; side text; who text; t public.email_templates%rowtype;
begin
  if exists (select 1 from public.welcome_sent where user_id = p_user) then return 'already'; end if;
  select * into u from auth.users where id = p_user;
  if u.id is null or u.email_confirmed_at is null then return 'not confirmed'; end if;
  select * into v from public.vendors where user_id = p_user order by created_at limit 1;
  if v.id is not null then
    side := case when v.kind = 'closing' then 'partner' else 'vendor' end; who := v.contact_name;
  else
    select * into pr from public.profiles where id = p_user;
    if pr.role = 'agent' then side := 'agent'; who := pr.full_name; end if;
  end if;
  if side is null then return 'no role'; end if;
  select * into t from public.email_templates where key = 'welcome_' || side;
  if t.key is null then return 'no template'; end if;
  insert into public.welcome_sent (user_id, kind) values (p_user, side) on conflict (user_id) do nothing;
  perform public.orbyt_email_html(u.email, t.subject,
    replace(t.html, '{{first_name}}', coalesce(nullif(public.h(public.first_name(who)), ''), 'there')), 'welcome');
  return 'sent ' || side;
end $$;
revoke execute on function public.welcome_send(uuid) from public, anon, authenticated;

create or replace function public.welcome_on_confirm() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email_confirmed_at is not null and old.email_confirmed_at is null then perform public.welcome_send(new.id); end if;
  return new;
exception when others then
  raise warning 'welcome email: %', sqlerrm;
  return new;
end $$;
revoke execute on function public.welcome_on_confirm() from public, anon, authenticated;
drop trigger if exists welcome_on_confirm on auth.users;
create trigger welcome_on_confirm after update of email_confirmed_at on auth.users
  for each row execute function public.welcome_on_confirm();

-- ===== orbyt-update-59.sql =====
-- Orbyt update 59: agents get the designed welcome email instead of "You're in"
-- Needs update 58 first. Safe to run more than once.

CREATE OR REPLACE FUNCTION public.profiles_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  meta jsonb;
  who  text;
  lbl  text;
begin
  if tg_op = 'INSERT' then
    -- vendors and closing partners start active (they see their dashboard right away), so Ashleigh still hears about them
    if (new.status = 'pending' or (new.role = 'vendor' and not exists (
         select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id where lower(v.email) = lower(new.email) and a.approved)))
       -- a vendor's team member joining from their invite isn't a new vendor
       and not exists (select 1 from public.vendor_members mm where mm.user_id = new.id) then
      select raw_user_meta_data into meta from auth.users where id = new.id;
      who := coalesce(nullif(trim(meta ->> 'company'), ''), new.full_name, new.email);
      lbl := case when new.role = 'vendor' and meta ->> 'partner_kind' = 'closing' then 'closing partner' else new.role end;
      perform public.orbyt_email(array[public.admin_email()],
        'New ' || lbl || ' sign-up: ' || who, 'New ' || lbl || ' sign-up',
        public.ep('<b>' || public.h(who) || '</b>' || case when new.role = 'vendor' and coalesce(meta ->> 'full_name', '') <> '' then ' (' || public.h(meta ->> 'full_name') || ')' else '' end
                  || ' just joined as ' || case when lbl = 'closing partner' then 'a closing partner' when new.role = 'vendor' then 'a vendor partner' else 'an agent' end || '. ' || public.h(new.email)
                  || case when coalesce(new.phone, '') <> '' then ', ' || public.h(new.phone) else '' end || '.')
        || case when coalesce(meta ->> 'services', '') <> '' then public.ep('Services: ' || public.h(array_to_string(public.jsonb_text_array(meta -> 'services'), ', '))) else '' end
        || case when cardinality(new.areas) > 0 then public.ep('Areas: ' || public.h(array_to_string(new.areas, ', '))) else '' end
        || case when lbl = 'closing partner' and coalesce(meta ->> 'license', '') <> '' then public.ep('License: ' || public.h(meta ->> 'license')) else '' end
        || case when coalesce(new.brokerage, '') <> '' then public.ep('Brokerage: ' || public.h(new.brokerage)) else '' end,
        'Review in Orbyt', 'admin_signup');
    end if;
    return new;
  end if;
  if new.status = 'active' and old.status = 'pending' then
    if new.role = 'vendor' then
      null;  -- sent by vendor_admin_approved_notify when Ashleigh approves them
    elsif new.role = 'vendor' and exists (select 1 from public.vendors where user_id = new.id and kind = 'closing') then
      perform public.orbyt_email(array[new.email], 'Your Orbyt closing partner listing is live', 'You''re listed, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked your license. Your listing is now live in the Orbyt closing partner directory, where agents in the network can find you and your business overview.')
        || public.ep('Your first 90 days are free. After that, your marketing listing is $20 a month, and you can cancel anytime.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'vendor' then
      perform public.orbyt_email(array[new.email], 'You''re approved for the Orbyt network', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner.')
        || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'agent' then
      perform public.welcome_send(new.id);  -- the designed welcome email replaces "You're in"
    end if;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt sign-up email skipped: %', sqlerrm;
  return new;
end $function$;

notify pgrst, 'reload schema';

-- ===== orbyt-update-60.sql =====
-- Orbyt update 60: the closing partner launch offer ends December 31, 2026
-- Closing partners who signed up by Dec 31, 2026 (Pacific) keep their 90 days free.
-- Anyone who signs up after that pays $20 a month from the day they accept the marketing agreement,
-- and their approval email no longer mentions a free period.

create or replace function public.partner_launch_offer(vid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select (created_at at time zone 'America/Los_Angeles')::date <= date '2026-12-31' from public.vendors where id = vid), false)
$$;
revoke execute on function public.partner_launch_offer(uuid) from public, anon, authenticated;

-- first day of a partner's paid listing: the day after their 90 days if they signed up during the launch offer,
-- otherwise the day they accepted the agreement (or the day after their last paid month)
create or replace function public.listing_start(vid uuid) returns date
language sql stable security definer set search_path = '' as $$
  select greatest(
    coalesce((select (min(t.accepted_at) at time zone 'America/Los_Angeles')::date + case when public.partner_launch_offer(vid) then 91 else 0 end
                from public.terms_acceptances t join public.vendors v on v.user_id = t.user_id
               where v.id = vid and t.version >= 'partner-terms-2026-11-10'),
             (now() at time zone 'America/Los_Angeles')::date + case when public.partner_launch_offer(vid) then 91 else 0 end),
    coalesce((select listing_paid_through + 1 from public.vendor_admin where vendor_id = vid), date '2000-01-01'))
$$;
revoke execute on function public.listing_start(uuid) from public, anon, authenticated;

create or replace function public.vendor_admin_approved_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype; first text;
begin
  if not (new.approved and not coalesce(old.approved, false)) then return new; end if;
  select * into v from public.vendors where id = new.vendor_id;
  if v.id is null or v.user_id is null or coalesce(v.email, '') = '' then return new; end if;
  first := public.first_name(coalesce(nullif(v.contact_name, ''), (select full_name from public.profiles where id = v.user_id)));
  if coalesce(v.kind, '') = 'closing' then
    perform public.orbyt_email(array[v.email], 'Your Orbyt closing partner listing is live', 'You''re listed, ' || first,
      public.ep('Thanks for your patience while I checked your license. Your listing is now live in the Orbyt Closing Partner Directory, where agents in the network can find you and your business overview.')
      || public.ep(case when public.partner_launch_offer(v.id)
           then 'You signed up during the launch offer, so your first 90 days are free. After that, your marketing listing is $20 a month.'
           else 'Your marketing listing is $20 a month, billed monthly.' end),
      'Sign in to Orbyt', 'approved');
  else
    perform public.orbyt_email(array[v.email], 'You''re approved for the Orbyt network', 'You''re in, ' || first,
      public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner, so I can start introducing you to agents.')
      || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
      'Sign in to Orbyt', 'approved');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt approval email skipped: %', sqlerrm;
  return new;
end $$;
revoke execute on function public.vendor_admin_approved_notify() from public, anon, authenticated;
