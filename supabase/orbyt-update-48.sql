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
