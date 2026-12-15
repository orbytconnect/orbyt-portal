-- Orbyt update 51: portal emails show "Ashleigh at Orbyt" as the sender instead of "Orbyt".
-- Same address (ashleigh@orbytconnect.com), so replies still come to you. Applies to every email the portal sends.
update public.settings
   set value = jsonb_set(value, '{from}', to_jsonb('Ashleigh at Orbyt <ashleigh@orbytconnect.com>'::text))
 where key = 'email';
select value ->> 'from' as sender from public.settings where key = 'email';
