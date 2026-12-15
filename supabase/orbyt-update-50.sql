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
