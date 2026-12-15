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
