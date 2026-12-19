/* Closing partner launch offer: 90 days free for anyone who signs up by Dec 31, 2026 (Pacific). After that, $20 a month from the day they agree. */
function pacificDay(d){return(d?new Date(d):new Date()).toLocaleDateString("en-CA",{timeZone:"America/Los_Angeles"})}
function offerOpen(){return pacificDay()<="2026-12-31"}
function launchOffer(v){return(v&&v.createdAt?pacificDay(v.createdAt):pacificDay())<="2026-12-31"}
/* =====================================================================
   Orbyt portal: live data layer (Supabase)
   The screens talk to S.db the same way they did in the prototype.
   This file translates those reads and saves into the Supabase tables.
   ===================================================================== */
const SB_URL="https://wqlsmrkmmbydqsuooshc.supabase.co";
const SB_KEY="sb_publishable_vmIhLd3MJNWkraNwDe4n_Q_DAMFLavF";
let sb=null;
// the portal home, whatever page address someone arrived on (like /join/vendor)
const portalHome=()=>location.origin+"/";
const D={};                       // raw rows, by table
const TABLES=["profiles","vendors","vendor_admin","vendor_private","vendor_notes","projects","project_private","project_admin",
  "project_members","default_shares","bids","invoices","reviews","favorites","task_checks","client_links","my_tasks","time_logs",
  "spend","contacts","market_requests","settings","vendor_agreements","terms_acceptances","review_requests","home_cards","intros","listing_payments","vendor_billing","message_threads","messages","message_reads","sms_consents","client_picks","vendor_references","coi_checks"];
const nz=v=>v===""||v===undefined?null:v;
const camel=s=>s.replace(/_([a-z])/g,(m,c)=>c.toUpperCase());
const snake=s=>s.replace(/[A-Z]/g,c=>"_"+c.toLowerCase());
const byKey=(rows,k)=>{const m={};for(const r of rows||[])m[r[k]]=r;return m};
const isDeferred=x=>x&&typeof x==="object"&&x.__file;
const safeName=n=>String(n||"file").replace(/[^\w.\-]+/g,"_").slice(-80);
const fail=(error,what)=>{if(error){console.error(what,error);throw{message:friendlyDbError(error)}}};
function friendlyDbError(e){const m=String((e&&e.message)||e||"");
  if(/row-level security|permission denied/i.test(m))return"You don't have access to change that.";
  if(/duplicate key/i.test(m))return"That's already saved.";
  if(/Only Orbyt|has to come from|can't move|You can only|don't have access/i.test(m))return m.replace(/^.*?ERROR:\s*/,"");
  return"That didn't save. Check your connection and try again."}

async function fetchAll(t){
  // review requests come through a function so the private review links never reach the page
  if(t==="review_requests"){if(!S.uid)return undefined;const{data,error}=await sb.rpc("review_requests_list");return error?undefined:(data||[])}
  let out=[],from=0;
  for(;;){const{data,error}=await sb.from(t).select("*").range(from,from+999);
    if(error){console.error("load "+t,error);return t==="terms_acceptances"||t==="home_cards"||t==="intros"||t==="listing_payments"||t==="vendor_billing"||t==="message_threads"||t==="messages"||t==="message_reads"||t==="sms_consents"?undefined:out} // no terms step until update 8 is in, no home team cards until update 13
    out=out.concat(data||[]);if(!data||data.length<1000)return out;from+=1000}
}

/* ---------- shaping rows for the screens ---------- */
function appVendors(){const A=byKey(D.vendor_admin,"vendor_id"),P=byKey(D.vendor_private,"vendor_id");
  return(D.vendors||[]).map(v=>{const a=A[v.id]||{},p=P[v.id]||{},coi=(p.insurance_paths||[]).map(x=>"vendor-files:"+x);
    return{id:v.id,userId:v.user_id,name:v.name,contactName:v.contact_name||"",email:v.email||"",phone:v.phone||"",web:v.website||"",
      services:v.services||[],category:(v.services||[])[0]||"",areas:normAreas(v.areas||[]),areaNote:v.area_note||"",years:v.years_in_business||"",
      team:v.team_size||"",leadTime:v.lead_time||"",worksWithAgents:v.works_with_agents||"",portfolioUrl:v.portfolio_url||"",
      photoIds:(v.photo_paths||[]).map(x=>"vendor-photos:"+x),instagram:v.instagram||"",eoInsurance:!!v.eo_insurance,portfolioPdf:v.portfolio_pdf?"vendor-photos:"+v.portfolio_pdf:"",portfolioPdfPath:v.portfolio_pdf||"",overviewPdf:v.overview_pdf||"",promoServices:v.promo_services||[],serviceDetails:v.service_details||[],kind:v.kind||"vendor",license:v.license_number||"",licenseExpires:v.license_expires||"",licenseNoExpiry:!!v.license_no_expiry,promoOffer:v.promo_offer||"",promoDetails:v.promo_details||"",promoRequestedAt:v.promo_requested_at||"",featuredUntil:a.featured_until||"",listingPaidThrough:a.listing_paid_through||"",overviewPdfName:v.overview_pdf_name||"",adHeadline:v.ad_headline||"",adBody:v.ad_body||"",adImage:v.ad_image||"",portfolioPdfName:v.portfolio_pdf_name||"",available:v.available!==false,source:v.source||"",createdAt:v.created_at,
      approved:a.vendor_id?!!a.approved:(kind()==="orbyt"?false:true),featured:!!a.featured,licensed:!!a.licensed,insured:!!a.insured,repeatJobs:a.repeat_jobs||0,approvedAt:a.approved_at,
      pricing:p.pricing||{},references:p.references_text||"",heard:p.heard_about||"",signupNotes:p.signup_notes||"",promoInterest:p.promo_interest||"",coiIds:coi,coiId:coi[0]||"",coiUrl:p.coi_url||"",insurance:p.insurance||{},insPaths:p.insurance_paths||[],
      legalName:p.legal_name||"",dba:p.dba||"",businessType:p.business_type||"",signerTitle:p.signer_title||"",marketingOptOut:!!p.marketing_opt_out,
      insVerifiedPath:a.insurance_verified_path||"",insVerifiedAt:a.insurance_verified_at||"",insExpires:a.insurance_expires||"",insNote:a.insurance_note||"",insNoteAt:a.insurance_note_at||"",insNoteKind:a.insurance_note_kind||""}})}
function appProjects(){const PP=byKey(D.project_private,"project_id"),PA=byKey(D.project_admin,"project_id");
  return(D.projects||[]).map(p=>{const pp=PP[p.id]||{},pa=PA[p.id]||{};
    return{id:p.id,agent:p.agent_name,agentId:p.agent_id,agentEmail:p.agent_email||"",agentPhone:p.agent_phone||"",brokerage:p.brokerage||"",
      address:p.address,refCode:p.ref_code||"",area:normArea(p.area||""),clientType:p.client_type,targetDate:p.target_date||"",categories:p.categories||[],notes:p.notes||"",
      addedServices:p.added_services||{},closing:p.closing||[],listed:!!p.listed,listedAt:p.listed_at,workOrder:p.work_order||null,source:p.source||"",createdBy:p.created_by||"",createdAt:p.created_at,
      client:pp.client_name||"",clientEmail:pp.client_email||"",clientPhone:pp.client_phone||"",budget:pp.budget||"",listPrice:pp.list_price==null?null:Number(pp.list_price),sqft:p.sqft||null,pmInterest:pp.pm_interest||"",optionRequests:pp.option_requests||{},
      pm:!!pa.pm,pmInvoice:pa.pm_invoice||null,completed:!!pa.completed,completedAt:pa.completed_at,
      members:(D.project_members||[]).filter(m=>m.project_id===p.id).sort((a,b)=>String(a.added_at).localeCompare(String(b.added_at)))
        .map(m=>({id:m.id,name:m.name,email:m.email,role:m.role,notify:!!m.notify,fromDefault:!!m.from_default,userId:m.user_id,addedAt:m.added_at}))}})}
const BID_COLS=["project_id","category","vendor_id","vendor_name","status","introduced_at","introduced_by","intro_note","avail_checked","suggest_rank",
  "requested_at","amount","days","note","quote_path","quote_name","quote_is_image","submitted_at","rev","prev_amount","change_note","changes_at","price_changed_at","price_change_note","changes_by",
  "chosen_at","confirmed_at","start_date","confirm_note","decline_reason","decline_stage","decline_note","declined_at","step_agreement","step_paid","done",
  "done_at","done_by","available_from","expires_on","final_amount","final_note","final_reported_by","final_reported_at","final_confirmed_at","final_dispute","fee_type","lost_reason","lost_note","lost_gap","lost_at"];
function appBids(){const INV=byKey(D.invoices,"bid_id");
  return(D.bids||[]).map(b=>{const o={id:b.id};for(const c of BID_COLS)o[camel(c)]=b[c];
    o.vendorId=b.vendor_id||"";o.vendorName=b.vendor_name||"";o.amount=b.amount==null?null:Number(b.amount);o.finalAmount=b.final_amount==null?null:Number(b.final_amount);
    o.prevAmount=b.prev_amount==null?null:Number(b.prev_amount);o.pdfId=b.quote_path?"quotes:"+b.quote_path:"";o.pdfName=b.quote_name||"";o.pdfIsImage=!!b.quote_is_image;
    o.steps={agreement:!!b.step_agreement,paid:!!b.step_paid};o.assignedTo=b.assigned_to||"";o.startDate=b.start_date||"";o.availableFrom=b.available_from||"";o.expiresOn=b.expires_on||"";o.feeType=b.fee_type||"";
    const i=INV[b.id];if(i)o.invoice={status:i.status,number:i.number||"",at:i.invoiced_at,paidAt:i.paid_at,fee:i.fee,note:i.note||""};
    for(const k of["changeNote","declineNote","declineReason","note","introNote","confirmNote","finalNote"])if(o[k]==null)o[k]="";
    return o})}
function appReviews(){return(D.reviews||[]).map(r=>({id:r.id,bidId:r.bid_id,vendorId:r.vendor_id,projectId:r.project_id,agent:r.agent_name||"",agentId:r.agent_id,
  rating:r.rating,comment:r.comment||"",approved:!!r.approved,createdAt:r.created_at,source:r.source||"booked",brokerage:r.reviewer_brokerage||"",
  reviewerEmail:r.reviewer_email||"",workWhen:r.work_when||"",scores:r.scores||null,again:r.book_again==null?null:!!r.book_again,tags:r.tags||[]}))}
const settingVal=k=>((D.settings||[]).find(x=>x.key===k)||{}).value;
function myAgentName(){return S.me?(S.me.full_name||S.me.email):""}
function appCollection(n){
  switch(n){
    case"vendors":return appVendors();case"projects":return appProjects();case"bids":return appBids();case"reviews":return appReviews();
    case"mytasks":return(D.my_tasks||[]).map(m=>({id:m.id,title:m.title,due:m.due||"",projectId:m.project_id||"",done:!!m.done,doneAt:m.done_at,createdAt:m.created_at}));
    case"taskstate":{const done={},nudged={};for(const r of D.task_checks||[]){if(r.user_id!==S.uid)continue;if(r.checked_at)done[r.task_id]=r.checked_at;if(r.nudged_at)nudged[r.task_id]=r.nudged_at}
      return[{id:roleKey(),done,nudged}]}
    case"favorites":return[{id:favKey(myAgentName()),ids:(D.favorites||[]).filter(f=>f.user_id===S.uid).map(f=>f.vendor_id)}];
    case"settings":return[{id:"main",...(settingVal("main")||{})}];
    case"teams":return[{id:teamKey(myAgentName()),agent:myAgentName(),members:(D.default_shares||[]).filter(d=>d.owner_id===S.uid)
      .map(d=>({id:d.id,name:d.name,email:d.email,role:d.role,notify:!!d.notify}))}];
    case"signups":return(D.profiles||[]).filter(p=>p.role==="agent"&&p.id!==S.uid&&(p.status==="pending"||ageDays(p.approved_at||p.created_at)<30))
      .map(p=>({id:p.id,kind:"agent",name:p.full_name||p.email,email:p.email,phone:p.phone||"",brokerage:p.brokerage||"",areas:p.areas||[],
        status:p.status==="active"?"approved":p.status,createdAt:p.created_at}));
    case"markets":return(D.market_requests||[]).map(m=>({id:m.id,area:m.area,role:m.role||"agent",name:m.name||"",email:m.email||"",company:m.company||"",note:m.note||"",source:m.source||"",createdAt:m.created_at}));
    case"private/timelog/entries":return(D.time_logs||[]).map(t=>({id:t.id,date:t.logged_on,hours:Number(t.hours),type:t.kind,projectId:t.project_id||"",note:t.note||"",createdAt:t.created_at}));
    case"private/spend/entries":return(D.spend||[]).map(t=>({id:t.id,date:t.spent_on,amount:Number(t.amount),side:t.side||t.category||"",channel:t.channel||t.note||"",createdAt:t.created_at}));
    case"private/notes/vendors":{const g={};for(const n of D.vendor_notes||[])(g[n.vendor_id]=g[n.vendor_id]||[]).push({id:n.id,at:n.created_at,text:n.body});
      return Object.entries(g).map(([id,entries])=>({id,entries:entries.sort((a,b)=>String(b.at).localeCompare(String(a.at)))}))}
    case"private/contacts/agents":case"private/contacts/vendors":{const side=n.endsWith("agents")?"agent":"vendor",rows=(D.contacts||[]).filter(c=>c.side===side);
      return rows.length?[{id:side+"-all",rows:rows.map(c=>({n:c.name||"",e:c.email||"",c:c.company||"",a:c.area||""})),uploadedAt:rows.map(c=>c.imported_at).sort().pop()}]:[]}
  }
  return[];
}

/* ---------- the S.db stand-in ---------- */
function makeSupabaseDb(){
  const colL={},docL={};
  const snap=n=>({docs:appCollection(n).map(d=>({id:d.id,exists:true,data:()=>{const x={...d};delete x.id;return x}}))});
  const docSnap=p=>{if(p==="private/config"){const v=settingVal("config");return{id:"config",exists:!!v,data:()=>({...(v||{})})}}return{id:p,exists:false,data:()=>({})}};
  function notify(){for(const[n,fns]of Object.entries(colL)){const s=snap(n);fns.forEach(fn=>fn(s))}for(const[p,fns]of Object.entries(docL)){const s=docSnap(p);fns.forEach(fn=>fn(s))}}
  async function reload(){const res=await Promise.all(TABLES.map(fetchAll));TABLES.forEach((t,i)=>D[t]=res[i]);notify()}
  const split=p=>{const i=p.lastIndexOf("/");return[p.slice(0,i),p.slice(i+1)]};
  const ref=p=>{const[c,id]=split(p);return{id,
    set:async d=>{await write(c,id,"set",d);await reload()},
    update:async d=>{await write(c,id,"update",d);await reload()},
    delete:async()=>{await write(c,id,"delete");await reload()},
    onSnapshot:fn=>{(docL[p]=docL[p]||[]).push(fn);return()=>{}}}};
  return{
    collection:c=>({onSnapshot:fn=>{(colL[c]=colL[c]||[]).push(fn);return()=>{}},
      add:async d=>{const id=await write(c,null,"add",d);await reload();return{id}},doc:id=>ref(c+"/"+id)}),
    doc:ref,reload,_has:()=>true};
}

/* ---------- uploads ---------- */
const liveAssets={upload:async file=>({id:{__file:file}})};
async function putFile(bucket,folder,file){
  const path=folder+"/"+Date.now().toString(36)+"-"+safeName(file.name);
  const{error}=await sb.storage.from(bucket).upload(path,file,{contentType:file.type||undefined,upsert:false});
  fail(error,"upload");return path;
}
const SIGNED={},SIGNING={};
function signedUrl(id){if(!id||typeof id!=="string")return"";if(SIGNED[id])return SIGNED[id];
  if(!SIGNING[id]){SIGNING[id]=true;const i=id.indexOf(":"),bucket=id.slice(0,i),path=id.slice(i+1);
    sb.storage.from(bucket).createSignedUrl(path,3600).then(({data,error})=>{if(!error&&data){SIGNED[id]=data.signedUrl;schedule()}})}
  return""}
function blobHref(id){return signedUrl(id)||"#"}
// automatic certificate check: a Netlify background function reads the file with Claude and saves what it found
async function coiCheck(vid,path,watch){try{const{data,error}=await sb.storage.from("vendor-files").createSignedUrl(path,900);if(error||!data||!data.signedUrl)return;
  fetch("/.netlify/functions/coi-check-background",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({vendorId:vid,url:data.signedUrl})}).catch(()=>{});
  if(watch){S.coiWait={...(S.coiWait||{}),[vid]:Date.now()};[45e3,90e3].forEach(ms=>setTimeout(()=>S.db.reload(),ms))}}catch(_){}}
const coiFor=v=>{const r=(D.coi_checks||[]).find(x=>x.vendor_id===v.id);return r&&r.path===(v.insurance||{}).path?r:null};

/* ---------- saves: screen fields to table columns ---------- */
const pick=(d,map)=>{const o={};for(const[k,col]of Object.entries(map))if(k in d)o[col]=typeof d[k]==="string"&&col.match(/_(date|at)$|^target_date$|^due$/)?nz(d[k]):d[k];return o};
const VENDOR_MAP={name:"name",contactName:"contact_name",email:"email",phone:"phone",web:"website",services:"services",areas:"areas",areaNote:"area_note",
  years:"years_in_business",team:"team_size",leadTime:"lead_time",worksWithAgents:"works_with_agents",portfolioUrl:"portfolio_url",available:"available",source:"source"};
const VADMIN_MAP={approved:"approved",featured:"featured",featuredUntil:"featured_until",listingPaidThrough:"listing_paid_through",licensed:"licensed",insured:"insured",repeatJobs:"repeat_jobs",approvedAt:"approved_at"};
const VPRIV_MAP={pricing:"pricing",references:"references_text",heard:"heard_about",signupNotes:"signup_notes",promoInterest:"promo_interest",coiUrl:"coi_url"};
const PROJ_MAP={sqft:"sqft",closing:"closing",agent:"agent_name",agentEmail:"agent_email",agentPhone:"agent_phone",brokerage:"brokerage",address:"address",area:"area",clientType:"client_type",
  targetDate:"target_date",categories:"categories",notes:"notes",addedServices:"added_services",listed:"listed",listedAt:"listed_at",workOrder:"work_order",source:"source",createdBy:"created_by"};
const PPRIV_MAP={listPrice:"list_price",client:"client_name",budget:"budget",pmInterest:"pm_interest",optionRequests:"option_requests"};
const PADMIN_MAP={pm:"pm",pmInvoice:"pm_invoice",completed:"completed",completedAt:"completed_at"};
const stripStore=p=>String(p||"").replace(/^[a-z-]+:/,"");

