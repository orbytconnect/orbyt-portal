-- Orbyt update 58: designed welcome email for new members
-- When someone confirms their email, they get the welcome email for their side (vendor, closing partner or agent)
-- from Ashleigh at Orbyt, with their first name, a link to their portal tour, next steps and the referral box.
-- Each person gets it once. People who joined before this update don't get it (they got the holiday newsletter).

create table if not exists public.email_templates (
  key        text primary key,
  subject    text not null,
  html       text not null,
  updated_at timestamptz not null default now()
);
alter table public.email_templates enable row level security;
drop policy if exists email_templates_admin on public.email_templates;
create policy email_templates_admin on public.email_templates for select to authenticated using (public.is_admin());

create table if not exists public.welcome_sent (
  user_id uuid primary key,
  kind    text,
  sent_at timestamptz not null default now()
);
alter table public.welcome_sent enable row level security;
drop policy if exists welcome_sent_admin on public.welcome_sent;
create policy welcome_sent_admin on public.welcome_sent for select to authenticated using (public.is_admin());
grant select on public.welcome_sent to authenticated;

-- Everyone already on Orbyt counts as welcomed, so only new sign-ups get it
insert into public.welcome_sent (user_id, kind) select id, 'existing' from auth.users where email_confirmed_at is not null
on conflict (user_id) do nothing;

