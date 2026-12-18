// Checks a certificate of insurance with Claude right after it's uploaded, and saves what it found for
// Ashleigh's admin view. It never approves anything or emails the vendor: Ashleigh still clicks Verified,
// or sends the fix note (which this pre-fills).
// Netlify runs "-background" functions for up to 15 minutes and answers the caller right away.
// Netlify settings this needs (Site configuration > Environment variables, Production):
//   ANTHROPIC_API_KEY      an API key from console.anthropic.com
//   ORBYT_BILLING_SECRET   the shared secret already set up for card payments (reused here)
//   COI_MODEL              optional, defaults to claude-sonnet-5-5
import { rpc, env, SB_URL } from "../lib/stripe.mjs";

const MAX_BYTES = 15e6;
const IMAGE_TYPES = new Set(["image/jpeg", "image/png", "image/gif", "image/webp"]);

const PROMPT = (t) => `You are checking a certificate of insurance (usually an ACORD 25 form, sometimes with endorsement pages) that a vendor uploaded to Orbyt LLC, a San Diego real estate vendor network.

The vendor on file:
- Business name: ${t.business || "unknown"}
- Legal name: ${t.legal_name || "not given"}
- DBA: ${t.dba || "none"}
- Contact: ${t.contact || "not given"}

Read every page and answer with one JSON object only, no other text:
{
  "is_certificate": true if this is a certificate of insurance or an insurance declarations/endorsement document,
  "named_insured": the insured's name exactly as printed, or null,
  "named_insured_matches": true if the named insured is plausibly the same business as the vendor (legal name, DBA, business name, or the owner's name for a sole proprietor),
  "gl_each_occurrence": the commercial general liability EACH OCCURRENCE limit as a number of dollars, or null if there is no general liability coverage,
  "gl_aggregate": the general liability GENERAL AGGREGATE limit as a number of dollars, or null,
  "gl_expires": the general liability policy expiration date as YYYY-MM-DD, or null,
  "certificate_holder_orbyt": true if Orbyt LLC is the certificate holder,
  "additional_insured_orbyt": true if Orbyt LLC is named as an additional insured (in the description box, the ADDL INSD column marked for general liability together with Orbyt named, or an endorsement naming Orbyt or covering any person or organization required by written contract),
  "endorsement_attached": true if an additional insured endorsement page (for example CG 20 10, CG 20 37, a blanket additional insured endorsement, or the carrier's equivalent) is included in this file,
  "observations": one or two short sentences on anything else Ashleigh should know, or ""
}
If a value is unclear or unreadable, use null or false rather than guessing.`;

const money = (n) => "$" + Number(n).toLocaleString("en-US");
const longDate = (d) => new Date(d + "T12:00:00Z").toLocaleDateString("en-US", { month: "long", day: "numeric", year: "numeric", timeZone: "UTC" });

// Turn what Claude read into Orbyt's rules. The rules live here, not in the prompt, so they're applied the same way every time.
export function judge(found, t, today = new Date().toISOString().slice(0, 10)) {
  if (!found || found.is_certificate === false) {
    return { status: "unreadable", issues: ["This doesn't look like a certificate of insurance."] };
  }
  const needAI = !t.partner && t.group !== "low";
  const issues = [];
  if (found.named_insured && found.named_insured_matches === false) {
    issues.push(`The named insured is ${found.named_insured}, which doesn't match ${t.legal_name || t.business} on Orbyt.`);
  }
  const occ = Number(found.gl_each_occurrence), agg = Number(found.gl_aggregate);
  const aggMin = t.group === "low" ? 1e6 : 2e6;
  if (!found.gl_each_occurrence && !found.gl_aggregate) issues.push("There's no general liability coverage listed.");
  else {
    if (!(occ >= 1e6)) issues.push(`General liability is ${found.gl_each_occurrence ? money(occ) : "not shown"} per occurrence. Orbyt needs at least $1,000,000.`);
    if (!(agg >= aggMin)) issues.push(`The general liability aggregate is ${found.gl_aggregate ? money(agg) : "not shown"}. Orbyt needs at least ${money(aggMin)}.`);
  }
  if (!found.gl_expires) issues.push("The policy expiration date isn't shown.");
  else if (found.gl_expires < today) issues.push(`The policy expired on ${longDate(found.gl_expires)}.`);
  if (needAI) {
    if (!found.additional_insured_orbyt) issues.push("Orbyt LLC isn't listed as an additional insured.");
    if (!found.endorsement_attached) issues.push("The additional insured endorsement page isn't attached.");
    if (!found.certificate_holder_orbyt) issues.push("Orbyt LLC isn't the certificate holder.");
  }
  const notes = [];
  if (found.gl_expires && t.expires_entered && found.gl_expires !== t.expires_entered) {
    notes.push(`The certificate shows ${longDate(found.gl_expires)}; the date entered at upload was ${longDate(t.expires_entered)}.`);
  }
  if (found.observations) notes.push(String(found.observations).slice(0, 400));
  return { status: issues.length ? "issues" : "ok", issues, notes };
}

