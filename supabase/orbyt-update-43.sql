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

notify pgrst, 'reload schema';
