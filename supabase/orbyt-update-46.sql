-- Orbyt update 46: clients can mark their pick on the private quotes page
-- One pick per service (or "not sure yet"), with an optional note. A pick doesn't book anything:
-- the agent still accepts the quote. The agent gets an email and sees the pick in the project.
-- Safe to run more than once.

create table if not exists public.client_picks (
  project_id  uuid not null references public.projects (id) on delete cascade,
  category    text not null,
  bid_id      uuid references public.bids (id) on delete set null,
  status      text not null default 'pick' check (status in ('pick', 'unsure')),
  note        text,
  updated_at  timestamptz not null default now(),
  primary key (project_id, category)
);
alter table public.client_picks enable row level security;
drop policy if exists client_picks_read on public.client_picks;
create policy client_picks_read on public.client_picks for select to authenticated
  using (public.is_admin() or public.on_project(project_id));
grant select on public.client_picks to authenticated;

create or replace function public.client_pick(p_token text, p_service text, p_bid uuid, p_status text default 'pick', p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare p record; vname text; old record; nm text; st text := coalesce(nullif(p_status, ''), 'pick'); nt text := left(nullif(trim(p_note), ''), 600);
begin
  select pr.* into p from public.client_links l join public.projects pr on pr.id = l.project_id
   where l.token = p_token and l.revoked_at is null and (l.expires_at is null or l.expires_at > now());
  if p.id is null then raise exception 'This link isn''t active.'; end if;
  if not (p_service = any(p.categories)) then raise exception 'That service isn''t on this project.'; end if;
  if st not in ('pick', 'unsure') then raise exception 'Unknown choice.'; end if;
  if exists (select 1 from public.bids where project_id = p.id and category = p_service and status in ('chosen', 'selected')) then
    raise exception 'Your agent has already accepted a quote for %.', lower(p_service);
  end if;
  if st = 'pick' then
    select coalesce(v.name, b.vendor_name) into vname from public.bids b left join public.vendors v on v.id = b.vendor_id
     where b.id = p_bid and b.project_id = p.id and b.category = p_service and b.amount is not null and b.status in ('submitted', 'changes');
    if vname is null then raise exception 'That quote isn''t available.'; end if;
  else
    p_bid := null;
  end if;
  select * into old from public.client_picks where project_id = p.id and category = p_service;
  insert into public.client_picks (project_id, category, bid_id, status, note, updated_at)
  values (p.id, p_service, p_bid, st, nt, now())
  on conflict (project_id, category) do update set bid_id = excluded.bid_id, status = excluded.status, note = excluded.note, updated_at = now();
  -- tell the agent, unless nothing changed
  if old.project_id is null or old.bid_id is distinct from p_bid or old.status is distinct from st or old.note is distinct from nt then
    select nullif(trim(client_name), '') into nm from public.project_private where project_id = p.id;
    if p.agent_email is not null then
      perform public.orbyt_email(array[p.agent_email],
        coalesce(public.first_name(nm), 'Your client') || case when st = 'pick' then ' picked ' || vname || ' for ' || lower(p_service) else ' isn''t sure yet about ' || lower(p_service) end,
        case when st = 'pick' then 'Your client made a pick' else 'Your client has a question' end,
        public.ep(public.h(coalesce(nm, 'Your client')) || case when st = 'pick' then ' picked <b>' || public.h(vname) || '</b> for ' || public.h(lower(p_service)) else ' isn''t sure yet about ' || public.h(lower(p_service)) end
          || ' at ' || public.h(p.address) || '.')
        || case when nt is not null then public.ep('"' || public.h(nt) || '"') else '' end
        || public.ep(case when st = 'pick' then 'When you''re ready, accept the quote in the portal to book it.' else 'You may want to check in with them.' end),
        'Open the project', 'client_pick');
    end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.client_pick(text, text, uuid, text, text) from public;
grant execute on function public.client_pick(text, text, uuid, text, text) to anon, authenticated;

-- the quotes page now includes each service's current pick
create or replace function public.client_quotes(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'address', p.address, 'agent', p.agent_name, 'agent_email', p.agent_email, 'agent_phone', p.agent_phone,
    'target_date', p.target_date, 'client_type', p.client_type,
    'services', coalesce((
      select jsonb_agg(jsonb_build_object('service', c,
        'pick', (select jsonb_build_object('bid_id', cp.bid_id, 'status', cp.status, 'note', cp.note, 'updated_at', cp.updated_at)
                   from public.client_picks cp where cp.project_id = p.id and cp.category = c),
        'quotes', (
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
