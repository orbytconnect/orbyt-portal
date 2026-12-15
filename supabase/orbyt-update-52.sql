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
