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
