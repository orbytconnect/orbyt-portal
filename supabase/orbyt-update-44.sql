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
