-- Orbyt update 57: friendlier insurance note when coverage is fine and Orbyt just needs to be added
-- Ashleigh's "Something's not right" note now records whether it's a real fix or just adding Orbyt.
-- When it's only adding Orbyt, the email reads "One quick add to your insurance certificate" instead of "needs another look".
alter table public.vendor_admin add column if not exists insurance_note_kind text;

create or replace function public.insurance_check_notify() returns trigger language plpgsql security definer set search_path = '' as $$
declare v public.vendors%rowtype;
begin
  select * into v from public.vendors where id = new.vendor_id;
  if new.insurance_note_at is distinct from old.insurance_note_at and coalesce(new.insurance_note, '') <> '' and new.insurance_note_kind = 'add' then
    -- coverage is fine; they just need Orbyt added to the certificate
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'One quick add to your insurance certificate', 'One quick add',
      public.ep('Hi ' || public.h(public.first_name(v.contact_name)) || ', thanks for sending your certificate of insurance.')
      || public.ep(public.h(new.insurance_note))
      || public.ep('Sign in to copy a ready-made request for your insurance agent, then upload the new certificate.'),
      'Upload the new certificate', 'insurance_fix');
  elsif new.insurance_note_at is distinct from old.insurance_note_at and coalesce(new.insurance_note, '') <> '' then
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'Your insurance certificate needs another look', 'One fix on your insurance',
      public.ep('Hi ' || public.h(public.first_name(v.contact_name)) || ', thanks for sending your certificate of insurance. It needs one change before I can mark it complete:')
      || public.ep('<i>' || public.h(new.insurance_note) || '</i>')
      || public.ep('Sign in to copy a ready-made request for your insurance agent, then upload the new certificate.'),
      'Upload a new certificate', 'insurance_fix');
  elsif new.insurance_verified_at is distinct from old.insurance_verified_at and new.insurance_verified_at is not null then
    perform public.orbyt_email(array[public.vendor_email(v.id)], 'Your insurance is all set', 'Insurance confirmed',
      public.ep('Hi ' || public.h(public.first_name(v.contact_name)) || ', your certificate of insurance is confirmed'
        || case when new.insurance_expires is not null then ', good through ' || to_char(new.insurance_expires, 'FMMonth FMDD, YYYY') else '' end
        || '. I''ll remind you before it expires.'),
      'Go to Orbyt', 'insurance_ok');
  end if;
  return new;
exception when others then
  raise warning 'Orbyt insurance email skipped: %', sqlerrm;
  return new;
end $$;

revoke execute on function public.insurance_check_notify() from public, anon, authenticated;