async function write(c,id,op,d){
  d=d||{};
  if(c==="bids"){
    if(op==="delete"){fail((await sb.from("bids").delete().eq("id",id)).error,"bid");return}
    const row={};
    for(const[k,v]of Object.entries(d)){
      if(k==="pdfId"){if(!isDeferred(v))row.quote_path=v?stripStore(v):null;continue}
      if(k==="pdfName"){row.quote_name=v||null;continue}
      if(k==="pdfIsImage"){row.quote_is_image=!!v;continue}
      if(k==="steps"){row.step_agreement=!!(v&&v.agreement);row.step_paid=!!(v&&v.paid);continue}
      if(k==="invoice"||k==="createdAt")continue;
      const col=snake(k);if(BID_COLS.includes(col))row[col]=(col==="vendor_id"||col==="start_date"||col==="available_from"||col==="expires_on"||col==="fee_type")?nz(v):v;
    }
    let bidId=id;
    if(op==="add"){const r=await sb.from("bids").insert(row).select("id").single();fail(r.error,"bid");bidId=r.data.id}
    else if(Object.keys(row).length)fail((await sb.from("bids").update(row).eq("id",id)).error,"bid");
    if(isDeferred(d.pdfId)){const f=d.pdfId.__file,path=await putFile("quotes",bidId,f);
      fail((await sb.from("bids").update({quote_path:path,quote_name:d.pdfName||f.name,quote_is_image:/^image\//.test(f.type||"")}).eq("id",bidId)).error,"bid file")}
    if("invoice"in d){const v=d.invoice||{};
      if(!v.status)fail((await sb.from("invoices").delete().eq("bid_id",bidId)).error,"invoice");
      else{const cur=(D.invoices||[]).find(i=>i.bid_id===bidId)||{};
        fail((await sb.from("invoices").upsert({bid_id:bidId,status:v.status,number:v.number??cur.number??null,invoiced_at:v.at??cur.invoiced_at??null,
          paid_at:v.paidAt??cur.paid_at??(v.status==="paid"?new Date().toISOString():null),fee:"fee"in v?v.fee:cur.fee??null,note:"note"in v?v.note:cur.note??null})).error,"invoice")}}
    return bidId;
  }
  if(c==="projects"){
    if(op==="delete"){fail((await sb.from("projects").delete().eq("id",id)).error,"project");return}
    const main=pick(d,PROJ_MAP),priv=pick(d,PPRIV_MAP),adm=pick(d,PADMIN_MAP);
    if("budget"in priv)priv.budget=nz(priv.budget);
    let pid=id;
    if(op==="add"){
      if(kind()==="agent")main.agent_id=S.uid;
      else{const ag=(D.profiles||[]).find(x=>x.email&&d.agentEmail&&x.email.toLowerCase()===String(d.agentEmail).toLowerCase());main.agent_id=ag?ag.id:null}
      const r=await sb.from("projects").insert(main).select("id").single();fail(r.error,"project");pid=r.data.id;
    }else if(Object.keys(main).length)fail((await sb.from("projects").update(main).eq("id",pid)).error,"project");
    if(Object.keys(priv).length)fail((await sb.from("project_private").upsert({project_id:pid,...priv})).error,"project details");
    if(Object.keys(adm).length&&kind()==="orbyt")fail((await sb.from("project_admin").upsert({project_id:pid,...adm})).error,"project admin");
    if(Array.isArray(d.members)){
      const cur=(D.project_members||[]).filter(m=>m.project_id===pid),want=d.members,em=x=>String(x.email||"").toLowerCase();
      for(const m of cur)if(!want.some(w=>em(w)===em(m)))fail((await sb.from("project_members").delete().eq("id",m.id)).error,"sharing");
      for(const w of want){const m=cur.find(x=>em(x)===em(w));
        if(!m)fail((await sb.from("project_members").insert({project_id:pid,name:w.name,email:em(w),role:w.role||"Team member",notify:!!w.notify,from_default:!!w.fromDefault,added_by:S.uid})).error,"sharing");
        else if(!!m.notify!==!!w.notify||m.role!==w.role)fail((await sb.from("project_members").update({notify:!!w.notify,role:w.role}).eq("id",m.id)).error,"sharing")}
    }
    return pid;
  }
  if(c==="vendors"){
    if(op==="delete"){fail((await sb.from("vendors").delete().eq("id",id)).error,"vendor");return}
    const main=pick(d,VENDOR_MAP),adm=pick(d,VADMIN_MAP),priv=pick(d,VPRIV_MAP);
    if(d.category&&!d.services)main.services=[d.category];
    let vid=id;
    if(op==="add"){const r=await sb.from("vendors").insert(main).select("id").single();fail(r.error,"vendor");vid=r.data.id;
      fail((await sb.from("vendor_admin").upsert({vendor_id:vid,...adm})).error,"vendor");fail((await sb.from("vendor_private").upsert({vendor_id:vid,...priv})).error,"vendor")}
    else{if(Object.keys(main).length)fail((await sb.from("vendors").update(main).eq("id",vid)).error,"vendor");
      if(Object.keys(adm).length)fail((await sb.from("vendor_admin").upsert({vendor_id:vid,...adm})).error,"vendor");
      if(Object.keys(priv).length)fail((kind()==="vendor"?await sb.from("vendor_private").update(priv).eq("vendor_id",vid):await sb.from("vendor_private").upsert({vendor_id:vid,...priv})).error,"vendor");
      const v=(D.vendors||[]).find(x=>x.id===vid);
      if(d.approved===true&&v&&v.user_id)fail((await sb.rpc("admin_set_user_status",{p_user:v.user_id,p_status:"active"})).error,"approve")}
    const cois=[...(d.coiIds||[]),...(d.coiId?[d.coiId]:[])],photos=d.photoIds||[];
    if(cois.some(isDeferred)||photos.some(isDeferred)){
      const ins=[],ph=[];for(const x of cois)ins.push(isDeferred(x)?await putFile("vendor-files",vid,x.__file):stripStore(x));
      for(const x of photos)ph.push(isDeferred(x)?await putFile("vendor-photos",vid,x.__file):stripStore(x));
      if(cois.length)fail((await sb.from("vendor_private").upsert({vendor_id:vid,insurance_paths:[...new Set(ins.filter(Boolean))]})).error,"vendor files");
      if(photos.length)fail((await sb.from("vendors").update({photo_paths:ph.filter(Boolean)}).eq("id",vid)).error,"vendor photos")}
    return vid;
  }
  if(c==="reviews"){
    if(op==="add"){const r=await sb.from("reviews").insert({bid_id:d.bidId,vendor_id:d.vendorId,project_id:d.projectId,agent_id:kind()==="agent"?S.uid:null,
      agent_name:d.agent||myAgentName(),rating:d.rating,comment:d.comment||null,scores:d.scores||null,...(d.tags&&d.tags.length?{tags:d.tags}:{}),book_again:d.again==null?null:!!d.again,approved:kind()==="orbyt"?!!d.approved:false}).select("id").single();fail(r.error,"review");return r.data.id}
    if(op==="delete"){fail((await sb.from("reviews").delete().eq("id",id)).error,"review");return}
    fail((await sb.from("reviews").update({approved:!!d.approved}).eq("id",id)).error,"review");return id;
  }
  if(c==="mytasks"){
    if(op==="delete"){fail((await sb.from("my_tasks").delete().eq("id",id)).error,"task");return}
    const row=pick(d,{title:"title",due:"due",projectId:"project_id",done:"done",doneAt:"done_at"});if("project_id"in row)row.project_id=nz(row.project_id);if("due"in row)row.due=nz(row.due);
    if(op==="add"){const r=await sb.from("my_tasks").insert(row).select("id").single();fail(r.error,"task");return r.data.id}
    fail((await sb.from("my_tasks").update(row).eq("id",id)).error,"task");return id;
  }
  if(c==="markets"){
    if(op==="add"){const r=await sb.from("market_requests").insert({user_id:S.uid,area:d.area,role:d.role||null,name:d.name||null,email:d.email||null,company:d.company||null,
      note:d.note||null,source:d.source||null,created_at:d.createdAt||undefined}).select("id").single();fail(r.error,"area request");return r.data.id}
    if(op==="delete"){fail((await sb.from("market_requests").delete().eq("id",id)).error,"area request");return}
    return id;
  }
  if(c==="private/timelog/entries"){
    if(op==="delete"){fail((await sb.from("time_logs").delete().eq("id",id)).error,"time");return}
    const r=await sb.from("time_logs").insert({project_id:nz(d.projectId),kind:d.type||"matching",hours:Number(d.hours),note:d.note||null,logged_on:d.date||undefined}).select("id").single();
    fail(r.error,"time");return r.data.id;
  }
  if(c==="private/spend/entries"){
    if(op==="delete"){fail((await sb.from("spend").delete().eq("id",id)).error,"spend");return}
    const r=await sb.from("spend").insert({spent_on:d.date||undefined,amount:Number(d.amount),side:d.side||null,channel:d.channel||null}).select("id").single();
    fail(r.error,"spend");return r.data.id;
  }
  if(c==="private"&&id==="config"){fail((await sb.from("settings").upsert({key:"config",value:d,is_public:false})).error,"settings");return}
  if(c==="settings"){fail((await sb.from("settings").upsert({key:id,value:d,is_public:id==="main"})).error,"settings");return}
  if(c==="private/notes/vendors"){
    const cur=(D.vendor_notes||[]).filter(n=>n.vendor_id===id),want=d.entries||[];
    for(const n of cur)if(!want.some(w=>w.id===n.id))fail((await sb.from("vendor_notes").delete().eq("id",n.id)).error,"note");
    for(const w of want)if(!w.id)fail((await sb.from("vendor_notes").insert({vendor_id:id,body:w.text,created_at:w.at||undefined})).error,"note");
    return;
  }
  if(c==="private/contacts/agents"||c==="private/contacts/vendors"){const side=c.endsWith("agents")?"agent":"vendor";
    if(op==="delete"){fail((await sb.from("contacts").delete().eq("side",side)).error,"contacts");return}
    const rows=(d.rows||[]).map(r=>({side,name:r.n||null,email:r.e||null,company:r.c||null,area:r.a||null,source:"CSV upload"}));
    for(let i=0;i<rows.length;i+=500)fail((await sb.from("contacts").insert(rows.slice(i,i+500))).error,"contacts");return}
  if(c==="taskstate"){const want={};for(const[t,at]of Object.entries(d.done||{}))(want[t]=want[t]||{}).checked_at=at;for(const[t,at]of Object.entries(d.nudged||{}))(want[t]=want[t]||{}).nudged_at=at;
    const cur=(D.task_checks||[]).filter(r=>r.user_id===S.uid);
    for(const r of cur)if(!want[r.task_id])fail((await sb.from("task_checks").delete().eq("user_id",S.uid).eq("task_id",r.task_id)).error,"task");
    const rows=Object.entries(want).map(([task_id,v])=>({user_id:S.uid,task_id,checked_at:v.checked_at||null,nudged_at:v.nudged_at||null}));
    if(rows.length)fail((await sb.from("task_checks").upsert(rows)).error,"task");return}
  if(c==="favorites"){const want=new Set(d.ids||[]),cur=(D.favorites||[]).filter(f=>f.user_id===S.uid);
    for(const f of cur)if(!want.has(f.vendor_id))fail((await sb.from("favorites").delete().eq("user_id",S.uid).eq("vendor_id",f.vendor_id)).error,"favorite");
    for(const vid of want)if(!cur.some(f=>f.vendor_id===vid))fail((await sb.from("favorites").insert({user_id:S.uid,vendor_id:vid})).error,"favorite");return}
  if(c==="teams"){const cur=(D.default_shares||[]).filter(x=>x.owner_id===S.uid),want=d.members||[],em=x=>String(x.email||"").toLowerCase();
    for(const x of cur)if(!want.some(w=>em(w)===em(x)))fail((await sb.from("default_shares").delete().eq("id",x.id)).error,"sharing");
    for(const w of want){const x=cur.find(y=>em(y)===em(w));
      if(!x)fail((await sb.from("default_shares").insert({owner_id:S.uid,name:w.name,email:em(w),role:w.role,notify:!!w.notify})).error,"sharing");
      else if(!!x.notify!==!!w.notify||x.role!==w.role)fail((await sb.from("default_shares").update({notify:!!w.notify,role:w.role}).eq("id",x.id)).error,"sharing")}
    return}
  if(c==="signups"){if(d.status==="approved")fail((await sb.rpc("admin_set_user_status",{p_user:id,p_status:"active"})).error,"approve");return}
  console.warn("Not saved: unknown collection",c,op);
}

/* ---------- sign in, sign up, approval ---------- */
function friendlyAuthError(e){const m=String((e&&e.message)||e||"");
  if(/invalid login/i.test(m))return"That email and password don't match. Try again, or reset your password.";
  if(/not confirmed/i.test(m))return"Confirm your email first. Check your inbox for the link from Orbyt.";
  if(/already registered|already exists/i.test(m))return"That email already has an account. Try signing in instead.";
  if(/password/i.test(m)&&/least|short|weak|contain|character/i.test(m))return PW_RULE+".";
  if(/rate limit|too many/i.test(m))return"Too many tries. Wait a minute, then try again.";
  return m||"Something went wrong. Try again."}
function protoBanner(){return""}
function accountFor(){return null}
function agentProfile(name){
  if(S.me&&(name===myAgentName()))return{name,email:S.me.email||"",phone:S.me.phone||"",brokerage:S.me.brokerage||"",areas:normAreas(S.me.areas||[])};
  const p=S.projects.find(x=>x.agent===name&&(x.agentEmail||x.agentPhone))||{};return{name,email:p.agentEmail||"",phone:p.agentPhone||"",brokerage:p.brokerage||"",areas:[]};
}
function isOnProject(p,agent){return kind()==="agent"?true:p.agent===agent}
const authMsg=()=>`<p class="small warntext autherr" role="alert" style="margin:0" ${S.authErr?"":"hidden"}>${esc(S.authErr||"")}</p>`;
const showPw=id=>`<label class="checkrow"><input type="checkbox" id="${id}" data-showpw> Show password</label>`;
function authView(){
  const m=S.authMode||"signin",err=authMsg();
  if(!S.authReady)return `<div class="emptystate" style="margin-top:28px"><h2>Loading</h2><p>Checking your sign-in.</p></div>`;
  const card=(eyebrow,title,body)=>`<section class="auth one"><div class="authcard"><div class="eyebrow">${eyebrow}</div><h1>${title}</h1>${body}</div></section>`;
  if(m==="pending"&&S.setupV&&S.setupV.kind==="closing"&&setupMissing(S.setupV).length)return finishSetupView();
  if(m==="pending"&&S.billMine&&S.billMine.kind==="closing"){const bm=S.billMine,first=bm.start?fmtDate(bm.start):"";
    return card("Almost there",`Thanks${S.pendingName?", "+esc(S.pendingName):""}`,`<p>I'll check your license and let you know when your listing is live, usually within a day.</p>
      ${bm.enabled?(bm.has_card?`<div class="callout" style="margin:12px 0"><p style="margin:0"><span class="strong">Your card is saved.</span> Your launch offer is free, and your first $20 charge is on ${esc(first)}. Cancel anytime before then and you won't be charged.</p></div>`
        :`<div class="callout" style="margin:12px 0"><p style="margin:0 0 8px"><span class="strong">Last step: add your card.</span> ${bm.start&&bm.start>pacificDay()?`Your launch offer gives you 90 days free. Your card isn't charged until ${esc(first)}, then it's $20 a month for your marketing listing.`:"Your marketing listing is $20 a month, charged when you add your card."} Cancel anytime before then and you won't be charged.</p>
          <button class="btn" data-act="paycard" data-kind="listing">Add my card</button></div>`):""}
      <p class="small">Ashleigh at Orbyt</p><div class="actions"><button class="btn ghost" data-act="signout">Sign out</button></div>`)}
  if(m==="pending"&&S.setupV&&setupMissing(S.setupV).length)return finishSetupView();
  if(m==="pending")return card("Almost there",`Thanks${S.pendingName?", "+esc(S.pendingName):""}`,`<p>${S.setupV?"Your profile is complete. ":""}I review every new account before the first introduction, usually within a day. You'll get an email as soon as you're in.</p><p class="small">Ashleigh at Orbyt</p>
    <div class="actions"><button class="btn ghost" data-act="signout">Sign out</button></div>`);
  if(m==="declined")return card("Account","This account isn't active",`<p>Reach out to ashleigh@orbytconnect.com with any questions.</p><div class="actions"><button class="btn ghost" data-act="signout">Sign out</button></div>`);
  if(m==="team")return teamJoinView(card);
  if(m==="checkemail")return card("One more step","Check your email",`<p>I sent a confirmation link to <span class="strong">${esc(S.pendingEmail||"your inbox")}</span>. Click it, then sign in here${S.pendingPartner?" to finish your listing under Get listed":S.pendingVendor?". Your dashboard opens right away, and Get approved lists the few details I need before your first introduction":""}.</p>
    <div class="actions"><button class="btn" data-act="authmode" data-m="signin">Back to sign in</button></div>`);
  if(m==="forgot")return card("Password","Reset your password",`<form class="authform" data-proto="forgot" novalidate>
      <label class="field"><span>Email</span><input type="email" id="fp-email" name="email" autocomplete="email" required></label>${err}
      <p class="small authnote" role="status" style="margin:0" ${S.authNote?"":"hidden"}>${esc(S.authNote||"")}</p>
      <div class="actions"><button class="btn" type="submit">Email me a reset link</button><button class="btn ghost" type="button" data-act="authmode" data-m="signin">Back to sign in</button></div></form>`);
  if(m==="newpass")return card("Password","Choose a new password",`<form class="authform" data-proto="newpass" novalidate>
      <label class="field"><span>New password</span><input type="password" id="np-pass" name="password" autocomplete="new-password" required></label>${pwRules()}
      <label class="field"><span>Type it again</span><input type="password" id="np-pass2" name="password2" autocomplete="new-password" required></label>${showPw("np-show")}${err}
      <button class="btn" type="submit">Save password</button></form>`);
  if(m==="agent"||m==="vendor")return signupView(m);
  if(m==="partner"&&typeof partnerSignupView==="function")return partnerSignupView();
  if(m==="join")return card("Join Orbyt","How will you use Orbyt?",`<p class="small" style="margin:0">Pick one to get started. Every match is made by a real person.</p>
    <div class="demolist"><button class="demoacct" data-act="authmode" data-m="agent"><span class="strong">I'm an agent</span><span class="small">The right team for every listing</span></button>
      <button class="demoacct" data-act="authmode" data-m="vendor"><span class="strong">I'm a vendor partner</span><span class="small">More of the work you're good at, less chasing it</span></button>
      <button class="demoacct" data-act="authmode" data-m="partner"><span class="strong">I'm a closing partner</span><span class="small">Lending, title, escrow, insurance, inspections and more</span></button></div>
    <p class="small" style="margin:0">Already have an account? <button class="linkbtn" data-act="authmode" data-m="signin">Sign in</button></p>`);
  return `<section class="auth"><div class="authcard"><div class="eyebrow">Welcome back</div><h1>Sign in to Orbyt</h1>
      <form class="authform" data-proto="signin" novalidate>
        <label class="field"><span>Email</span><input type="email" id="si-email" name="email" autocomplete="email" required placeholder="you@brokerage.com"></label>
        <label class="field"><span>Password</span><input type="password" id="si-pass" name="password" autocomplete="current-password" required></label>${showPw("si-show")}${err}
        <button class="btn" type="submit">Sign in</button>
        <button class="linkbtn" type="button" data-act="authmode" data-m="forgot">Forgot your password?</button></form></div>
    <div class="authcard demo"><div class="eyebrow">New to Orbyt?</div><h2>We know people.</h2>
      <p class="small" style="margin:0">Agents get vendors matched to each home. Vendor partners get warm intros to agents who need their work. Every match is made by a real person.</p>
      <div class="demolist"><button class="demoacct" data-act="authmode" data-m="agent"><span class="strong">Join as an agent</span><span class="small">Free to join. The right team for every listing</span></button>
        <button class="demoacct" data-act="authmode" data-m="vendor"><span class="strong">Join as a vendor partner</span><span class="small">More of the work you're good at</span></button>
        <button class="demoacct" data-act="authmode" data-m="partner"><span class="strong">Join as a closing partner</span><span class="small">Lending, title, escrow, insurance, inspections and more</span></button></div></div></section>`;
}
function signupView(m){
  const ck=(name,list)=>`<div class="checks">${list.map((x,i)=>`<label><input type="checkbox" id="su-${name}-${i}" name="${name}" value="${esc(x)}">${esc(x)}</label>`).join("")}</div>`;
  const sel=(id,label,list)=>`<label class="field"><span>${label}</span><select id="su-${id}" name="${id}"><option value="">Choose one</option>${list.map(x=>`<option>${esc(x)}</option>`).join("")}</select></label>`;
  return `<section class="auth one"><div class="authcard"><div class="eyebrow">${m==="agent"?"For agents":"For vendor partners"}</div>
    <h1>${m==="agent"?"The right team for every listing":"More of the work you're good at"}</h1>
    <p class="small" style="margin:0">${m==="agent"?"Orbyt is free for agents. Join in about a minute, then add a listing and I'll start lining up vendors matched to the home.":"I'll check your references and reach out before your first introduction."}</p>
    <form class="authform" data-proto="signup" data-kind="${m}" novalidate>
      ${m==="agent"?`${suSec(1,"About you",`<div class="grid"><label class="field"><span>First name</span><input type="text" id="su-first" name="first" autocomplete="given-name" required></label>
        <label class="field"><span>Last name</span><input type="text" id="su-last" name="last" autocomplete="family-name" required></label>
        <label class="field"><span>Mobile phone</span><input type="tel" id="su-phone" name="phone" autocomplete="tel" required></label>
        <label class="field"><span>Brokerage</span><input type="text" id="su-brokerage" name="brokerage" autocomplete="organization" required></label></div>
        <label class="field"><span>Email</span><input type="email" id="su-email" name="email" autocomplete="email" required></label>
        ${licFields("su","","","DRE license number","01234567")}`)}
      ${suSec(2,"Your login",`<div class="grid"><label class="field"><span>Create a password</span><input type="password" id="su-pass" name="password" autocomplete="new-password" required></label>
        <label class="field"><span>Type it again</span><input type="password" id="su-pass2" name="password2" autocomplete="new-password" required></label></div>${pwRules()}${showPw("su-show")}`)}
      ${suSec(3,"Agree and join",`<label class="checkrow top"><input type="checkbox" id="su-terms" name="terms"> <span>I agree to the ${termsLink(m)}.</span></label>${smsBox("su-sms")}`)}`
      :`<div class="stepnote"><span class="strong">Step 1 of 2: create your account.</span> About 3 minutes. Then you'll go straight to your dashboard, where Get approved asks for your exact services and a few business details. Every field is required unless it says optional.</div>
      ${suSec(1,"About you",suPerson())}
      ${suSec(2,"Your company",suBiz())}
      ${suSec(3,"Your services",`<small class="small">Pick each kind of work you do. You'll choose your exact services on your dashboard next.</small>${svcPicker("vendor","su-svc",[],[],null,true)}
        <label class="field"><span>Request a category (optional, separate with commas)</span><input type="text" id="su-othersvc" name="othersvc" placeholder="Anything you offer that isn't listed"></label>
        <div class="field cwq" id="su-cw"><span>Is any of your work part of a home sale's closing?</span>
          <p class="small" style="margin:0 0 6px">For example: inspections or reports required by the purchase contract or the lender (home, termite, roof or sewer), appraisals, notary or signing services, or home warranties.</p>
          <div class="checks">${[["no","No"],["yes","Yes, that's my main business"],["some","Some of it"]].map(([v,l],i)=>`<label><input type="radio" id="su-cw-${i}" name="closingwork" value="${v}">${l}</label>`).join("")}</div>
          <div class="callout cwyes" id="su-cwyes" hidden><p class="small" style="margin:0 0 8px">Because your work is part of the closing, federal rules say Orbyt can't charge a fee per introduction. Instead, you'll get a marketing listing in the closing partner directory, where agents and their buyers can find you. Your details carry over.</p>
            <button class="btn sm" type="button" id="su-cwgo" data-act="cwswitch">Continue as a closing partner</button></div>
          <div id="su-cwsome" hidden><label class="field"><span>Which of your services are part of closings?</span><input type="text" id="su-cwnote" name="cwnote" maxlength="200" placeholder="Termite reports for escrow"></label>
            <p class="small" style="margin:4px 0 0">Those jobs won't come through Orbyt introductions, so there's never a fee on them. You're welcome to list that work in the closing partner directory too.</p></div></div>`)}
      ${suSec(4,"Service area",ck("area",AREAS)+suOtherArea())}
      <div class="knowbox"><div class="eyebrow">Good to know before you join</div>
        <div class="knowrow"><span class="knowico" aria-hidden="true">$</span><div><span class="strong">Fees.</span> Orbyt is free to join. You only pay a fee when an introduction turns into a paid job, and the client pays you directly, the same as always. <button class="linkbtn" type="button" data-act="feetoggle">See the fee structure</button>
          <div id="su-fees" hidden>${signupFees()}${keyHighlights("vendor")}</div></div></div>
        <div class="knowrow"><span class="knowico" aria-hidden="true">✓</span><div class="insnote" id="su-insnote" aria-live="polite"><span class="strong">Insurance.</span> Select your services above to view the insurance requirements for your trade.</div></div></div>
      ${suSec(5,"Agent references",refFields("su","","Agents you've worked with","At least 1 is required and 2 is ideal. Once you confirm your email, I'll send each one a short, private reference request. It helps to give them a heads-up."))}
      ${suSec(6,"Your login",`<div class="grid"><label class="field"><span>Create a password</span><input type="password" id="su-pass" name="password" autocomplete="new-password" required></label>
        <label class="field"><span>Type it again</span><input type="password" id="su-pass2" name="password2" autocomplete="new-password" required></label></div>${pwRules()}${showPw("su-show")}`)}
      ${suSec(7,"Agree and join",suAgree("vendor")+smsBox("su-sms"))}`}
      <p class="small" style="margin:0">Read how Orbyt handles your information in our <a href="${esc(new URL("privacy.html",portalHome()).href)}" target="_blank" rel="noopener">Privacy Policy</a>.</p>${authMsg()}
      <div class="actions"><button class="btn" type="submit">Join Orbyt</button><button class="btn ghost" type="button" data-act="authmode" data-m="signin">Back to sign in</button></div>
    </form></div></section>`;
}
async function enter(user){
  if(S.recovering)return;   // finish choosing a new password first
  S.uid=user.id;S.email=user.email;
  const{data:prof}=await sb.from("profiles").select("*").eq("id",user.id).maybeSingle();
  if(S.recovering)return;
  S.me=prof||null;S.authReady=true;
  if(!prof||prof.status==="pending"){S.authMode="pending";S.pendingName=prof&&prof.full_name?prof.full_name.split(" ")[0]:"";
    if(prof&&prof.role==="vendor"){try{const{data}=await sb.rpc("billing_mine");S.billMine=data||null}catch(_){S.billMine=null}
      await loadSetupV(user.id)}
    render();return}
  if(prof.status==="declined"){S.authMode="declined";render();return}
  if(prof.role==="agent"||prof.role==="vendor")sb.rpc("note_terms_login").then(()=>{},()=>{});
  let role="orbyt";
  if(prof.role==="agent")role="agent:"+(prof.full_name||prof.email);
  S.teamMember=false;
  if(prof.role==="vendor"){const{data:v}=await sb.from("vendors").select("id").eq("user_id",user.id).maybeSingle();
    if(v)role="vendor:"+v.id;else{const{data:tv}=await sb.rpc("my_vendor_id").then(r=>r,()=>({data:null}));role=tv?"vendor:"+tv:"vendor:none";S.teamMember=!!tv}}
  S.session=role;S.role=role;S.tab=role==="orbyt"?"dash":"tasks";S.authMode="signin";
  const db=makeSupabaseDb();S.db=db;S.assets=liveAssets;S.canWrite=true;
  S.downloads={save:async({filename,data})=>{const a=document.createElement("a");a.href=URL.createObjectURL(new Blob([data]));a.download=filename;document.body.appendChild(a);a.click();a.remove();return{status:"saved"}}};
  subscribeAll(db);render();
  try{await db.reload()}catch(e){console.error(e);toast("Couldn't load your projects. Refresh to try again.")}
  loadSetupStatus();loadTeam();if(kind()==="orbyt"&&typeof loadEmailLog==="function")loadEmailLog();
  setInterval(()=>{if(document.visibilityState==="visible"&&!S.busy)db.reload().catch(()=>{})},30000);
}
function subscribeAll(db){
  db.collection("teams").onSnapshot(snap=>{S.teams={};snap.docs.forEach(d=>S.teams[d.id]=d.data());schedule()});
  db.collection("signups").onSnapshot(snap=>{S.signups=snap.docs.map(d=>({id:d.id,...d.data()}));schedule()});
  db.collection("markets").onSnapshot(snap=>{S.markets=snap.docs.map(d=>({id:d.id,...d.data()}));schedule()});
  for(const side of["agents","vendors"])db.collection("private/contacts/"+side).onSnapshot(snap=>{S.contacts={...S.contacts,[side]:snap.docs.map(d=>({id:d.id,...d.data()}))};schedule()});
  db.collection("private/timelog/entries").onSnapshot(snap=>{S.timelog=snap.docs.map(d=>({id:d.id,...d.data()}));schedule()});
  db.collection("private/spend/entries").onSnapshot(snap=>{S.spend=snap.docs.map(d=>({id:d.id,...d.data()}));schedule()});
  db.doc("private/config").onSnapshot(d=>{S.config=d.exists?d.data():{};schedule()});
  db.collection("private/notes/vendors").onSnapshot(snap=>{S.vnotes={};snap.docs.forEach(d=>S.vnotes[d.id]=d.data());schedule()});
  for(const n of["vendors","projects","bids","reviews","mytasks","taskstate","favorites","settings"])db.collection(n).onSnapshot(snap=>{
    if(n==="taskstate"||n==="favorites"||n==="settings"){S[n]={};snap.docs.forEach(d=>S[n][d.id]=d.data())}else S[n]=snap.docs.map(d=>({id:d.id,...d.data()}));
    S.loaded[n]=true;schedule()});
}

/* ---------- quote viewer and client links ---------- */
function quoteViewer(){
  const b=S.bids.find(x=>x.id===S.quoteView);if(!b){S.quoteView=null;return""}
  const url=signedUrl(b.pdfId);
  const body=!url?`<p class="small">Opening the quote...</p>`:b.pdfIsImage?`<img class="quoteimg" src="${esc(url)}" alt="Quote from ${esc(bidName(b))}">`
    :`<iframe class="quoteframe" src="${esc(url)}" title="Quote from ${esc(bidName(b))}"></iframe><p class="small" style="margin:0"><a href="${esc(url)}" target="_blank" rel="noopener">Open in a new tab</a></p>`;
  return `<div class="scrim" data-act="closequote"></div><div class="vcard wide" role="dialog" aria-modal="true" aria-labelledby="qv-title">
    <div class="vchead"><div style="min-width:0"><div class="eyebrow">${esc(b.category)} quote</div><h2 id="qv-title" style="font-weight:500;margin-top:4px">${esc(bidName(b))}</h2><div class="small">${esc(b.pdfName||"")}</div></div>
      <button class="xbtn" id="qv-close" data-act="closequote" aria-label="Close">×</button></div>${body}</div>`;
}
const clientUrl=t=>portalHome()+"?quotes="+t;
function clientLinkBlock(p){
  const l=(D.client_links||[]).find(x=>x.project_id===p.id&&!x.revoked_at);
  if(!l)return `<div class="callout"><p style="margin:0">Create a private link to send ${esc(cfn(p)||"your client")}. It updates as new quotes come in, and you can turn it off anytime.</p>
    <div class="actions"><button class="btn ghost sm" data-act="makelink" data-id="${esc(p.id)}">Create a private link</button></div></div>`;
  const url=clientUrl(l.token);
  return `<div class="callout"><p style="margin:0"><span class="strong">Private link for your client</span></p><p class="small" id="cl-url" style="margin:0;overflow-wrap:anywhere">${esc(url)}</p>
    <div class="actions"><button class="btn ghost sm" data-act="copylink" data-url="${esc(url)}">Copy link</button><button class="linkbtn" data-act="revokelink" data-id="${esc(l.id)}">Turn off this link</button></div></div>`;
}
async function renderClientPage(token){
  $("#who").innerHTML="";
  S.cpToken=token;const{data,error}=await sb.rpc("client_quotes",{p_token:token});
  if(error||!data){$("#app").innerHTML=`<section class="auth one"><div class="authcard"><div class="eyebrow">Quotes</div><h1>This link isn't active</h1><p>Ask your agent for a new link to your quotes.</p></div></section>`;return}
  S.cpData=Object.fromEntries((data.services||[]).map(s=>[s.service,s.pick||null]));
  const d=data,when=d.target_date?new Date(d.target_date+"T12:00:00").toLocaleDateString("en-US",{month:"long",day:"numeric"}):"";
  $("#app").innerHTML=`<section class="clientpage"><div class="eyebrow">Quotes for your ${d.client_type==="Buyer"?"new home":"listing"}</div><h1>${esc(d.address)}</h1>
    <p class="small">Prepared by ${esc(d.agent)} with Orbyt${when?" · "+(d.client_type==="Buyer"?"move-in ":"listing ")+esc(when):""}</p>
    ${(d.services||[]).some(s=>(s.quotes||[]).length&&!s.quotes.some(q=>q.booked))?`<div class="callout"><p style="margin:0">Tap <span class="strong">This is my pick</span> on the quote you like best, or add a note. ${esc(firstName(d.agent))} sees it right away and takes care of booking. Picking doesn't commit you to anything, and you can change it anytime.</p></div>`:""}
    ${(d.services||[]).map(s=>{const bk=(s.quotes||[]).some(q=>q.booked),pk=s.pick||null,can=!bk&&(s.quotes||[]).length;return `<div class="section"><h2>${esc(s.service)}</h2>${(s.quotes||[]).length?`<div class="unrows">${s.quotes.map(q=>`<div class="unrow cs${can&&pk&&pk.status==="pick"&&pk.bid_id===q.bid_id?" picked":""}"><div style="min-width:0"><span class="strong">${esc(q.vendor||"Vendor")}</span>${q.booked?' <span class="pill set">Booked</span>':""}${q.overview?`<div class="small"><a href="${esc(ovUrl(q.overview))}" target="_blank" rel="noopener">About ${esc(q.vendor||"them")} (PDF)</a></div>`:""}${q.rating?` <span class="small">★ ${esc(q.rating)} from ${q.review_count} ${q.review_count==1?"agent":"agents"}</span>`:""}${q.note?`<div class="small">${esc(q.note)}</div>`:""}</div>
      <div class="num unamt">${money(q.amount)}<div class="small">${esc([q.days?q.days+(q.days==1?" day":" days")+" of work":"",q.available_from?"can start "+fmtDate(q.available_from):"",q.booked?"":q.expires_on?(q.expires_on<isoDay(new Date())?"Quote expired ":"Quote expires ")+fmtDate(q.expires_on):"Quote does not expire."].filter(Boolean).join(" · "))}</div></div><div>${can?(pk&&pk.status==="pick"&&pk.bid_id===q.bid_id?`<span class="pill set">✓ Your pick</span>`:`<button class="btn ghost sm" data-act="cpick" data-s="${esc(s.service)}" data-b="${esc(q.bid_id)}">This is my pick</button>`):""}</div></div>`).join("")}</div>
      ${can?`${pk?`<p class="small" style="margin:8px 0 0">${pk.status==="pick"?`You picked ${esc((s.quotes.find(q=>q.bid_id===pk.bid_id)||{}).vendor||"a vendor")}. ${esc(firstName(d.agent))} will be in touch to book it.`:`You told ${esc(firstName(d.agent))} you're not sure yet.`}</p>`:""}
      <form class="form cpnote" data-form="cpnote" data-s="${esc(s.service)}" style="margin-top:8px"><label class="field"><span>Note for ${esc(firstName(d.agent))} (optional)</span><input type="text" id="cpn-${esc(s.service.replace(/\W+/g,"-"))}" name="note" maxlength="600" value="${esc(pk&&pk.note||"")}" placeholder="Questions, timing or anything that matters to you"></label>
        <div class="actions"><button class="btn ghost sm" type="submit">Send note</button>${pk&&pk.status==="unsure"?"":`<button class="linkbtn" type="button" data-act="cunsure" data-s="${esc(s.service)}">Not sure yet</button>`}</div></form>`:""}`:`<p class="small">Quotes are on the way.</p>`}</div>`}).join("")}
    <p class="small">Questions? Reach ${esc(d.agent)}${d.agent_email?" at "+esc(d.agent_email):""}${d.agent_phone?" or "+esc(d.agent_phone):""}. You'll pay each vendor directly.</p></section>`;
}

// client quotes page: mark a pick, "not sure yet" or a note
async function clientPick(svc,bid,status,note){
  const pk=((S.cpData||{})[svc])||null;
  const{error}=await sb.rpc("client_pick",{p_token:S.cpToken,p_service:svc,p_bid:bid||null,p_status:status,p_note:note??(pk&&pk.note)??null});
  if(error){toast(error.message||"That didn't go through. Try again.");return}
  toast(status==="pick"?"Got it. Your agent has been told.":"Sent to your agent.");await renderClientPage(S.cpToken)}
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="cpnote"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const svc=f.dataset.s,note=String(new FormData(f).get("note")||"").trim(),pk=(S.cpData||{})[svc];
  clientPick(svc,pk&&pk.status==="pick"?pk.bid_id:null,pk&&pk.status==="pick"?"pick":"unsure",note)},true);
document.addEventListener("click",async e=>{
  const t=e.target.closest("[data-act]");if(!t)return;const a=t.dataset.act;
  if(a==="cpick"){clientPick(t.dataset.s,t.dataset.b,"pick");return}
  if(a==="cunsure"){clientPick(t.dataset.s,null,"unsure");return}
  if(a==="signout"){await sb.auth.signOut();location.href=portalHome()}
  else if(a==="authmode"){S.authMode=t.dataset.m;S.authErr="";S.authNote="";render();window.scrollTo({top:0})}
  else if(a==="viewquote"){S.quoteView=t.dataset.id;render();$("#qv-close")?.focus()}
  else if(a==="closequote"){S.quoteView=null;render()}
  else if(a==="approveagent")guard(async()=>{fail((await sb.rpc("admin_set_user_status",{p_user:t.dataset.id,p_status:"active"})).error,"approve");await S.db.reload()},"Approved. They can sign in now.");
  else if(a==="makelink")guard(async()=>{fail((await sb.from("client_links").insert({project_id:t.dataset.id,created_by:S.uid})).error,"link");await S.db.reload()},"Private link created");
  else if(a==="revokelink")guard(async()=>{fail((await sb.from("client_links").update({revoked_at:new Date().toISOString()}).eq("id",t.dataset.id)).error,"link");await S.db.reload()},"Link turned off. It won't open anymore.");
  else if(a==="copylink"){const u=t.dataset.url;try{await navigator.clipboard.writeText(u);toast("Link copied")}catch(_){const el=$("#cl-url");if(el){const r=document.createRange();r.selectNodeContents(el);const s=getSelection();s.removeAllRanges();s.addRange(r)}toast("Selected. Copy it with your keyboard.")}}
});
document.addEventListener("change",e=>{const el=e.target;if(!el.matches||!el.matches("input[data-showpw]"))return;
  const f=el.closest("form");if(f)f.querySelectorAll('input[name="password"],input[name="password2"]').forEach(i=>i.type=el.checked?"text":"password")});
document.addEventListener("submit",async e=>{
  const f=e.target.closest("form[data-proto]");if(!f||f.dataset.proto==="teamjoin")return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),email=String(fd.get("email")||"").trim().toLowerCase(),pass=String(fd.get("password")||""),kindOf=f.dataset.proto;
  const btn=f.querySelector('button[type="submit"]');if(btn)btn.disabled=true;
  const done=(err,note)=>{S.authErr=err||"";S.authNote=note||"";if(btn)btn.disabled=false;
    const e1=f.querySelector(".autherr"),n1=f.querySelector(".authnote");
    if(f.isConnected&&e1){e1.textContent=S.authErr;e1.hidden=!S.authErr;if(n1){n1.textContent=S.authNote;n1.hidden=!S.authNote}if(S.authErr)e1.scrollIntoView({block:"nearest"})}else render()};
  const pass2=String(fd.get("password2")??pass);
  try{
    if(kindOf==="signin"){if(!email||!pass)return done("Enter your email and password.");
      const{data,error}=await sb.auth.signInWithPassword({email,password:pass});if(error)return done(friendlyAuthError(error));S.authErr="";await enter(data.user);return}
    if(kindOf==="forgot"){if(!email)return done("Enter the email you signed up with.");
      const{error}=await sb.auth.resetPasswordForEmail(email,{redirectTo:portalHome()});
      return done(error?friendlyAuthError(error):"","If that email has an account, a reset link is on its way.")}
    if(kindOf==="newpass"){if(pwProblem(pass))return done(pwProblem(pass));if(pass!==pass2)return done("Those passwords don't match. Type them again.");
      const{data,error}=await sb.auth.updateUser({password:pass});if(error)return done(friendlyAuthError(error));toast("Password saved");S.recovering=false;S.authMode="signin";try{history.replaceState(null,"",location.pathname)}catch(_){}await enter(data.user);return}
    if(kindOf==="signup"&&f.dataset.kind==="partner"&&typeof partnerSignup==="function")return await partnerSignup(f,fd,email,pass,pass2,done,btn);
    if(kindOf==="signup"){const m=f.dataset.kind,first=String(fd.get("first")||"").trim(),last=String(fd.get("last")||"").trim(),areas=[...fd.getAll("area"),...otherAreas(fd)];
      const svcs=[...new Set([...fd.getAll("svc"),...String(fd.get("othersvc")||"").split(",").map(x=>x.trim()).filter(Boolean).map(x=>x.charAt(0).toUpperCase()+x.slice(1))])];
      const g=k=>String(fd.get(k)||"").trim(),V=m==="vendor",digits=g("phone").replace(/\D/g,""),tp=null;
      // [problem, message, field to jump to]
      const checks=[[V&&!g("company"),"Add your company name.","#su-legal"],[!first||!last,"Add your first and last name.",!first?"#su-first":"#su-last"],
        [!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email),"Enter a valid email.","#su-email"],[digits.length<10,"Add a mobile phone number, with area code.","#su-phone"],
        [!V&&!g("brokerage"),"Add your brokerage.","#su-brokerage"],
        [V&&!svcs.length,"Pick or type at least one service you offer.","#su-svc-0"],[!!tp,tp&&tp.msg,tp&&"#"+tp.el.querySelector('input[name="sub"]').id],[V&&!areas.length,"Pick at least one service area.","#su-area-0"],
        [V&&!fd.get("closingwork"),"Tell me whether any of your work is part of a home sale's closing.","#su-cw-0"],
        [V&&fd.get("closingwork")==="yes","Your work is part of closings, so it's listed in the closing partner directory instead. Tap Continue as a closing partner.","#su-cwgo"],
        [V&&fd.get("closingwork")==="some"&&g("cwnote").length<3,"Tell me which of your services are part of closings.","#su-cwnote"],
        [V&&refCount(g("references"))<1,"Add at least one agent reference, with their name and email.","#su-ref-n0"],
        [!!pwProblem(pass),pwProblem(pass),"#su-pass"],[pass!==pass2,"Those passwords don't match. Type them again.","#su-pass2"],
        [V&&!g("legal"),"Add your company name.","#su-legal"],[V&&!g("title"),"Add your title.","#su-title"],
        [!V&&g("license").length<3,"Add your DRE license number.","#su-license"],[!V&&!okDay(g("licexp")),"Add your license expiration date.","#su-licexp"],
        [V&&!fd.get("signas"),SIGNAS_ERR,"#su-as-co"],[!fd.get("terms"),`Check the box to agree to the ${TERMS[m].title}.`,"#su-terms"],[false]];
      const hit=checks.find(c=>c[0]);
      if(hit){done(hit[1]);const el=hit[2]&&f.querySelector(hit[2]);if(el){el.scrollIntoView({block:"center"});try{el.focus({preventScroll:true})}catch(_){}}return}
      const meta={ref:S.ref||"",role:m,full_name:first+" "+last,phone:String(fd.get("phone")||"").trim(),areas,terms_version:TERMS[m].version,user_agent:navigator.userAgent.slice(0,300),...smsMeta(fd)};
      if(m==="agent")Object.assign(meta,{brokerage:g("brokerage"),license_number:g("license"),license_expires:g("licexp")});
      else Object.assign(meta,bizData(fd),{marketing_opt_out:!!fd.get("optout"),company:String(fd.get("company")).trim(),services:svcs,service_details:fd.getAll("sub").map(String),heard_about:String(fd.get("heard")||"").trim(),
        closing_work:String(fd.get("closingwork")||""),references:g("references"),signup_notes:fd.get("closingwork")==="some"?"Closing work: some. "+g("cwnote"):""});
      const{data,error}=await sb.auth.signUp({email,password:pass,options:{data:meta,emailRedirectTo:portalHome()}});
      if(error)return done(friendlyAuthError(error));
      if(data.session){S.authErr="";await enter(data.user);return}
      S.pendingEmail=email;S.pendingVendor=m==="vendor";S.authMode="checkemail";S.authErr="";if(btn)btn.disabled=false;render();return}
  }catch(x){console.error(x);done("Something went wrong. Check your connection and try again.")}
},true);

// if the database stops answering, say so instead of leaving a blank page
function bootWatchdog(){setTimeout(()=>{const app=document.getElementById("app");if(!app)return;
  const stuck=!app.innerHTML.trim()||/<h2>Loading<\/h2>/.test(app.innerHTML);if(!stuck)return;
  app.innerHTML=`<section class="auth one"><div class="authcard"><div class="eyebrow">Orbyt Portal</div><h1>Can't reach Orbyt right now</h1>
    <p>The portal is taking longer than usual to load. Try again in a minute. If it keeps happening, email ashleigh@orbytconnect.com.</p>
    <div class="actions"><button class="btn" type="button" onclick="location.reload()">Try again</button></div></div></section>`},15000)}
async function liveBoot(){
  bootWatchdog();
  // a password reset link: read it before Supabase tidies the address bar, so the new-password screen stays put
  const recovering=/type=recovery/.test(location.hash+location.search);
  sb=supabase.createClient(SB_URL,SB_KEY,{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}});
  const q=new URLSearchParams(location.search);
  if(q.get("quotes")){S.authReady=true;await renderClientPage(q.get("quotes"));return}
  if(q.get("review")){S.authReady=true;await renderReviewPage(q.get("review"));return}
  if(q.get("ref")){S.authReady=true;await renderRefPage(q.get("ref"));return}
  if(/^[0-9a-f]{64}$/.test(q.get("team")||"")){S.teamToken=q.get("team");try{history.replaceState(null,"",location.pathname)}catch(_){}}
  // a home team card's request page: /r/<agent name> (or ?card=<agent name>)
  const rm=location.pathname.toLowerCase().match(/^\/r\/([a-z0-9-]{1,40})\/?$/),card=(rm&&rm[1])||String(q.get("card")||"").toLowerCase();
  if(/^[a-z0-9-]{1,40}$/.test(card)){S.authReady=true;await renderCardRequestPage(card);return}
  // links from orbytconnect.com: ?join=agent or ?join=vendor opens that sign-up form
  // clean links: /join, /join/agent and /join/vendor (the older ?join=... links still work)
  const rf=String(q.get("ref")||"").toLowerCase();if(/^[0-9a-f]{8}$/.test(rf)){S.ref=rf;try{sessionStorage.setItem("orbyt-ref",rf)}catch(_){}}else{try{S.ref=sessionStorage.getItem("orbyt-ref")||""}catch(_){}}
  const path=location.pathname.replace(/\/+$/,"").toLowerCase(),pm=path.match(/^\/join(?:\/(agent|vendor|partner))?$/);
  const join=q.get("join")||(pm&&pm[1]);if(join==="agent"||join==="vendor"||join==="partner")S.authMode=join;else if(q.has("join")||pm)S.authMode="join";
  if(recovering){S.authMode="newpass";S.recovering=true}
  if(/^[0-9a-f-]{36}$/.test(q.get("thread")||"")){S.pendingThread=q.get("thread");try{history.replaceState(null,"",location.pathname)}catch(_){}}
  const bill=q.get("billing");if(bill==="done"||bill==="cancel"){S.billFlash=bill==="done"?(q.get("kind")==="promo"?"Payment received. Your special offer goes live in a moment.":"Card saved. Thank you!"):"No charge was made. You can try again anytime.";
    try{history.replaceState(null,"",location.pathname)}catch(_){}
    setTimeout(()=>{if(S.billFlash){toast(S.billFlash);S.billFlash=""}},900);
    const sid=q.get("session_id");
    if(bill==="done"&&/^cs_/.test(sid||""))setTimeout(async function sync(n){try{const{data:{session}}=await sb.auth.getSession();if(!session){if((n||0)<5)setTimeout(()=>sync((n||0)+1),1500);return}
      await fetch("/.netlify/functions/stripe-sync",{method:"POST",headers:{"Content-Type":"application/json",Authorization:"Bearer "+session.access_token},body:JSON.stringify({session_id:sid})});
      if(S.db&&S.db.reload)await S.db.reload();else if(S.authMode==="pending"){const{data}=await sb.rpc("billing_mine");S.billMine=data||S.billMine;render()}}catch(_){}},1200);
    if(bill==="done")[4000,10000].forEach(ms=>setTimeout(async()=>{try{if(S.db&&S.db.reload)await S.db.reload();else if(S.authMode==="pending"){const{data}=await sb.rpc("billing_mine");S.billMine=data||S.billMine;render()}}catch(_){}},ms))}
  sb.auth.onAuthStateChange((ev)=>{if(ev==="PASSWORD_RECOVERY"){S.authMode="newpass";S.recovering=true;S.authReady=true;S.session=null;render()}});
  const{data:{session}}=await sb.auth.getSession();
  if(S.teamToken&&session&&S.authMode!=="newpass"){const{error}=await sb.rpc("team_accept",{p_token:S.teamToken});S.teamToken="";if(error)setTimeout(()=>toast(error.message),1200);else setTimeout(()=>toast("You're on the team."),1200)}
  if(S.teamToken&&!session){const{data}=await sb.rpc("team_invite_info",{p_token:S.teamToken});S.teamInvite=(data||[])[0]||{bad:true};S.authMode="team"}
  if(session&&S.authMode!=="newpass")await enter(session.user);else{S.authReady=true;render()}
}

/* ---------- Agents tab (admin) ---------- */
function agentRows(){
  const q=String(S.agQ||"").trim().toLowerCase(),em=x=>String(x||"").toLowerCase();
  const profs=(D.profiles||[]).filter(p=>p.role==="agent");
  const rows=profs.map(p=>{const ps=S.projects.filter(x=>x.agentId===p.id||(p.email&&em(x.agentEmail)===em(p.email)));
    const sh=S.projects.filter(x=>!ps.includes(x)&&(x.members||[]).some(m=>m.userId===p.id||(p.email&&em(m.email)===em(p.email))));
    return{id:p.id,name:p.full_name||p.email,email:p.email||"",phone:p.phone||"",brokerage:p.brokerage||"",areas:normAreas(p.areas||[]),status:p.status,joined:p.created_at,license:p.license_number||"",licExp:p.license_expires||"",ps,sh}});
  // agents who are on projects (imported or added by Ashleigh) but haven't made an account
  const seen=new Set(profs.map(p=>em(p.email))),off={};
  for(const x of S.projects){const k=em(x.agentEmail)||"name:"+String(x.agent||"").toLowerCase();if(!x.agent||seen.has(em(x.agentEmail)))continue;
    const r=off[k]=off[k]||{id:"",name:x.agent,email:x.agentEmail||"",phone:x.agentPhone||"",brokerage:x.brokerage||"",areas:[],status:"none",joined:"",ps:[],sh:[]};
    r.ps.push(x);if(x.area&&!r.areas.includes(x.area))r.areas.push(x.area)}
  const order={pending:0,active:1,none:2,declined:3};
  return[...rows,...Object.values(off)].filter(r=>!q||[r.name,r.email,r.brokerage,r.phone,...r.areas].some(v=>String(v).toLowerCase().includes(q)))
    .sort((a,b)=>order[a.status]-order[b.status]||String(a.name).localeCompare(String(b.name)));
}
function agentsView(){
  const rows=agentRows(),all=(D.profiles||[]).filter(p=>p.role==="agent"),act=all.filter(p=>p.status==="active").length,pend=all.filter(p=>p.status==="pending").length;
  const pill={pending:'<span class="pill late">Waiting for approval</span>',active:'<span class="pill set">Active</span>',declined:'<span class="pill">Declined</span>',none:'<span class="pill">No account yet</span>'};
  return `<section class="section"><div class="sechead"><div><h2>Agents</h2><span class="small">${act} active${pend?` · ${pend} waiting for approval`:""}. Agents who are on a project but haven't made an account show as "No account yet."</span></div></div>
    <label class="field" style="max-width:360px;margin-bottom:12px"><span>Search</span><input type="text" id="ag-q" value="${esc(S.agQ||"")}" placeholder="Name, email, brokerage or area"></label>
    ${rows.length?`<div class="tablewrap"><table><thead><tr><th>Agent</th><th>Contact</th><th>Areas</th><th class="num">Projects</th><th>Status</th><th></th></tr></thead><tbody>
    ${rows.map(r=>{const live=r.ps.filter(p=>!p.listed).length,last=[...r.ps].sort((a,b)=>String(b.createdAt).localeCompare(String(a.createdAt)))[0];
      return `<tr><td><span class="strong">${esc(r.name)}</span>${r.brokerage?`<div class="small">${esc(r.brokerage)}</div>`:""}${r.joined?`<div class="small">Joined ${esc(fmtStamp(r.joined))}</div>`:""}${r.id&&r.status==="active"?agentTermsLine(r.id):""}${r.id&&referredByName(r.id)?`<div class="small">Referred by ${esc(referredByName(r.id))}</div>`:""}</td>
        <td>${r.email?`<a href="mailto:${esc(r.email)}">${esc(r.email)}</a>`:""}${r.phone?`<div class="small"><a href="tel:${esc(r.phone.replace(/[^\d+]/g,""))}">${esc(r.phone)}</a></div>`:""}${r.id?licLine(r.license,r.licExp,"DRE"):""}</td>
        <td class="small">${esc(r.areas.join(", "))}</td>
        <td class="num">${r.ps.length}${r.ps.length?`<div class="small">${live} active</div>`:""}${last?`<div class="small"><button class="linkbtn" data-act="openmatch" data-id="${esc(last.id)}">${esc(last.address)}</button></div>`:""}${r.sh.length?`<div class="small">Shared on ${r.sh.length}: <button class="linkbtn" data-act="openmatch" data-id="${esc(r.sh[0].id)}">${esc(r.sh[0].address)}</button></div>`:""}</td>
        <td>${pill[r.status]||""}</td>
        <td style="white-space:nowrap">${!r.id?"":r.status==="pending"?`<button class="btn sm" data-act="agstatus" data-id="${esc(r.id)}" data-v="active">Approve</button> <button class="linkbtn" data-act="agstatus" data-id="${esc(r.id)}" data-v="declined">Decline</button>`
          :r.status==="active"?`<button class="linkbtn" data-act="agstatus" data-id="${esc(r.id)}" data-v="declined">Turn off access</button>`:`<button class="linkbtn" data-act="agstatus" data-id="${esc(r.id)}" data-v="active">Turn access back on</button>`}${r.id?` <button class="linkbtn" data-act="agedit" data-id="${esc(r.id)}">Edit</button> <button class="linkbtn" data-act="agdel" data-id="${esc(r.id)}">Delete</button>`:""}</td></tr>
        ${r.id&&S.agEdit===r.id?`<tr class="delrow"><td colspan="6">${personForm("agentedit",r.id,{name:r.name,email:r.email,phone:r.phone,brokerage:r.brokerage,license:r.license,licexp:r.licExp},"agent",true)}</td></tr>`:""}
        ${r.id&&S.agDel===r.id?`<tr class="delrow"><td colspan="6"><div class="callout" style="margin:0"><p style="margin:0"><span class="strong">Delete ${esc(r.name)} for good?</span> This removes their login and profile, and it can't be undone.</p>
          ${r.ps.length?`<label class="checkrow top" style="margin-top:8px"><input type="checkbox" id="agdel-proj"> <span>Also delete their ${r.ps.length} ${r.ps.length===1?"project":"projects"} (${esc(r.ps.map(x=>x.address).join(", "))}). Otherwise ${r.ps.length===1?"it stays":"they stay"} in your desk.</span></label>`:""}
          <div class="actions"><button class="btn sm danger" data-act="agdelgo" data-id="${esc(r.id)}">Delete for good</button><button class="btn ghost sm" data-act="agdel" data-id="">Cancel</button></div></div></td></tr>`:""}`}).join("")}
    </tbody></table></div>`:`<p class="small">${S.agQ?"No agents match that search.":"No agents yet. They show up here as soon as they sign up."}</p>`}</section>`;
}
document.addEventListener("input",e=>{if(e.target.id!=="ag-q")return;S.agQ=e.target.value;render();const el=$("#ag-q");if(el){el.focus();el.setSelectionRange(el.value.length,el.value.length)}},true);
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="agstatus"]');if(!t||kind()!=="orbyt")return;const v=t.dataset.v;
  guard(async()=>{fail((await sb.rpc("admin_set_user_status",{p_user:t.dataset.id,p_status:v})).error,"status");await S.db.reload()},
    v==="active"?"Access is on. They can sign in now.":"Access is off. They can't sign in, and their projects stay in your desk.")});

