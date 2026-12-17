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
