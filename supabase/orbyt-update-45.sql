-- Orbyt update 45: closing partners can accept their agreement again.
-- Updates 43 and 44 accidentally dropped the rule that lets a closing partner (a vendor account) accept the
-- Closing Partner Agreement, so signing failed with "Those terms are not for this account". Safe to run more than once.

create or replace function public.accept_terms(p_version text, p_user_agent text default null, p_details jsonb default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r text; em text; nm text; new_id uuid; vid uuid; d jsonb := coalesce(p_details, '{}'::jsonb); ln text; self boolean;
begin
  select role, lower(email), full_name into r, em, nm from public.profiles where id = auth.uid();
  if r is null or r not in ('agent', 'vendor') then raise exception 'Only agents and vendors accept these terms'; end if;
  if p_version is null or (p_version not like r || '-terms-%' and not (r = 'vendor' and p_version like 'partner-terms-%')) then raise exception 'Those terms are not for this account'; end if;
  ln := nullif(trim(d ->> 'legal_name'), '');
  self := d ->> 'signing_as' = 'self';
  if p_details ? 'signer_name' and nullif(trim(d ->> 'signer_name'), '') is null then raise exception 'Type your full name to sign.'; end if;
  if r = 'vendor' and p_details is not null then
    if ln is null then raise exception 'You can only agree once the company name is filled in.'; end if;
    if not self and coalesce((d ->> 'authority')::boolean, false) = false then raise exception 'You can only agree once you confirm you can sign for the company.'; end if;
    select id into vid from public.vendors where user_id = auth.uid();
    if vid is not null then
      insert into public.vendor_private (vendor_id) values (vid) on conflict do nothing;
      update public.vendor_private set
        legal_name    = ln,
        dba           = nullif(trim(d ->> 'dba'), ''),
        business_type = coalesce(nullif(trim(d ->> 'business_type'), ''), business_type),
        signer_title  = coalesce(nullif(trim(d ->> 'signer_title'), ''), signer_title)
      where vendor_id = vid;
    end if;
  end if;
  insert into public.terms_acceptances (user_id, email, role, version, source, ip, user_agent, on_behalf_of, signer_title, authority_confirmed, signer_name, signing_as)
  values (auth.uid(), em, r, p_version, 'portal', public.request_ip(), left(p_user_agent, 300),
          case when r = 'vendor' then case when self then coalesce(nullif(trim(d ->> 'signer_name'), ''), nm) else ln end end,
          case when r = 'vendor' then nullif(trim(d ->> 'signer_title'), '') end,
          r = 'vendor' and not self and coalesce((d ->> 'authority')::boolean, false),
          left(nullif(trim(d ->> 'signer_name'), ''), 200),
          case when r = 'vendor' then case when self then 'self' else 'company' end end)
  returning id into new_id;
  return new_id;
end $$;
revoke execute on function public.accept_terms(text, text, jsonb) from public, anon;
grant execute on function public.accept_terms(text, text, jsonb) to authenticated;
