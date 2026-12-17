-- Orbyt update 59: agents get the designed welcome email instead of the plain "You're in" email
-- Vendors and closing partners still get their approval emails when Ashleigh approves them.

CREATE OR REPLACE FUNCTION public.profiles_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  meta jsonb;
  who  text;
  lbl  text;
begin
  if tg_op = 'INSERT' then
    -- vendors and closing partners start active (they see their dashboard right away), so Ashleigh still hears about them
    if (new.status = 'pending' or (new.role = 'vendor' and not exists (
         select 1 from public.vendors v join public.vendor_admin a on a.vendor_id = v.id where lower(v.email) = lower(new.email) and a.approved)))
       -- a vendor's team member joining from their invite isn't a new vendor
       and not exists (select 1 from public.vendor_members mm where mm.user_id = new.id) then
      select raw_user_meta_data into meta from auth.users where id = new.id;
      who := coalesce(nullif(trim(meta ->> 'company'), ''), new.full_name, new.email);
      lbl := case when new.role = 'vendor' and meta ->> 'partner_kind' = 'closing' then 'closing partner' else new.role end;
      perform public.orbyt_email(array[public.admin_email()],
        'New ' || lbl || ' sign-up: ' || who, 'New ' || lbl || ' sign-up',
        public.ep('<b>' || public.h(who) || '</b>' || case when new.role = 'vendor' and coalesce(meta ->> 'full_name', '') <> '' then ' (' || public.h(meta ->> 'full_name') || ')' else '' end
                  || ' just joined as ' || case when lbl = 'closing partner' then 'a closing partner' when new.role = 'vendor' then 'a vendor partner' else 'an agent' end || '. ' || public.h(new.email)
                  || case when coalesce(new.phone, '') <> '' then ', ' || public.h(new.phone) else '' end || '.')
        || case when coalesce(meta ->> 'services', '') <> '' then public.ep('Services: ' || public.h(array_to_string(public.jsonb_text_array(meta -> 'services'), ', '))) else '' end
        || case when cardinality(new.areas) > 0 then public.ep('Areas: ' || public.h(array_to_string(new.areas, ', '))) else '' end
        || case when lbl = 'closing partner' and coalesce(meta ->> 'license', '') <> '' then public.ep('License: ' || public.h(meta ->> 'license')) else '' end
        || case when coalesce(new.brokerage, '') <> '' then public.ep('Brokerage: ' || public.h(new.brokerage)) else '' end,
        'Review in Orbyt', 'admin_signup');
    end if;
    return new;
  end if;
  if new.status = 'active' and old.status = 'pending' then
    if new.role = 'vendor' then
      null;  -- sent by vendor_admin_approved_notify when Ashleigh approves them
    elsif new.role = 'vendor' and exists (select 1 from public.vendors where user_id = new.id and kind = 'closing') then
      perform public.orbyt_email(array[new.email], 'Your Orbyt closing partner listing is live', 'You''re listed, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked your license. Your listing is now live in the Orbyt closing partner directory, where agents in the network can find you and your business overview.')
        || public.ep('Your first 90 days are free. After that, your marketing listing is $20 a month, and you can cancel anytime.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'vendor' then
      perform public.orbyt_email(array[new.email], 'You''re approved for the Orbyt network', 'You''re in, ' || public.first_name(new.full_name),
        public.ep('Thanks for your patience while I checked everything. You''re approved as an Orbyt vendor partner.')
        || public.ep('When you sign in, you''ll see exactly what Orbyt costs (you only pay when an introduction turns into a paid job) and the insurance paperwork your services need.'),
        'Sign in to Orbyt', 'approved');
    elsif new.role = 'agent' then
      -- agents get the designed welcome email instead (sent once; if their email isn't confirmed yet, it goes out when it is)
      perform public.welcome_send(new.id);
    end if;
  end if;
  return new;
exception when others then
  raise warning 'Orbyt sign-up email skipped: %', sqlerrm;
  return new;
end $function$;

notify pgrst, 'reload schema';