insert into public.email_templates (key, subject, html) values ('welcome_vendor', 'Welcome to Orbyt: your quick portal tour', $wel$<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><title>Welcome to Orbyt: your quick portal tour</title>
<link href="https://fonts.googleapis.com/css2?family=Jost:wght@300;400;500&display=swap" rel="stylesheet">
<style>body{margin:0;padding:0;background:#F6F4EA}a{color:#18314F}@media (max-width:620px){.wrap{width:100%!important}.pad{padding-left:22px!important;padding-right:22px!important}.col{display:block!important;width:100%!important;padding:0 0 14px!important}h1{font-size:27px!important}}</style></head>
<body style="margin:0;padding:0;background:#F6F4EA">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">Your next steps, plus a 2 minute tour of your portal.</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#F6F4EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" class="wrap" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:600px">
 <tr><td align="center" style="padding:6px 0 26px"><img src="https://portal.orbytconnect.com/email/orbyt-logo.png" width="170" alt="Orbyt" style="display:block;width:170px;height:auto;border:0"></td></tr>
 <tr><td style="background:#ffffff;border:1px solid #E3DFD0;border-radius:14px;overflow:hidden">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
   <tr><td class="pad" style="padding:38px 44px 8px">
     <p style="margin:0 0 12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F;font-weight:400">Welcome to Orbyt</p>
     <h1 style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:32px;line-height:1.18;font-weight:500;color:#18314F">You&#x27;re in. Here&#x27;s your portal in one short video</h1>
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Hi {{first_name}},</p>
     <p style="margin:0 0 24px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Thanks for joining Orbyt! This short video walks you through your portal, start to finish. It takes about 2 minutes.</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><a href="https://drive.google.com/file/d/1ZmorULJD2j91teDbvRLh6CFTi1UqKI76/view" style="display:block;text-decoration:none"><img src="https://portal.orbytconnect.com/email/email-tour-vendor.jpg" width="512" alt="Watch the vendor portal tour (about 2 minutes)" style="display:block;width:100%;max-width:512px;height:auto;border:0;border-radius:10px"></a></td></tr>
   <tr><td align="center" style="padding:24px 44px 34px"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://drive.google.com/file/d/1ZmorULJD2j91teDbvRLh6CFTi1UqKI76/view" style="display:inline-block;padding:14px 32px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Watch the tour &nbsp;&#9654;</a></td></tr></table>
     <p style="margin:10px 0 0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:13px;color:#2C4260;opacity:.8">About 2 minutes</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><div style="height:1px;background:#E3DFD0;line-height:1px;font-size:1px">&nbsp;</div></td></tr>
   <tr><td class="pad" style="padding:30px 44px 12px">
     <p style="margin:0 0 20px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Your next steps</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">1</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Finish getting approved</span><br>Add your services, business details, agent references and insurance. Your checklist shows what&#x27;s left.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">2</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Build out your profile</span><br>Upload your marketing materials and invite up to 10 agents you&#x27;ve worked with to review you.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">3</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Send your first quote</span><br>When a request comes in, you&#x27;ll see the home, the agent&#x27;s notes and Orbyt&#x27;s fee before you send.</td></tr></table></td></tr></table></td></tr>
   <tr><td style="padding:6px 0 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#18314F"><tr><td class="pad" style="padding:30px 44px">
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#CAAC4B">Get Orbyt on your phone</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:20px;line-height:1.35;font-weight:500;color:#ffffff">Add it to your home screen and turn on notifications, so new quote requests reach you right away.</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
      <td class="col" width="50%" valign="top" style="padding-right:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">iPhone</span><br>Open portal.orbytconnect.com in Safari, tap Share, then Add to Home Screen.</td>
      <td class="col" width="50%" valign="top" style="padding-left:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">Android</span><br>Open it in Chrome, tap the menu, then Add app to Home screen.</td></tr></table>
   </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#F6F4EA" style="background-color:#F6F4EA;border:1px solid #E3DFD0;border-radius:12px"><tr><td bgcolor="#F6F4EA" style="background-color:#F6F4EA;padding:26px 28px;border-radius:12px">
     <p style="margin:0 0 14px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Help grow the network</p>
     <p style="margin:0 0 10px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:21px;line-height:1.3;font-weight:500;color:#18314F">Bring someone good with you</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;line-height:1.6;color:#2C4260">Know a great vendor, or an agent who&#x27;d use Orbyt? The Spread the word box in your portal has your own sign-up link to share.</p>
     <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://portal.orbytconnect.com" style="display:inline-block;padding:13px 28px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Share your link</a></td></tr></table>
    </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 36px"><p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Once your references are in, I&#x27;ll review your profile and approve you, usually within a day or two.</p>
     <p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Questions? Email me at <a href="mailto:ashleigh@orbytconnect.com" style="color:#18314F">ashleigh@orbytconnect.com</a>.</p>
     <p style="margin:0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.5;color:#18314F">Ashleigh<br><span style="color:#2C4260;font-size:14px">Founder, Orbyt</span></p></td></tr>
  </table></td></tr>
 <tr><td align="center" style="padding:22px 20px 8px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;line-height:1.6;color:#2C4260;opacity:.75">Orbyt LLC · 711 S Nardo Ave, Solana Beach, CA<br>You're getting this because you just joined Orbyt.</td></tr>
</table></td></tr></table></body></html>$wel$)
on conflict (key) do update set subject = excluded.subject, html = excluded.html, updated_at = now();

insert into public.email_templates (key, subject, html) values ('welcome_partner', 'Welcome to Orbyt: your quick portal tour', $wel$<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><title>Welcome to Orbyt: your quick portal tour</title>
<link href="https://fonts.googleapis.com/css2?family=Jost:wght@300;400;500&display=swap" rel="stylesheet">
<style>body{margin:0;padding:0;background:#F6F4EA}a{color:#18314F}@media (max-width:620px){.wrap{width:100%!important}.pad{padding-left:22px!important;padding-right:22px!important}.col{display:block!important;width:100%!important;padding:0 0 14px!important}h1{font-size:27px!important}}</style></head>
<body style="margin:0;padding:0;background:#F6F4EA">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">Your next steps, plus a short tour of your portal.</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#F6F4EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" class="wrap" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:600px">
 <tr><td align="center" style="padding:6px 0 26px"><img src="https://portal.orbytconnect.com/email/orbyt-logo.png" width="170" alt="Orbyt" style="display:block;width:170px;height:auto;border:0"></td></tr>
 <tr><td style="background:#ffffff;border:1px solid #E3DFD0;border-radius:14px;overflow:hidden">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
   <tr><td class="pad" style="padding:38px 44px 8px">
     <p style="margin:0 0 12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F;font-weight:400">Welcome to the Closing Partner Directory</p>
     <h1 style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:32px;line-height:1.18;font-weight:500;color:#18314F">You&#x27;re in. Here&#x27;s your portal in one short video</h1>
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Hi {{first_name}},</p>
     <p style="margin:0 0 24px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Thanks for joining the Closing Partner Directory! This short video walks you through your portal. It takes under 2 minutes.</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><a href="https://drive.google.com/file/d/1EY7zzYf5qAosHNXllSqmrL3lVdP-18xq/view" style="display:block;text-decoration:none"><img src="https://portal.orbytconnect.com/email/email-tour-partner.jpg" width="512" alt="Watch the closing partner portal tour (under 2 minutes)" style="display:block;width:100%;max-width:512px;height:auto;border:0;border-radius:10px"></a></td></tr>
   <tr><td align="center" style="padding:24px 44px 34px"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://drive.google.com/file/d/1EY7zzYf5qAosHNXllSqmrL3lVdP-18xq/view" style="display:inline-block;padding:14px 32px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Watch the tour &nbsp;&#9654;</a></td></tr></table>
     <p style="margin:10px 0 0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:13px;color:#2C4260;opacity:.8">Under 2 minutes</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><div style="height:1px;background:#E3DFD0;line-height:1px;font-size:1px">&nbsp;</div></td></tr>
   <tr><td class="pad" style="padding:30px 44px 12px">
     <p style="margin:0 0 20px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Your next steps</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">1</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Finish getting listed</span><br>Add your services, license and details. Your checklist shows what&#x27;s left.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">2</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Write your ad</span><br>A short ad about your business shows right on your marketing listing.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">3</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">See where agents find you</span><br>Agents browse the Closing Partner Directory by service and area, and your listing shows on their clients&#x27; projects.</td></tr></table></td></tr></table></td></tr>
   <tr><td style="padding:6px 0 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#18314F"><tr><td class="pad" style="padding:30px 44px">
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#CAAC4B">Get Orbyt on your phone</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:20px;line-height:1.35;font-weight:500;color:#ffffff">Add it to your home screen and turn on notifications, so listing updates reach you right away.</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
      <td class="col" width="50%" valign="top" style="padding-right:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">iPhone</span><br>Open portal.orbytconnect.com in Safari, tap Share, then Add to Home Screen.</td>
      <td class="col" width="50%" valign="top" style="padding-left:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">Android</span><br>Open it in Chrome, tap the menu, then Add app to Home screen.</td></tr></table>
   </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#F6F4EA" style="background-color:#F6F4EA;border:1px solid #E3DFD0;border-radius:12px"><tr><td bgcolor="#F6F4EA" style="background-color:#F6F4EA;padding:26px 28px;border-radius:12px">
     <p style="margin:0 0 14px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Help grow the network</p>
     <p style="margin:0 0 10px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:21px;line-height:1.3;font-weight:500;color:#18314F">Bring someone good with you</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;line-height:1.6;color:#2C4260">Know a great lender, title or escrow pro, or an agent who&#x27;d use Orbyt? The Spread the word box in your portal has your own sign-up link to share.</p>
     <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://portal.orbytconnect.com" style="display:inline-block;padding:13px 28px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Share your link</a></td></tr></table>
    </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 36px"><p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Once your details are in, I&#x27;ll check your license and publish your listing, usually within a day.</p>
     <p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Questions? Email me at <a href="mailto:ashleigh@orbytconnect.com" style="color:#18314F">ashleigh@orbytconnect.com</a>.</p>
     <p style="margin:0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.5;color:#18314F">Ashleigh<br><span style="color:#2C4260;font-size:14px">Founder, Orbyt</span></p></td></tr>
  </table></td></tr>
 <tr><td align="center" style="padding:22px 20px 8px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;line-height:1.6;color:#2C4260;opacity:.75">Orbyt LLC · 711 S Nardo Ave, Solana Beach, CA<br>You're getting this because you just joined Orbyt.</td></tr>
</table></td></tr></table></body></html>$wel$)
on conflict (key) do update set subject = excluded.subject, html = excluded.html, updated_at = now();

insert into public.email_templates (key, subject, html) values ('welcome_agent', 'Welcome to Orbyt: your quick tour', $wel$<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><title>Welcome to Orbyt: your quick tour</title>
<link href="https://fonts.googleapis.com/css2?family=Jost:wght@300;400;500&display=swap" rel="stylesheet">
<style>body{margin:0;padding:0;background:#F6F4EA}a{color:#18314F}@media (max-width:620px){.wrap{width:100%!important}.pad{padding-left:22px!important;padding-right:22px!important}.col{display:block!important;width:100%!important;padding:0 0 14px!important}h1{font-size:27px!important}}</style></head>
<body style="margin:0;padding:0;background:#F6F4EA">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">How Orbyt works from your side, in under 3 minutes.</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#F6F4EA"><tr><td align="center" style="padding:28px 12px">
<table role="presentation" class="wrap" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:600px">
 <tr><td align="center" style="padding:6px 0 26px"><img src="https://portal.orbytconnect.com/email/orbyt-logo.png" width="170" alt="Orbyt" style="display:block;width:170px;height:auto;border:0"></td></tr>
 <tr><td style="background:#ffffff;border:1px solid #E3DFD0;border-radius:14px;overflow:hidden">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
   <tr><td class="pad" style="padding:38px 44px 8px">
     <p style="margin:0 0 12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F;font-weight:400">Welcome to Orbyt</p>
     <h1 style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:32px;line-height:1.18;font-weight:500;color:#18314F">You&#x27;re in. Here&#x27;s Orbyt in one short video</h1>
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Hi {{first_name}},</p>
     <p style="margin:0 0 24px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Thanks for joining Orbyt! This short video shows how it works from your side, start to finish. It takes under 3 minutes.</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><a href="https://drive.google.com/file/d/1yveDg-dA4B1cIMBsh_ScCcirmkb-pmod/view" style="display:block;text-decoration:none"><img src="https://portal.orbytconnect.com/email/email-tour-agent.jpg" width="512" alt="Watch the agent portal tour (under 3 minutes)" style="display:block;width:100%;max-width:512px;height:auto;border:0;border-radius:10px"></a></td></tr>
   <tr><td align="center" style="padding:24px 44px 34px"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://drive.google.com/file/d/1yveDg-dA4B1cIMBsh_ScCcirmkb-pmod/view" style="display:inline-block;padding:14px 32px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Watch the tour &nbsp;&#9654;</a></td></tr></table>
     <p style="margin:10px 0 0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:13px;color:#2C4260;opacity:.8">Under 3 minutes</p></td></tr>
   <tr><td class="pad" style="padding:0 44px"><div style="height:1px;background:#E3DFD0;line-height:1px;font-size:1px">&nbsp;</div></td></tr>
   <tr><td class="pad" style="padding:30px 44px 12px">
     <p style="margin:0 0 20px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">How it works</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">1</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Start a project</span><br>For a seller&#x27;s listing or a buyer client. Tick what the home needs and the date you&#x27;re working toward.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">2</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Compare, share and book</span><br>Quotes come back side by side. Share them with your client, see their pick, and accept the one you want.</td></tr></table></td></tr><tr><td style="padding:0 0 18px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="44" valign="top" style="padding:2px 14px 0 0"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" align="center" valign="middle" style="width:32px;height:32px;border-radius:16px;background:#18314F;color:#ffffff;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;line-height:32px">3</td></tr></table></td><td valign="top" style="font-family:'Jost',Helvetica,Arial,sans-serif;color:#2C4260;font-size:15px;line-height:1.55"><span style="color:#18314F;font-weight:500;font-size:16px">Closing partners and reviews</span><br>Find lenders, title, escrow and more in the directory, and leave a quick review when the work is done.</td></tr></table></td></tr></table></td></tr>
   <tr><td style="padding:6px 0 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#18314F"><tr><td class="pad" style="padding:30px 44px">
     <p style="margin:0 0 6px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#CAAC4B">Get Orbyt on your phone</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:20px;line-height:1.35;font-weight:500;color:#ffffff">Add it to your home screen and turn on notifications, so new quotes and project updates reach you right away.</p>
     <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
      <td class="col" width="50%" valign="top" style="padding-right:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">iPhone</span><br>Open portal.orbytconnect.com in Safari, tap Share, then Add to Home Screen.</td>
      <td class="col" width="50%" valign="top" style="padding-left:12px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:14px;line-height:1.55;color:#E9EDF2"><span style="color:#ffffff;font-weight:500">Android</span><br>Open it in Chrome, tap the menu, then Add app to Home screen.</td></tr></table>
   </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#F6F4EA" style="background-color:#F6F4EA;border:1px solid #E3DFD0;border-radius:12px"><tr><td bgcolor="#F6F4EA" style="background-color:#F6F4EA;padding:26px 28px;border-radius:12px">
     <p style="margin:0 0 14px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;letter-spacing:.2em;text-transform:uppercase;color:#A8871F">Help grow the network</p>
     <p style="margin:0 0 10px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:21px;line-height:1.3;font-weight:500;color:#18314F">Bring someone good with you</p>
     <p style="margin:0 0 18px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;line-height:1.6;color:#2C4260">Know an agent who&#x27;d like a deeper bench, or a vendor who does great work? The Spread the word box in your portal has your own sign-up link to share.</p>
     <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="#18314F" style="border-radius:999px;background-color:#18314F"><a href="https://portal.orbytconnect.com" style="display:inline-block;padding:13px 28px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:15px;font-weight:500;color:#ffffff;background-color:#18314F;border:1px solid #18314F;text-decoration:none;border-radius:999px">Share your link</a></td></tr></table>
    </td></tr></table></td></tr>
   <tr><td class="pad" style="padding:30px 44px 36px"><p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">When you&#x27;re ready, start your first project. I&#x27;ll introduce local vendors who are licensed and insured, and checked before they join.</p>
     <p style="margin:0 0 16px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.6;color:#2C4260">Questions? Email me at <a href="mailto:ashleigh@orbytconnect.com" style="color:#18314F">ashleigh@orbytconnect.com</a>.</p>
     <p style="margin:0;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.5;color:#18314F">Ashleigh<br><span style="color:#2C4260;font-size:14px">Founder, Orbyt</span></p></td></tr>
  </table></td></tr>
 <tr><td align="center" style="padding:22px 20px 8px;font-family:'Jost',Helvetica,Arial,sans-serif;font-size:12px;line-height:1.6;color:#2C4260;opacity:.75">Orbyt LLC · 711 S Nardo Ave, Solana Beach, CA<br>You're getting this because you just joined Orbyt.</td></tr>
</table></td></tr></table></body></html>$wel$)
on conflict (key) do update set subject = excluded.subject, html = excluded.html, updated_at = now();

-- Send a full designed email (the template carries its own layout), same sender, reply-to and Email log as other portal emails
create or replace function public.orbyt_email_html(p_to text, p_subject text, p_html text, p_kind text)
returns void language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; k text; addr text := lower(trim(p_to)); rid bigint;
begin
  select value into cfg from public.settings where key = 'email';
  if cfg is null or coalesce((cfg ->> 'enabled')::boolean, false) = false then return; end if;
  if addr is null or addr not like '%_@_%.%' then return; end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  if k is null then
    insert into public.email_log (kind, to_email, subject, status) values (p_kind, addr, p_subject, 'not sent: Resend key missing');
    return;
  end if;
  select net.http_post(
    url     := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
    body    := jsonb_build_object('from', cfg ->> 'from', 'to', jsonb_build_array(addr), 'reply_to', cfg ->> 'admin', 'subject', p_subject, 'html', p_html)
  ) into rid;
  insert into public.email_log (kind, to_email, subject, status, request_id) values (p_kind, addr, p_subject, 'queued', rid);
exception when others then
  raise warning 'Orbyt email not sent to %: %', addr, sqlerrm;
end $$;
revoke execute on function public.orbyt_email_html(text, text, text, text) from public, anon, authenticated;

create or replace function public.welcome_send(p_user uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u auth.users%rowtype; v public.vendors%rowtype; pr public.profiles%rowtype; side text; who text; t public.email_templates%rowtype;
begin
  if exists (select 1 from public.welcome_sent where user_id = p_user) then return 'already'; end if;
  select * into u from auth.users where id = p_user;
  if u.id is null or u.email_confirmed_at is null then return 'not confirmed'; end if;
  select * into v from public.vendors where user_id = p_user order by created_at limit 1;
  if v.id is not null then
    side := case when v.kind = 'closing' then 'partner' else 'vendor' end; who := v.contact_name;
  else
    select * into pr from public.profiles where id = p_user;
    if pr.role = 'agent' then side := 'agent'; who := pr.full_name; end if;
  end if;
  if side is null then return 'no role'; end if;
  select * into t from public.email_templates where key = 'welcome_' || side;
  if t.key is null then return 'no template'; end if;
  insert into public.welcome_sent (user_id, kind) values (p_user, side) on conflict (user_id) do nothing;
  perform public.orbyt_email_html(u.email, t.subject,
    replace(t.html, '{{first_name}}', coalesce(nullif(public.h(public.first_name(who)), ''), 'there')), 'welcome');
  return 'sent ' || side;
end $$;
revoke execute on function public.welcome_send(uuid) from public, anon, authenticated;

create or replace function public.welcome_on_confirm() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email_confirmed_at is not null and old.email_confirmed_at is null then perform public.welcome_send(new.id); end if;
  return new;
exception when others then
  raise warning 'welcome email: %', sqlerrm;
  return new;
end $$;
revoke execute on function public.welcome_on_confirm() from public, anon, authenticated;
drop trigger if exists welcome_on_confirm on auth.users;
create trigger welcome_on_confirm after update of email_confirmed_at on auth.users
  for each row execute function public.welcome_on_confirm();