/* ---------- Terms of Use: a checkbox, no signature. Fees shown up front. ---------- */
const TERMS={
  vendor:{version:"vendor-terms-2026-12-01",title:"Orbyt Vendor Terms of Use",path:"terms/vendor.html"},
  agent:{version:"agent-terms-2026-12-01",title:"Orbyt Agent Terms of Use",path:"terms/agent.html"},
  partner:{version:"partner-terms-2026-12-17",title:"Orbyt Closing Partner Marketing Services Agreement",path:"terms/partner.html"}};
// closing partners sign in as vendors but agree to their own terms
const termsRole=()=>{const r=myRole();return r==="vendor"&&typeof isPartner==="function"&&isPartner(vendorById(myVendorId()))?"partner":r};
const termsUrl=r=>new URL(TERMS[r].path,portalHome()).href;
const termsLink=(r,label)=>`<a href="${esc(termsUrl(r))}" target="_blank" rel="noopener">${esc(label||TERMS[r].title)}</a>`;
const myRole=()=>kind()==="vendor"?"vendor":kind()==="agent"?"agent":"";
const myVendorId=()=>kind()==="vendor"?roleVal():"";
/* Text message consent (TCPA). Optional and unchecked at sign-up; can be changed in My details.
   The exact wording people agree to is saved with each change (SQL update 40). Change SMS.version if the wording changes. */
const SMS={version:"sms-2026-11-25",text:"Text me about matches, bids and my account (optional). I agree to receive recurring automated texts from Orbyt LLC at the mobile number above. Consent isn't required to use Orbyt. Message frequency varies. Msg & data rates may apply. Reply STOP to opt out or HELP for help."};
const smsBox=id=>`<label class="checkrow top smsbox"><input type="checkbox" id="${id}" name="sms"> <span>${esc(SMS.text)} See the ${termsLink(termsRoleFor())} and <a href="privacy.html" target="_blank" rel="noopener">Privacy Policy</a>.</span></label>`;
const termsRoleFor=()=>{if(S.uid&&myRole())return termsRole()||"agent";const m=S.authMode||"";return m==="partner"?"partner":m==="vendor"||S.teamToken?"vendor":"agent"};
const smsMeta=fd=>({sms_consent:!!fd.get("sms"),sms_consent_text:fd.get("sms")?SMS.text:"",sms_consent_version:fd.get("sms")?SMS.version:""});
const smsLatest=uid=>(D.sms_consents||[]).filter(x=>uid&&x.user_id===uid).sort((a,b)=>String(b.created_at).localeCompare(String(a.created_at)))[0]||null;
const smsOk=uid=>{const x=smsLatest(uid);return !!(x&&x.granted)};
const smsLine=uid=>{if(!uid||!Array.isArray(D.sms_consents))return"";const x=smsLatest(uid);
  return `<div class="small">${x&&x.granted?`OK to text${x.phone?" "+esc(x.phone):""} · agreed ${esc(fmtStamp(x.created_at))}`:x?`Opted out of texts ${esc(fmtStamp(x.created_at))}`:"Hasn't agreed to texts. Email, or call for something urgent"}${x&&x.granted&&kind()==="orbyt"?` · <button class="linkbtn" data-act="smsoptout" data-id="${esc(uid)}">They replied STOP</button>`:""}</div>`};
const acceptancesFor=uid=>(D.terms_acceptances||[]).filter(a=>uid&&a.user_id===uid).sort((a,b)=>String(b.accepted_at).localeCompare(String(a.accepted_at)));
const currentAcceptance=(uid,r)=>acceptancesFor(uid).find(a=>a.version===TERMS[r].version);
/* Under the amendment clauses (Vendor 18.2, Agent 15.2, Partner 12.1), accepting once is enough: later versions apply
   when posted, with a 30-day notice in the Portal and an email, and no new sign-off. termsAccepted = any version for the role. */
const termsPrefix=r=>TERMS[r].version.replace(/-\d{4}-\d{2}-\d{2}$/,"");
const termsAccepted=(uid,r)=>acceptancesFor(uid).find(a=>String(a.version||"").startsWith(termsPrefix(r)+"-"));
function needsTerms(){const r=myRole();if(!r||!S.uid||!Array.isArray(D.terms_acceptances)||S.teamMember)return false;
  if(r==="vendor"){const v=vendorById(myVendorId());if(!v||v.approved===false)return false}
  return !termsAccepted(S.uid,termsRole())||termsUpdateDue()}
function termsUpdatePoints(r){
  return {vendor:["<b>Your quote is your offer.</b> Add an expiration date if you want one. If the agent accepts it while it's open, the job is yours. There's no separate confirm step.",
      "<b>Orbyt invoices the fee on the accepted quote,</b> due 15 days after the agent accepts it. Fee rates don't change.",
      "<b>If the price or scope changes</b> after acceptance, whether the agent or client asks or you need to make the change, agree it with them first, then update your quote in the portal within 1 business day. It doesn't need to be accepted again. The fee is adjusted to the final amount you bill.",
      "<b>If a job is cancelled after acceptance,</b> or the client doesn't pay, the fee on the accepted quote is still owed.",
      "<b>Closing partner services</b> you list separately are never part of the vendor network or its fees.",
      "<b>Going forward,</b> updates take effect as soon as they're posted here, with a notice in the portal and an email."],
    agent:["<b>Accepting a vendor's quote commits them to the job</b> at that price, scope and timing, so accept only what you or your client intend to go ahead with.",
      "<b>Record every hire in the portal.</b> Accept the quote before the vendor starts. If your client hires one directly, record it within 2 business days.",
      "<b>If the price or scope changes</b> after you accept, whether you or your client asked or the vendor needs to make the change, agree it with the vendor first. Then they update their quote in the portal within 1 business day, or you can ask them to. It doesn't need to be accepted again.",
      "<b>Closing partners</b> pay for advertising. Orbyt doesn't recommend one over another, and your clients are free to choose any provider.",
      "<b>Going forward,</b> updates take effect as soon as they're posted here, with a notice in the portal and an email."],
    partner:["<b>One agreement per service.</b> If you're also a vendor, your closing partner services stay under this agreement and never carry vendor fees.",
      "<b>Texts only if you opt in,</b> in the portal. Reply STOP any time.",
      "<b>Going forward,</b> updates take effect as soon as they're posted here, with a notice in the portal and an email. Fee changes still get 30 days' written notice."]}[r];}
/* This update only (Option 2): anyone who accepted an earlier version is asked once, at their next login, to review and accept
   the new version, so it applies to them right away. Anyone who doesn't log in moves over on TERMS_UPDATE.effective. */
function termsUpdateDue(){if(typeof TERMS_UPDATE!=="object"||!S.uid||S.teamMember)return false;const r=termsRole();if(!r||!TERMS_UPDATE[r])return false;
  const d=isoDay(new Date());if(d<TERMS_UPDATE.posted||d>=TERMS_UPDATE.effective)return false;
  const mine=acceptancesFor(S.uid).filter(a=>String(a.version||"").startsWith(termsPrefix(r)+"-"));
  return mine.length>0&&!mine.some(a=>String(a.version)>=TERMS_UPDATE[r])}
/* 30-day notice of the terms update (Vendor 18.2, Agent 15.2, Partner 12.1), shown until it takes effect for everyone */
// a license on file with no expiration date (or an agent with no DRE number yet): ask for it at the top of the dashboard
function licNotice(){if(!S.uid||S.teamMember||!S.canWrite)return"";const k=kind();let num="",label="License number",who="";
  if(k==="agent"){const me=S.me||{};if(!me.id||me.license_expires)return"";num=me.license_number||"";label="DRE license number";who="agent"}
  else if(k==="vendor"){const v=vendorById(myVendorId());if(!v||v.approved===false||!v.license||v.licenseExpires||v.licenseNoExpiry)return"";num=v.license;
    label=typeof isPartner==="function"&&isPartner(v)?"License or certification number":"License number";who="vendor"}
  else return"";
  return `<div class="banner tnotice" role="note"><form class="form inner" data-form="licdate" data-who="${who}" novalidate style="margin:0">
    <span><b>Add your license expiration date.</b> ${num?"Your license number is on file, but not when it expires.":"Add your DRE license number and when it expires."} I'll send you a reminder 30 days before it's due.</span>
    ${licFields("ln",num,"",label,who==="agent"?"01234567":"",false,who==="agent"?undefined:false)}
    <p class="small warntext lnerr" role="alert" style="margin:0" hidden></p><div class="actions"><button class="btn sm" type="submit">Save</button></div></form></div>`}
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="licdate"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),g=k=>String(fd.get(k)||"").trim(),er=f.querySelector(".lnerr"),show=m=>{er.textContent=m;er.hidden=!m};
  if(g("license").length<3)return show("Add your license number.");if(!licDateOk(fd))return show("Add the date your license expires.");
  const up={license_number:g("license"),...(f.dataset.who==="agent"?{license_expires:g("licexp")}:licDates(fd))};
  guard(async()=>{if(f.dataset.who==="agent"){fail((await sb.from("profiles").update(up).eq("id",S.uid)).error,"license");const{data}=await sb.from("profiles").select("*").eq("id",S.uid).maybeSingle();if(data)S.me=data}
    else fail((await sb.from("vendors").update(up).eq("id",myVendorId())).error,"license");
    await S.db.reload()},"Saved. Thanks!")},true);
function termsNotice(){if(typeof TERMS_UPDATE!=="object"||!S.uid)return"";const k=kind();if(k!=="vendor"&&k!=="agent")return"";
  if(isoDay(new Date())>=TERMS_UPDATE.effective||isoDay(new Date())<TERMS_UPDATE.posted||needsTerms())return"";
  const r=termsRole();if(!r||!TERMS_UPDATE[r])return"";
  const mine=acceptancesFor(S.uid).filter(a=>String(a.version||"").startsWith(termsPrefix(r)+"-")),onNew=mine.some(a=>String(a.version)>=TERMS_UPDATE[r]);
  if(onNew)return""; // accepted the update, or joined on it
  const eff=fmtDate(TERMS_UPDATE.effective),open=!!S.tnOpen,name={vendor:"Vendor Terms",agent:"Agent Terms",partner:"Closing Partner Agreement"}[r];
  const pts=termsUpdatePoints(r);
  return `<div class="banner tnotice" role="note"><div class="tnrow"><span><b>Updated ${name}.</b> ${onNew?"You've accepted the update.":`Posted ${esc(fmtDate(TERMS_UPDATE.posted))}, in effect for you ${esc(eff)}, or sooner if you accept now.`}</span>
    <span class="tnacts"><button class="linkbtn" data-act="tntoggle" aria-expanded="${open}">${open?"Hide the changes":"See what's changing"}</button> ${termsLink(r,"Read the full terms")}${!onNew&&!S.teamMember&&S.canWrite?` <button class="btn sm" data-act="tnaccept">Accept now</button>`:""}</span></div>
    ${open?`<ul class="tnlist">${pts.map(x=>`<li>${x}</li>`).join("")}</ul>`:""}</div>`}
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="tntoggle"],[data-act="tnaccept"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  if(t.dataset.act==="tntoggle"){S.tnOpen=!S.tnOpen;render();return}
  guard(async()=>{fail((await sb.rpc("accept_terms",{p_version:TERMS[termsRole()].version,p_user_agent:navigator.userAgent.slice(0,300)})).error,"terms");await S.db.reload()},"Thanks! The updated terms apply to you now.")},true);
const feesKey=()=>"orbyt-fees-seen-"+S.uid;
function feesSeen(){try{return localStorage.getItem(feesKey())==="1"}catch(_){return true}}
function markFeesSeen(){try{localStorage.setItem(feesKey(),"1")}catch(_){}}
function showTermsGate(){if(S.teamMember)return false;if(needsTerms())return true;
  if(myRole()!=="vendor"||!Array.isArray(D.terms_acceptances))return false;
  const v=vendorById(myVendorId());return !!(v&&v.approved!==false&&!feesSeen())}
function feeCalc(){const x=Number(S.agCalc||0);
  return `<div class="feecalc"><label class="field"><span>Try a job value ($)</span><input type="number" id="ag-calc" min="0" step="50" value="${esc(S.agCalc||"")}" placeholder="3000"></label>
    <p class="small" id="ag-calc-out" style="margin:0">${x>0?`First job with a new agent: <b>${money2(feeFirst(x))}</b> (${(feeFirst(x)/x*100).toFixed(1)}%). Repeat job with that agent: <b>${money2(feeRepeat(x))}</b>.`:"Enter an amount to see both fees."}</p></div>`}