async function askClaude(file, mediaType, t) {
  const data = Buffer.from(file).toString("base64");
  const block = mediaType === "application/pdf"
    ? { type: "document", source: { type: "base64", media_type: "application/pdf", data } }
    : { type: "image", source: { type: "base64", media_type: mediaType, data } };
  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": env("ANTHROPIC_API_KEY"), "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({
      model: env("COI_MODEL") || "claude-sonnet-5-5",
      max_tokens: 1200,
      messages: [{ role: "user", content: [block, { type: "text", text: PROMPT(t) }] }],
    }),
  });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(`Claude API ${res.status}: ${(out.error && out.error.message) || "error"}`);
  const text = (out.content || []).filter((c) => c.type === "text").map((c) => c.text).join("");
  const m = text.match(/\{[\s\S]*\}/);
  if (!m) throw new Error("Claude didn't return JSON");
  return { found: JSON.parse(m[0]), model: out.model };
}

export default async (req) => {
  if (req.method !== "POST") return;
  const { vendorId, url } = await req.json().catch(() => ({}));
  if (typeof vendorId !== "string" || typeof url !== "string") { console.log("coi-check: missing vendorId or url"); return; }
  console.log("coi-check: start", vendorId);
  const secret = env("ORBYT_BILLING_SECRET");
  if (!env("ANTHROPIC_API_KEY") || !secret) { console.log("coi-check: ANTHROPIC_API_KEY or ORBYT_BILLING_SECRET isn't set"); return; }
  let t;
  try { t = await rpc("coi_ai_target", { p_secret: secret, p_vendor: vendorId }); } catch (e) { console.log("coi-check target", e.message); return; }
  if (!t || !t.path) { console.log("coi-check: no certificate on file for this vendor", JSON.stringify(t)); return; }
  // Only fetch a signed link to this vendor's current certificate in Orbyt's own storage
  const prefix = `${SB_URL}/storage/v1/object/sign/vendor-files/`;
  if (!url.startsWith(prefix) || decodeURIComponent(url.slice(prefix.length).split("?")[0]) !== t.path) { console.log("coi-check: link isn't for the current certificate"); return; }
  const save = (result) => rpc("coi_ai_save", { p_secret: secret, p_vendor: vendorId, p_path: t.path, p_result: result })
    .then((x) => console.log("coi-check: saved", result.status, x)).catch((e) => console.log("coi-check save failed", e.message));
  try {
    const r = await fetch(url);
    if (!r.ok) throw new Error("couldn't open the file");
    const buf = await r.arrayBuffer();
    if (buf.byteLength > MAX_BYTES) throw new Error("file is over 15 MB");
    let type = (r.headers.get("content-type") || "").split(";")[0].trim().toLowerCase();
    if (type !== "application/pdf" && !IMAGE_TYPES.has(type)) {
      if (/\.pdf$/i.test(t.path)) type = "application/pdf";
      else { await save({ status: "unreadable", issues: ["This file type can't be checked automatically. Open it and check it by hand."] }); return; }
    }
    console.log("coi-check: file", type, buf.byteLength, "bytes");
    const { found, model } = await askClaude(buf, type, t);
    await save({ ...judge(found, t), found, model });
  } catch (e) {
    console.log("coi-check failed", e.message);
    await save({ status: "error", issues: [], notes: ["The automatic check couldn't finish. Check this one by hand, or try Check again."], error: String(e.message).slice(0, 200) });
  }
};
