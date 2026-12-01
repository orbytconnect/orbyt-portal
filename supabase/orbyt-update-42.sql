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
