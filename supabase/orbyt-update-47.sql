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
