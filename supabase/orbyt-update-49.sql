-- Orbyt update 49: closing partner insurance and licenses that don't expire
-- 1. Closing partners can upload a certificate of insurance (optional). They no longer get "upload your certificate"
--    reminders, only renewal reminders once one is on file.
-- 2. Vendors and closing partners can mark a license or certification that doesn't expire
--    (for example, an inspector's InterNACHI membership). Keen Eye Property Inspections is marked that way.
-- Safe to run more than once.

alter table public.vendors add column if not exists license_no_expiry boolean not null default false;

update public.vendors set license_no_expiry = true, license_expires = null
 where name ilike 'Keen Eye Property Inspections%';

create or replace function public.insurance_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare
  r        record;
  grp      text;
  trades   text;
  cur      jsonb;
  has_file boolean;
  verified boolean;
  exp      date;
  due      date;
  n_up     integer;
  last_up  timestamptz;
  ask      text;
  sent     integer := 0;
begin
  for r in
    select v.id, v.name, v.kind, v.services, v.contact_name, a.approved_at, a.insurance_verified_path, a.insurance_expires,
           a.insurance_note_at, coalesce(p.insurance, '{}'::jsonb) as insurance
      from public.vendors v
      join public.vendor_admin a on a.vendor_id = v.id and a.approved
      left join public.vendor_private p on p.vendor_id = v.id
      join public.profiles pr on pr.id = v.user_id and pr.status = 'active'
  loop
    grp := public.insurance_group(r.services);
    trades := lower(array_to_string(public.insurance_trades(r.services, grp), ', '));
    cur := r.insurance;
    has_file := coalesce(cur ->> 'path', '') <> ''
                and (r.insurance_note_at is null or r.insurance_note_at < coalesce((cur ->> 'uploadedAt')::timestamptz, '-infinity'));
    -- insurance is optional for closing partners: no upload reminders, only renewal ones once they've uploaded
    if r.kind = 'closing' and not has_file then continue; end if;
    verified := has_file and r.insurance_verified_path = cur ->> 'path';
    exp := case when verified then r.insurance_expires else nullif(cur ->> 'expires', '')::date end;
    due := (coalesce(r.approved_at, now()) + interval '30 days')::date;

    if not has_file then
      -- up to four nudges, a week apart, starting two days after approval
      select count(*), max(sent_at) into n_up, last_up from public.insurance_reminders where vendor_id = r.id and kind like 'upload:%';
      if n_up < 4 and coalesce(r.approved_at, now()) < now() - interval '2 days' and (last_up is null or last_up < now() - interval '6 days') then
        ask := case grp
          when 'high' then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured before I can send you introductions.'
          when 'mid'  then 'Because you offer ' || public.h(trades) || ', Orbyt needs a certificate of insurance that names Orbyt LLC as an additional insured by '
                           || to_char(due, 'FMMonth FMDD') || '. Introductions keep coming until then.'
          else 'Orbyt needs a current certificate of your general liability insurance' || ' by ' || to_char(due, 'FMMonth FMDD') || '.' end;
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your Orbyt insurance certificate', 'Quick insurance step',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', ' || ask)
          || public.ep('Sign in to copy a ready-made email to your insurance agent. They can usually send the certificate the same day. Then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_upload');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'upload:' || (n_up + 1)) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif exp is not null and exp < current_date then
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id and kind = 'expired:' || exp) then
        perform public.orbyt_email(array[public.vendor_email(r.id)], 'Your insurance certificate has expired', 'Time for a new certificate',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt expired on '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '.'
            || case when grp <> 'low' then ' New introductions are paused until the renewed certificate is in.' else '' end)
          || public.ep('Ask your insurance agent for the renewed certificate (sign in to copy a ready-made request), then upload it on your dashboard.'),
          'Upload my certificate', 'insurance_expired');
        perform public.orbyt_email(array[public.admin_email()], r.name || '''s insurance expired', 'Insurance expired',
          public.ep('<b>' || public.h(r.name) || '</b>''s certificate of insurance expired on ' || to_char(exp, 'FMMonth FMDD, YYYY') || '. They''ve been asked to upload the renewal.'),
          'See their profile', 'admin_insurance');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expired:' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif verified and exp is not null and exp <= current_date + 30 then
      -- three heads-ups before it expires: about a month, 2 weeks and 1 week out
      ask := case when exp <= current_date + 7 then '7' when exp <= current_date + 14 then '14' else '30' end;
      if not exists (select 1 from public.insurance_reminders where vendor_id = r.id
                     and kind in ('expiring' || ask || ':' || exp, case when ask = '30' then 'expiring:' || exp end)) then
        perform public.orbyt_email(array[public.vendor_email(r.id)],
          case ask when '7' then 'Your insurance certificate expires in a week' when '14' then 'Your insurance certificate expires in 2 weeks' else 'Your insurance renews next month' end,
          'Insurance renewal coming up',
          public.ep('Hi ' || public.h(public.first_name(r.contact_name)) || ', the certificate of insurance on file with Orbyt is good through '
            || to_char(exp, 'FMMonth FMDD, YYYY') || '. Once your policy renews, please upload the new certificate so introductions keep coming.')
          || case when ask <> '30' then public.ep('Ask your insurance agent for the renewed certificate now (sign in to copy a ready-made request), so there''s no gap.') else '' end,
          'Upload my certificate', 'insurance_expiring');
        insert into public.insurance_reminders (vendor_id, kind) values (r.id, 'expiring' || ask || ':' || exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.insurance_reminders_run() from public, anon, authenticated;

-- the one-time "add your license date" ask skips licenses that don't expire
create or replace function public.license_reminders_run() returns integer language plpgsql security definer set search_path = '' as $$
declare r record; sent integer := 0; d text;
begin
  for r in
    select 'vendor' as who, v.id, v.name, v.contact_name as person, public.vendor_email(v.id) as email, v.license_expires as exp
      from public.vendors v left join public.vendor_admin a on a.vendor_id = v.id
     where v.user_id is not null and v.license_expires is not null and coalesce(a.approved, false)
    union all
    select 'agent', p.id, p.full_name, p.full_name, p.email, p.license_expires
      from public.profiles p
     where p.role = 'agent' and p.status = 'active' and p.license_expires is not null
  loop
    d := to_char(r.exp, 'FMMonth FMDD, YYYY');
    if r.exp < current_date then
      if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'expired:' || r.exp) then
        perform public.orbyt_email(array[r.email], 'Your license date has passed', 'Is your license renewed?',
          public.ep('Hi ' || public.h(public.first_name(r.person)) || ', the license on file with Orbyt shows an expiration date of ' || d
            || '. If you''ve renewed, please add your new expiration date in My details so your account stays current.'),
          'Update my license', 'license_expired');
        perform public.orbyt_email(array[public.admin_email()], r.name || '''s license date has passed', 'License expired',
          public.ep('<b>' || public.h(r.name) || '</b> (' || r.who || ') has a license expiration date of ' || d || '. They''ve been asked to add their renewal.'),
          'Open the portal', 'license_expired');
        insert into public.license_reminders (subject_id, kind) values (r.id, 'expired:' || r.exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    elsif r.exp <= current_date + 30 then
      if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'expiring:' || r.exp) then
        perform public.orbyt_email(array[r.email], 'Your license renews soon', 'License renewal coming up',
          public.ep('Hi ' || public.h(public.first_name(r.person)) || ', the license on file with Orbyt expires on ' || d
            || '. Once you renew, please add your new expiration date in My details.'),
          'Update my license', 'license_expiring');
        insert into public.license_reminders (subject_id, kind) values (r.id, 'expiring:' || r.exp) on conflict do nothing;
        sent := sent + 1;
      end if;
    end if;
  end loop;
  -- one-time ask for a missing expiration date (the portal also shows a prompt until it's added)
  for r in
    select 'vendor' as who, v.id, v.contact_name as person, public.vendor_email(v.id) as email, v.license_number as num
      from public.vendors v join public.vendor_admin a on a.vendor_id = v.id
     where v.user_id is not null and a.approved and nullif(trim(v.license_number), '') is not null and v.license_expires is null and not v.license_no_expiry
    union all
    select 'agent', p.id, p.full_name, p.email, p.license_number
      from public.profiles p
     where p.role = 'agent' and p.status = 'active' and p.license_expires is null
  loop
    if not exists (select 1 from public.license_reminders where subject_id = r.id and kind = 'missing') then
      perform public.orbyt_email(array[r.email], 'Add your license expiration date', 'One quick detail',
        public.ep('Hi ' || public.h(public.first_name(r.person)) || ', '
          || case when r.num is null then 'please add your DRE license number and its expiration date'
                  else 'your license number is on file with Orbyt, but not when it expires. Please add the expiration date' end
          || ' in the portal. It takes a few seconds, and I''ll send you a reminder 30 days before it''s due.'),
        'Add my license date', 'license_missing');
      insert into public.license_reminders (subject_id, kind) values (r.id, 'missing') on conflict do nothing;
      sent := sent + 1;
    end if;
  end loop;
  return sent;
end $$;
revoke execute on function public.license_reminders_run() from public, anon, authenticated;

notify pgrst, 'reload schema';
