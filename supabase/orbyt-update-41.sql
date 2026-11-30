-- Orbyt update 41: optional E&O insurance flag for closing partners
-- Partners can tick "We carry errors and omissions (E&O) insurance". It's self-reported and shows on their directory listing.
-- Not a requirement, and Orbyt doesn't verify it. Safe to run more than once.
alter table public.vendors add column if not exists eo_insurance boolean not null default false;
notify pgrst, 'reload schema';
