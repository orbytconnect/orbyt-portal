-- Orbyt update 55: automatic certificate of insurance checks
-- When a certificate is uploaded, the portal asks a Netlify function (coi-check) to read it with Claude
-- and check it against the vendor's insurance group. The result shows on the vendor's card in Ashleigh's
-- admin view. Nothing is approved or sent to the vendor automatically; Ashleigh still clicks Verified.
-- The function proves itself with the same shared secret used for card payments and email tracking.

-- One row per vendor: the latest check. Only Ashleigh can read it (agents can see vendor_admin, so it isn't kept there).
create table if not exists public.coi_checks (
  vendor_id  uuid primary key references public.vendors (id) on delete cascade,
  path       text not null,
  result     jsonb not null default '{}'::jsonb,
  checked_at timestamptz not null default now()
);
alter table public.coi_checks enable row level security;
drop policy if exists coi_checks_admin on public.coi_checks;
create policy coi_checks_admin on public.coi_checks for select to authenticated using (public.is_admin());

-- What the checker needs to know about the vendor whose certificate is on file
create or replace function public.coi_ai_target(p_secret text, p_vendor uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare k text; v public.vendors%rowtype; p public.vendor_private%rowtype;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'billing_secret' limit 1;
  if k is null or p_secret is null or p_secret <> k then raise exception 'Not allowed'; end if;
  select * into v from public.vendors where id = p_vendor;
  if v.id is null then return null; end if;
  select * into p from public.vendor_private where vendor_id = p_vendor;
  if coalesce(p.insurance ->> 'path', '') = '' then return null; end if;
  return jsonb_build_object(
    'path', p.insurance ->> 'path',
    'business', v.name,
    'legal_name', p.legal_name,
    'dba', p.dba,
    'contact', v.contact_name,
    'partner', v.kind = 'closing',
    'group', public.insurance_group(v.services),
    'trades', to_jsonb(public.insurance_trades(v.services, public.insurance_group(v.services))),
    'expires_entered', p.insurance ->> 'expires');
end $$;
revoke execute on function public.coi_ai_target(text, uuid) from public;
grant execute on function public.coi_ai_target(text, uuid) to anon, authenticated;

-- Save a result, only for the certificate that's still on file
create or replace function public.coi_ai_save(p_secret text, p_vendor uuid, p_path text, p_result jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare k text; cur text;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'billing_secret' limit 1;
  if k is null or p_secret is null or p_secret <> k then raise exception 'Not allowed'; end if;
  select insurance ->> 'path' into cur from public.vendor_private where vendor_id = p_vendor;
  if cur is null or cur <> p_path then return 'stale'; end if;
  insert into public.coi_checks (vendor_id, path, result, checked_at) values (p_vendor, p_path, coalesce(p_result, '{}'::jsonb), now())
  on conflict (vendor_id) do update set path = excluded.path, result = excluded.result, checked_at = excluded.checked_at;
  return 'saved';
end $$;
revoke execute on function public.coi_ai_save(text, uuid, text, jsonb) from public;
grant execute on function public.coi_ai_save(text, uuid, text, jsonb) to anon, authenticated;