function feesSection(){
  return `<section class="section agfees"><h2>What you pay, and when</h2>
    <p><b>You only pay when an introduction turns into a paid job.</b> No monthly fee and no sign-up fee. The client pays you directly, the same as always.</p>
    <div class="feegrid">
      <div class="feecard"><span class="eyebrow">First job with a new agent</span><table class="agtable"><tbody><tr><td>First $1,000</td><td>12%</td></tr><tr><td>$1,001 to $5,000</td><td>8%</td></tr><tr><td>Above $5,000</td><td>5%</td></tr></tbody></table>
        <p class="small" style="margin:0">Each portion is charged at its own rate, like tax brackets. $25 minimum, $600 cap per job.</p></div>
      <div class="feecard"><span class="eyebrow">Repeat jobs</span><p class="feebig">2%</p><p class="small" style="margin:0">On later jobs with that agent or their clients. $15 minimum, $100 cap per job.</p></div>
      <div class="feecard"><span class="eyebrow">Never a fee on</span><p class="small" style="margin:0">Staging extensions while a home is on the market, jobs cancelled before work starts, or anything the client doesn't pay you.</p>
        <span class="eyebrow" style="margin-top:10px;display:block">Optional</span><p class="small" style="margin:0">Special offer for Orbyt clients, $20 for up to 30 days.</p></div></div>
    <p class="small"><b>Example:</b> a $3,000 first job is $120 on the first $1,000 plus $160 on the next $2,000, for a $280 fee. The same job as a repeat is $60.</p>
    ${feeCalc()}
    <p class="small" style="margin:0">${typeof vendorNewTermsAt==="function"&&(kind()!=="vendor"||!myVendorId()||vendorNewTermsAt(myVendorId()))?`<b>When it's due:</b> when an agent accepts your quote, the job is yours, and Orbyt invoices the fee on that quote, due 15 days after the acceptance. If you agree a price change, update your quote in the portal within 1 business day, and report your final amount within 5 business days of finishing, so the fee matches what you bill. The fee on an accepted quote is still owed if the job is later cancelled or the client doesn't pay.`:`<b>When it's due:</b> report your final invoice amount within 5 business days of finishing a job (you can do it right on the job in the portal). Orbyt sends an invoice, due 15 days after the job wraps.`} Fees more than 30 days past due add 1.5% a month, and new introductions pause until they're paid.</p></section>`}
const SHORT={
  vendor:["Reply to each intro within 48 hours with a yes, a no, or a question. Saying no is always fine, and it's much better than no reply. Going quiet on a request means fewer matches down the road.",
    "You contract with and bill the client directly, in your own name, and you're responsible for your work. Add Orbyt's short client notice (Schedule 2) to your quotes.",
    "Keep your licenses current and carry general liability insurance of at least $1M per occurrence, with the aggregate set by your trade (Schedule 3). Depending on your services, Orbyt also needs to be named as an additional insured.",
    "You cover claims about your work, Orbyt's liability is limited, and most disputes go to individual arbitration in San Diego."],
  partner:["Orbyt sells you marketing: a listing in its closing partner directory for agents, rotating spotlights in Orbyt's emails and posts, and invitations to networking and education events.",
    "It's an open directory. Any licensed provider can list, agents see partners in a rotating order, and Orbyt doesn't refer, recommend or introduce anyone. No paid referrals.",
    (offerOpen()?"Sign up by December 31 and your first 90 days are free. After that it's $20 a month, billed monthly.":"It's $20 a month, billed monthly.")+" The fee is flat and never depends on contacts or closings.",
    "Keep your licenses current, follow the rules for your industry, and contact a client only with the agent's or the client's permission.",
    "Orbyt's liability is limited, and disputes go to individual arbitration in San Diego."],
  agent:["Orbyt doesn't charge agents for introductions. Vendors pay Orbyt a fee on work that comes from them.",
    "Vendors are independent businesses. You or your client hire and pay them directly, and they're responsible for their work.",
    "Let your clients know the vendor is independent and Orbyt doesn't guarantee their work. Suggested wording is in Schedule 1.",
    "You decide who gets access to a property, following your brokerage, MLS and lockbox rules.",
    "Please don't help a vendor book around Orbyt to avoid their fee.",
    "Orbyt's liability is limited, and most disputes go to individual arbitration in San Diego."]};
const keyHighlights=r=>`<h2>Key Highlights</h2><ul class="tldr">${SHORT[r].map(x=>`<li>${esc(x)}</li>`).join("")}</ul>
  <p class="small" style="margin:0">This is a summary. The full ${termsLink(r,"Terms of Use")} are what count.</p>`;
const shortVersion=r=>`<section class="section">${keyHighlights(r)}</section>`;
/* ---------- vendor Review & Agree: business details, authority, marketing opt-out ---------- */
const BIZ_TYPES=["Sole proprietor","LLC","Corporation","Partnership"];
function bizFields(pre,v){v=v||{};
  return `<div class="grid"><label class="field"><span>Company name</span><input type="text" id="${pre}-legal" name="legal" value="${esc(v.legalName||"")}" data-bizname required>
      <small class="small">As it appears on your license or insurance. Franchisees, enter your own company's name.</small></label>
    <label class="field"><span>DBA (optional)</span><input type="text" id="${pre}-dba" name="dba" value="${esc(v.dba||"")}"></label>
    <label class="field"><span>Business type</span><select id="${pre}-btype" name="btype"><option value="">Choose one</option>${BIZ_TYPES.map(x=>`<option ${v.businessType===x?"selected":""}>${esc(x)}</option>`).join("")}</select></label>
    <label class="field"><span>Your title</span><input type="text" id="${pre}-title" name="title" value="${esc(v.signerTitle||"")}" placeholder="Owner, manager, partner"></label></div>`}
const authorityBox=(pre,name)=>`<label class="checkrow top"><input type="checkbox" id="${pre}-auth" name="authority"> <span>I have authority to agree to these terms on behalf of <b class="bizname">${esc(name||"[Company name]")}</b>.</span></label>`;
function bizErr(fd){return !String(fd.get("legal")||"").trim()?"Add your company name.":!fd.get("btype")&&fd.get("signas")!=="self"?"Choose your business type.":!String(fd.get("title")||"").trim()?"Add your title."
  :!fd.get("signas")?SIGNAS_ERR:""}
const bizData=fd=>({legal_name:String(fd.get("legal")||"").trim(),dba:String(fd.get("dba")||"").trim(),business_type:String(fd.get("btype")||""),signer_title:String(fd.get("title")||"").trim(),authority:fd.get("signas")?fd.get("signas")==="company":!!fd.get("authority"),...(fd.get("signas")?{signing_as:String(fd.get("signas"))}:{})});
function signupFees(){
  return `<div class="feegrid">
    <div class="feecard"><span class="eyebrow">First job with a new agent</span><table class="agtable"><tbody><tr><td>First $1,000</td><td>12%</td></tr><tr><td>$1,001 to $5,000</td><td>8%</td></tr><tr><td>Above $5,000</td><td>5%</td></tr></tbody></table>
      <p class="small" style="margin:0">Each portion at its own rate, like tax brackets. $25 minimum, $600 cap per job.</p></div>
    <div class="feecard"><span class="eyebrow">Repeat jobs</span><p class="feebig">2%</p><p class="small" style="margin:0">Later jobs with that agent or their clients. $15 minimum, $100 cap per job.</p></div>
    <div class="feecard"><span class="eyebrow">Good to know</span><p class="small" style="margin:0">Nothing to join and no monthly fee. An optional special offer for Orbyt clients is $20 for up to 30 days. Fees more than 30 days past due add 1.5% a month, and new intros pause until they're paid.</p></div>
    <div class="feecard"><span class="eyebrow">Recurring service</span><p class="small" style="margin:0">For ongoing work, like pest treatments, staging renewals or landscape maintenance, the fee applies to the first job only. Orbyt never charges on the recurring visits after that.</p></div></div>`}
// the business name in the authority line follows what's typed
document.addEventListener("input",e=>{const el=e.target;if(!el.matches||!el.matches("input[data-bizname]"))return;const f=el.closest("form");
  f&&f.querySelectorAll(".bizname").forEach(b=>b.textContent=el.value.trim()||"[Company name]")},true);
const termsForm=r=>{const v=r!=="agent"?vendorById(myVendorId()):null;
  return `<form class="form" data-form="acceptterms" novalidate><h2>${esc(TERMS[r].title.replace(/^Orbyt /,""))}</h2>
    <p class="small" style="margin:0">${r==="partner"?`Read the full ${termsLink(r,"Agreement")}. It opens in a new tab, where you can print or save a copy.`:`Read the full ${termsLink(r,"Terms of Use")}. They open in a new tab, where you can print or save a copy.`}</p>
    ${r!=="agent"?bizFields("tm",v):""}
    <label class="checkrow top"><input type="checkbox" id="tm-ok" name="ok"> <span>I've read and agree to the ${termsLink(r)}${r==="vendor"?", including the fees in Schedule 1":""}.</span></label>
    ${r!=="agent"?signAsBox("tm",v&&v.legalName,r):""}
    <label class="field" style="max-width:420px"><span>Your full name</span><input type="text" id="tm-sign" name="signer" autocomplete="name" placeholder="Type your name to sign"><small class="small">Typing your name here is your electronic signature.</small></label>
    <p class="small" style="margin:0">Read how Orbyt handles your information in our <a href="${esc(new URL("privacy.html",portalHome()).href)}" target="_blank" rel="noopener">Privacy Policy</a>.</p>
    <p class="small warntext tmerr" role="alert" style="margin:0" hidden></p>
    <div class="actions"><button class="btn" type="submit">Agree and continue</button><button class="btn ghost" type="button" data-act="signout">Sign out</button></div></form>`};
function termsGate(){
  const r=termsRole(),done=!!termsAccepted(S.uid,r);
  if(termsUpdateDue()){const name={vendor:"Vendor Terms of Use",agent:"Agent Terms of Use",partner:"Closing Partner Agreement"}[r];
    return `<section class="hello"><div><div class="eyebrow">We've updated our terms</div><h1>Please review the updated ${esc(name)}</h1>
      <p>Here's what's changing.</p>
      <ul class="tnlist">${termsUpdatePoints(r).map(x=>`<li>${x}</li>`).join("")}</ul></div></section>${termsForm(r)}`}
  if(r==="partner"){const v=vendorById(myVendorId()),first=String(v.contactName||"").split(" ")[0]||v.name;
    return `<section class="hello"><div><div class="eyebrow">Welcome to the Orbyt network</div><h1>Your listing is live, ${esc(first)}</h1>
      <p>Here's how your closing partner listing works${done?".":", and the updated agreement to accept. "+(launchOffer(v)?" Your first 90 days are free from the day you accept it.":"")}</p></div></section>
      ${shortVersion("partner")}${done?`<div class="actions" style="margin-bottom:28px"><button class="btn" data-act="feesok">Sounds good, take me to my dashboard</button>
        <span class="small">You agreed to the ${termsLink("partner")} when you signed up.</span></div>`:termsForm("partner")}`}
  if(r==="vendor"){const v=vendorById(myVendorId()),first=String(v.contactName||"").split(" ")[0]||v.name;
    return `<section class="hello"><div><div class="eyebrow">Welcome to the Orbyt network</div><h1>You're approved, ${esc(first)}</h1>
      <p>${done?"Before your first introduction, here's a quick look at what Orbyt costs and how it works.":"Before your first introduction, here's exactly what Orbyt costs, and the terms to agree to."}</p></div></section>
      ${feesSection()}${done?`${shortVersion("vendor")}<div class="actions" style="margin-bottom:28px"><button class="btn" data-act="feesok">Sounds good, take me to my dashboard</button>
        <span class="small">You agreed to the ${termsLink("vendor","Vendor Terms of Use")} when you signed up.</span></div>`:shortVersion("vendor")+termsForm("vendor")}`}
  const first=String((S.me&&S.me.full_name)||"").split(" ")[0];
  return `<section class="hello"><div><div class="eyebrow">Welcome to Orbyt</div><h1>One quick thing${first?", "+esc(first):""}</h1>
    <p>Before you start, please read and agree to the Agent Terms of Use.</p></div></section>${shortVersion("agent")}${termsForm("agent")}`;
}
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="acceptterms"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const r=termsRole();if(!r)return;const el=f.querySelector(".tmerr"),fd=new FormData(f);
  const bad=r!=="agent"&&bizErr(fd)?bizErr(fd):!fd.get("ok")?`Check the box to agree to the ${TERMS[r].title}.`:String(fd.get("signer")||"").trim().length<3?"Type your full name to sign.":"";
  if(bad){if(el){el.textContent=bad;el.hidden=false}return}
  const args={p_version:TERMS[r].version,p_user_agent:navigator.userAgent.slice(0,300)};
  guard(async()=>{const signer=String(fd.get("signer")||"").trim();
    let res=await sb.rpc("accept_terms",{...args,p_details:r!=="agent"?{...bizData(fd),signer_name:signer}:{signer_name:signer}});
    // before update 10 is run, the database only knows the two-field version
    if(res.error&&r==="vendor"&&/function|p_details|schema cache/i.test(res.error.message||""))res=await sb.rpc("accept_terms",args);
    fail(res.error,"terms");
    markFeesSeen();await S.db.reload();window.scrollTo({top:0})},r==="vendor"?"Thanks! You're all set for introductions.":"Thanks! You're all set.")},true);
document.addEventListener("input",e=>{if(e.target.id!=="ag-calc")return;S.agCalc=e.target.value;const out=$("#ag-calc-out");if(!out)return;const x=Number(S.agCalc||0);
  out.innerHTML=x>0?`First job with a new agent: <b>${money2(feeFirst(x))}</b> (${(feeFirst(x)/x*100).toFixed(1)}%). Repeat job with that agent: <b>${money2(feeRepeat(x))}</b>.`:"Enter an amount to see both fees."},true);

/* signed vendor agreements from before the Terms of Use stay on file and viewable */
const agreementsFor=vid=>(D.vendor_agreements||[]).filter(a=>a.vendor_id===vid).sort((a,b)=>String(b.signed_at).localeCompare(String(a.signed_at)));
function agreementViewer(){
  const a=(D.vendor_agreements||[]).find(x=>x.id===S.agreementView);if(!a){S.agreementView=null;return""}
  return `<div class="scrim" data-act="agclose"></div><div class="vcard wide" role="dialog" aria-modal="true" aria-labelledby="ag-title">
    <div class="vchead"><div style="min-width:0"><div class="eyebrow">Signed ${esc(fmtStamp(a.signed_at))} by ${esc(a.signer_name)}</div><h2 id="ag-title" style="font-weight:500;margin-top:4px">Vendor Network Agreement</h2></div>
      <button class="xbtn" id="ag-close" data-act="agclose" aria-label="Close">×</button></div>
    <div class="actions"><button class="btn ghost sm" data-act="agprint" data-id="${esc(a.id)}">Print or save as PDF</button></div>
    <div class="agbox tall">${a.document_html}</div></div>`;
}
const termsWhen=a=>`${esc(fmtStamp(a.accepted_at))}${a.source==="signup"?" at sign-up":" in the portal"}`;
function agreementLine(v){const t=v.userId&&termsAccepted(v.userId,typeof isPartner==="function"&&isPartner(v)?"partner":"vendor"),old=agreementsFor(v.id)[0];if(!v.userId&&!old)return"";
  const rows=[];
  if(t)rows.push(`<p class="small" style="margin:6px 0 0">Agreed to the ${termsLink("vendor","Vendor Terms of Use")} ${termsWhen(t)}${t.signer_name?`, signed by ${esc(t.signer_name)}`:""}</p>`);
  else if(v.userId)rows.push(`<p class="small warntext" style="margin:6px 0 0">${v.approved===false?"Hasn't agreed to the current Vendor Terms of Use. They'll be asked right after you approve them.":"Hasn't agreed to the current Vendor Terms of Use yet. They'll be asked when they next sign in."}</p>`);
  if(old)rows.push(`<p class="small" style="margin:6px 0 0">Earlier agreement signed ${esc(fmtStamp(old.signed_at))} by ${esc(old.signer_name)} · <button class="linkbtn" data-act="agview" data-id="${esc(old.id)}">View</button></p>`);
  if(v.userId)rows.push(smsLine(v.userId).replace('<div class="small">','<div class="small" style="margin:6px 0 0">'));
  return rows.join("")}
const agreementPill=v=>v.userId&&v.approved!==false&&Array.isArray(D.terms_acceptances)&&!termsAccepted(v.userId,typeof isPartner==="function"&&isPartner(v)?"partner":"vendor")?' <span class="pill late">Terms not accepted</span>':"";
const agentTermsLine=uid=>{if(!uid)return"";const t=termsAccepted(uid,"agent");
  return (t?`<div class="small">Agreed to terms ${esc(fmtStamp(t.accepted_at))}${t.signer_name?`, signed by ${esc(t.signer_name)}`:""}</div>`:`<div class="small warntext">Hasn't agreed to terms yet</div>`)+smsLine(uid)};
const myAgreementBtn=()=>{const r=myRole();if(!r)return"";const old=r==="vendor"&&agreementsFor(myVendorId())[0];
  return `<button class="linkbtn" data-act="mydetails">My details</button>${old?`<button class="linkbtn" data-act="agview" data-id="${esc(old.id)}">Signed agreement</button>`:""}`};
function printAgreement(html){
  const w=window.open("","_blank");if(!w){toast("Allow pop-ups for this site to print the agreement.");return}
  w.document.write(`<!doctype html><html><head><meta charset="utf-8"><title>Orbyt Vendor Network Agreement</title><style>body{font:15px/1.55 Georgia,serif;max-width:760px;margin:40px auto;padding:0 20px;color:#111}
    h2{font-size:22px}h3{font-size:17px;margin-top:28px}table{border-collapse:collapse;width:100%;margin:10px 0}td,th{border:1px solid #bbb;padding:6px 8px;text-align:left;vertical-align:top;font-size:14px}
    .agsign{font-style:italic;font-size:17px}.agblank{color:#888}<\/style></head><body>${html}</body></html>`);
  w.document.close();w.focus();setTimeout(()=>w.print(),300);
}
document.addEventListener("click",e=>{const t=e.target.closest("[data-act]");if(!t)return;const a=t.dataset.act;
  if(a==="agview"){S.vendorCard=null;S.agreementView=t.dataset.id;render();$("#ag-close")?.focus()}
  else if(a==="agclose"){S.agreementView=null;render()}
  else if(a==="feesok"){markFeesSeen();render();window.scrollTo({top:0})}
  else if(a==="agprint"){const rec=t.dataset.id&&(D.vendor_agreements||[]).find(x=>x.id===t.dataset.id);if(rec)printAgreement(rec.document_html)}},true);
document.addEventListener("keydown",e=>{if(e.key==="Escape"&&S.agreementView){S.agreementView=null;render()}});


/* ---------- Insurance by trade group: vendors upload, Ashleigh verifies with one click ---------- */
// Keep these lists in step with public.insurance_trades() in the database (orbyt-update-8.sql).
const INS_GROUPS={
  high:["general contractor / remodeling","roofing","plumbing","electric","hvac","concrete","flooring","drywall","fencing","garage doors","appliance repair","solar panel cleaning","pest control","tree service"],
  mid:["handyman","pool services","moving","junk removal","gutter cleaning","pressure washing","window cleaning","staging","landscaping"]};
const INS_LABEL={high:"Higher risk",mid:"Standard",low:"Lower risk"};
const insTrades=(svcs,g)=>(svcs||[]).filter(x=>(INS_GROUPS[g]||[]).includes(String(x).trim().toLowerCase()));
const insGroup=svcs=>insTrades(svcs,"high").length?"high":insTrades(svcs,"mid").length?"mid":"low";
const andList=a=>a.length<2?a.join(""):a.slice(0,-1).join(", ")+" and "+a[a.length-1];
const todayStr=()=>isoDay(new Date());
const addDaysTo=(iso,n)=>{const d=new Date(iso);d.setDate(d.getDate()+n);return isoDay(d)};
const longDate=d=>d?new Date(d+"T12:00:00").toLocaleDateString("en-US",{month:"long",day:"numeric",year:"numeric"}):"";
function insState(v){
  const g=insGroup(vsv(v)),cur=v.insurance||{},trades=insTrades(vsv(v),g).map(x=>x.toLowerCase());
  const fix=!!(v.insNoteAt&&(!cur.uploadedAt||Date.parse(v.insNoteAt)>Date.parse(cur.uploadedAt)));
  const has=!!cur.path&&!fix,verified=has&&v.insVerifiedPath===cur.path;
  const exp=verified?(v.insExpires||cur.expires||""):(cur.expires||""),t=todayStr();
  const expired=!!exp&&exp<t,expiring=verified&&!!exp&&!expired&&daysTo(exp)<=30;
  const due=v.approvedAt?addDaysTo(v.approvedAt,30):"",pastDue=!!due&&t>due;
  const good=verified&&!expired;
  const introsOk=g==="high"?good:g==="mid"?(good||(!pastDue&&!expired)):true;
  const state=fix?"fix":!cur.path?"needed":expired?"expired":!verified?"checking":expiring?"expiring":"verified";
  return{g,trades,cur,has,fix,verified,exp,expired,expiring,due,pastDue,introsOk,state,needAI:g!=="low"}}
// vendors Ashleigh added herself (no portal login) are managed by hand, so they're never held back
const insOk=v=>!v.userId||insState(v).introsOk;
function insRequirement(v,st){
  const t=andList(st.trades);
  if(st.g==="high")return `Because you offer ${t}, Orbyt needs your certificate of general liability insurance, naming Orbyt LLC as an additional insured, before your first introduction.`;
  if(st.g==="mid")return `Because you offer ${t}, Orbyt needs your certificate of general liability insurance, naming Orbyt LLC as an additional insured, ${st.pastDue?`by ${longDate(st.due)}. New introductions are paused until it's in.`:`by ${st.due?longDate(st.due):"30 days after you're approved"}. Introductions keep coming until then.`}`;
  return `Please upload a current certificate of your general liability insurance${st.due?` by ${longDate(st.due)}`:", within 30 days after you're approved"}. Orbyt doesn't need to be named on it for your services.`}
function insEmailText(v,st){
  const who=[v.contactName,v.name].filter(Boolean);
  return st.needAI?`Hi,

Could you please send me a certificate of insurance for my general liability policy (and my commercial auto policy, if I have one) with this certificate holder and additional insured:

Orbyt LLC
711 S Nardo Ave, Suite 308
Solana Beach, CA 92075

Orbyt LLC needs to be an additional insured by endorsement, on a primary and non-contributory basis, with a waiver of subrogation. Please include the endorsement page. If my policy already has a blanket additional insured endorsement, a copy of that page works too.

Thank you!
${who.join("\n")}`:`Hi,

Could you please send me a current certificate of insurance for my general liability policy, with this certificate holder:

Orbyt LLC
711 S Nardo Ave, Suite 308
Solana Beach, CA 92075

Thank you!
${who.join("\n")}`}
const INS_PILL={needed:["Certificate needed","late"],fix:["Needs a fix","late"],checking:["Ashleigh is checking it",""],verified:["Confirmed","set"],expiring:["Renews soon","late"],expired:["Expired","late"]};
function insuranceCard(v){
  if(!v)return"";
  const st=insState(v),[pl,pc]=st.state==="fix"&&v.insNoteKind==="add"?["One quick add",""]:INS_PILL[st.state],open=!["verified","checking"].includes(st.state);
  const subj="Certificate of insurance for Orbyt LLC",body=insEmailText(v,st);
  const form=`<form class="form inner" data-form="insupload" novalidate><div class="grid">
      <label class="field"><span>Certificate (PDF or photo)</span><input type="file" id="ins-file" name="file" accept="application/pdf,image/*"></label>
      <label class="field"><span>Policy expiration date</span><input type="date" id="ins-exp" name="expires"></label></div>
      <p class="small warntext inserr" role="alert" style="margin:0" hidden></p>
      <div class="actions"><button class="btn" type="submit">Upload certificate</button></div></form>`;
  if(!open)return `<section class="section"><div class="sechead" style="margin:0"><h2>Insurance <span class="pill ${pc}">${pl}</span></h2>
      <span class="small">${st.state==="verified"?`Good through ${esc(longDate(st.exp))}. I'll remind you before it expires.`:`Uploaded ${esc(fmtStamp(st.cur.uploadedAt))}. You'll get an email when it's confirmed.`}</span></div>
      <details class="insmore"><summary class="small">Upload a new certificate</summary>${form}</details></section>`;
  return `<section class="section inscard"><div class="sechead" style="margin:0"><h2>Insurance <span class="pill ${pc}">${pl}</span></h2></div>
    <p>${esc(st.state==="expired"?`Your certificate expired on ${longDate(st.exp)}. Please upload the renewed one.${st.g!=="low"?" New introductions are paused until it's in.":""}`:st.state==="expiring"?`Your certificate is good through ${longDate(st.exp)}. Once your policy renews, upload the new one so introductions keep coming.`:insRequirement(v,st))}</p>
    ${st.fix?`<p class="banner" style="margin:0 0 12px"><b>Ashleigh's note:</b> ${esc(v.insNote)}</p>`:""}
    <ol class="steps"><li><b>Send this to your insurance agent.</b> Copy it, or open it in your email. Agents can usually send the certificate the same day.
      <textarea class="insemail" id="ins-email" readonly rows="9" aria-label="Email to your insurance agent">${esc(body)}</textarea>
      <div class="actions"><button class="btn ghost sm" type="button" data-act="inscopy">Copy email</button><a class="btn ghost sm" href="mailto:?subject=${encodeURIComponent(subj)}&body=${encodeURIComponent(body)}">Open in email</a></div></li>
      <li><b>Upload the certificate when it comes back.</b>${form}</li></ol></section>`;
}
document.addEventListener("click",async e=>{const t=e.target.closest('[data-act="inscopy"]');if(!t)return;const ta=$("#ins-email");if(!ta)return;
  try{await navigator.clipboard.writeText(ta.value);toast("Copied. Paste it into an email to your insurance agent.")}catch(_){ta.select();toast("Selected. Copy it with your keyboard.")}});
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="insupload"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const v=vendorById(myVendorId());if(!v)return;const fd=new FormData(f),file=fd.get("file"),exp=String(fd.get("expires")||""),el=f.querySelector(".inserr");
  const err=!(file&&file.size)?"Choose the certificate file to upload.":file.size>15e6?"That file is over 15 MB. Try a PDF or a smaller photo.":!exp?"Add the policy expiration date from the certificate.":exp<todayStr()?"That date has already passed. Upload your current certificate.":"";
  if(err){if(el){el.textContent=err;el.hidden=false}return}
  guard(async()=>{const path=await putFile("vendor-files",v.id,file);
    fail((await sb.from("vendor_private").update({insurance:{path,name:file.name,expires:exp,uploadedAt:new Date().toISOString()},insurance_paths:[...new Set([...(v.insPaths||[]),path])]}).eq("vendor_id",v.id)).error,"insurance");
    coiCheck(v.id,path);await S.db.reload()},"Uploaded. Ashleigh will check it, usually within a day.")},true);
// sign-up: say what insurance their services need, as they pick them
function signupInsNote(){const f=document.querySelector('form[data-proto="signup"][data-kind="vendor"]'),el=$("#su-insnote");if(!f||!el)return;
  const fd=new FormData(f),svcs=[...fd.getAll("svc"),...String(fd.get("othersvc")||"").split(",").map(x=>x.trim()).filter(Boolean).map(canon)],g=insGroup(svcs);
  if(!svcs.length){el.innerHTML=`<span class="strong">Insurance.</span> Select your services above to view the insurance requirements for your trade.`;return}const t=andList(insTrades(svcs,g).map(x=>x.toLowerCase()));
  el.innerHTML=g==="high"?`<span class="strong">Insurance.</span> Because you offer ${esc(t)}, Orbyt needs to be named as an additional insured on your liability insurance before your first introduction. After you're approved, I'll give you a ready-made email to send your insurance agent.`
    :g==="mid"?`<span class="strong">Insurance.</span> Because you offer ${esc(t)}, Orbyt needs to be named as an additional insured on your liability insurance within 30 days of approval. I'll give you a ready-made email to send your insurance agent.`
    :`<span class="strong">Insurance.</span> Within 30 days of approval, you'll upload a current certificate of your general liability insurance.`;el.hidden=false}
document.addEventListener("change",e=>{if(e.target.closest&&e.target.closest('form[data-proto="signup"]'))signupInsNote();
  if(e.target.name==="closingwork"){const v=e.target.value,y=document.getElementById("su-cwyes"),so=document.getElementById("su-cwsome");if(y)y.hidden=v!=="yes";if(so)so.hidden=v!=="some"}});
// "Yes, that's my main business": move to closing partner sign-up, keeping what they typed
document.addEventListener("click",e=>{const b=e.target.closest('[data-act="cwswitch"]');if(!b)return;e.preventDefault();e.stopPropagation();
  const f=b.closest("form"),keep={};["legal","dba","company","btype","title","first","last","email","phone","web","heard","otherarea"].forEach(k=>{const el=f.querySelector(`[name="${k}"]`);if(el)keep[k]=el.value});
  keep.areas=[...f.querySelectorAll('input[name="area"]:checked')].map(x=>x.value);
  S.authMode="partner";S.authErr="";render();window.scrollTo(0,0);
  const g=document.querySelector('form[data-kind="partner"]');if(!g)return;
  Object.entries(keep).forEach(([k,v])=>{if(k==="areas")return;const el=g.querySelector(`[name="${k}"]`);if(el&&v)el.value=v});
  g.querySelectorAll('input[name="area"]').forEach(x=>{if(keep.areas.includes(x.value))x.checked=true});
  toast("Your details carried over")},true);
document.addEventListener("input",e=>{if(e.target.id==="su-othersvc")signupInsNote()});

/* Ashleigh's side: the check on the vendor card, and items on her dashboard */
const COI_ORBYT=["Orbyt LLC isn't listed as an additional insured.","The additional insured endorsement page isn't attached.","Orbyt LLC isn't the certificate holder."];
function coiSum(v,ck,st){const r=(ck&&ck.result)||{},f=r.found||{},ok=r.status==="ok"||r.status==="issues";
  const problems=ok?(r.issues||[]).filter(x=>!COI_ORBYT.includes(x)):[];
  const need=ok&&st.needAI?[!f.additional_insured_orbyt?"ai":"",!f.certificate_holder_orbyt?"holder":"",!f.endorsement_attached?"endorse":""].filter(Boolean):[];
  return{r,f,ok,problems,need,kind:ok&&!problems.length&&need.length?"add":"fix"}}
// the note Ashleigh's "Something's not right" starts with
function coiNote(v,ck,st){const c=coiSum(v,ck,st);if(!c.ok)return"";
  const asks={ai:"add Orbyt LLC as an additional insured",holder:"list Orbyt LLC as the certificate holder",endorse:"include the endorsement page with the new certificate"};
  const ask=c.need.length?`please ask your insurance agent to ${andList(c.need.map(k=>asks[k]))}.`:"";
  const when=st.g==="high"?" This is needed before your first introduction.":st.due?` You have until ${longDate(st.due)}.`:" You have 30 days after approval.";
  if(c.kind==="add")return`Your coverage looks good. To finish, ${ask}${when}`;
  return c.problems.join(" ")+(ask?` Also, ${ask}`:"")}
function coiLine(v,ck,st){const id=esc(v.id),again=`<button class="linkbtn" type="button" data-act="coicheck" data-id="${id}">Check again</button>`;
  if(!ck){const t=Date.parse(st.cur.uploadedAt||0),w=(S.coiWait||{})[v.id]||0,recent=Date.now()-Math.max(t,w)<10*60e3;
    return`<p class="small coiline" style="margin:6px 0 0">${recent?`Auto-check running. Results show here in about a minute. <button class="linkbtn" type="button" data-act="coirefresh">Refresh</button> · ${again}`
      :`Not auto-checked yet. <button class="linkbtn" type="button" data-act="coicheck" data-id="${id}">Check now</button>`}</p>`}
  const r=ck.result||{},f=r.found||{},notes=r.notes||[],who=firstName(v.contactName||v.name);
  if(r.status!=="ok"&&r.status!=="issues")return`<div class="coiline" style="margin:6px 0 0"><p class="small" style="margin:0"><span class="pill">Auto-check couldn't read it</span> ${esc((r.issues||[]).concat(notes).join(" "))} · ${again}</p></div>`;
  const problems=(r.issues||[]).filter(x=>!COI_ORBYT.includes(x));
  const m=n=>"$"+Number(n).toLocaleString("en-US"),today=todayStr();
  const good=[f.named_insured&&f.named_insured_matches!==false?`Named insured matches: ${f.named_insured}`:"",
    Number(f.gl_each_occurrence)>=1e6&&Number(f.gl_aggregate)>=(st.g==="low"?1e6:2e6)?`General liability ${m(f.gl_each_occurrence)} / ${m(f.gl_aggregate)} meets Orbyt's minimum`:"",
    f.gl_expires&&f.gl_expires>=today?`Policy is current through ${fmtDate(f.gl_expires)}`:"",
    st.needAI&&f.additional_insured_orbyt?"Orbyt LLC is listed as an additional insured"+(f.endorsement_attached?", with the endorsement page":""):""].filter(Boolean);
  const need=st.needAI?[!f.additional_insured_orbyt?"Add Orbyt LLC as an additional insured":"",!f.endorsement_attached?"Include the additional insured endorsement page":"",!f.certificate_holder_orbyt?"List Orbyt LLC as the certificate holder":""].filter(Boolean):[];
  const pill=problems.length?`<span class="pill late">Auto-check: ${problems.length} to fix</span>`:need.length?`<span class="pill">Coverage looks good · Orbyt not added yet</span>`:`<span class="pill set">Auto-check: looks good</span>`;
  const these=need.length>1?"these":"this",when=st.g==="high"?(need.length>1?"These are":"This is")+" needed before their first introduction.":st.due?`${esc(who)} has until ${esc(fmtDate(st.due))} to add ${these}, and introductions continue until then.`:`${esc(who)} has 30 days after approval to add ${these}.`;
  const li=a=>`<ul class="small" style="margin:2px 0 0 18px;padding:0">${a.map(x=>`<li>${esc(x)}</li>`).join("")}</ul>`;
  return`<div class="coiline" style="margin:8px 0 0"><p class="small" style="margin:0">${pill} · checked ${esc(fmtStamp(ck.checked_at))} · ${again}</p>
    ${problems.length?`<p class="small" style="margin:6px 0 0"><span class="strong">Needs a fix:</span></p>${li(problems)}`:""}
    ${good.length?`<p class="small" style="margin:6px 0 0"><span class="strong">What's good:</span></p>${li(good)}`:""}
    ${need.length?`<p class="small" style="margin:6px 0 0"><span class="strong">Still needed for Orbyt:</span></p>${li(need)}
      <p class="small" style="margin:4px 0 0">${problems.length?"":"That's normal for a certificate someone pulls for themselves. "}${when}</p>`:""}
    ${problems.length||need.length?`<p class="small" style="margin:4px 0 0">To ask for it, click "Something's not right" below. The note is filled in for you.</p>`:""}
    ${notes.length?`<details class="small" style="margin:4px 0 0"><summary>Details</summary><p class="small" style="margin:4px 0 0;color:var(--muted)">${notes.map(esc).join(" ")}</p></details>`:""}</div>`}
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="coicheck"],[data-act="coirefresh"]');if(!t||kind()!=="orbyt")return;
  if(t.dataset.act==="coirefresh"){S.db.reload();return}
  const v=vendorById(t.dataset.id),p=v&&(v.insurance||{}).path;if(!p)return;
  D.coi_checks=(D.coi_checks||[]).filter(x=>x.vendor_id!==v.id);coiCheck(v.id,p,true);render();toast("Checking it now. Results show on the card in about a minute.")});
function insuranceAdminLine(v){
  if(!v.userId||v.approved===false&&!(v.insurance||{}).path)return v.userId?`<p class="small" style="margin:6px 0 0"><span class="strong">Insurance group:</span> ${INS_LABEL[insGroup(vsv(v))]}${insGroup(vsv(v))!=="low"?" (Orbyt named as additional insured)":""}</p>`:"";
  const st=insState(v),[pl0,pc]=INS_PILL[st.state],pl=st.state==="checking"?"Ready to check":st.state==="fix"?"Fix requested":pl0,url=st.cur.path?signedUrl("vendor-files:"+st.cur.path):"";
  const cp=typeof isPartner==="function"&&isPartner(v);
  const rule=cp?"Optional for closing partners":st.g==="high"?"Orbyt named as additional insured, before introductions":st.g==="mid"?`Orbyt named as additional insured, by ${fmtDate(st.due)||"30 days after approval"}`:"Certificate only";
  let h=`<div class="inscheck"><p class="small" style="margin:6px 0 0"><span class="strong">Insurance:</span> ${cp&&st.state==="needed"?`<span class="pill">None on file</span>`:`<span class="pill ${pc}">${pl}</span>`} ${cp?"":INS_LABEL[st.g]}${st.trades.length?" ("+esc(andList(st.trades))+")":""} · ${esc(rule)}
    ${st.exp?` · good through ${esc(fmtDate(st.exp))}`:""}${!st.introsOk?' · <span class="warntext">Introductions paused</span>':""}</p>`;
  if(st.cur.path)h+=`<p class="small" style="margin:4px 0 0">${url?`<a href="${esc(url)}" target="_blank" rel="noopener">Open certificate</a>`:"Opening certificate..."} · uploaded ${esc(fmtStamp(st.cur.uploadedAt))}</p>`;
  const ck=st.has&&!st.verified?coiFor(v):null,ckr=ck?ck.result||{}:{},ckf=ckr.found||{};
  if(st.has&&!st.verified)h+=coiLine(v,ck,st);
  if(st.has&&!st.verified)h+=`<form class="insverify" data-form="insverify" data-id="${esc(v.id)}" data-kind="${ck?coiSum(v,ck,st).kind:"fix"}">
      ${ck?"":`<p class="small" style="margin:6px 0 0">${st.needAI?"Check that Orbyt LLC is listed as an additional insured (with the endorsement page), and the dates.":"Check the dates and that it's general liability coverage."}</p>`}
      <div class="actions"><label class="field" style="max-width:190px"><span>Good through</span><input type="date" name="expires" id="iv-exp-${esc(v.id)}" value="${esc(ckf.gl_expires||st.cur.expires||"")}"></label>
      <button class="btn sm" type="submit" name="do" value="ok">Verified</button><button class="linkbtn" type="button" data-act="insfix" data-id="${esc(v.id)}">Something's not right</button></div>
      ${S.insFix===v.id?`<label class="field"><span>What needs fixing? ${esc(v.name)} gets this in an email.</span><input type="text" name="note" id="iv-note-${esc(v.id)}" placeholder="Orbyt LLC isn't listed as an additional insured" value="${esc(coiNote(v,ck,st))}"></label>
        <div class="actions"><button class="btn ghost sm" type="submit" name="do" value="fix">Send to ${esc(firstName(v.contactName||v.name))}</button></div>`:""}</form>`;
  // a certificate they emailed instead of uploading
  h+=`<details class="insmore"><summary class="small">Upload a certificate they sent you</summary><form class="form inner" data-form="insadminupload" data-id="${esc(v.id)}" novalidate><div class="grid">
      <label class="field"><span>Certificate (PDF or photo)</span><input type="file" id="ia-file-${esc(v.id)}" name="file" accept="application/pdf,image/*"></label>
      <label class="field"><span>Policy expiration date</span><input type="date" id="ia-exp-${esc(v.id)}" name="expires"></label></div>
      <div class="actions"><button class="btn sm" type="submit">Upload</button><span class="small">Then check it and mark it verified above.</span></div></form></details>`;
  return h+"</div>"}
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="insadminupload"]');if(!f||kind()!=="orbyt")return;e.preventDefault();e.stopImmediatePropagation();
  const v=vendorById(f.dataset.id);if(!v)return;const fd=new FormData(f),file=fd.get("file"),exp=String(fd.get("expires")||"");
  if(!(file&&file.size))return toast("Choose the certificate file.");if(file.size>15e6)return toast("That file is over 15 MB.");if(!okDay(exp))return toast("Add the policy expiration date from the certificate.");
  guard(async()=>{const path=await putFile("vendor-files",v.id,file);
    fail((await sb.from("vendor_private").update({insurance:{path,name:file.name,expires:exp,uploadedAt:new Date().toISOString(),uploadedBy:"orbyt"},insurance_paths:[...new Set([...(v.insPaths||[]),path])]}).eq("vendor_id",v.id)).error,"insurance");
    coiCheck(v.id,path,true);await S.db.reload()},`Uploaded to ${v.name}'s account. Check it and mark it verified.`)},true);
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="insfix"]');if(!t||kind()!=="orbyt")return;S.insFix=S.insFix===t.dataset.id?null:t.dataset.id;render()});
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="insverify"]');if(!f||kind()!=="orbyt")return;e.preventDefault();e.stopImmediatePropagation();
  const v=vendorById(f.dataset.id);if(!v)return;const fd=new FormData(f),act=(e.submitter&&e.submitter.value)||"ok",cur=v.insurance||{};
  if(act==="fix"){const note=String(fd.get("note")||"").trim();if(!note){toast("Add a short note about what needs fixing.");return}
    guard(async()=>{fail((await sb.from("vendor_admin").update({insurance_note:note,insurance_note_kind:f.dataset.kind||"fix",insurance_note_at:new Date().toISOString()}).eq("vendor_id",v.id)).error,"insurance");S.insFix=null;await S.db.reload()},`Sent. ${v.name} will upload a new certificate.`);return}
  const exp=String(fd.get("expires")||"");if(!exp){toast("Add the date the policy is good through.");return}
  guard(async()=>{fail((await sb.from("vendor_admin").update({insurance_verified_path:cur.path,insurance_verified_at:new Date().toISOString(),insurance_expires:exp,insured:true}).eq("vendor_id",v.id)).error,"insurance");await S.db.reload()},
    `Verified. ${v.name} gets a confirmation email.`)},true);
// one line for a license: number and expiration, flagged when it's lapsed or within 30 days
function licLine(num,exp,pre){if(!num&&!exp)return `<div class="small">No license on file</div>`;const t=todayStr(),late=!!exp&&exp<t,soon=!!exp&&!late&&daysTo(exp)<=30;
  return `<div class="small ${late?"warntext":""}">${esc([pre&&num&&!new RegExp("^"+pre,"i").test(num)?pre+" "+num:num].filter(Boolean).join(""))}${exp?` · ${late?"expired":"expires"} ${esc(fmtDate(exp))}`:" · no expiration date"}${soon?' <span class="pill late">Soon</span>':""}</div>`}
function licenseAlerts(){const A=[],t=todayStr();
  const add=(id,name,exp,who,act)=>{if(!exp)return;
    if(exp<t)A.push({id:"licexp-"+id+"-"+exp,cls:"k-warn",urgent:true,label:"License expired",title:`${name}'s license expired ${fmtDate(exp)}`,meta:who+" · They've been emailed to add their renewal date.",when:exp,act,auto:false});
    else if(daysTo(exp)<=30)A.push({id:"licsoon-"+id+"-"+exp,cls:"k-ink",urgent:false,label:"License expiring",title:`${name}'s license expires ${fmtDate(exp)}`,meta:who+" · They get a reminder email 30 days before.",when:exp,act,auto:false})};
  for(const v of S.vendors.filter(v=>v.userId&&v.approved!==false))add(v.id,v.name,v.licenseExpires,typeof isPartner==="function"&&isPartner(v)?"Closing partner":"Vendor",{a:"vcard",id:v.id,label:"Open"});
  for(const p of (D.profiles||[]).filter(p=>p.role==="agent"&&p.status==="active"))add(p.id,p.full_name||p.email,p.license_expires,"Agent",{a:"tab",tab:"agents",label:"Open Agents"});
  return A}
function insuranceAlerts(){const A=[];
  for(const v of S.vendors.filter(v=>v.userId&&v.approved!==false)){const st=insState(v);
    if(st.has&&!st.verified)A.push({id:"ins-"+v.id+"-"+st.cur.path,cls:"k-ink",urgent:st.g==="high",label:"Check insurance",title:`Check ${v.name}'s insurance certificate`,
      meta:[INS_LABEL[st.g]+(st.needAI?", Orbyt named as additional insured":""),st.cur.expires?"good through "+fmtDate(st.cur.expires):"",ago(st.cur.uploadedAt)].filter(Boolean).join(" · "),
      when:st.cur.uploadedAt||"",act:{a:"vcard",id:v.id,label:"Check"},auto:false});
    else if(st.verified&&st.expired&&st.g!=="low")A.push({id:"insexp-"+v.id+"-"+st.exp,cls:"k-warn",urgent:true,label:"Insurance expired",title:`${v.name}'s insurance expired ${fmtDate(st.exp)}`,
      meta:"Introductions are paused. They've been emailed to upload the renewal.",when:st.exp,act:{a:"vcard",id:v.id,label:"Open"},auto:false})}
  return A}


/* ---------- deleting agents and vendors (Ashleigh only, mostly for test accounts) ---------- */
async function removeFolder(bucket,folder){try{const{data}=await sb.storage.from(bucket).list(folder,{limit:1000});
  if(data&&data.length)await sb.storage.from(bucket).remove(data.map(f=>folder+"/"+f.name))}catch(_){}}
function deleteVendorBlock(v){if(kind()!=="orbyt"||!S.canWrite)return"";
  if(S.vDel!==v.id)return `<div class="actions" style="margin-top:6px"><button class="linkbtn warntext" data-act="vdel" data-id="${esc(v.id)}">Delete vendor</button></div>`;
  const n=S.bids.filter(b=>b.vendorId===v.id).length;
  return `<div class="callout" style="margin:8px 0 0"><p style="margin:0"><span class="strong">Delete ${esc(v.name)} for good?</span> This removes their profile${v.userId?", login":""}${n?`, ${n} ${n===1?"bid":"bids"}`:""} and reviews, and it can't be undone.</p>
    <div class="actions"><button class="btn sm danger" data-act="vdelgo" data-id="${esc(v.id)}">Delete for good</button><button class="btn ghost sm" data-act="vdel" data-id="">Cancel</button></div></div>`}
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="agdel"],[data-act="agdelgo"],[data-act="vdel"],[data-act="vdelgo"]');if(!t||kind()!=="orbyt")return;
  const a=t.dataset.act,id=t.dataset.id;
  if(a==="agdel"){S.agDel=id||null;render();return}
  if(a==="vdel"){S.vDel=id||null;render();return}
  if(a==="agdelgo"){const withP=!!($("#agdel-proj")&&$("#agdel-proj").checked),ps=withP?(S.projects||[]).filter(p=>p.agentId===id):[];
    guard(async()=>{for(const p of ps)for(const b of S.bids.filter(b=>b.projectId===p.id))await removeFolder("quotes",b.id);
      fail((await sb.rpc("admin_delete_account",{p_user:id,p_vendor:null,p_projects:withP})).error,"delete");S.agDel=null;await S.db.reload()},"Deleted.");return}
  if(a==="vdelgo"){const v=vendorById(id);if(!v)return;
    guard(async()=>{await removeFolder("vendor-files",id);await removeFolder("vendor-photos",id);for(const b of S.bids.filter(b=>b.vendorId===id))await removeFolder("quotes",b.id);
      fail((await sb.rpc("admin_delete_account",{p_user:v.userId||null,p_vendor:id,p_projects:false})).error,"delete");S.vDel=null;S.vendorCard=null;await S.db.reload()},`Deleted ${v.name}.`)}});


/* ---------- editing people: My details (agents and vendors), Edit on the Agents tab, Change agent on projects ---------- */
function personForm(kindOf,id,d,role,admin){
  const f=(k,label,type,val,extra="")=>`<label class="field"><span>${label}</span><input type="${type}" id="pf-${kindOf}-${k}" name="${k}" value="${esc(val||"")}" ${extra}></label>`;
  return `<form class="form inner" data-form="${kindOf}" data-id="${esc(id)}" novalidate><div class="grid">
      ${role==="vendor"&&!admin?f("company","Company name","text",d.company):""}
      ${f("name",role==="vendor"?"Your name":"Name","text",d.name)}${f("phone","Mobile phone","tel",d.phone)}
      ${role==="agent"?f("brokerage","Brokerage","text",d.brokerage):""}${role==="vendor"&&!admin?f("web","Website","text",d.web):""}
      ${admin?f("email","Login email","email",d.email):""}</div>
    ${role==="agent"||!admin?licFields("pf-"+kindOf,d.license,d.licexp,role==="agent"?"DRE license number":"License number",role==="agent"?"01234567":"",role==="vendor"&&!d.partner,role==="agent"?undefined:!!d.noexp):""}
    ${admin?`<p class="small" style="margin:0">Changing the login email switches their sign-in right away, with no confirmation email, so double-check the spelling. Their projects follow the new email.</p>`:""}
    <p class="small warntext pferr" role="alert" style="margin:0" hidden></p>
    <div class="actions"><button class="btn sm" type="submit">Save</button><button class="btn ghost sm" type="button" data-act="${admin?"agedit":"mydetailsclose"}" data-id="">Cancel</button></div></form>`}
function myDetailsView(){
  const r=myRole(),me=S.me||{},v=r==="vendor"?vendorById(myVendorId()):null;
  const d=r==="vendor"?{company:v&&v.name,name:me.full_name||(v&&v.contactName),phone:me.phone||(v&&v.phone),web:v&&v.web,license:v&&v.license,licexp:v&&v.licenseExpires,noexp:v&&v.licenseNoExpiry,partner:typeof isPartner==="function"&&isPartner(v)}:{name:me.full_name,phone:me.phone,brokerage:me.brokerage,license:me.license_number,licexp:me.license_expires};
  return `<div class="scrim" data-act="mydetailsclose"></div><div class="vcard" role="dialog" aria-modal="true" aria-labelledby="md-title">
    <div class="vchead"><div><div class="eyebrow">Your account</div><h2 id="md-title" style="font-weight:500;margin-top:4px">My details</h2></div><button class="xbtn" data-act="mydetailsclose" aria-label="Close">×</button></div>
    ${personForm("mydetails","",d,r,false)}
    ${Array.isArray(D.sms_consents)?`<form class="form inner" data-form="mysms" novalidate style="margin-top:18px"><h3 style="margin:0">Text messages</h3>
      <p class="small" style="margin:0">${smsOk(S.uid)?`You're getting texts from Orbyt${smsLatest(S.uid).phone?" at "+esc(smsLatest(S.uid).phone):""}. Turn them off any time here, or reply STOP to any text.`:"You're not getting texts from Orbyt. Orbyt emails you instead."}</p>
      ${smsOk(S.uid)?`<div class="actions"><button class="btn ghost sm" type="submit" name="sms" value="off">Stop texts</button></div>`:`${smsBox("md-sms")}<div class="actions"><button class="btn ghost sm" type="submit" name="sms" value="on">Save</button></div>`}</form>`:""}
    <form class="form inner" data-form="myemail" novalidate style="margin-top:18px"><h3 style="margin:0">Login email</h3>
      <p class="small" style="margin:0">You sign in with <b>${esc(S.email||me.email||"")}</b>. Changing brokerages or companies? Enter your new email and we'll send a confirmation link to it. Your login switches once you click it.</p>
      <label class="field"><span>New email</span><input type="email" id="md-email" name="email" autocomplete="email"></label>
      <p class="small warntext emerr" role="alert" style="margin:0" hidden></p><p class="small emok" style="margin:0" hidden></p>
      <div class="actions"><button class="btn ghost sm" type="submit">Send confirmation link</button></div></form></div>`}
function changeAgentBlock(p){
  if(S.chAgent!==p.id)return `<div style="margin-top:4px"><button class="linkbtn small" data-act="chagent" data-id="${esc(p.id)}">Change agent</button></div>`;
  const agents=(D.profiles||[]).filter(x=>x.role==="agent"&&x.status!=="declined").sort((a,b)=>String(a.full_name||a.email).localeCompare(String(b.full_name||b.email)));
  return `<form class="form inner" data-form="chagent" data-id="${esc(p.id)}" novalidate style="max-width:560px"><h3 style="margin:8px 0 0">Change the agent on this project</h3>
    <label class="field"><span>Agent</span><select name="who" id="ca-who-${esc(p.id)}"><option value="">Choose an agent</option>
      ${agents.map(a=>`<option value="${esc(a.id)}" ${a.id===p.agentId?"selected":""}>${esc(a.full_name||a.email)}${a.brokerage?" ("+esc(a.brokerage)+")":""}</option>`).join("")}<option value="new">Someone without an account yet</option></select></label>
    <div class="grid canew" ${S.chAgentNew?"":"hidden"}>
      <label class="field"><span>Name</span><input type="text" name="name" id="ca-name-${esc(p.id)}"></label><label class="field"><span>Email</span><input type="email" name="email" id="ca-email-${esc(p.id)}"></label>
      <label class="field"><span>Mobile phone</span><input type="tel" name="phone" id="ca-phone-${esc(p.id)}"></label><label class="field"><span>Brokerage</span><input type="text" name="brokerage" id="ca-brok-${esc(p.id)}"></label></div>
    <p class="small" style="margin:0">The project moves to them with its vendors and bids. If they don't have an account yet, it links to them when they sign up with that email.</p>
    <div class="actions"><button class="btn sm" type="submit">Move project</button><button class="btn ghost sm" type="button" data-act="chagent" data-id="">Cancel</button></div></form>`}
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="mysms"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const on=(e.submitter&&e.submitter.value)==="on";
  if(on&&!(f.querySelector("#md-sms")||{}).checked){toast("Check the box to agree to texts first.");return}
  const me=S.me||{},v=myRole()==="vendor"?vendorById(myVendorId()):null,phone=me.phone||(v&&v.phone)||"";
  guard(async()=>{fail((await sb.rpc("sms_consent_set",{p_granted:on,p_phone:phone,p_wording:on?SMS.text:"Turned off texts in My details",p_version:SMS.version,p_user_agent:navigator.userAgent.slice(0,300)})).error,"texts");await S.db.reload()},on?"Texts are on. Reply STOP any time to turn them off.":"Texts are off.")},true);
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="smsoptout"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  guard(async()=>{fail((await sb.rpc("sms_consent_admin_optout",{p_user:t.dataset.id})).error,"texts");await S.db.reload()},"Recorded. Don't text them again unless they opt back in.")},true);
const okEmail=x=>/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(x);
const pfErr=(f,m)=>{const el=f.querySelector(".pferr");if(el){el.textContent=m;el.hidden=!m}};
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="mydetails"],[data-act="mydetailsclose"],[data-act="agedit"],[data-act="chagent"]');if(!t)return;const a=t.dataset.act;
  if(a==="mydetails"){S.myDetails=true;render();return}
  if(a==="mydetailsclose"){S.myDetails=false;render();return}
  if(kind()!=="orbyt")return;
  if(a==="agedit"){S.agEdit=t.dataset.id||null;S.agDel=null;render();return}
  if(a==="chagent"){S.chAgent=t.dataset.id||null;S.chAgentNew=false;render()}});
document.addEventListener("change",e=>{const sel=e.target.closest&&e.target.closest('form[data-form="chagent"] select[name="who"]');if(!sel)return;
  S.chAgentNew=sel.value==="new";const g=sel.form.querySelector(".canew");if(g)g.hidden=!S.chAgentNew});
document.addEventListener("keydown",e=>{if(e.key==="Escape"&&S.myDetails){S.myDetails=false;render()}});
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="mydetails"],form[data-form="myemail"],form[data-form="agentedit"],form[data-form="chagent"]');if(!f)return;
  e.preventDefault();e.stopImmediatePropagation();const fd=new FormData(f),g=k=>String(fd.get(k)||"").trim(),k=f.dataset.form;
  const licBad=fd.has("license")&&!!g("license")&&!licDateOk(fd);
  if((k==="mydetails"||k==="agentedit")&&licBad)return pfErr(f,"Add the license expiration date.");
  const lic=fd.has("license")?{license_number:g("license")||null,...(g("license")?licDates(fd):{license_expires:null})}:{};
  if(k==="agentedit")delete lic.license_no_expiry;
  if(k==="mydetails"){if(!g("name"))return pfErr(f,"Add your name.");const r=myRole();
    guard(async()=>{const{license_no_expiry:_n,...licA}=lic;fail((await sb.from("profiles").update(r==="agent"?{full_name:g("name"),phone:g("phone")||null,brokerage:g("brokerage")||null,...licA}:{full_name:g("name"),phone:g("phone")||null}).eq("id",S.uid)).error,"details");
      if(r==="vendor"){const vid=myVendorId();fail((await sb.from("vendors").update({name:g("company")||undefined,website:g("web")||null,...lic}).eq("id",vid)).error,"details")}
      const{data}=await sb.from("profiles").select("*").eq("id",S.uid).maybeSingle();if(data){S.me=data;if(r==="agent")S.role=S.session="agent:"+(data.full_name||data.email)}
      S.myDetails=false;await S.db.reload()},"Saved.");return}
  if(k==="myemail"){const em=g("email").toLowerCase(),er=f.querySelector(".emerr"),okp=f.querySelector(".emok");
    const show=(m,good)=>{if(er){er.textContent=good?"":m;er.hidden=good||!m}if(okp){okp.textContent=good?m:"";okp.hidden=!good}};
    if(!okEmail(em))return show("Enter a valid email.");if(em===String(S.email||"").toLowerCase())return show("That's already your login email.");
    (async()=>{const btn=f.querySelector("button");if(btn)btn.disabled=true;
      const{error}=await sb.auth.updateUser({email:em},{emailRedirectTo:portalHome()});if(btn)btn.disabled=false;
      if(error)return show(/already|registered|exists/i.test(error.message)?"That email already has an Orbyt account.":"That didn't go through. Try again in a minute.");
      show(`Check ${em} for a confirmation link. You may also get one at your current address. Your login switches once you confirm.`,true)})();return}
  if(k==="agentedit"){const id=f.dataset.id,prof=(D.profiles||[]).find(x=>x.id===id);if(!prof)return;const em=g("email").toLowerCase();
    if(!g("name"))return pfErr(f,"Add their name.");if(!okEmail(em))return pfErr(f,"Enter a valid email.");
    guard(async()=>{fail((await sb.from("profiles").update({full_name:g("name"),phone:g("phone")||null,brokerage:g("brokerage")||null,...lic}).eq("id",id)).error,"details");
      if(em!==String(prof.email||"").toLowerCase())fail((await sb.rpc("admin_set_email",{p_user:id,p_email:em})).error,"email");
      S.agEdit=null;await S.db.reload()},"Saved. Their projects are updated too.");return}
  if(k==="chagent"){const pid=f.dataset.id,who=g("who");let row;
    if(!who){toast("Choose an agent.");return}
    if(who==="new"){const em=g("email").toLowerCase();if(!g("name")||!okEmail(em)){toast("Add their name and a valid email.");return}
      const ex=(D.profiles||[]).find(x=>String(x.email||"").toLowerCase()===em);
      row={agent_name:g("name"),agent_email:em,agent_phone:g("phone")||null,brokerage:g("brokerage")||null,agent_id:ex&&ex.role==="agent"?ex.id:null}}
    else{const a=(D.profiles||[]).find(x=>x.id===who);if(!a)return;row={agent_name:a.full_name||a.email,agent_email:a.email,agent_phone:a.phone||null,brokerage:a.brokerage||null,agent_id:a.id}}
    guard(async()=>{fail((await sb.from("projects").update(row).eq("id",pid)).error,"project");S.chAgent=null;S.chAgentNew=false;await S.db.reload()},`Moved to ${row.agent_name}.`)}},true);

/* ---------- review requests: approved vendors invite up to 10 past clients (agents) to review them ---------- */
// Keep RR_LIMIT in step with public.review_request_limit() in the database (orbyt-update-10.sql).
const RR_LIMIT=10;
const rrKey=()=>"orbyt-rr-hidden-"+S.uid;
function rrHidden(){try{return localStorage.getItem(rrKey())==="1"}catch(_){return false}}
function rrSetHidden(on){try{on?localStorage.setItem(rrKey(),"1"):localStorage.removeItem(rrKey())}catch(_){}}
const rrFor=vid=>(D.review_requests||[]).filter(q=>q.vendor_id===vid);
const rrRow=i=>`<div class="grid rrrow"><label class="field"><span>Agent name</span><input type="text" id="rr-name-${i}" name="rrname" autocomplete="off"></label>
  <label class="field"><span>Agent email</span><input type="email" id="rr-email-${i}" name="rremail" autocomplete="off"></label></div>`;
function rrForm(left,first){const n=Math.min(3,left);
  return `<form class="form inner" data-form="rrsend" novalidate data-left="${left}">
    <div class="rrrows">${Array.from({length:n},(_,i)=>rrRow(i)).join("")}</div>
    ${left>n?`<div><button class="linkbtn" type="button" data-act="rradd">Add another agent</button> <span class="small">You can invite ${left} more.</span></div>`:""}
    <label class="field"><span>A personal note (optional)</span><textarea id="rr-note" name="note" rows="3" maxlength="600" placeholder="Thanks again for having us on the Del Mar listing. A quick review would mean a lot."></textarea></label>
    <p class="small" style="margin:0">Please don't offer anything in exchange for a review. I check each one before it's posted, and honest reviews are welcome, including critical ones.</p>
    <p class="small warntext rrerr" role="alert" style="margin:0" hidden></p>
    <div class="actions"><button class="btn" type="submit">Send review requests</button>${first?`<button class="btn ghost" type="button" data-act="rrhide">Not now</button>`:""}</div></form>`}
function reviewInviteCard(v){
  if(!v||v.approved===false||!v.userId||!Array.isArray(D.review_requests))return"";
  const sent=rrFor(v.id),left=Math.max(0,RR_LIMIT-sent.length),done=sent.filter(q=>q.completed_at).length;
  if(!sent.length&&rrHidden())return `<section class="section"><div class="sechead" style="margin:0"><div><h2>Reviews from past clients</h2>
      <span class="small">Invite up to ${RR_LIMIT} agents you've worked with to review you.</span></div><button class="btn ghost sm" data-act="rrshow">Invite agents</button></div></section>`;
  const status=q=>q.completed_at?`<span class="pill set">Reviewed</span>`:q.reminded_at?`<span class="pill">Reminder sent</span>`:`<span class="pill">Waiting</span>`;
  const list=sent.length?`<div class="tablewrap"><table><thead><tr><th>Agent</th><th>Invited</th><th>Status</th></tr></thead><tbody>${sent.map(q=>`<tr>
      <td><span class="strong">${esc(q.agent_name)}</span><div class="small">${esc(q.agent_email)}</div></td><td class="small">${esc(fmtStamp(q.created_at))}</td><td>${status(q)}</td></tr>`).join("")}</tbody></table></div>`:"";
  if(!sent.length)return `<section class="section rrcard"><div class="sechead" style="margin:0"><h2>Get your first reviews</h2></div>
    <p>Agents look at reviews before they book someone new. Invite up to ${RR_LIMIT} agents you've worked with, and I'll email each one a private link to review you. They don't need an account, and it takes about two minutes.</p>
    <p class="small" style="margin:0">Their reviews show on your profile as past client reviews once I've checked them. Anyone who hasn't replied gets one reminder after 5 days.</p>
    ${rrForm(left,true)}</section>`;
  return `<section class="section rrcard"><div class="sechead" style="margin:0"><div><h2>Reviews from past clients</h2>
      <span class="small">${sent.length} invited · ${done} reviewed. Reviews show on your profile once I've checked them.</span></div></div>
    ${list}${left?`<details class="insmore"${S.rrMore?" open":""}><summary class="small">Invite more agents (${left} left)</summary>${rrForm(left)}</details>`:`<p class="small" style="margin:8px 0 0">You've invited all ${RR_LIMIT} agents. Reviews from jobs booked through Orbyt add up from here.</p>`}</section>`;
}
document.addEventListener("click",e=>{const t=e.target.closest("[data-act]");if(!t)return;const a=t.dataset.act;
  if(a==="rrhide"){rrSetHidden(true);render()}
  else if(a==="rrshow"){rrSetHidden(false);render();$("#rr-name-0")?.focus()}
  else if(a==="rradd"){const f=t.closest("form"),box=f&&f.querySelector(".rrrows");if(!box)return;const n=box.querySelectorAll(".rrrow").length,left=Number(f.dataset.left||0);
    if(n>=left)return;box.insertAdjacentHTML("beforeend",rrRow(n));box.querySelector(`#rr-name-${n}`)?.focus();if(n+1>=left)t.parentElement.hidden=true}},true);
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="rrsend"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const er=f.querySelector(".rrerr"),show=m=>{if(er){er.textContent=m;er.hidden=!m}};
  const names=[...f.querySelectorAll('input[name="rrname"]')].map(x=>x.value.trim()),mails=[...f.querySelectorAll('input[name="rremail"]')].map(x=>x.value.trim().toLowerCase());
  const inv=[],seen=new Set();
  for(let i=0;i<names.length;i++){const n=names[i],m=mails[i];if(!n&&!m)continue;
    if(!n)return show(`Add a name for ${m}.`);if(!okEmail(m))return show(`Check the email for ${n}.`);
    if(seen.has(m))return show(`${m} is listed twice.`);seen.add(m);inv.push({name:n,email:m})}
  if(!inv.length)return show("Add at least one agent's name and email.");show("");
  const note=String(new FormData(f).get("note")||"").trim();
  guard(async()=>{fail((await sb.rpc("send_review_requests",{p_invites:inv,p_note:note||null})).error,"review requests");S.rrMore=false;await S.db.reload()},
    `Sent to ${inv.length} ${inv.length===1?"agent":"agents"}. Their reviews show up once I've checked them.`)},true);
document.addEventListener("toggle",e=>{const d=e.target;if(d.matches&&d.matches(".rrcard details"))S.rrMore=d.open},true);

// for Ashleigh, on the vendor's card
function businessLine(v){const bits=[v.legalName?"Legal name: "+v.legalName:"",v.dba?"DBA "+v.dba:"",v.businessType,v.signerTitle?`${v.contactName||"Signer"}, ${v.signerTitle}`:""].filter(Boolean);
  if(!bits.length&&!v.marketingOptOut)return"";
  return `<p class="small" style="margin:6px 0 0">${esc(bits.join(" · "))}${v.marketingOptOut?`${bits.length?" · ":""}Opted out of Orbyt updates`:""}</p>`}
function reviewReqLine(v){if(!Array.isArray(D.review_requests))return"";const q=rrFor(v.id);if(!q.length)return"";
  return `<p class="small" style="margin:6px 0 0">Review requests: ${q.length} sent, ${q.filter(x=>x.completed_at).length} reviewed (${esc(q.map(x=>x.agent_name+(x.completed_at?", reviewed":"")).join("; "))})</p>`}
// a label on reviews from past clients, so they're never mistaken for jobs booked through Orbyt
const revSource=r=>r&&r.source==="past_client"?` <span class="pill">Past client</span>`:"";
const revWho=r=>r&&r.source==="past_client"?[r.agent||"Agent",r.brokerage].filter(Boolean).join(", ")+(r.workWhen?` · work in ${r.workWhen}`:""):(r&&r.agent)||"Agent";

/* ---------- the review page behind a private link (no login) ---------- */
const reviewCard=(eyebrow,title,body)=>`<section class="auth one"><div class="authcard"><div class="eyebrow">${eyebrow}</div><h1>${title}</h1>${body}</div></section>`;
// a private reference for a vendor's application (no login)
async function renderRefPage(token){
  $("#who").innerHTML="";
  const{data,error}=await sb.rpc("vendor_reference_get",{p_token:token});S.refData=data||{};
  if(error||!data){$("#app").innerHTML=reviewCard("Reference","This reference link isn't active",`<p>If you were asked for a reference, reply to the email and I'll send a new link.</p><p class="small">Ashleigh at Orbyt</p>`);return}
  if(data.done){$("#app").innerHTML=reviewCard("Reference","Thanks, your reference is in",refThanks(token,data));return}
  const pre=new URLSearchParams(location.search).get("again");
  const vn=esc(data.vendor),who=data.contact&&String(data.contact).trim().toLowerCase()!==String(data.vendor).trim().toLowerCase()?esc(data.contact)+" at "+vn:vn;
  $("#app").innerHTML=reviewCard("Reference",`A quick reference for ${vn}`,`
    <p class="small" style="margin:0">${who} listed you as a reference for joining Orbyt. Three quick questions, about a minute. Your answers stay private and are only used to review their application.</p>
    <form class="authform" data-form="refsubmit" data-token="${esc(token)}" novalidate>
      <fieldset class="field" style="border:0;padding:0;margin:0"><legend class="legend">Would you hire them again?</legend><div class="checks">
        ${[["yes","Yes"],["probably","Probably"],["no","No"]].map(([v,l])=>`<label><input type="radio" id="rf-again-${v}" name="again" value="${v}" ${pre===v?"checked":""}> ${l}</label>`).join("")}</div></fieldset>
      <label class="field"><span>How have you worked with them, and on what kind of jobs? (optional)</span><textarea id="rf-worked" name="worked" rows="4" maxlength="2000" placeholder="They staged two of my listings this year..."></textarea></label>
      <label class="field"><span>Anything else we should know, good or bad? (optional)</span><textarea id="rf-notes" name="notes" rows="3" maxlength="2000"></textarea></label>
      <label class="field"><span>Your name</span><input type="text" id="rf-name" name="name" value="${esc(data.name||"")}" autocomplete="name"></label>
      <p class="small warntext rferr" role="alert" style="margin:0" hidden></p>
      <button class="btn" type="submit">Send my reference</button></form>`);
}
const refThanks=(token,data)=>`<p>Thank you for helping. It makes a real difference for a small business.</p>
  ${token&&data&&!data.reviewed?refReviewForm(token,data):""}
  <div class="callout"><p style="margin:0"><span class="strong">A little about Orbyt:</span> agents request quotes from vetted local vendors for whatever a listing or a buyer's new home needs, all in one place. It's free for agents.</p>
  <div class="actions"><a class="btn" href="${esc(portalHome()+"join")}">Join Orbyt free</a></div></div><p class="small">Ashleigh at Orbyt</p>`;
document.addEventListener("submit",async e=>{const f=e.target.closest('form[data-form="refsubmit"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),g=k=>String(fd.get(k)||"").trim(),er=f.querySelector(".rferr"),show=m=>{er.textContent=m;er.hidden=!m};
  if(!g("again"))return show("Choose whether you'd hire them again.");
  const btn=f.querySelector('button[type="submit"]');btn.disabled=true;
  const{error}=await sb.rpc("vendor_reference_submit",{p_token:f.dataset.token,p_worked:g("worked"),p_again:g("again"),p_notes:g("notes")||null,p_name:g("name")||null});
  if(error){btn.disabled=false;return show(error.message||"That didn't go through. Try again.")}
  S.refData.done=true;$("#app").innerHTML=reviewCard("Reference","Thanks, your reference is in",refThanks(f.dataset.token,S.refData));window.scrollTo({top:0})},true);
// optional public review after a reference: separate from the private answers, and checked before it's posted
function refReviewForm(token,data){const vn=esc(data.vendor);
  const stars=[5,4,3,2,1].map(n=>`<input type="radio" id="rr-star-${n}" name="rating" value="${n}"><label for="rr-star-${n}" title="${n} ${n===1?"star":"stars"}"><span aria-hidden="true">★</span><span class="sr">${n} ${n===1?"star":"stars"}</span></label>`).join("");
  return `<div class="callout"><p style="margin:0"><span class="strong">Want to leave a public review for ${vn} too?</span> It shows on their Orbyt profile, and your rating helps other agents. Your private answers stay private. This is separate and optional.</p>
    <form class="authform" data-form="refreview" data-token="${esc(token)}" novalidate style="margin-top:10px">
      <fieldset class="field" style="border:0;padding:0;margin:0"><legend class="legend">Your rating</legend><div class="starpick">${stars}</div></fieldset>
      ${reviewTagsBlock("rr",0)}
      <label class="field"><span>Add a few words for other agents (optional if you picked above)</span><textarea id="rr-comment" name="comment" rows="4" maxlength="2000" placeholder="What did they do for you, and how did it go?"></textarea></label>
      <div class="grid"><label class="field"><span>Your name</span><input type="text" id="rr-name" name="name" value="${esc(data.name||"")}" autocomplete="name"></label>
        <label class="field"><span>Your brokerage</span><input type="text" id="rr-brokerage" name="brokerage" autocomplete="organization"></label></div>
      <label class="field"><span>About when was the work? (optional)</span><input type="text" id="rr-when" name="when" maxlength="40" placeholder="Spring 2026"></label>
      <p class="small" style="margin:0">I check every review before it's posted. Your name, brokerage and review show on their profile, never your email.</p>
      <p class="small warntext rrerr" role="alert" style="margin:0" hidden></p>
      <button class="btn" type="submit">Post my review</button></form></div>`}
document.addEventListener("submit",async e=>{const f=e.target.closest('form[data-form="refreview"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),g=k=>String(fd.get(k)||"").trim(),er=f.querySelector(".rrerr"),show=m=>{er.textContent=m;er.hidden=!m};
  if(!g("rating"))return show("Pick a star rating.");if(!g("comment")&&!revTags(fd).length)return show("Pick what stood out, or add a few words about the work.");if(!g("name"))return show("Add your name.");if(!g("brokerage"))return show("Add your brokerage.");
  const btn=f.querySelector('button[type="submit"]');btn.disabled=true;
  const{error}=await sb.rpc("vendor_reference_review",{p_token:f.dataset.token,p_rating:Number(g("rating")),p_comment:g("comment"),p_name:g("name"),p_brokerage:g("brokerage"),p_when:g("when")||null,p_tags:revTags(fd)});
  if(error){btn.disabled=false;return show(error.message||"That didn't go through. Try again.")}
  f.closest(".callout").innerHTML=`<p style="margin:0"><span class="strong">Thank you!</span> I'll post your review on their profile after a quick check.</p>`},true);
async function renderReviewPage(token){
  $("#who").innerHTML="";
  const{data,error}=await sb.rpc("review_request_get",{p_token:token});
  if(error||!data){$("#app").innerHTML=reviewCard("Review","This review link isn't active",`<p>If you were asked for a review, reply to the email and I'll send a new link.</p><p class="small">Ashleigh at Orbyt</p>`);return}
  if(data.done){$("#app").innerHTML=reviewCard("Review","Thanks, your review is in",`<p>I'll check it and add it to ${esc(data.vendor)}'s profile.</p><p class="small">Ashleigh at Orbyt</p>`);return}
  const svc=(data.services||[]).slice(0,3).join(", ");
  const stars=[5,4,3,2,1].map(n=>`<input type="radio" id="rv-star-${n}" name="rating" value="${n}"><label for="rv-star-${n}" title="${n} ${n===1?"star":"stars"}"><span aria-hidden="true">★</span><span class="sr">${n} ${n===1?"star":"stars"}</span></label>`).join("");
  $("#app").innerHTML=reviewCard("Review"+(svc?" · "+esc(svc):""),`How was working with ${esc(data.vendor)}?`,`
    <p class="small" style="margin:0">${esc(data.vendor)} asked for your review. It helps other San Diego agents find good people. No account needed.</p>
    <form class="authform" data-form="reviewsubmit" data-token="${esc(token)}" novalidate>
      <fieldset class="field" style="border:0;padding:0;margin:0"><legend class="legend">Your rating</legend><div class="starpick">${stars}</div></fieldset>
      ${reviewTagsBlock("rvp",0)}
      ${aspectFields("rvp")}
      <label class="field"><span>Add a few words for other agents (optional if you picked above)</span><textarea id="rv-comment" name="comment" rows="5" maxlength="2000" placeholder="What did they do, and how did it go? Quality, communication, timing, anything another agent should know."></textarea></label>
      <div class="grid"><label class="field"><span>Your name</span><input type="text" id="rv-name" name="name" value="${esc(data.agent_name||"")}" autocomplete="name"></label>
        <label class="field"><span>Your brokerage</span><input type="text" id="rv-brokerage" name="brokerage" autocomplete="organization"></label></div>
      <label class="field"><span>About when was the job? (optional)</span><input type="text" id="rv-when" name="when" maxlength="40" placeholder="Spring 2026"></label>
      <p class="small" style="margin:0">I check every review before it's posted. Your name, brokerage and review show on their Orbyt profile, never your email. Read the <a href="${esc(new URL("privacy.html",portalHome()).href)}" target="_blank" rel="noopener">Privacy Policy</a>.</p>
      <p class="small warntext rverr" role="alert" style="margin:0" hidden></p>
      <button class="btn" type="submit">Send my review</button></form>`);
}
document.addEventListener("submit",async e=>{const f=e.target.closest('form[data-form="reviewsubmit"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),g=k=>String(fd.get(k)||"").trim(),er=f.querySelector(".rverr"),show=m=>{if(er){er.textContent=m;er.hidden=!m;if(m)er.scrollIntoView({block:"nearest"})}};
  const rating=Number(fd.get("rating")||0),sc=aspectScores(fd);
  const bad=!rating?"Pick a star rating.":!sc.ok?"Rate each of the four areas, and say whether you'd hire them again.":!g("comment")&&!revTags(fd).length?"Pick what stood out, or add a few words about the work.":!g("name")?"Add your name.":!g("brokerage")?"Add your brokerage.":"";
  if(bad)return show(bad);show("");
  const btn=f.querySelector('button[type="submit"]');if(btn)btn.disabled=true;
  const{error}=await sb.rpc("review_request_submit",{p_token:f.dataset.token,p_rating:rating,p_comment:g("comment"),p_name:g("name"),p_brokerage:g("brokerage"),p_when:g("when")||null,p_scores:sc.scores,p_again:sc.again,p_tags:revTags(fd)});
  if(btn)btn.disabled=false;
  if(error){console.error(error);return show(/already been sent|isn't active|Pick|Add /.test(error.message||"")?String(error.message).replace(/^.*?ERROR:\s*/,""):"That didn't send. Check your connection and try again.")}
  $("#app").innerHTML=reviewCard("Review","Thank you!",`<p>Your review is in. I'll check it and add it to the profile, usually within a day.</p><p class="small">Ashleigh at Orbyt</p>`);window.scrollTo({top:0})},true);

/* ---------- removing a service from a project: one database call, so agents can close open requests too ---------- */
async function removeService(p,c){
  const{error}=await sb.rpc("remove_project_service",{p_project:p.id,p_category:c});
  // before update 11 is run, Ashleigh can still do it the old way
  if(error&&kind()==="orbyt"&&/function|schema cache/i.test(error.message||"")){
    for(const b of bidsFor(p.id,c))if(["requested","submitted","changes"].includes(b.status))fail((await sb.from("bids").update({status:"passed"}).eq("id",b.id)).error,"bid");
    fail((await sb.from("projects").update({categories:(p.categories||[]).filter(x=>x!==c)}).eq("id",p.id)).error,"project")}
  else fail(error,"remove service");
  await S.db.reload();
}


/* ---------- portfolio, referrals, and folding the dashboard so jobs come first ---------- */
const igHandle=x=>{let s=String(x||"").trim();if(!s)return"";const m=s.match(/instagram\.com\/([A-Za-z0-9._]+)/i);if(m)s=m[1];return s.replace(/^@+/,"").replace(/[^A-Za-z0-9._]/g,"").slice(0,30)};
const igUrl=x=>{const h=igHandle(x);return h?"https://www.instagram.com/"+h+"/":""};
function referredByName(uid){const p=(D.profiles||[]).find(x=>x.id===uid);if(!p||!p.referred_by)return"";const r=(D.profiles||[]).find(x=>x.id===p.referred_by);
  if(!r)return"";if(r.role==="vendor"){const v=(D.vendors||[]).find(x=>x.user_id===r.id);if(v)return v.name+(r.full_name?" ("+r.full_name+")":"")}return r.full_name||r.email}
// fold state: per viewer, remembered in this browser when possible
function foldOpen(key,dflt){S.folds=S.folds||{};if(key in S.folds)return S.folds[key];try{const x=localStorage.getItem("orbyt-fold-"+S.uid+"-"+key);if(x!==null)return(S.folds[key]=x==="1")}catch(_){}return!!dflt}
document.addEventListener("toggle",e=>{const d=e.target;if(!d.matches||!d.matches("details.fold[data-fold]"))return;S.folds=S.folds||{};S.folds[d.dataset.fold]=d.open;
  try{localStorage.setItem("orbyt-fold-"+S.uid+"-"+d.dataset.fold,d.open?"1":"0")}catch(_){}},true);
const fold=(key,title,pill,hint,body,dflt)=>body?`<details class="fold" data-fold="${key}" ${foldOpen(key,dflt)?"open":""}><summary><span class="foldtitle">${title}</span>${pill||""}${hint?`<span class="small foldhint">${hint}</span>`:""}</summary><div class="foldbody">${body}</div></details>`:"";
const psec=(id,n,title,sub,right,body)=>`<section class="psec" data-fold="${id}"><div class="psechead"><div><div class="eyebrow">${n}</div><h2>${title}</h2>${sub?`<p class="small">${sub}</p>`:""}</div>${right?`<div>${right}</div>`:""}</div><div class="psecbody">${body}</div></section>`;
function vendorFolds(v,mine){
  if(!v||kind()!=="vendor")return"";
  const ok=v.approved!==false,out=[];let n=0;const num=()=>String(++n);
  // 1 profile
  const prof=[];
  if(ok){const st=insState(v),[pl,pc]=INS_PILL[st.state];
    prof.push(fold("ins","Insurance",`<span class="pill ${pc}">${pl}</span>`,st.state==="needed"&&st.g==="high"?"Needed before your first introduction":st.state==="needed"&&st.due?"Due "+fmtDate(st.due):"",insuranceCard(v),false))}
  if(ok){const sd=(v.serviceDetails||[]).length,need=vsv(v).filter(c=>taxSvcs("vendor",c).length&&!(v.serviceDetails||[]).some(x=>taxCatOf(x)===c)).length;
    prof.push(fold("svcs","Your services",sd?`<span class="pill ${need?"late":"set"}">${sd} picked</span>`:'<span class="pill late">Pick yours</span>',need?"Pick the services you offer, so I can match you to the right jobs":"What you offer in each kind of work",svcEditCard(v,"vendor"),!sd))}
  const c=[v.web,v.instagram,v.portfolioUrl,v.portfolioPdf,v.overviewPdf].filter(Boolean).length;
  prof.push(fold("port","Business overview and portfolio",c?`<span class="pill set">${c} added</span>`:`<span class="pill late">Add your work</span>`,"Business overview, website, Instagram and your work",portfolioCard(v),false));
  const pr=vPricing(v),hasP=statedTier(v)||priceItems(v).length||pr.minimum;
  prof.push(fold("price","Typical pricing",hasP?'<span class="pill set">Added</span>':'<span class="pill">Not added yet</span>',"Helps me match you to the right homes",vendorPricingCard(v),S.openForm==="pricing"));
  {const todo=(prof.join("").match(/pill (late|needed)/g)||[]).length;
    out.push(vbox("profile","Your profile","Your services and portfolio are what agents see when I introduce you. Pricing and insurance stay with Orbyt.",todo?`<span class="pill late">${todo} to add</span>`:'<span class="pill set">Complete</span>',`<div class="folds">${prof.join("")}</div>`))}
  // 2 performance and reviews
  const rv=[];
  if(ok)rv.push(fold("myrev","Your reviews",myReviewsPill(v),"Read them, and copy them for your marketing",myReviewsCard(v),false));
  if(ok&&typeof reviewInviteCard==="function"){const sent=typeof rrFor==="function"?rrFor(v.id):[];
    rv.push(fold("rr","Invite past clients to review you",sent.length?`<span class="pill">${sent.length} invited</span>`:"","Agents you've worked with before Orbyt",reviewInviteCard(v),!!S.rrMore))}
  {const lc=typeof lostCard==="function"?lostCard(v):"";if(lc){const k=S.bids.filter(b=>b.vendorId===v.id&&b.lostReason).length;
    rv.push(fold("lost","Why quotes didn't win",`<span class="pill">${k}</span>`,"What agents told you",lc,false))}}
  const stats=vendorStats(v,mine||[]);
  if(stats||rv.length)out.push(vbox("results","Performance and reviews","How agents rate you and how your bids are doing.",rating(v.id)?`<span class="pill">★ ${rating(v.id).avg.toFixed(1)}</span>`:"",stats+(rv.length?`<div class="folds">${rv.join("")}</div>`:"")));
  // the team: people who help with quotes and jobs (owner only)
  if(!S.teamMember&&typeof teamCard==="function"){const n=(S.team||[]).filter(m=>!m.owner).length;out.push(vbox("team","Your team","Invite the people who help with quotes or run your jobs.",n?`<span class="pill">${n} ${n===1?"person":"people"}</span>`:"",teamCard()))}
  // fees owed, one row per booked job
  if(ok&&typeof vendorFeesCard==="function"){const fc=vendorFeesCard(v);if(fc)out.push(vbox("fees","Orbyt fees","What you owe Orbyt, job by job.",fc.pill,fc.body))}
  // 3 special offer
  if(ok){const on=featuredNow(v),req=v.promoRequestedAt&&(!on||v.promoRequestedAt>(v.featuredUntil||""));
    out.push(vbox("promo","Special offer","Share a deal with Orbyt clients, $20 for up to 30 days.",on?`<span class="pill featured">Live until ${esc(fmtDate(v.featuredUntil)||"")}</span>`:req?'<span class="pill comparing">Requested</span>':"",promoCard(v)))}
  // 4 spread the word
  out.push(vbox("refer","Spread the word","A ready-made message with your own sign-up link.",refCountPill(),referralCard("vendor")));
  return `<div class="vboxes">${out.join("")}</div>`}
function agentFolds(){if(kind()!=="agent"||!S.canWrite)return"";
  return psec("refer","","Spread the word","A ready-made message with your own sign-up link.",refCountPill(),referralCard("agent"))}
// portfolio card
function portfolioCard(v){
  const pdf=v.portfolioPdf?blobHref(v.portfolioPdf):"";
  const ov=v.overviewPdf?ovUrl(v.overviewPdf):"";
  return `<form class="form inner" data-form="portfolio" novalidate><p class="small" style="margin:0">Agents see these on your profile when I introduce you. Add whatever shows your work best.</p>
    <div class="callout" style="margin:0"><label class="field" style="margin:0"><span>${v.overviewPdf?"Replace your business overview PDF":"Business overview PDF"}</span><input type="file" id="pt-ov" name="overview" accept="application/pdf"></label>
      <p class="small" style="margin:0">One PDF about your business: your services, packages, pricing if you like to share it, and what sets you apart. Agents see it on your profile and next to your quotes, and their clients can open it from the quotes page their agent sends them.</p>
      ${v.overviewPdf?`<p class="small" style="margin:0">On file: <a href="${esc(ov)}" target="_blank" rel="noopener">${esc(v.overviewPdfName||"Business overview")}</a> · <button class="linkbtn" type="button" data-act="ovpdfdel">Remove</button></p>`:""}</div>
    <div class="grid"><label class="field"><span>Website</span><input type="text" id="pt-web" name="web" value="${esc(v.web||"")}" placeholder="yourbusiness.com"></label>
      <label class="field"><span>Instagram</span><input type="text" id="pt-ig" name="instagram" value="${esc(v.instagram?"@"+v.instagram:"")}" placeholder="@yourbusiness"></label>
      <label class="field"><span>Portfolio link</span><input type="text" id="pt-port" name="portfolio" value="${esc(v.portfolioUrl||"")}" placeholder="Google Drive, Houzz, Dropbox or anywhere"></label>
      <label class="field"><span>${v.portfolioPdf?"Replace your portfolio PDF":"Portfolio PDF"}</span><input type="file" id="pt-pdf" name="pdf" accept="application/pdf"></label></div>
    ${v.portfolioPdf?`<p class="small" style="margin:0">On file: <a href="${esc(pdf)}" target="_blank" rel="noopener">${esc(v.portfolioPdfName||"Portfolio PDF")}</a> · <button class="linkbtn" type="button" data-act="ptpdfdel">Remove</button></p>`:""}
    <p class="small warntext pterr" role="alert" style="margin:0" hidden></p>
    <div class="actions"><button class="btn sm" type="submit">Save portfolio</button></div></form>`}
// business overview PDF: public link (clients on the quotes page aren't signed in)
const ovUrl=path=>path?SB_URL+"/storage/v1/object/public/vendor-public/"+String(path).split("/").map(encodeURIComponent).join("/"):"";
function ovLink(vid,label){const v=typeof vid==="string"?vendorById(vid):vid;if(!v||!v.overviewPdf)return"";
  return `<a href="${esc(ovUrl(v.overviewPdf))}" target="_blank" rel="noopener">${esc(label||"About "+v.name+" (PDF)")}</a>`}
const normUrl=x=>{const s=String(x||"").trim();return!s?"":/^https?:\/\//i.test(s)?s:"https://"+s};
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="portfolio"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const v=vendorById(myVendorId());if(!v)return;const fd=new FormData(f),file=fd.get("pdf"),ovf=fd.get("overview"),el=f.querySelector(".pterr");
  for(const x of [ovf,file])if(x&&x.size&&(x.type!=="application/pdf"||x.size>25e6)){if(el){el.textContent=x.type!=="application/pdf"?"Choose a PDF file.":"That PDF is over 25 MB. Try a smaller version.";el.hidden=false}return}
  guard(async()=>{const row={website:String(fd.get("web")||"").trim()||null,instagram:igHandle(fd.get("instagram"))||null,portfolio_url:normUrl(fd.get("portfolio"))||null};
    if(file&&file.size){const old=v.portfolioPdfPath;const path=await putFile("vendor-photos",v.id,file);Object.assign(row,{portfolio_pdf:path,portfolio_pdf_name:file.name.slice(0,120)});
      if(old)try{await sb.storage.from("vendor-photos").remove([old])}catch(_){}}
    if(ovf&&ovf.size){const old=v.overviewPdf;const path=await putFile("vendor-public",v.id,ovf);Object.assign(row,{overview_pdf:path,overview_pdf_name:ovf.name.slice(0,120)});
      if(old)try{await sb.storage.from("vendor-public").remove([old])}catch(_){}}
    fail((await sb.from("vendors").update(row).eq("id",v.id)).error,"portfolio");await S.db.reload()},"Portfolio saved. Agents see it on your profile.")},true);
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="ovpdfdel"]');if(!t)return;const v=vendorById(myVendorId());if(!v||!v.overviewPdf)return;
  guard(async()=>{try{await sb.storage.from("vendor-public").remove([v.overviewPdf])}catch(_){}
    fail((await sb.from("vendors").update({overview_pdf:null,overview_pdf_name:null}).eq("id",v.id)).error,"overview");await S.db.reload()},"Removed.")});
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="ptpdfdel"]');if(!t)return;const v=vendorById(myVendorId());if(!v||!v.portfolioPdfPath)return;
  guard(async()=>{try{await sb.storage.from("vendor-photos").remove([v.portfolioPdfPath])}catch(_){}
    fail((await sb.from("vendors").update({portfolio_pdf:null,portfolio_pdf_name:null}).eq("id",v.id)).error,"portfolio");await S.db.reload()},"Removed.")});
// referral card: a ready-made message with the person's own sign-up link
const refCode=()=>String(S.uid||"").slice(0,8);
const refLink=who=>new URL("join/"+who,portalHome()).href+"?ref="+refCode();
function refCountPill(){if(S.refCount==null&&!S.refCountLoading&&sb){S.refCountLoading=true;sb.rpc("my_referral_count").then(({data})=>{S.refCount=data||0;schedule()},()=>{S.refCount=0})}
  return S.refCount?`<span class="pill set">${S.refCount} joined</span>`:""}
function refMessage(me,who){const link=refLink(who);
  if(who==="partner"){
    if(me==="partner")return `Hi! I've joined Orbyt as a closing partner. It's a new San Diego network that connects real estate agents with trusted local pros, and closing partners can list for $20 a month${offerOpen()?" (free for 90 days if they sign up by December 31)":""}. I thought you'd be a great fit. Here's the link: ${link}`;
    if(me==="vendor")return `Hi! I'm part of Orbyt, a new San Diego network that connects real estate agents with trusted local pros. It now includes lenders, title, escrow and insurance, and I thought of you. Closing partners can list for $20 a month${offerOpen()?", free for 90 days if they sign up by December 31":""}. Here's the link: ${link}`;
    return `Hi! I've joined Orbyt, a new San Diego network that connects agents with trusted local pros, and it now includes lenders, title, escrow and insurance. I thought of you. Closing partners get a listing in the directory agents use, ${offerOpen()?"and it's free for 90 days if they sign up by December 31":"for $20 a month"}. Here's the link: ${link}`}
  if(me==="partner"&&who==="agent")return `Hi! I've joined Orbyt, a new San Diego service that lines up trusted local pros for agents' listings and buyers, from painters and cleaners to stagers and handymen, with a directory of lenders, title, escrow and insurance too. You send one request, Ashleigh introduces vendors who fit, and it's free for agents. Here's the link if you want to take a look: ${link}`;
  if(me==="partner"&&who==="vendor")return `Hi! I've joined Orbyt, a new San Diego network that introduces local vendors to real estate agents. Ashleigh is looking for good people in every trade, so I thought of you. There's no cost to join, and you only pay when an introduction turns into a paid job. Here's the link: ${link}`;
  if(me==="vendor"&&who==="vendor")return `Hi! I just joined Orbyt, a new San Diego network that introduces local vendors to real estate agents getting homes ready to list. It's just getting started and Ashleigh is looking for good people in every trade, so I thought of you. There's no cost to join, and you only pay when an introduction turns into a paid job. Here's the link: ${link}`;
  if(me==="vendor")return `Hi! I've joined Orbyt, a new San Diego service that helps agents line up local vendors for their listings and their buyers. It covers the usual painters, cleaners and stagers, plus the ones you might not have on speed dial, like window treatments, pool service, pest control, lenders, title and more. You send one request, Ashleigh introduces vetted vendors who fit, and you review their quotes in one place. It's free for agents. If you have a listing coming up, it might save you a few calls: ${link}`;
  if(who==="vendor")return `Hi! I've joined Orbyt, a new San Diego network that connects agents with local vendors for listing prep, and I thought of you. Vendors join with references from agents they've worked with, so I'm happy to be one of yours. There's no cost to join, and you only pay when an introduction turns into a paid job. Here's the link: ${link}`;
  return `Hi! I just joined Orbyt, a new San Diego service that lines up local vendors for listings and buyers. It covers the usual painters, cleaners and stagers, plus the ones you might not have on speed dial, like window treatments, pool service, pest control, lenders, title and more. You send one request with what the home needs, Ashleigh introduces vendors who fit, and you review their quotes in one place. It's free for agents, and it's just getting started, so it felt like a good time to get in early. Here's the link if you want to take a look: ${link}`}
function referralCard(me){const who=S.refWho||(me==="partner"?"partner":me==="vendor"?"vendor":"agent"),msg=refMessage(me,who),subj=who==="partner"?"List your business with Orbyt":who==="vendor"?"An easier way to get listing work":"An easier way to line up vendors for your listings";
  return `<div class="refcard"><p class="small" style="margin:0">Know someone who'd be a good fit? Send them this. It includes your own sign-up link, so I'll know they came from you.</p>
    <div class="seg" role="group" aria-label="Who are you inviting?"><button type="button" class="segbtn ${who==="agent"?"on":""}" data-act="refwho" data-v="agent" aria-pressed="${who==="agent"}">An agent</button><button type="button" class="segbtn ${who==="vendor"?"on":""}" data-act="refwho" data-v="vendor" aria-pressed="${who==="vendor"}">A vendor</button><button type="button" class="segbtn ${who==="partner"?"on":""}" data-act="refwho" data-v="partner" aria-pressed="${who==="partner"}">A closing partner</button></div>
    <textarea class="insemail refmsg" id="ref-msg" rows="4" aria-label="Message to send">${esc(msg)}</textarea>
    <div class="actions"><button class="btn ghost sm" type="button" data-act="refcopy">Copy message</button><a class="btn ghost sm" href="mailto:?subject=${encodeURIComponent(subj)}&body=${encodeURIComponent(msg)}">Email it</a><a class="btn ghost sm" href="sms:?&body=${encodeURIComponent(msg)}">Text it</a></div></div>`}
document.addEventListener("click",async e=>{const t=e.target.closest('[data-act="refwho"],[data-act="refcopy"]');if(!t)return;
  if(t.dataset.act==="refwho"){S.refWho=t.dataset.v;render();return}
  const ta=$("#ref-msg");if(!ta)return;try{await navigator.clipboard.writeText(ta.value);toast("Copied. Paste it into a text or email.")}catch(_){ta.select();toast("Selected. Copy it with your keyboard.")}});

// list price only applies to listings
document.addEventListener("change",e=>{if(e.target.id!=="np-ctype")return;const f=e.target.form,w=f&&f.querySelector(".np-lp");if(w)w.hidden=e.target.value==="Buyer"});

/* ---------- vendors: their reviews, to read and reuse in their own marketing ---------- */
const myReviews=v=>S.reviews.filter(r=>r.vendorId===v.id&&r.approved).sort((a,b)=>String(b.createdAt).localeCompare(String(a.createdAt)));
const shortName=n=>{const w=String(n||"").trim().split(/\s+/).filter(Boolean);return!w.length?"An agent":w.length===1?w[0]:w[0]+" "+w[w.length-1].charAt(0)+"."};
function revBrokerage(r){if(r.brokerage)return r.brokerage;const p=r.projectId?projById(r.projectId):null;return p&&p.brokerage||""}
function revService(r){const b=r.bidId?S.bids.find(x=>x.id===r.bidId):null;return b?b.category:""}
const revQuote=r=>`"${String(r.comment||"").trim()}" (${[shortName(r.agent),revBrokerage(r)].filter(Boolean).join(", ")})`;
function myReviewsCard(v){const rs=myReviews(v);
  if(!rs.length)return `<p class="small" style="margin:0">No reviews yet. After a job, the agent gets asked to rate your work, and every review I approve shows up here. You can also ask agents you've worked with before for a review in "Reviews from past clients."</p>`;
  return aspectSummary(v.id)+`<p class="small" style="margin:0 0 4px">Every review agents see on your Orbyt profile. Feel free to share them on your website or social. "Copy" gives you the words with the agent's first name, last initial and brokerage.</p>
    <div class="myrevs">${rs.map(r=>{const when=r.source==="past_client"&&r.workWhen?"Work in "+r.workWhen:fmtDate(String(r.createdAt||"").slice(0,10));
      return `<blockquote class="myrev"><div class="row"><span class="rating"><b>${"★".repeat(r.rating)}</b><span class="small">${"★".repeat(5-r.rating)}</span></span>${typeof revSource==="function"?revSource(r):""}</div>
        ${r.comment?`<p style="margin:6px 0">${esc(r.comment)}</p>`:`<p class="small" style="margin:6px 0">Stars only, no comment.</p>`}${revAspectLine(r)}
        <div class="small">${esc([r.agent||"Agent",revBrokerage(r)].filter(Boolean).join(", "))}${revService(r)?" · "+esc(revService(r)):""}${when?" · "+esc(when):""}</div>
        ${r.comment?`<button class="linkbtn" type="button" data-act="copyrev" data-id="${esc(r.id)}">Copy</button>`:""}</blockquote>`}).join("")}</div>`}
function myReviewsPill(v){const rt=rating(v.id);return rt?`<span class="pill set">★ ${rt.avg.toFixed(1)} · ${rt.n} ${rt.n===1?"review":"reviews"}</span>`:`<span class="pill">None yet</span>`}
document.addEventListener("click",async e=>{const t=e.target.closest('[data-act="copyrev"],[data-act="myrevs"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  if(t.dataset.act==="myrevs"){const d=document.querySelector('details.fold[data-fold="myrev"]');if(d){d.open=true;d.scrollIntoView({behavior:"smooth",block:"start"})}return}
  const r=S.reviews.find(x=>x.id===t.dataset.id);if(!r)return;const txt=revQuote(r);
  try{await navigator.clipboard.writeText(txt);toast("Review copied")}catch(_){window.prompt("Copy this review:",txt)}},true);

/* ---------- vendors: taking new work, or paused ---------- */
function availToggle(v){if(kind()!=="vendor"||!S.canWrite||v.approved===false||S.teamMember)return"";const on=v.available!==false;
  if(typeof isPartner==="function"&&isPartner(v))return `<div class="availtoggle"><span class="small strong">Show my listing?</span><div class="seg" role="group" aria-label="Show my listing">
    <button class="segbtn ${on?"on":""}" type="button" data-act="myavail" data-v="1" aria-pressed="${on}">Showing</button><button class="segbtn ${on?"":"on"}" type="button" data-act="myavail" data-v="0" aria-pressed="${!on}">Hidden</button></div>
    <span class="small">${on?"Agents can find you in the directory.":"Your listing is hidden from agents until you switch it back. Hiding doesn't cancel or pause billing."}</span></div>`;
  return `<div class="availtoggle"><span class="small strong">Taking new work?</span><div class="seg" role="group" aria-label="Taking new work">
    <button class="segbtn ${on?"on":""}" type="button" data-act="myavail" data-v="1" aria-pressed="${on}">Yes</button><button class="segbtn ${on?"":"on"}" type="button" data-act="myavail" data-v="0" aria-pressed="${!on}">Paused</button></div>
    <span class="small">${on?"I'll keep matching you to new jobs.":"I won't send new requests while you're paused. Jobs you already have stay as they are."}</span></div>`}
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="myavail"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  const v=vendorById(myVendorId());if(!v)return;const want=t.dataset.v==="1";if((v.available!==false)===want)return;
  guard(async()=>{fail((await sb.from("vendors").update({available:want}).eq("id",v.id)).error,"availability");if(typeof setupMark==="function")try{await setupMark("setup-avail")}catch(_){}await S.db.reload()},typeof isPartner==="function"&&isPartner(v)?(want?"Your listing is showing again.":"Your listing is hidden."):want?"You're taking new work again.":"Paused. No new requests until you switch back.")},true);

/* ---------- vendors: a special offer for Orbyt clients (internally: featured) ---------- */
function promoCard(v){const on=featuredNow(v),req=v.promoRequestedAt&&(!on||v.promoRequestedAt>(v.featuredUntil||""));
  const left=on&&v.featuredUntil?Math.round((new Date(v.featuredUntil+"T12:00:00")-new Date())/864e5):null;
  if(typeof billingOn==="function"&&billingOn()){
    const iso=d=>d.toISOString().slice(0,10),plus=(x,n)=>{const d=new Date(x+"T12:00:00");d.setDate(d.getDate()+n);return iso(d)},today=iso(new Date());
    const start=on&&v.featuredUntil?plus(v.featuredUntil,1):today,maxEnd=plus(start,29),renew=on&&left!==null&&left<=7;
    const status=on?`<p class="small" style="margin:0"><span class="strong">Your special offer is live until ${esc(fmtDate(v.featuredUntil))}.</span> Agents see it next to your quotes and on your profile, so they can pass the deal on to their clients.</p>
      <div class="actions" style="margin:8px 0 0;align-items:flex-end"><label class="field" style="margin:0"><span>End it sooner</span><input type="date" id="pr-stop" min="${today}" max="${esc(v.featuredUntil)}" value="${esc(v.featuredUntil)}"></label><button class="btn ghost sm" type="button" data-act="promostop">Update end date</button></div>`
      :`<p class="small" style="margin:0">Run a special offer for Orbyt clients for up to 30 days, for $20 by card. It goes live as soon as you pay. Agents see your offer next to your quotes and on your profile, so they can pass the deal on. It doesn't change how I match. That's always the best fit for each home.</p>`;
    const endField=!on||renew?`<label class="field"><span>${renew?"Renewal runs until":"Run it until"}</span><input type="date" id="pr-end" name="end" min="${start}" max="${maxEnd}" value="${maxEnd}"></label><p class="small" style="margin:-6px 0 0">${renew?`Starts ${esc(fmtDate(start))} when your current offer ends. `:""}Up to 30 days for $20.</p>`:"";
    return `<form class="form inner" data-form="promo" novalidate>${status}
    <label class="field"><span>Your offer for Orbyt agents and their clients</span><input type="text" id="pr-offer" name="offer" maxlength="90" value="${esc(v.promoOffer||"")}" placeholder="10% off move-in cleans booked through Orbyt"></label>
    <label class="field"><span>Details (optional)</span><textarea id="pr-details" name="details" rows="2" maxlength="400" placeholder="Good through December. Homes up to 3,000 sq ft.">${esc(v.promoDetails||"")}</textarea></label>${promoSvcField(v)}
    <p class="small" style="margin:0">A discount, a free add-on, faster scheduling, or whatever fits your service. Make it something you'll honor for anyone who books through Orbyt while it's live.</p>
    ${endField}<p class="small warntext prerr" role="alert" style="margin:0" hidden></p>
    <div class="actions">${on?(left!==null&&left<=7?`<button class="btn sm" type="submit" data-pay="1">Renew for 30 days, $20</button>`:"")+`<button class="btn ghost sm" type="submit">Save offer</button>`
      :`<button class="btn sm" type="submit" data-pay="1">Run my offer for $20</button><button class="btn ghost sm" type="submit">Save offer for later</button>`}</div></form>`}
  const status=on?`<p class="small" style="margin:0"><span class="strong">Your special offer is live until ${esc(fmtDate(v.featuredUntil))}.</span> Agents see it next to your quotes and on your profile, so they can pass the deal on to their clients.${req?" Your renewal request is in. I'll send a payment link.":""}</p>`
    :req?`<p class="small" style="margin:0"><span class="strong">Request sent.</span> I'll email you a $20 payment link. Your offer goes live for 30 days once it's paid. You can still change it below.</p>`
    :`<p class="small" style="margin:0">Run a special offer for Orbyt clients for 30 days, for $20. Agents see your offer next to your quotes and on your profile, so they can pass the deal on. It doesn't change how I match. That's always the best fit for each home.</p>`;
  return `<form class="form inner" data-form="promo" novalidate>${status}
    <label class="field"><span>Your offer for Orbyt agents and their clients</span><input type="text" id="pr-offer" name="offer" maxlength="90" value="${esc(v.promoOffer||"")}" placeholder="10% off move-in cleans booked through Orbyt"></label>
    <label class="field"><span>Details (optional)</span><textarea id="pr-details" name="details" rows="2" maxlength="400" placeholder="Good through December. Homes up to 3,000 sq ft.">${esc(v.promoDetails||"")}</textarea></label>${promoSvcField(v)}
    <p class="small" style="margin:0">A discount, a free add-on, faster scheduling, or whatever fits your service. Make it something you'll honor for anyone who books through Orbyt while it's live.</p>
    <p class="small warntext prerr" role="alert" style="margin:0" hidden></p>
    <div class="actions">${on?(left!==null&&left<=7&&!req?`<button class="btn sm" type="submit" data-req="1">Renew for 30 days</button>`:"")+`<button class="btn ghost sm" type="submit">Save offer</button>`
      :req?`<button class="btn sm" type="submit">Save offer</button>`:`<button class="btn sm" type="submit" data-req="1">Request my special offer</button><button class="btn ghost sm" type="submit">Save offer for later</button>`}</div></form>`}
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="promo"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const v=vendorById(myVendorId());if(!v)return;const fd=new FormData(f),offer=String(fd.get("offer")||"").trim(),details=String(fd.get("details")||"").trim();
  const wantPay=!!(e.submitter&&e.submitter.dataset.pay),el=f.querySelector(".prerr");
  if(wantPay){if(!offer){if(el){el.textContent="Add your offer first. It's what agents see next to your quotes.";el.hidden=false}f.querySelector("#pr-offer").focus();return}
    const btn=e.submitter;btn.disabled=true;btn.textContent="Opening Stripe...";
    const endEl=f.querySelector("#pr-end"),endV=endEl&&endEl.value;
    if(endEl&&endV&&(endV<endEl.min||endV>endEl.max)){btn.disabled=false;btn.textContent="Try again";if(el){el.textContent="Pick an end date within 30 days.";el.hidden=false}return}
    (async()=>{try{fail((await sb.from("vendors").update({promo_offer:offer,promo_details:details||null,promo_services:promoSvcPicked(f,v)}).eq("id",v.id)).error,"offer");await startCheckout("promo",endV?{promo_end:endV}:{})}
      catch(err){btn.disabled=false;btn.textContent="Try again";if(el){el.textContent=err.message||"That didn't work.";el.hidden=false}}})();return}
  const wantReq=!!(e.submitter&&e.submitter.dataset.req);
  if(wantReq&&!offer){if(el){el.textContent="Add your offer first. It's what agents see next to your quotes.";el.hidden=false}f.querySelector("#pr-offer").focus();return}
  if(f.querySelector('input[name="psvc"]')&&!f.querySelectorAll('input[name="psvc"]:checked').length){if(el){el.textContent="Pick at least one service for your offer.";el.hidden=false}return}
  const row={promo_offer:offer||null,promo_details:details||null,promo_services:promoSvcPicked(f,v)};if(wantReq)row.promo_requested_at=new Date().toISOString();
  S.promoOpen=true;
  guard(async()=>{fail((await sb.from("vendors").update(row).eq("id",v.id)).error,"offer");await S.db.reload()},wantReq?"Request sent. I'll email you a payment link.":"Offer saved.")},true);

/* ---------- why a quote didn't win: the agent says, the vendor learns ---------- */
const LOST_REASONS=[["price","Price"],["timing","Timing or availability"],["known","Went with someone we've used before"],["client","The client's choice"],["scope","Scope or approach"],["speed","Response time"],["other","Something else"]];
const LOST_FOR_VENDOR={price:"Another quote came in lower",timing:"The timing didn't work for this one",known:"They went with a vendor they've worked with before",client:"The client chose another vendor",scope:"Another quote was a better fit for the scope",speed:"Another vendor got back sooner",other:"They shared a note"};
const lostLabel=k=>(LOST_REASONS.find(x=>x[0]===k)||["",""])[1];
const lostForVendor=b=>(LOST_FOR_VENDOR[b.lostReason]||"")+(b.lostReason==="price"&&b.lostGap?`, ${b.lostGap} than yours`:"")+".";
// agent, right after picking: why not the others (optional)
function lostAsk(p,c,sel){if(!S.canWrite||!sel||!(D.bids||[]).some(x=>"lost_reason" in x))return"";
  const ask=bidsFor(p.id,c).filter(b=>b.status==="passed"&&b.amount!=null&&!b.lostReason&&b.vendorId);
  if(!ask.length||(S.lostSkip||[]).includes(p.id+"|"+c))return"";
  return `<div class="callout lostask"><h3>Why not the others? <span class="small">Optional</span></h3>
    <p class="small" style="margin:0">A quick reason helps these vendors price and plan. They'll see it with your first name. If it's price, they see roughly how much lower the booked quote was, never the amount or who it was.</p>
    ${ask.map(b=>`<form class="lostform" data-form="lost" data-id="${esc(b.id)}" novalidate><div class="lostrow"><div class="lostwho"><span class="strong">${esc(bidName(b))}</span> <span class="small">${money(b.amount)}</span></div>
      <select name="reason" id="lr-${esc(b.id)}" aria-label="Reason for ${esc(bidName(b))}"><option value="">Pick a reason</option>${LOST_REASONS.map(([k,l])=>`<option value="${k}">${esc(l)}</option>`).join("")}</select>
      <input type="text" name="note" id="ln-${esc(b.id)}" maxlength="500" placeholder="Anything to add? (optional)" aria-label="Note for ${esc(bidName(b))}">
      <button class="btn sm" type="submit">Send</button></div><p class="small warntext losterr" role="alert" style="margin:4px 0 0" hidden></p></form>`).join("")}
    <div class="actions" style="margin-top:6px"><button class="linkbtn" type="button" data-act="lostskip" data-key="${esc(p.id+"|"+c)}">Skip for now</button></div></div>`}
// one line on the bid row: what the agent shared
function lostTag(b){if(!b.lostReason)return"";const who=kind()==="vendor"?"":kind()==="orbyt"?"Why: ":"You shared: ";
  return `<div class="small losttag">${who}${esc(kind()==="vendor"?lostForVendor(b):lostLabel(b.lostReason)+(b.lostReason==="price"&&b.lostGap?` (booked quote ${b.lostGap})`:""))}${b.lostNote?` · “${esc(b.lostNote)}”`:""}</div>`}
// vendor: the feedback on one bid
function lostBox(b){if(!b.lostReason)return"";const p=projById(b.projectId);
  return `<div class="callout lostbox" style="margin-top:10px"><div class="eyebrow">Why ${esc(firstName(p?p.agent:"the agent"))} went another way</div><div class="strong">${esc(lostForVendor(b))}</div>${b.lostNote?`<p class="small" style="margin:4px 0 0">“${esc(b.lostNote)}”</p>`:""}</div>`}
// vendor: every reason so far, to spot a pattern
function lostCard(v){const bs=S.bids.filter(b=>b.vendorId===v.id&&b.lostReason).sort((a,b)=>String(b.lostAt).localeCompare(String(a.lostAt)));
  if(!bs.length)return"";const counts={};bs.forEach(b=>counts[b.lostReason]=(counts[b.lostReason]||0)+1);
  return `<p class="small" style="margin:0">When an agent goes another way, they can tell you why. Here's what they've said so far.</p>
    <div class="actions" style="margin:2px 0 6px">${Object.entries(counts).sort((a,b)=>b[1]-a[1]).map(([k,n])=>`<span class="pill">${esc(({price:"Price",timing:"Timing",known:"Went with someone they knew",client:"Client's choice",scope:"Scope",speed:"Response time",other:"Other"})[k]||k)} · ${n}</span>`).join("")}</div>
    <div class="lostlist">${bs.slice(0,12).map(b=>{const p=projById(b.projectId);return `<div class="lostitem"><div class="small">${esc(b.category)}${p?" · "+esc(p.address):""} · ${esc(fmtDate(String(b.lostAt||"").slice(0,10)))}</div><div>${esc(lostForVendor(b))}${b.lostNote?` <span class="small">“${esc(b.lostNote)}”</span>`:""}</div></div>`}).join("")}</div>`}
// Ashleigh: a vendor's pattern, on their card
function lostSummary(v){const bs=S.bids.filter(b=>b.vendorId===v.id&&b.lostReason);if(!bs.length)return"";const counts={};bs.forEach(b=>counts[b.lostReason]=(counts[b.lostReason]||0)+1);
  return `<div class="small" style="margin-top:6px">Why quotes weren't picked: ${Object.entries(counts).sort((a,b)=>b[1]-a[1]).map(([k,n])=>`${esc(lostLabel(k))} ${n}`).join(" · ")}</div>`}
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="lost"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),reason=String(fd.get("reason")||""),note=String(fd.get("note")||"").trim(),er=f.querySelector(".losterr");
  const bad=!reason?"Pick a reason, or skip this one.":reason==="other"&&!note?"Add a short note for Something else.":"";
  if(bad){if(er){er.textContent=bad;er.hidden=false}return}
  guard(async()=>{fail((await sb.from("bids").update({lost_reason:reason,lost_note:note||null}).eq("id",f.dataset.id)).error,"feedback");await S.db.reload()},"Sent. Thanks, that helps them.")},true);
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="lostskip"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  S.lostSkip=[...(S.lostSkip||[]),t.dataset.key];render()},true);
document.addEventListener("input",e=>{const f=e.target.closest('form[data-form="lost"]');if(!f)return;const er=f.querySelector(".losterr");if(er&&!er.hidden){er.hidden=true;er.textContent=""}});

// a vendor ends their live special offer sooner
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="promostop"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  const d=(document.getElementById("pr-stop")||{}).value;if(!d)return;
  guard(async()=>{fail((await sb.rpc("promo_set_end",{p_end:d})).error,"offer");await S.db.reload()},`Your offer now ends ${fmtDate(d)}.`)},true);

/* ---------- vendor sign-up, step 2: finish your profile (shown while waiting for approval) ---------- */
// agent references: up to 3 rows of name, email and phone, saved as one line each ("Name · email · phone")
const refRows=t=>String(t||"").split(/\n|;/).map(x=>x.trim()).filter(Boolean).map(l=>{const em=(l.match(/[^\s,·<>()]+@[^\s,·<>()]+\.[a-z]{2,}/i)||[""])[0],ph=(l.match(/\+?[\d(][\d\s().-]{6,}\d/)||[""])[0].trim();
  return{name:l.replace(em,"").replace(ph,"").replace(/[·,|<>()-]+/g," ").replace(/\s+/g," ").trim(),email:em,phone:ph}});
const refCount=t=>refRows(t).filter(r=>r.name&&/@/.test(r.email)).length;
function refFields(pre,text,label,hint){const rows=refRows(text);while(rows.length<3)rows.push({name:"",email:"",phone:""});
  return `<div class="field refrows" data-pre="${pre}"><span>${label}</span><small class="small">${hint}</small>
    ${rows.map((r,i)=>`<div class="grid refrow"><input type="text" id="${pre}-ref-n${i}" aria-label="Agent ${i+1} name" placeholder="Agent name" value="${esc(r.name)}">
      <input type="email" id="${pre}-ref-e${i}" aria-label="Agent ${i+1} email" placeholder="Email" value="${esc(r.email)}"><input type="tel" id="${pre}-ref-p${i}" aria-label="Agent ${i+1} phone (optional)" placeholder="Phone (optional)" value="${esc(r.phone)}"></div>`).join("")}
    <input type="hidden" name="references" value="${esc(text||"")}"></div>`}
// keep the hidden "references" value in step with the rows
document.addEventListener("input",e=>{const w=e.target.closest(".refrows");if(!w)return;
  w.querySelector('input[name="references"]').value=[...w.querySelectorAll(".refrow")].map(r=>[...r.querySelectorAll("input")].map(i=>i.value.trim()).filter(Boolean).join(" · ")).filter(Boolean).join("\n")});
const SETUP_FIELDS=[["years","years in business"],["team","team size"],["leadTime","typical lead time"],["references","an agent reference with their email"]];
// card: include "card on file" for closing partners (Ashleigh's view; the partner's own screen handles the card step itself)
function setupMissing(v,card){if(!v)return[];
  if((typeof isPartner==="function"&&isPartner(v))||v.kind==="closing")return[Array.isArray(v.serviceDetails)&&!v.serviceDetails.length?"specific services":"",String(v.license||"").trim().length<3?"license number":"",!v.years?"years in business":"",
    card&&typeof billingOn==="function"&&billingOn()&&typeof hasCard==="function"&&!hasCard(billingOf(v.id))?"card on file":""].filter(Boolean);
  const out=SETUP_FIELDS.filter(([k])=>k==="references"?refCount(v.references)<1:!v[k]).map(([,l])=>l);
  if(Array.isArray(v.serviceDetails)&&!v.serviceDetails.length)out.push("specific services");
  // Vendor Terms Schedule 3: the higher-risk group needs its certificate (naming Orbyt) before the first introduction; everyone else within 30 days of approval
  if(v.services&&typeof insGroup==="function"&&insGroup(vsv(v))==="high"&&!((v.insurance||{}).path))out.push("certificate of insurance");
  return out}
async function loadSetupV(uid){try{
  try{const{data:mr}=await sb.rpc("my_reference_status");S.myRefs=Array.isArray(mr)?mr:[]}catch(_){S.myRefs=[]}
  const{data:v}=await sb.from("vendors").select("*").eq("user_id",uid).maybeSingle();
  if(!v){S.setupV=null;return}
  const{data:pv}=await sb.from("vendor_private").select("references_text").eq("vendor_id",v.id).maybeSingle();
  S.setupV={id:v.id,name:v.name,kind:v.kind,license:v.license_number||"",licenseExpires:v.license_expires||"",licenseNoExpiry:!!v.license_no_expiry,eoInsurance:!!v.eo_insurance,years:v.years_in_business||"",team:v.team_size||"",leadTime:v.lead_time||"",web:v.website||"",instagram:v.instagram||"",portfolioUrl:v.portfolio_url||"",references:(pv&&pv.references_text)||""}
}catch(_){S.setupV=null}}
function finishSetupView(){const v=S.setupV,miss=setupMissing(v);if(v.kind==="closing")return finishPartnerView(v,miss);
  const sel=(id,label,list,val)=>`<label class="field"><span>${label}</span><select id="fs-${id}" name="${id}"><option value="">Choose one</option>${list.map(x=>`<option ${x===val?"selected":""}>${esc(x)}</option>`).join("")}</select></label>`;
  return `<section class="auth one"><div class="authcard"><div class="eyebrow">Step 2 of 2</div><h1>Finish your profile${S.pendingName?", "+esc(S.pendingName):""}</h1>
    <p class="small" style="margin:0">Your account is created. Add these details so I can review ${esc(v.name||"your business")} and start introducing you to agents. Still needed: ${esc(miss.join(", "))}.</p>
    <form class="authform" data-form="finishsetup" novalidate>
      <div class="grid">${sel("years","Years in business",YEARS,v.years)}${sel("team","Team size",TEAM,v.team)}${sel("lead","Typical lead time",LEAD,v.leadTime)}</div>
      ${refFields("fs",v.references,"Agent references","At least 1 is required and 2 is ideal. I'll email each one a short, private reference request, so give them a heads-up to watch for it.")}${refStatusBox()}
      <p class="small" style="margin:0">Agents you've done work for. I'll reach out to them before your first introduction.</p>
      <div class="grid"><label class="field"><span>Website (optional)</span><input type="text" id="fs-web" name="web" value="${esc(v.web)}" placeholder="yourbusiness.com"></label>
        <label class="field"><span>Instagram (optional)</span><input type="text" id="fs-ig" name="instagram" value="${esc(v.instagram)}" placeholder="@yourbusiness"></label>
        <label class="field"><span>Portfolio link (optional)</span><input type="text" id="fs-port" name="portfolio" value="${esc(v.portfolioUrl)}" placeholder="Google Drive, Houzz, Dropbox or anywhere"></label></div>
      <p class="autherr" role="alert" hidden></p>
      <div class="actions"><button class="btn" type="submit">Finish my profile</button><button class="btn ghost" type="button" data-act="signout">Sign out</button></div>
    </form></div></section>`}
document.addEventListener("submit",async e=>{const f=e.target.closest('form[data-form="finishsetup"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),g=k=>String(fd.get(k)||"").trim(),err=f.querySelector(".autherr"),btn=f.querySelector('button[type="submit"]');
  const show=(m,sel)=>{err.textContent=m;err.hidden=!m;const el=sel&&f.querySelector(sel);if(el){el.scrollIntoView({block:"center"});try{el.focus({preventScroll:true})}catch(_){}}};
  const hit=[[!g("years"),"Choose your years in business.","#fs-years"],[!g("team"),"Choose your team size.","#fs-team"],[!g("lead"),"Choose your typical lead time.","#fs-lead"],
    [refCount(g("references"))<1,"Add at least one agent reference, with their name and email.","#fs-ref-n0"],
    [fd.has("license")&&!!g("license")&&!licDateOk(fd),"Add your license expiration date, or check that it doesn't expire.","#fs-licexp"]].find(c=>c[0]);
  if(hit)return show(hit[1],hit[2]);
  btn.disabled=true;show("");
  try{const inDash=!!(S.session&&S.db),v=inDash?vendorById(myVendorId()):S.setupV;
    const up={years_in_business:g("years"),team_size:g("team"),lead_time:g("lead")};
    if(!inDash)Object.assign(up,{website:g("web")||null,instagram:igHandle(fd.get("instagram"))||null,portfolio_url:g("portfolio")||null});
    if(fd.has("license"))up.license_number=g("license")||null;
    let r=await sb.from("vendors").update(up).eq("id",v.id);
    if(r.error)throw r.error;
    if(fd.has("license")){const e=await sb.from("vendors").update(g("license")?licDates(fd):{license_expires:null,license_no_expiry:false}).eq("id",v.id);if(e.error)console.warn("licexp",e.error)}
    r=await sb.from("vendor_private").update({references_text:g("references")}).eq("vendor_id",v.id);if(r.error)throw r.error;
    if(inDash){await S.db.reload();render();toast("Saved. Thanks!");return}
    await loadSetupV(S.uid);render();window.scrollTo(0,0)
  }catch(x){console.error(x);btn.disabled=false;show("That didn't save. Check your connection and try again.")}},true);

/* Ashleigh's side: who hasn't finished signing up, and reminders */
function setupPill(v){return setupMissing(v,true).length?'<span class="pill late">Setup incomplete</span>':'<span class="pill comparing">Ready to review</span>'}
function setupMissLine(v){const m=setupMissing(v,true);return m.length?`<span class="small setupmiss">Missing ${esc(m.join(", "))}</span>`:""}
function setupStat(v){return(S.setupStatus||{})[v.id]||null}
function setupPanel(v){const m=setupMissing(v,true);if(!m.length)return`<div class="setuppanel ready"><div class="small"><span class="strong">Ready for review.</span> Everything's in: references, business details and services${(v.insurance||{}).path?", and insurance":""}. Check them, then approve.${!(v.insurance||{}).path&&insGroup(vsv(v))!=="high"?` Insurance isn't needed yet: ${insGroup(vsv(v))==="mid"?"they name Orbyt as additional insured":"they upload their certificate"} within 30 days of approval.`:""}</div></div>`;const st=setupStat(v);
  const bits=[st&&st.email_confirmed===false?"Hasn't confirmed their email yet":"",st&&st.reminders?`${st.reminders} ${st.reminders===1?"reminder":"reminders"} sent, last ${ago(st.reminded_at)}`:"Reminders go out after 1, 4 and 7 days, then weekly until they finish"].filter(Boolean);
  const sl=emailSeen(vEmail(v),["vendor_setup_reminder"]);
  return `<div class="setuppanel"><div class="small"><span class="strong">Still setting up.</span> Waiting on ${esc(m.join(", "))}. You can approve once it's all in.</div>
    <div class="small">${esc(bits.join(" · "))}</div>${sl&&sl.length?`<div>Reminder emails: ${seenLine(sl)}</div>`:""}
    <div class="actions" style="margin-top:6px"><button class="btn ghost sm" type="button" data-act="setupremind" data-id="${esc(v.id)}">Send a reminder now</button></div></div>`}
async function loadSetupStatus(){if(kind()!=="orbyt")return;try{const{data,error}=await sb.rpc("vendor_setup_status");if(error)return;
  const o={};(data||[]).forEach(r=>o[r.vendor_id]=r);S.setupStatus=o;schedule()}catch(_){}}
document.addEventListener("click",e=>{const b=e.target.closest('[data-act="setupremind"]');if(!b)return;e.preventDefault();e.stopPropagation();
  guard(async()=>{b.disabled=true;const{error}=await sb.rpc("vendor_setup_remind",{p_vendor:b.dataset.id});
    if(error){b.disabled=false;toast(/function/i.test(error.message||"")?"Run update 29 in Supabase first":"That reminder didn't send");return}
    toast("Reminder sent");await loadSetupStatus()})},true);

function finishPartnerView(v,miss){
  return `<section class="auth one"><div class="authcard"><div class="eyebrow">Step 2 of 2</div><h1>Finish your listing${S.pendingName?", "+esc(S.pendingName):""}</h1>
    <p class="small" style="margin:0">Your account is created. Add these details so I can check your license and get ${esc(v.name||"your business")} listed in the closing partner directory. Still needed: ${esc(miss.join(", "))}.</p>
    <form class="authform" data-form="finishpartner" novalidate>
      ${licFields("fp",v.license,v.licenseExpires,"License or certification number","NMLS, DRE, DFPI, Dept. of Insurance, Pest Control Board, BREA, notary commission or inspector certification",false,!!v.licenseNoExpiry)}
      <div class="grid"><label class="field"><span>Years in business</span><select id="fp-years" name="years"><option value="">Choose one</option>${YEARS.map(x=>`<option ${x===v.years?"selected":""}>${esc(x)}</option>`).join("")}</select></label>
        <label class="field"><span>Website (optional)</span><input type="text" id="fp-web" name="web" value="${esc(v.web)}" placeholder="yourbusiness.com"></label></div>
      <label class="checkrow top"><input type="checkbox" id="fp-eo" name="eo" ${v.eoInsurance?"checked":""}> <span>We carry errors and omissions (E&amp;O) insurance <span class="small">(optional, shown on your listing as reported by you)</span></span></label>

      <p class="autherr" role="alert" hidden></p>
      <div class="actions"><button class="btn" type="submit">${S.billMine&&S.billMine.enabled&&!S.billMine.has_card?"Save and add my card":"Finish my listing"}</button><button class="btn ghost" type="button" data-act="signout">Sign out</button></div>
    </form></div></section>`}
document.addEventListener("submit",async e=>{const f=e.target.closest('form[data-form="finishpartner"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),g=k=>String(fd.get(k)||"").trim(),err=f.querySelector(".autherr"),btn=f.querySelector('button[type="submit"]');
  const show=(m,sel)=>{err.textContent=m;err.hidden=!m;const el=sel&&f.querySelector(sel);if(el){el.scrollIntoView({block:"center"});try{el.focus({preventScroll:true})}catch(_){}}};
  const hit=[[g("license").length<3,"Add your license, commission or certification number.","#fp-license"],[!licDateOk(fd),"Add your license expiration date, or check that it doesn't expire.","#fp-licexp"],[!g("years"),"Choose your years in business.","#fp-years"]].find(c=>c[0]);
  if(hit)return show(hit[1],hit[2]);
  btn.disabled=true;show("");
  try{const inDash=!!(S.session&&S.db),v=inDash?vendorById(myVendorId()):S.setupV;
    let r=await sb.from("vendors").update({license_number:g("license"),years_in_business:g("years"),website:g("web")||null}).eq("id",v.id);if(r.error)throw r.error;
    // E&O is optional and self-reported; saved on its own so a missing column (SQL update 41 not run) never blocks the rest
    {const e=await sb.from("vendors").update({eo_insurance:!!fd.get("eo")}).eq("id",v.id);if(e.error)console.warn("eo",e.error)}
    {const e=await sb.from("vendors").update(licDates(fd)).eq("id",v.id);if(e.error)console.warn("licexp",e.error)}
    if(g("references")){r=await sb.from("vendor_private").update({references_text:g("references")}).eq("vendor_id",v.id);if(r.error)throw r.error}
    if(inDash){await S.db.reload();render();toast("Saved. Thanks!");return}
    await loadSetupV(S.uid);render();window.scrollTo(0,0)
  }catch(x){console.error(x);btn.disabled=false;show("That didn't save. Check your connection and try again.")}},true);

/* password rules (match Supabase: 8+ characters with lowercase, uppercase, a number and a symbol) */
const PW_RULE="Use at least 8 characters, with an uppercase letter, a lowercase letter, a number and a symbol";
function pwProblem(p){p=String(p||"");return p.length<8||!/[a-z]/.test(p)||!/[A-Z]/.test(p)||!/\d/.test(p)||!/[^A-Za-z0-9]/.test(p)?PW_RULE+".":""}
const pwRules=()=>`<p class="small pwrules" style="margin:0">At least 8 characters, with an uppercase letter, a lowercase letter, a number and a symbol (like ! or #).</p>`;
const bizFieldsLite=(pre,v)=>{v=v||{};return `<div class="grid"><label class="field"><span>Business type</span><select id="${pre}-btype" name="btype"><option value="">Choose one</option>${BIZ_TYPES.map(x=>`<option ${v.businessType===x?"selected":""}>${esc(x)}</option>`).join("")}</select></label>
    <label class="field"><span>Your title</span><input type="text" id="${pre}-title" name="title" value="${esc(v.signerTitle||"")}" placeholder="Owner, manager, partner"></label></div>`};
// the hidden company name is the DBA if they gave one, otherwise the legal entity name
document.addEventListener("input",e=>{const f=e.target.closest&&e.target.closest('form[data-proto="signup"]');if(!f)return;const c=f.querySelector('input[type="hidden"][name="company"]');if(!c)return;
  const l=f.querySelector('[name="legal"]'),d=f.querySelector('[name="dba"]');c.value=((d&&d.value.trim())||(l&&l.value.trim())||"")},true);
document.addEventListener("click",e=>{const b=e.target.closest('[data-act="feetoggle"]');if(!b)return;e.preventDefault();e.stopPropagation();const x=document.getElementById("su-fees");if(!x)return;x.hidden=!x.hidden;b.textContent=x.hidden?"See the fee structure":"Hide the fee structure"},true);

/* ---------- Get approved: the first section of a new vendor's or closing partner's dashboard ---------- */
const VENDOR_TIPS=["Pick your exact services, not just the category. It's what gets you matched to the right homes.",
  "Add a few portfolio photos (agents and their clients can see these) and your typical pricing (visible to Orbyt only).",
  "Get your insurance in early, not just before the deadline.",
  "Respond quickly once you're introduced. It's a big factor in winning the job and getting future matches.",
  "Ask happy past clients to build your rating from the very start."];
function vendorTips(){const chk=`<svg width="18" height="18" viewBox="0 0 24 24" fill="none" aria-hidden="true"><circle cx="12" cy="12" r="9.5" stroke="currentColor" stroke-width="1.5"/><path d="M8 12.2L10.8 15L16 9.5" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
  return `<div class="tipsbox"><h3><svg width="20" height="20" viewBox="0 0 24 24" fill="none" aria-hidden="true"><path d="M12 2L13.8 9.2L21 11L13.8 12.8L12 20L10.2 12.8L3 11L10.2 9.2L12 2Z" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/></svg>Tips to get matched faster</h3>
    <p class="small" style="margin:0">A few things that make the biggest difference once you're in the network.</p>
    <ul class="tiplist">${VENDOR_TIPS.map(t=>`<li>${chk}<span>${esc(t)}</span></li>`).join("")}</ul></div>`}
function approvalSec(v){if(!v||v.approved!==false||kind()!=="vendor")return"";
  const cp=typeof isPartner==="function"&&isPartner(v),miss=setupMissing(v,true),pill=(ok,txt)=>`<span class="pill ${ok?"set":"late"}">${esc(txt)}</span>`;
  const sel=(id,label,list,val)=>`<label class="field"><span>${label}</span><select id="fs-${id}" name="${id}"><option value="">Choose one</option>${list.map(x=>`<option ${x===val?"selected":""}>${esc(x)}</option>`).join("")}</select></label>`;
  const rows=[],sdOk=!miss.includes("specific services");
  rows.push(fold("apsvc","Your services",pill(sdOk,sdOk?(v.serviceDetails||[]).length+" picked":"Needed"),"The exact services you offer in each kind of work",svcEditCard(v,cp?"partner":"vendor"),!sdOk));
  if(cp){const done=!miss.includes("license number")&&!miss.includes("years in business");
    rows.push(fold("apdet","License and business details",pill(done,done?"Added":"Needed"),"Your license number, expiration date and years in business",
      `<form class="form inner" data-form="finishpartner" novalidate>
        ${licFields("fp",v.license,v.licenseExpires,"License or certification number","NMLS, DRE, DFPI, Dept. of Insurance, Pest Control Board, BREA, notary commission or inspector certification",false,!!v.licenseNoExpiry)}
        <div class="grid"><label class="field"><span>Years in business</span><select id="fp-years" name="years"><option value="">Choose one</option>${YEARS.map(x=>`<option ${x===v.years?"selected":""}>${esc(x)}</option>`).join("")}</select></label>
          <label class="field"><span>Website (optional)</span><input type="text" id="fp-web" name="web" value="${esc(v.web)}" placeholder="yourbusiness.com"></label></div>
        <label class="checkrow top"><input type="checkbox" id="fp-eo" name="eo" ${v.eoInsurance?"checked":""}> <span>We carry errors and omissions (E&amp;O) insurance <span class="small">(optional, shown on your listing as reported by you)</span></span></label>

        <p class="autherr small warntext" role="alert" hidden></p><div class="actions"><button class="btn sm" type="submit">Save</button></div></form>`,!done));
    if(billingOn()){const card=hasCard(billingOf(v.id));
      rows.push(fold("apcard","Card for your listing",pill(card,card?"Saved":"Needed"),`Nothing is charged during your ${LISTING_FREE_DAYS}-day launch offer`,billingBlock(v),!card))}
  }else{const det=["years in business","team size","typical lead time"].every(x=>!miss.includes(x)),refs=!miss.includes("an agent reference with their email");
    rows.push(fold("apdet","Business details and references",pill(det&&refs,det&&refs?"Added":"Needed"),"Years in business, team size, lead time and your agent references",
      `<form class="form inner" data-form="finishsetup" novalidate>
        <div class="grid">${sel("years","Years in business",YEARS,v.years)}${sel("team","Team size",TEAM,v.team)}${sel("lead","Typical lead time",LEAD,v.leadTime)}</div>
        ${refFields("fs",v.references,"Agent references","At least 1 is required and 2 is ideal. I'll email each one a short, private reference request, so give them a heads-up to watch for it.")}${refStatusBox()}
        <p class="small" style="margin:0">Agents you've done work for. I'll reach out to them before your first introduction.</p>
        ${licFields("fs",v.license,v.licenseExpires,"License number","CSLB, Pest Control Board or other license",true,!!v.licenseNoExpiry)}
        <p class="autherr small warntext" role="alert" hidden></p><div class="actions"><button class="btn sm" type="submit">Save</button></div></form>`,!(det&&refs)));
    const st=insState(v),has=!!(v.insurance||{}).path;
    const need=st.g==="high";
    rows.push(fold("ins","Insurance certificate",pill(has||!need,has?INS_PILL[st.state][0]:need?"Needed":"Due after approval"),need?"Naming Orbyt as additional insured, before your first introduction":st.g==="mid"?"Naming Orbyt as additional insured, within 30 days of approval":"Your current liability certificate, within 30 days of approval",insuranceCard(v),need&&!has))}
  const left=miss.length;
  const foot=`<p class="small" style="margin:12px 0 0">${left?`Still needed: ${esc(miss.join(", "))}. `:`<span class="strong">Everything's in.</span> `}${cp?"I check every license before a listing goes live, usually within a day. You'll get an email when you're listed.":"Once it's all in, I call your references and approve you, usually within a day or two. You'll get an email as soon as you're approved."}</p>`;
  return `<div class="vsecs approvesec">${psec("approve","Start here",cp?"Get listed":"Get approved",cp?"A few details so I can check your license and publish your listing.":"A few details so I can check your business and start introducing you to agents.",
    left?pill(false,left+" to go"):pill(true,"Ready for review"),`${cp?"":vendorTips()}<div class="folds">${rows.join("")}</div>${foot}`)}</div>`}

/* ---------- a vendor's Orbyt fees, each tied to its job ---------- */
function vendorFeesCard(v){if(typeof invRow!=="function")return null;
  const rows=S.bids.filter(b=>b.vendorId===v.id&&b.status==="selected"&&projById(b.projectId)).map(invRow).filter(r=>r.status!=="void"&&(r.type!=="waived"||r.status==="paid"));
  if(!rows.length)return null;
  const owed=rows.filter(r=>r.status==="invoiced"),soon=rows.filter(r=>["ready","needsconfirm","needsfinal","disputed"].includes(r.status)&&(r.doneAt||r.award)),paid=rows.filter(r=>r.status==="paid");
  const sum=l=>l.reduce((t,r)=>t+(r.status==="invoiced"||r.status==="paid"?r.billedFee:r.fee),0),yr=String(new Date().getFullYear()),paidYr=paid.filter(r=>String(r.inv.paidAt||"").startsWith(yr));
  const st=r=>r.status==="paid"?`<span class="pill set">Paid ${esc(fmtDate(isoDay(new Date(r.inv.paidAt))))}</span>`
    :r.status==="invoiced"?`<span class="pill ${r.overdue?"late":"comparing"}">${r.overdue?"Overdue":"Due "+esc(fmtDate(r.due))}</span>${r.inv.at?`<div class="small">Invoiced ${esc(fmtDate(isoDay(new Date(r.inv.at))))}</div>`:""}`
    :r.award?`<span class="pill">Invoice coming</span><div class="small">Due ${PAY_DAYS} days after it's sent</div>`
    :!r.doneAt?`<span class="pill">Job in progress</span>`
    :r.status==="needsfinal"?`<span class="pill late">Send your final amount</span>`
    :r.status==="disputed"?`<span class="pill">Agent is checking</span>`
    :`<span class="pill">Invoice coming${r.due?", due "+esc(fmtDate(r.due)):""}</span>`;
  const order=r=>({invoiced:0,needsfinal:1,disputed:2,needsconfirm:3,ready:3,paid:5})[r.status]??4;
  const list=[...rows].sort((a,b)=>order(a)-order(b)||String(b.doneAt||"").localeCompare(String(a.doneAt||"")));
  const tile=(l,amt,n)=>`<div class="stat static"><span class="eyebrow">${l}</span><b class="num">${money2(amt)}</b><span class="small">${n} ${n===1?"job":"jobs"}</span></div>`;
  const body=`<div class="stats feestats" style="--n:3;margin-bottom:12px">${tile("Owed now",sum(owed),owed.length)}${tile("Coming up",sum(soon),soon.length)}${tile("Paid in "+yr,sum(paidYr),paidYr.length)}</div>
    <div class="tablewrap"><table><thead><tr><th>Job</th><th>Service</th><th class="num">Job amount</th><th class="num">Orbyt fee</th><th>Status</th></tr></thead><tbody>
    ${list.map(r=>`<tr><td class="strong">${esc(r.p.address)}${typeof refTag==="function"?refTag(r.p):""}${r.inv.number?`<div class="small">Invoice ${esc(r.inv.number)}</div>`:""}</td><td>${esc(r.b.category)}</td>
      <td class="money">${money2(r.value)}<div class="small">${r.b.finalAmount!=null&&(!r.award||r.b.finalConfirmedAt)?"Final":"Bid"}</div></td>
      <td class="money">${r.type==="waived"?"Waived":money2(r.status==="invoiced"||r.status==="paid"?r.billedFee:r.fee)}<div class="small">${r.type==="repeat"?"Repeat job":r.type==="waived"?"":"First job with this agent"}</div>${r.adj?`<div class="small strong">Adjusting ${r.adj>0?"+":"−"}${money2(Math.abs(r.adj))} for your final amount</div>`:""}</td><td>${st(r)}</td></tr>`).join("")}</tbody></table></div>
    <p class="small" style="margin:8px 0 0">${vendorNewTermsAt(v.id)?`Orbyt invoices the fee on each accepted quote, due ${PAY_DAYS} days after the agent accepts it, and adjusts it to the final amount you bill.${rows.some(r=>!r.award&&r.status!=="paid")?` Jobs from introductions before the terms update are invoiced the old way, ${PAY_DAYS} days after the job wraps.`:""}`:`Fees are based on your final invoice amount and due ${PAY_DAYS} days after a job wraps.`} Questions about a fee? Message Ashleigh.</p>`;
  return{pill:owed.length?`<span class="pill ${owed.some(r=>r.overdue)?"late":"comparing"}">${money2(sum(owed))} owed</span>`:"",body}}

/* ---------- structured reviews: four areas and "would you hire them again?" ---------- */
// tap-to-pick review tags (keep in sync with review_tags_clean in SQL update 53)
const REVIEW_TAGS={good:["On time","Great communication","Quality work","Fair price","Easy to schedule","Clean and respectful","Listing-ready results","Client loved it","Went above and beyond"],
  bad:["Late or missed time","Hard to reach","Quality issues","Over budget","Left a mess"]};
const STAR_WORD=["","Poor","Fair","Good","Very good","Excellent"];
const revQ=n=>n>=4?"Great! What stood out?":n===3?"What went well, and what could be better?":n?"Sorry to hear that. What went wrong?":"";
function reviewTagsBlock(pre,rating){const vis=tone=>!rating||(tone==="good"?rating>=3:rating<=3),chip=(t,tone)=>`<label class="chip" data-tone="${tone}" ${vis(tone)?"":"hidden"}><input type="checkbox" id="${pre}-tag-${t.replace(/\W+/g,"-").toLowerCase()}" name="tag" value="${esc(t)}"><span>${esc(t)}</span></label>`;
  return `<div class="revtags" ${rating?"":"hidden"} data-r="${rating||0}"><p class="revq strong" style="margin:0 0 8px">${esc(revQ(rating))}</p>
    <div class="chips">${REVIEW_TAGS.good.map(t=>chip(t,"good")).join("")}${REVIEW_TAGS.bad.map(t=>chip(t,"bad")).join("")}</div></div>`}
function syncRevTags(form){const sel=form.querySelector('input[name="rating"]:checked'),n=sel?Number(sel.value):0,box=form.querySelector(".revtags");if(!box)return;
  box.hidden=!n;box.querySelector(".revq").textContent=revQ(n);
  box.querySelectorAll(".chip").forEach(c=>{const show=c.dataset.tone==="good"?n>=3:n<=3;c.hidden=!show;if(!show)c.querySelector("input").checked=false});
  const w=form.querySelector(".starword");if(w)w.textContent=STAR_WORD[n]||""}
document.addEventListener("change",e=>{const t=e.target;if(!t.form)return;
  if(t.name==="rating")syncRevTags(t.form);
  if(/^s_/.test(t.name)){const w=t.closest(".aspect")&&t.closest(".aspect").querySelector(".aspword");if(w)w.textContent=STAR_WORD[Number(t.value)]||""}});
const revTags=fd=>fd.getAll("tag").map(String).filter(t=>REVIEW_TAGS.good.includes(t)||REVIEW_TAGS.bad.includes(t));
function revTagLine(r){const t=(r.tags||[]);return t.length?`<div class="chips sm">${t.map(x=>`<span class="chip on ${REVIEW_TAGS.bad.includes(x)?"bad":""}"><span>${esc(x)}</span></span>`).join("")}</div>`:""}
function tagSummary(vid){const c={};for(const r of S.reviews.filter(r=>r.vendorId===vid&&r.approved))for(const t of r.tags||[])if(REVIEW_TAGS.good.includes(t))c[t]=(c[t]||0)+1;
  const top=Object.entries(c).sort((a,b)=>b[1]-a[1]).slice(0,6);return top.length?`<div class="chips sm" style="margin:6px 0 10px">${top.map(([t,n])=>`<span class="chip on"><span>${esc(t)} (${n})</span></span>`).join("")}</div>`:""}
const ASPECTS=[["quality","Quality of work"],["timeliness","On time"],["communication","Communication"],["value","Value for the price"]];
const ASPECT_MIN=3;  // averages show once this many reviews have them
function aspectFields(pre){
  const row=([k,l])=>`<div class="aspect"><span class="aspl">${esc(l)}<span class="aspword small"></span></span><div class="stars sm">${[5,4,3,2,1].map(n=>`<input type="radio" id="${pre}-${k}-${n}" name="s_${k}" value="${n}"><label for="${pre}-${k}-${n}" title="${n} ${n===1?"star":"stars"}">★</label>`).join("")}</div></div>`;
  return `<fieldset class="aspects"><legend class="legend">Rate each area</legend>${ASPECTS.map(row).join("")}
    <div class="aspect"><span class="aspl">Would you hire them again?</span><div class="yesno"><label><input type="radio" name="again" value="1"> Yes</label><label><input type="radio" name="again" value="0"> No</label></div></div></fieldset>`}
function aspectScores(fd){const scores={};for(const[k]of ASPECTS){const n=Number(fd.get("s_"+k)||0);if(n)scores[k]=n}
  const a=fd.get("again"),again=a==="1"?true:a==="0"?false:null;
  return{scores:Object.keys(scores).length?scores:null,again,ok:Object.keys(scores).length===ASPECTS.length&&again!==null}}
function revAspectLine(r){const tl=revTagLine(r);if(!r.scores&&r.again==null)return tl;
  const bits=ASPECTS.filter(([k])=>r.scores&&r.scores[k]).map(([k,l])=>`${l} ${r.scores[k]}/5`);
  return `<div class="small revasp">${esc(bits.join(" · "))}${r.again!=null?`${bits.length?" · ":""}<span class="strong">${r.again?"Would hire again":"Wouldn't hire again"}</span>`:""}</div>${tl}`}
function aspectSummary(vid){const tg=tagSummary(vid),rs=S.reviews.filter(r=>r.vendorId===vid&&r.approved&&r.scores);if(rs.length<ASPECT_MIN)return tg;
  const avg=k=>{const l=rs.filter(r=>r.scores[k]);return l.length?l.reduce((t,r)=>t+r.scores[k],0)/l.length:null};
  const ag=S.reviews.filter(r=>r.vendorId===vid&&r.approved&&r.again!=null),pct=ag.length?Math.round(ag.filter(r=>r.again).length/ag.length*100):null;
  return `<div class="aspsum">${ASPECTS.map(([k,l])=>{const a=avg(k);return a==null?"":`<div class="asprow"><span class="small">${esc(l)}</span><span class="aspbar"><span style="width:${Math.round(a/5*100)}%"></span></span><b class="num">${a.toFixed(1)}</b></div>`}).join("")}
    ${pct!=null?`<div class="small" style="margin-top:4px"><span class="strong">${pct}%</span> of agents would hire them again (${ag.length} ${ag.length===1?"review":"reviews"})</div>`:""}</div>`}

/* ---------- special offers tied to services ---------- */
/* the vendor's specific services (from the taxonomy), grouped by kind of work; a kind of work with none picked is offered whole */
function promoOptions(v){const sd=(v.serviceDetails||[]).filter(Boolean);
  return vsv(v).filter(Boolean).map(c=>({cat:c,items:sd.filter(x=>taxCatOf(x)===c)}))}
function promoSvcField(v){const g=promoOptions(v),n=g.reduce((a,x)=>a+(x.items.length||1),0);if(n<2)return"";const cur=v.promoServices||[];
  const on=val=>!cur.length||cur.includes(val)||(val.includes(": ")&&cur.includes(taxCatOf(val)));let i=0;
  const box=(val,label)=>`<label class="tchip"><input type="checkbox" name="psvc" id="pr-svc-${i++}" value="${esc(val)}" ${on(val)?"checked":""}>${esc(label)}</label>`;
  return `<fieldset class="field" style="border:0;padding:0;margin:0"><legend class="legend">Which services is it for?</legend>
    <div class="promosvcs">${g.map(x=>`<div class="promogrp"><div class="small strong">${esc(x.cat)}</div><div class="checks">${x.items.length?x.items.map(it=>box(it,it.slice(it.indexOf(": ")+2))).join(""):box(x.cat,"All "+x.cat.toLowerCase())}</div></div>`).join("")}</div>
    <p class="small" style="margin:4px 0 0">Agents see it only on quotes and listings for the services you check.</p></fieldset>`}
function promoSvcPicked(f,v){const boxes=[...f.querySelectorAll('input[name="psvc"]')],on=boxes.filter(c=>c.checked).map(c=>c.value);
  if(!boxes.length||!on.length||on.length===boxes.length)return null;
  // a kind of work with every one of its services checked is stored as the kind of work
  const out=[];for(const x of promoOptions(v)){const vals=x.items.length?x.items:[x.cat],hit=vals.filter(val=>on.includes(val));
    if(!hit.length)continue;if(hit.length===vals.length)out.push(x.cat);else out.push(...hit)}
  return out}

/* ---------- a vendor or partner edits the services they offer ---------- */
function svcEditCard(v,side){
  return `<form class="form inner" data-form="mysvcs" novalidate><p class="small" style="margin:0">Tick only what you actually do. I use this to match you to jobs, and agents see it on your profile.</p>
    ${svcPicker(side,"ms-svc",vsv(v).filter(Boolean),v.serviceDetails||[],side==="partner"&&typeof CLOSING_HINT!=="undefined"?CLOSING_HINT:null)}
    <p class="small warntext mserr" role="alert" style="margin:0" hidden></p><div class="actions"><button class="btn sm" type="submit">Save my services</button></div></form>`}
document.addEventListener("submit",e=>{const f=e.target.closest('form[data-form="mysvcs"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const v=vendorById(myVendorId());if(!v)return;const fd=new FormData(f),cats=fd.getAll("svc").map(String),el=f.querySelector(".mserr"),tp=taxProblem(f);
  const show=m=>{el.textContent=m;el.hidden=!m};
  if(!cats.length)return show("Pick at least one kind of work you do.");if(tp){show(tp.msg);tp.el.scrollIntoView({block:"center"});return}
  // keep any category they asked for that isn't in the list yet
  const side=typeof isPartner==="function"&&isPartner(v)?"partner":"vendor",extra=vsv(v).filter(c=>c&&!taxCats(side).includes(c));
  guard(async()=>{fail((await sb.from("vendors").update({services:[...cats,...extra],service_details:fd.getAll("sub").map(String)}).eq("id",v.id)).error,"services");await S.db.reload()},"Services saved")},true);
// the services under each category, for vendor cards and search
function svcDetailLine(v){const sd=v.serviceDetails||[];if(!sd.length)return"";
  const by={};sd.forEach(x=>{const c=taxCatOf(x);(by[c]=by[c]||[]).push(x.slice(c.length+2))});
  return `<div class="svcdet">${Object.entries(by).map(([c,l])=>`<div class="small"><span class="strong">${esc(c)}:</span> ${esc(l.join(", "))}</div>`).join("")}</div>`}

/* ---------- sign-up building blocks: numbered sections, one agreement box ---------- */
const suSec=(n,title,body)=>`<fieldset class="susec"><legend class="suhead"><span class="sn num">${n}</span>${esc(title)}</legend>${body}</fieldset>`;
const suPerson=()=>`<div class="grid"><label class="field"><span>First name</span><input type="text" id="su-first" name="first" autocomplete="given-name" required></label>
  <label class="field"><span>Last name</span><input type="text" id="su-last" name="last" autocomplete="family-name" required></label>
  <label class="field"><span>Your title</span><input type="text" id="su-title" name="title" placeholder="Owner, manager, partner" autocomplete="organization-title"></label>
  <label class="field"><span>Mobile phone</span><input type="tel" id="su-phone" name="phone" autocomplete="tel" required></label></div>
  <label class="field"><span>Email</span><input type="email" id="su-email" name="email" autocomplete="email" required></label>`;
const suBiz=()=>`<div class="grid"><label class="field"><span>Company name</span><input type="text" id="su-legal" name="legal" data-bizname required><small class="small">As it appears on your license or insurance. Franchisees, enter your own company's name.</small></label>
  <label class="field"><span>Business name agents see (optional)</span><input type="text" id="su-dba" name="dba" placeholder="Your DBA or franchise brand, if it's different"></label></div><input type="hidden" id="su-company" name="company">`;
// who is agreeing: the company (and the person can sign for it), or the person on their own, like a loan officer who works under a larger lender
const signAsBox=(pre,name,kind)=>`<div class="field signas"><span>Who is agreeing?</span><div class="checks stack">
  <label><input type="radio" id="${pre}-as-co" name="signas" value="company"> <span>My company, <b class="bizname">${esc(name||"[Company name]")}</b>. I'm authorized to sign for it.</span></label>
  <label><input type="radio" id="${pre}-as-me" name="signas" value="self"> <span>Just me. I work under a larger company, for example ${kind==="vendor"?"as a designer or contractor with a larger firm":"as a loan officer or an insurance agent with a larger agency"}, and I'm joining as an individual.</span></label></div></div>`;
const SIGNAS_ERR="Choose whether you're agreeing for your company or just for yourself.";
// license number and expiration date, used on sign-up, Get approved and My details
// noexp: pass true or false to offer "doesn't expire" (vendors and closing partners, like an inspector's InterNACHI membership); leave it out for agents
const licFields=(pre,num,exp,label,ph,opt,noexp)=>`<div class="grid"><label class="field"><span>${label}${opt?" (if your trade is licensed)":""}</span><input type="text" id="${pre}-license" name="license" value="${esc(num||"")}" placeholder="${esc(ph||"")}"></label>
  <label class="field"><span>License expires</span><input type="date" id="${pre}-licexp" name="licexp" value="${esc(noexp?"":exp||"")}" ${noexp?"disabled":""}><small class="small">I'll remind you 30 days before.</small></label></div>
  ${noexp===undefined?"":`<label class="checkrow"><input type="checkbox" id="${pre}-licnoexp" name="licnoexp" ${noexp?"checked":""}> <span>My license or certification doesn't expire</span></label>`}`;
// a date, or "doesn't expire" checked
const licDateOk=fd=>!!fd.get("licnoexp")||okDay(String(fd.get("licexp")||""));
const licDates=fd=>({license_expires:fd.get("licnoexp")?null:okDay(String(fd.get("licexp")||""))?String(fd.get("licexp")):null,license_no_expiry:!!fd.get("licnoexp")});
document.addEventListener("change",e=>{if(e.target.name!=="licnoexp")return;const d=e.target.closest("form")&&e.target.closest("form").querySelector('input[name="licexp"]');if(d){d.disabled=e.target.checked;if(e.target.checked)d.value=""}});
const okDay=x=>/^\d{4}-\d{2}-\d{2}$/.test(String(x||""));
const suAgree=kind=>`${signAsBox("su","",kind)}<label class="checkrow top"><input type="checkbox" id="su-terms" name="terms"> <span>I've read and agree to the ${termsLink(kind)}${kind==="vendor"?", including the fee structure":""}.</span></label>
  <label class="field"><span>How did you hear about Orbyt? (optional)</span><input type="text" id="su-heard" name="heard"></label>
  <label class="checkrow top optoutrow"><input type="checkbox" id="su-optout" name="optout"> <span>Prefer not to get Orbyt updates and announcements? Tick this box to opt out.</span></label>`;
// areas not on the list, typed in by hand
const suOtherArea=()=>`<label class="field" style="margin-top:8px"><span>Other areas (optional, separate with commas)</span><input type="text" id="su-otherarea" name="otherarea" placeholder="Anywhere not listed, like Temecula"></label>`;
const otherAreas=fd=>[...new Set(String(fd.get("otherarea")||"").split(",").map(x=>x.trim().replace(/\s+/g," ")).filter(x=>x.length>1).map(x=>x.slice(0,60)))].slice(0,10);

/* ---------- vendor team members ---------- */
// the join page from an invite link
function teamJoinView(card){const t=S.teamInvite||{};
  if(t.bad||!t.email)return card("Team invite","This invite isn't active",`<p>Ask the person who invited you to send a new one, or reach out to ashleigh@orbytconnect.com.</p><div class="actions"><button class="btn" data-act="authmode" data-m="signin">Sign in</button></div>`);
  if(t.used)return card("Team invite","You're already on the team",`<p>Sign in with ${esc(t.email)} to see ${esc(t.vendor_name)}'s requests and jobs.</p><div class="actions"><button class="btn" data-act="authmode" data-m="signin">Sign in</button></div>`);
  const nm=String(t.name||"").trim().split(/\s+/);
  return card("Team invite",`Join ${esc(t.vendor_name)} on Orbyt`,`<p class="small" style="margin:0">Set up your own login to send quotes, message agents and keep jobs moving. About a minute.</p>
    <form class="authform" data-proto="teamjoin" novalidate>
      ${suSec(1,"About you",`<div class="grid"><label class="field"><span>First name</span><input type="text" id="tj-first" name="first" autocomplete="given-name" value="${esc(nm[0]||"")}" required></label>
        <label class="field"><span>Last name</span><input type="text" id="tj-last" name="last" autocomplete="family-name" value="${esc(nm.slice(1).join(" "))}" required></label>
        <label class="field"><span>Mobile phone</span><input type="tel" id="tj-phone" name="phone" autocomplete="tel" required></label>
        <label class="field"><span>Email</span><input type="email" id="tj-email" name="email" value="${esc(t.email)}" readonly></label></div>`)}
      ${suSec(2,"Your login",`<div class="grid"><label class="field"><span>Create a password</span><input type="password" id="su-pass" name="password" autocomplete="new-password" required></label>
        <label class="field"><span>Type it again</span><input type="password" id="su-pass2" name="password2" autocomplete="new-password" required></label></div>${pwRules()}${showPw("su-show")}`)}
      ${suSec(3,"Agree and join",`<label class="checkrow top"><input type="checkbox" id="tj-terms" name="terms"> <span>I agree to the ${termsLink("vendor")}.</span></label>${smsBox("tj-sms")}`)}
      <p class="small" style="margin:0">Already have an Orbyt login with this email? <button class="linkbtn" type="button" data-act="authmode" data-m="signin">Sign in</button>, then open the invite link again.</p>${authMsg()}
      <div class="actions"><button class="btn" type="submit">Join the team</button></div></form>`)}
document.addEventListener("submit",async e=>{const f=e.target.closest('form[data-proto="teamjoin"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const fd=new FormData(f),g=k=>String(fd.get(k)||"").trim(),t=S.teamInvite||{},pass=String(fd.get("password")||""),btn=f.querySelector('button[type="submit"]');
  const fail=(m,sel)=>{S.authErr=m;render();const el=sel&&document.querySelector(sel);if(el){el.scrollIntoView({block:"center"});try{el.focus({preventScroll:true})}catch(_){}}};
  const hit=[[!g("first")||!g("last"),"Add your first and last name.",!g("first")?"#tj-first":"#tj-last"],[g("phone").replace(/\D/g,"").length<10,"Add a mobile phone number, with area code.","#tj-phone"],
    [!!pwProblem(pass),pwProblem(pass),"#su-pass"],[pass!==String(fd.get("password2")||""),"Those passwords don't match. Type them again.","#su-pass2"],[!fd.get("terms"),"Check the box to agree to the terms.","#tj-terms"]].find(c=>c[0]);
  if(hit)return fail(hit[1],hit[2]);
  if(btn)btn.disabled=true;
  const meta={role:"vendor",team_token:S.teamToken,full_name:g("first")+" "+g("last"),phone:g("phone"),terms_version:TERMS.vendor.version,user_agent:navigator.userAgent.slice(0,300),...smsMeta(fd)};
  const{error}=await sb.auth.signUp({email:t.email,password:pass,options:{data:meta,emailRedirectTo:portalHome()}});
  if(error){if(btn)btn.disabled=false;return fail(/already|registered/i.test(error.message)?"You already have an Orbyt login with this email. Sign in, then open the invite link again.":error.message)}
  S.pendingEmail=t.email;S.pendingVendor=false;S.authMode="checkemail";S.authErr="";render()},true);

// the team, loaded for vendors after each refresh
async function loadTeam(){if(kind()!=="vendor"||!sb)return;const{data}=await sb.rpc("vendor_team").then(r=>r,()=>({data:null}));if(data){S.team=data;schedule()}}
const teamPeople=()=>(S.team||[]).filter(m=>m.joined&&m.user_id);
function handledName(uid){if(uid===S.uid)return "Handled by you";const m=(S.team||[]).find(x=>x.user_id===uid);return "Handled by "+(m?firstName(m.name)||m.name:"your team")}
function handledBy(b){if(kind()!=="vendor"||!S.canWrite)return"";const ppl=teamPeople();if(ppl.length<2)return"";
  return `<label class="handled"><span class="small">Handled by</span><select data-act="assign" data-id="${esc(b.id)}"><option value="">Not assigned</option>${ppl.map(m=>`<option value="${esc(m.user_id)}" ${m.user_id===b.assignedTo?"selected":""}>${esc(m.user_id===S.uid?"Me ("+firstName(m.name)+")":m.name)}</option>`).join("")}</select></label>`}
document.addEventListener("change",async e=>{const t=e.target;if(!t.matches||!t.matches('select[data-act="assign"]'))return;
  const{error}=await sb.rpc("bid_assign",{p_bid:t.dataset.id,p_user:t.value||null});
  if(error){toast(error.message);return}await S.db.reload();render();
  toast(!t.value?"Unassigned":t.value===S.uid?"It's yours":"Tagged. They'll get an email.")});

// the owner's team section, on the Profile tab
function teamCard(){const ppl=S.team||[];
  const rows=ppl.map(m=>`<tr><td class="strong">${esc(m.name)}${m.owner?' <span class="pill">Owner</span>':""}</td><td class="small">${esc(m.email)}</td>
    <td>${m.owner?"":m.joined?'<span class="pill set">Joined</span>':`<span class="pill">Invited ${esc(ago(m.invited_at))}</span>`}</td>
    <td style="text-align:right;white-space:nowrap">${m.owner?"":`${m.joined?"":`<button class="linkbtn" data-act="teamresend" data-id="${esc(m.member_id)}">Resend</button>`}<button class="linkbtn" data-act="teamremove" data-id="${esc(m.member_id)}" data-name="${esc(m.name)}" style="margin-left:12px">Remove</button>`}</td></tr>`).join("");
  return `<p class="small" style="margin:0 0 8px">Each person gets their own login to see requests, send quotes and message agents. Only you can change your profile, billing, insurance and references.</p>
    ${ppl.length?`<div class="tablewrap"><table><tbody>${rows}</tbody></table></div>`:""}
    <form class="form inner" data-form="teaminvite" novalidate style="margin-top:10px"><div class="grid"><label class="field"><span>Name</span><input type="text" id="ti-name" name="name" maxlength="80" placeholder="Jordan Lee"></label>
      <label class="field"><span>Email</span><input type="email" id="ti-email" name="email" placeholder="jordan@yourbusiness.com"></label></div>
      <p class="small warntext tierr" role="alert" style="margin:0" hidden></p><div class="actions"><button class="btn sm" type="submit">Send invite</button></div></form>`}
document.addEventListener("submit",async e=>{const f=e.target.closest('form[data-form="teaminvite"]');if(!f)return;e.preventDefault();e.stopImmediatePropagation();
  const name=f.querySelector("#ti-name").value.trim(),email=f.querySelector("#ti-email").value.trim(),err=f.querySelector(".tierr"),btn=f.querySelector('button[type="submit"]');
  const show=m=>{err.textContent=m;err.hidden=!m};if(!name)return show("Add their name.");if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))return show("Enter a valid email.");
  btn.disabled=true;const{error}=await sb.rpc("vendor_member_invite",{p_name:name,p_email:email});btn.disabled=false;
  if(error)return show(error.message);await loadTeam();render();toast("Invite sent to "+name)},true);
document.addEventListener("click",async e=>{const t=e.target.closest('[data-act="teamresend"],[data-act="teamremove"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  if(t.dataset.act==="teamremove"){if(S.teamRemove!==t.dataset.id){S.teamRemove=t.dataset.id;t.textContent="Tap again to remove";setTimeout(()=>{if(S.teamRemove===t.dataset.id){S.teamRemove="";t.textContent="Remove"}},4000);return}
    S.teamRemove="";const{error}=await sb.rpc("vendor_member_remove",{p_id:t.dataset.id});if(error)return toast(error.message);await loadTeam();await S.db.reload();render();toast(t.dataset.name+" was removed from your team");return}
  const{error}=await sb.rpc("vendor_member_resend",{p_id:t.dataset.id});toast(error?error.message:"Invite sent again")},true);

/* ---------- vendor job view: where this job sits in the timeline, and Orbyt's fee on it ---------- */
function timingSummary(p,cat){const steps=seqSteps(p);if(!steps.length)return"";const i=steps.findIndex(g=>g.includes(cat));if(i<0)return steps.flat().length+" services on this home";
  const before=steps.slice(0,i).flat().length,after=steps.slice(i+1).flat().length;
  return `Step ${i+1} of ${steps.length}`+(before||after?` · ${before} ${before===1?"service":"services"} before you, ${after} after`:"")}
/* the job's key facts in one row at the top: target date, your bid, PDF, agent, Orbyt fee and when it's due */
function jobKeyStrip(b,p){if(kind()!=="vendor")return"";const d=daysTo(p.targetDate),cells=[];
  const cell=(l,v,sub)=>`<div class="jk"><span class="eyebrow">${l}</span><b>${v}</b>${sub?`<span class="small">${sub}</span>`:""}</div>`;
  cells.push(cell("Target list date",p.listed?"Listed":p.targetDate?esc(fmtDate(p.targetDate)):"Not set",p.listed||d===null?"":d<0?Math.abs(d)+" days late":d===0?"Today":"In "+d+(d===1?" day":" days")));
  cells.push(cell("Your bid",b.amount?`<span class="num">${money(b.amount)}</span>`:"Not sent yet",b.status==="selected"&&b.finalAmount!=null?"Final "+money(b.finalAmount):[b.amount&&workDays(b)?esc(workDays(b)):"",typeof quoteExp==="function"&&quoteExp(b)?`<span class="${quoteExpired(b)?"warntext":""}">${esc(quoteExp(b))}</span>`:""].filter(Boolean).join("<br>")));
  cells.push(`<div class="jk"><span class="eyebrow">PDF</span>${b.pdfId?pdfLink(b):"<b>None yet</b>"}</div>`);
  cells.push(cell("Agent",esc(p.agent),b.status==="selected"&&p.agentPhone?`<a href="tel:${esc(String(p.agentPhone).replace(/[^0-9+]/g,""))}">${esc(p.agentPhone)}</a>`:""));
  if(!S.teamMember&&typeof invRow==="function"&&b.amount&&!["passed","declined"].includes(b.status)){const r=invRow(b),billed=r.status==="invoiced"||r.status==="paid",amt=billed?r.billedFee:r.fee;
    cells.push(cell("Orbyt fee",r.type==="waived"?"None":`<span class="num">${money2(amt)}</span>`,r.type==="waived"?"":r.status==="paid"?"Paid":r.status==="invoiced"?`<span class="${r.overdue?"warntext":""}">Due by ${esc(fmtDate(r.due))}</span>`
      :b.status==="selected"&&r.due?"Due by "+esc(fmtDate(r.due)):"Estimate, only if your quote is accepted"))}
  return `<div class="jobkey">${cells.join("")}</div>`}
function jobFeeSec(b,p){if(S.teamMember||kind()!=="vendor"||typeof invRow!=="function")return"";
  if(["passed","declined"].includes(b.status))return"";
  const r=invRow(b),first=r.type==="first",who=firstName(p.agent);
  const kindLine=r.type==="waived"?"No Orbyt fee on this job.":first?`Your first job with ${esc(who)}, so the first-job rates apply.`:`You've worked with ${esc(who)} before, so the 2% repeat rate applies.`;
  let body;const amt=r.status==="invoiced"||r.status==="paid"?r.billedFee:r.fee;
  const adjLine=r.adj?`<p class="small strong" style="margin:4px 0 0">Your final amount changed, so the fee is adjusting by ${r.adj>0?"+":"−"}${money2(Math.abs(r.adj))}.</p>`:"";
  if(b.status==="selected"&&r.status==="paid")body=`<div class="feeline"><b class="num">${money2(amt)}</b><span class="pill set">Paid</span>${r.inv.paidAt?`<span class="small">${esc(fmtDate(isoDay(new Date(r.inv.paidAt))))}</span>`:""}</div>${adjLine}`;
  else if(b.status==="selected"&&r.status==="invoiced")body=`<div class="feeline"><b class="num">${money2(amt)}</b><span class="pill ${r.overdue?"late":"comparing"}">${r.overdue?"Overdue, was due ":"Due by "}${esc(fmtDate(r.due))}</span><span class="small">${r.inv.at?"Invoiced "+esc(fmtDate(isoDay(new Date(r.inv.at)))):""}${r.inv.number?` · ${esc(r.inv.number)}`:""}</span></div>${adjLine}`;
  else if(b.status==="selected"&&r.award)body=`<div class="feeline"><b class="num">${money2(amt)}</b><span class="small">on ${r.value===b.amount||b.finalAmount==null?"your accepted bid of ":"your final amount of "}${money2(r.value)}. Invoice coming now, due by ${esc(fmtDate(r.due))}.</span></div>`;
  else if(b.status==="selected"&&r.doneAt)body=`<div class="feeline"><b class="num">${money2(amt)}</b><span class="small">on ${b.finalAmount!=null?"your final amount of "+money2(r.value):"your bid of "+money2(r.value)}${r.due?`, due by ${esc(fmtDate(r.due))}`:""}</span></div>`;
  else if(b.amount)body=`<div class="feeline"><b class="num">${money2(r.fee)}</b><span class="small">estimated, if your quote is accepted at ${money2(b.amount)}. ${onNewTerms(b)?`If the agent accepts your quote, Orbyt invoices it, due ${PAY_DAYS} days after the acceptance.`:"The final fee is based on your final invoice amount."}</span></div>`;
  else body=`<p class="small" style="margin:0">Once you send your bid, you'll see the estimated fee here. You only pay if your quote is accepted.</p>`;
  return `<div class="reqsec jobfee"><h3>Orbyt fee</h3>${body}<p class="small" style="margin:6px 0 0">${kindLine} The client pays you directly. ${r.award||(!ONTEAM.includes(b.status)&&onNewTerms(b))?`Orbyt invoices the fee on your accepted quote, due ${PAY_DAYS} days after the agent accepts it, and adjusts it to your final amount. `:`Orbyt invoices you ${PAY_DAYS} days after the job wraps. `}Ongoing service after the first job is never charged.</p></div>`}

/* ---------- agent project page: one row per service, what needs the agent first ---------- */
const slugify=x=>String(x||"").toLowerCase().replace(/[^a-z0-9]+/g,"-").replace(/^-|-$/g,"");
function jobBoard(p){const cats=p.categories||[];if(!cats.length)return"";
  const rows=cats.map(c=>{const bids=bidsFor(p.id,c),sel=teamBid(p.id,c),priced=bids.filter(b=>b.amount&&!["requested","declined","passed"].includes(b.status)),waiting=bids.filter(b=>b.status==="requested").length,ch=bids.filter(b=>b.status==="changes").length;
    let need=false,st,act="";
    if(sel&&sel.status==="selected"){st=`<span class="pill set">Booked</span> ${esc(bidName(sel))} · ${money(sel.amount)}${sel.done?" · done":sel.startDate?" · starts "+esc(fmtDate(sel.startDate)):""}`;
      if(reviewDue(sel)&&S.canWrite){need=true;act=`<button class="btn ghost sm" data-act="gocat" data-c="${esc(slugify(c))}" data-review="${esc(sel.id)}">Review them</button>`}}
    else if(sel){st=`<span class="pill comparing">Confirming</span> Waiting for ${esc(bidName(sel))} to confirm`}
    else if(priced.length){need=true;st=`<span class="pill late">${priced.length} ${priced.length===1?"bid":"bids"} in</span> ${esc(money(Math.min(...priced.map(b=>b.amount))))}${priced.length>1?" to "+esc(money(Math.max(...priced.map(b=>b.amount)))):""}${waiting?` · ${waiting} still coming`:""}`;
      act=`<button class="btn sm" data-act="gocat" data-c="${esc(slugify(c))}">Compare and pick</button>`}
    else if(ch)st=`<span class="pill">Changes asked</span> Waiting on an updated bid`;
    else if(waiting)st=`<span class="pill">Waiting</span> ${waiting} ${waiting===1?"vendor is":"vendors are"} sending a bid`;
    else st=`<span class="pill">Lining up</span> ${matchMode()==="hand"?"Ashleigh is picking vendors":"Orbyt is finding vendors"}`;
    return{need,html:`<div class="jbrow ${need?"jbneed":""}"><span class="strong">${esc(c)}</span><span class="small">${st}</span><span>${act}</span></div>`}});
  const n=rows.filter(r=>r.need).length,booked=cats.filter(c=>{const b=teamBid(p.id,c);return b&&b.status==="selected"}).length;
  return `<section class="jobboard"><div class="jbhead"><span class="strong">${n?`${n} ${n===1?"thing needs":"things need"} you`:"Nothing needs you right now"}</span><span class="small">${booked} of ${cats.length} booked</span></div>
    ${[...rows.filter(r=>r.need),...rows.filter(r=>!r.need)].map(r=>r.html).join("")}</section>`}
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="gocat"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  if(t.dataset.review){S.openForm="review:proj:"+t.dataset.review;render()}
  setTimeout(()=>{const el=document.getElementById("cat-"+t.dataset.c);if(el){el.scrollIntoView({behavior:"smooth",block:"start"});el.classList.add("flash");setTimeout(()=>el.classList.remove("flash"),1600)}},30)},true);

/* ---------- vendor home: boxes that open in place ---------- */
/* A box's body renders in a full-width drawer placed after the last box in the same row, so opening a box
   never moves the boxes beside it or above it. Closed drawers stay in the page, hidden, so links can find what's inside. */
function vbox(id,title,sub,right,body){const open=S.vbox===id;if(open)requestAnimationFrame(placeDrawers);
  return `<section class="vbox ${open?"open":""}" data-fold="${id}" data-box="${id}"><button class="vboxhead" type="button" data-act="vbox" data-id="${id}" aria-expanded="${open}" aria-controls="vbd-${id}"><span class="vboxtitle"><span class="h2">${title}</span>${sub?`<span class="small">${sub}</span>`:""}</span><span class="vboxright">${right||""}<span class="caret ${open?"open":""}" aria-hidden="true"></span></span></button></section>`+
    `<div class="vboxdrawer ${open?"open":""}" id="vbd-${id}" data-box="${id}" data-drawer="${id}" role="region" aria-label="${esc(String(title).replace(/<[^>]*>/g,""))}"><div class="vboxbody">${body}</div></div>`}
function placeDrawers(){document.querySelectorAll(".vboxdrawer.open").forEach(dr=>{const box=document.querySelector(`.vbox[data-box="${dr.dataset.drawer}"]`);if(!box||box.parentElement!==dr.parentElement)return;
  // measure the rows as they'd be without the drawer, then put it after the last box in this box's row
  dr.style.display="none";const top=box.offsetTop,boxes=[...box.parentElement.children].filter(x=>x.classList.contains("vbox"));
  let last=box;for(const b of boxes)if(Math.abs(b.offsetTop-top)<4)last=b;
  if(last.nextElementSibling!==dr)last.after(dr);dr.style.display=""})}
let drawerT;window.addEventListener("resize",()=>{clearTimeout(drawerT);drawerT=setTimeout(()=>{
  // put drawers back next to their boxes, then re-place for the new column count
placeDrawers()},120)});
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="vbox"]');if(!t)return;e.preventDefault();e.stopImmediatePropagation();
  const id=t.dataset.id;S.vbox=S.vbox===id?"":id;render();if(S.vbox)setTimeout(()=>{const el=document.querySelector(`.vbox[data-box="${id}"]`);if(el)el.scrollIntoView({block:"nearest",behavior:"smooth"})},30)},true);

/* ---------- Ashleigh: a log of every email the portal sends ---------- */
const EMAIL_KINDS={welcome:"Welcome email",approved:"You're approved",admin_signup:"New sign-up (to you)",ready_review:"Ready to review (to you)",bid_request:"Bid request",bid_in:"New bid",bid_reminder:"Bid reminder",
  admin_bid_reminder:"Bid reminder (to you)",agent_intro:"Introduction",partner_intro:"Closing partner intro",job_done:"Job done",message_digest:"New messages",setup_reminder:"Finish setting up",
  team_invite:"Team invite",booked:"Quote accepted",price_change:"Price change",price_change_request:"Price update request",assigned:"Tagged on a job",insurance_expiring:"Insurance expiring",license_expiring:"License expiring",license_expired:"License expired",license_missing:"License date needed",client_pick:"Client pick",vendor_reference:"Reference request",vendor_reference_in:"Reference received",vendor_refs_nudge:"Nudge your references",insurance_expired:"Insurance expired",insurance_upload:"Insurance uploaded",insurance_fix:"Insurance needs a fix",
  insurance_ok:"Insurance approved",vendor_list_date_changed:"List date changed",vendor_project_canceled:"Project canceled",stepped_back:"Vendor stepped back",lost_reason:"Not picked",
  vendor_promo_on:"Special offer on",vendor_promo_renew:"Special offer renewal",card_request_agent:"Home team card",card_request_admin:"Home team card (to you)"};
const emailKindLabel=k=>{k=String(k||"");const base=k.split(":")[0];return EMAIL_KINDS[base]||(base.startsWith("expiring")?"Insurance expiring":base.startsWith("admin_")?base.slice(6).replace(/_/g," ").replace(/^./,c=>c.toUpperCase())+" (to you)":base.replace(/_/g," ").replace(/^./,c=>c.toUpperCase()))};
function emailLogPill(){const l=S.emailLog;if(!l)return"";const today=new Date().toDateString(),n=l.filter(e=>new Date(e.sent_at).toDateString()===today).length,f=l.filter(e=>/fail|not sent|bounced|spam/.test(e.status||"")).length;
  return f?`<span class="pill late">${f} bounced or failed</span>`:n?`<span class="pill">${n} today</span>`:""}
async function loadEmailLog(n){if(kind()!=="orbyt")return;S.emailLogN=n||S.emailLogN||300;
  const{data,error}=await sb.from("email_log").select("*").order("sent_at",{ascending:false}).limit(S.emailLogN);
  if(!error){S.emailLog=data||[];schedule()}}
function emailLogView(){if(!S.emailLog){loadEmailLog();return`<p class="small">Loading...</p>`}
  const f=S.emailF||{q:"",k:"",st:""},q=f.q.trim().toLowerCase();
  const kinds=[...new Set(S.emailLog.map(e=>emailKindLabel(e.kind)))].sort();
  const rows=S.emailLog.filter(e=>(!q||(e.to_email+" "+e.subject).toLowerCase().includes(q))&&(!f.k||emailKindLabel(e.kind)===f.k)&&(!f.st||(f.st==="failed"?/fail|not sent|no reply|bounced|spam/.test(e.status||""):f.st==="clicked"?!!e.clicked_at:f.st==="notclicked"?!e.clicked_at&&!/fail|not sent|bounced/.test(e.status||""):f.st==="sent"?/sent|delivered/.test(e.status||""):e.status===f.st)));
  const stPill=s=>s==="delivered"?'<span class="pill set">Delivered</span>':s==="sent"?'<span class="pill set">Sent</span>':s==="queued"?'<span class="pill">Sending</span>':s==="delayed"?'<span class="pill">Delayed</span>'
    :`<span class="pill late">${esc(s==="no reply"?"No reply":s==="bounced"?"Bounced":s==="spam report"?"Marked as spam":/not sent/.test(s)?"Not sent":"Failed")}</span>`;
  const clicked=e=>e.clicked_at?`<div class="small"><span class="strong">Clicked</span> ${esc(when(e.clicked_at))}${e.clicks>1?` · ${e.clicks} clicks`:""}</div>`:"";
  const when=iso=>new Date(iso).toLocaleString("en-US",{month:"short",day:"numeric",hour:"numeric",minute:"2-digit",timeZone:"America/Los_Angeles"});
  return `<div class="elogbar"><input type="search" data-elog="q" value="${esc(f.q)}" placeholder="Search by email address or subject" aria-label="Search emails">
      <select data-elog="k" aria-label="Type of email"><option value="">All types</option>${kinds.map(k=>`<option ${k===f.k?"selected":""}>${esc(k)}</option>`).join("")}</select>
      <select data-elog="st" aria-label="Status"><option value="">Any status</option><option value="sent" ${f.st==="sent"?"selected":""}>Sent or delivered</option><option value="clicked" ${f.st==="clicked"?"selected":""}>Clicked</option><option value="notclicked" ${f.st==="notclicked"?"selected":""}>Not clicked yet</option><option value="failed" ${f.st==="failed"?"selected":""}>Bounced, failed or not sent</option><option value="queued" ${f.st==="queued"?"selected":""}>Sending</option></select></div>
    <p class="small" style="margin:6px 0">${rows.length} of ${S.emailLog.length} shown, newest first. Times are Pacific. Clicks show once someone taps a link in the email. Sign-up confirmation and password reset emails come from Supabase's own system and aren't listed here.</p>
    <div class="tablewrap"><table class="elog"><thead><tr><th>When</th><th>To</th><th>Subject</th><th>Type</th><th>Status</th></tr></thead><tbody>
    ${rows.slice(0,400).map(e=>`<tr><td class="small" style="white-space:nowrap">${esc(when(e.sent_at))}</td><td>${esc(e.to_email)}</td><td>${esc(e.subject)}</td><td class="small">${esc(emailKindLabel(e.kind))}</td><td>${stPill(e.status||"")}${clicked(e)}${e.error?`<div class="small warntext">${esc(e.error)}</div>`:""}</td></tr>`).join("")||`<tr><td colspan="5" class="small">No emails match.</td></tr>`}</tbody></table></div>
    ${S.emailLog.length>=S.emailLogN?`<div class="actions"><button class="btn ghost sm" type="button" data-act="elogmore">Load older emails</button></div>`:""}`}
document.addEventListener("input",e=>{const t=e.target;if(!t.dataset||!t.dataset.elog)return;S.emailF={...(S.emailF||{q:"",k:"",st:""}),[t.dataset.elog]:t.value};
  if(t.dataset.elog==="q"){clearTimeout(S.elogT);S.elogT=setTimeout(()=>{const pos=t.selectionStart;render();const n=document.querySelector('[data-elog="q"]');if(n){n.focus();try{n.setSelectionRange(pos,pos)}catch(_){}}},250)}else render()});
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="elogmore"]');if(!t)return;e.preventDefault();loadEmailLog((S.emailLogN||300)+500)});

// admin: where each agent reference stands, with a button to email any that haven't been asked yet
function refsBlock(v){
  const rows=(D.vendor_references||[]).filter(r=>r.vendor_id===v.id),txt=String(v.references||"");
  const again={yes:"Would hire again",probably:"Probably would hire again",no:"Would not hire again"};
  const line=r=>`<li><div><span class="strong">${esc(r.name||r.email)}</span> <span class="small">${esc(r.email)}</span>
    ${r.answered_at?`<div class="small"><span class="pill ${r.again==="no"?"late":"set"}">${esc(again[r.again]||"")}</span> "${esc(r.worked||"")}"${r.notes?` · Also: "${esc(r.notes)}"`:""}</div>`:""}</div>
    <span class="small">${r.answered_at?"Answered "+esc(fmtStamp(r.answered_at)):r.reminded_at?"Reminded "+esc(fmtStamp(r.reminded_at)):r.sent_at?"Asked "+esc(fmtStamp(r.sent_at)):"Not emailed yet"}${!r.answered_at&&r.sent_at?"<br>"+seenLine(emailSeen(r.email,["vendor_reference"])):""}</span></li>`;
  const unsent=rows.some(r=>!r.sent_at&&!r.answered_at)||(!rows.length&&/@/.test(txt))||refRows(txt).some(x=>x.email&&!rows.some(r=>r.email.toLowerCase()===x.email.toLowerCase()));
  const fw=x=>String(x||"").trim().split(/\s+/)[0].toLowerCase(),noEmail=refRows(txt).filter(x=>x.name&&!x.email&&!rows.some(r=>fw(r.name)===fw(x.name)));
  return `<div class="small" style="margin-top:6px"><span class="strong">Agent references</span>${rows.length?` · ${rows.filter(r=>r.answered_at).length} of ${rows.length} answered`:""}</div>
    ${rows.length?`<ul class="teamlist">${rows.map(line).join("")}</ul>`:""}
    ${noEmail.length?`<div class="small">No email for ${esc(noEmail.map(x=>x.name+(x.phone?" ("+x.phone+")":"")).join(", "))}, so call or text them.</div>`:""}
    ${!rows.length&&!txt.trim()?`<div class="small">None added yet.</div>`:""}
    ${S.canWrite&&(unsent||rows.some(r=>r.sent_at&&!r.answered_at))?`<div class="actions">${unsent?`<button class="btn ghost sm" data-act="emailrefs" data-id="${esc(v.id)}">Email references</button>`:""}${rows.some(r=>r.sent_at&&!r.answered_at)&&v.approved===false?`<button class="btn ghost sm" data-act="nudgerefs" data-id="${esc(v.id)}">Ask ${esc(firstName(v.contactName||v.name))} to nudge them</button>`:""}</div>`:""}`}
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="nudgerefs"]');if(!t)return;e.stopImmediatePropagation();
  guard(async()=>{const{error}=await sb.rpc("vendor_refs_nudge",{p_vendor:t.dataset.id});fail(error,"nudge")},"Sent. They'll get a message they can text their references.")},true);
document.addEventListener("click",e=>{const t=e.target.closest('[data-act="emailrefs"]');if(!t)return;e.stopImmediatePropagation();
  guard(async()=>{const{data,error}=await sb.rpc("vendor_references_send",{p_vendor:t.dataset.id});fail(error,"references");await S.db.reload();return data},"Reference requests sent")},true);

// reference status for a vendor: answered, positive, and any "no"
function refStat(v){const rows=(typeof D!=="undefined"&&D.vendor_references||[]).filter(r=>r.vendor_id===v.id),ans=rows.filter(r=>r.answered_at);
  return{rows,ans,pos:ans.filter(r=>r.again==="yes"||r.again==="probably"),neg:ans.filter(r=>r.again==="no"),pending:rows.filter(r=>!r.answered_at)}}
// ready to approve: everything's in, and for vendors at least one reference has answered with no "no"
function readyToApprove(v){if(v.approved!==false||setupMissing(v).length)return false;if(typeof isPartner==="function"&&isPartner(v))return true;const r=refStat(v);return r.pos.length>=1&&!r.neg.length}
function refSummary(v){const r=refStat(v);if(!r.rows.length)return refCount(v.references)?"References not emailed yet":"No references yet";
  const last=r.pending.map(x=>x.reminded_at||x.sent_at).filter(Boolean).sort().pop();
  return `${r.ans.length} of ${r.rows.length} references answered${r.neg.length?", 1 said no":""}${r.pending.length&&last?` · last asked ${ago(last)}`:""}`}
// admin: one list of everyone still in progress
function waitingOnPanel(){const pend=S.vendors.filter(v=>v.approved===false).map(v=>{const cp=typeof isPartner==="function"&&isPartner(v),m=setupMissing(v),ready=readyToApprove(v);
    return{v,cp,m,ready,refs:cp?"":refSummary(v)}}).filter(x=>!x.ready).sort((a,b)=>String(a.v.createdAt||"").localeCompare(String(b.v.createdAt||"")));
  if(!pend.length)return"";
  return `<details class="morefold" ${S.waitOpen?"open":""} data-fold="waiting" style="margin-bottom:16px"><summary>Waiting on <span class="small">· ${pend.length} ${pend.length===1?"sign-up":"sign-ups"} in progress</span></summary>
    <ul class="teamlist">${pend.map(x=>`<li><div><button class="vlink strong" data-act="vcard" data-id="${esc(x.v.id)}">${esc(x.v.name)}</button> <span class="small">${x.cp?"Closing partner · ":""}${esc(vsv(x.v).join(", "))}</span>
      <div class="small">${x.m.length?"Missing "+esc(x.m.join(", ")):"Profile complete"}${x.refs?" · "+esc(x.refs):""}</div></div><span class="small">Signed up ${esc(x.v.createdAt?ago(x.v.createdAt):"")}</span></li>`).join("")}</ul></details>`}
document.addEventListener("toggle",e=>{if(e.target.dataset&&e.target.dataset.fold==="waiting")S.waitOpen=e.target.open},true);
// vendor: which references have answered (never what they said)
function refStatusBox(){if(S.myRefs===undefined&&sb){S.myRefs=[];sb.rpc("my_reference_status").then(({data})=>{if(Array.isArray(data)&&data.length){S.myRefs=data;render()}}).catch(()=>{})}const L=S.myRefs||[];if(!L.length)return"";
  return `<div class="callout" style="margin-top:8px"><div class="small strong">Your reference requests</div><ul class="teamlist">${L.map(r=>`<li><span>${esc(r.name||r.email)}</span><span class="small">${r.answered?"✓ Answered":r.sent_at?"Asked "+esc(ago(r.sent_at))+(r.reminded_at?", reminded":""):"Sends once you confirm your email"}</span></li>`).join("")}</ul>
    ${L.some(r=>!r.answered)?`<p class="small" style="margin:0">A quick text asking them to look for my email usually does it. It comes from Ashleigh at Orbyt.</p>`:""}</div>`}

// admin: did they get it, open it, click it? From the email log (Resend reports delivered, opened and clicked)
function emailSeen(to,kinds){if(kind()!=="orbyt")return null;if(!S.emailLog){if(!S.emailLogLoading){S.emailLogLoading=true;loadEmailLog(500)}return null}
  const t=String(to||"").toLowerCase();return S.emailLog.filter(e=>String(e.to_email||"").toLowerCase()===t&&kinds.some(k=>String(e.kind||"").split(":")[0]===k))}
function seenLine(list){if(!list)return"";if(!list.length)return`<span class="small">No email found in the log</span>`;
  const e=list[0],d=iso=>new Date(iso).toLocaleString("en-US",{month:"short",day:"numeric",timeZone:"America/Los_Angeles"});
  const st=/bounced|fail|not sent|spam/.test(e.status||"")?`<span class="warntext">${esc(e.status==="bounced"?"Bounced":e.status==="spam report"?"Marked as spam":"Didn't send")}</span>`
    :e.clicked_at?`<span class="strong">Clicked ${esc(d(e.clicked_at))}</span>`:e.opened_at?`Opened ${esc(d(e.opened_at))}`:e.delivered_at?`Delivered, not opened yet`:`Sent`;
  return `<span class="small">${list.length>1?list.length+" emails · ":""}Latest ${esc(d(e.sent_at))}: ${st}</span>`}
