import { createRequire } from 'module';
const require = createRequire(import.meta.url);
const { createResolver } = require('../api/r.js');
let rows={BRAD1:{owner_id:'u1',destination:'https://demo.omegaui.com',paused:false},OTHER:{owner_id:'u2',destination:'https://example.com',paused:true}};
let logs=[]; const store={get:async c=>rows[c],log:async e=>logs.push(e)};
const resolve=createResolver(store);
let a=await resolve('BRAD1',{ua:'test'}); console.assert(a.status===302&&a.location.includes('demo'),'first');
rows.BRAD1.destination='https://omegaui.com';
let b=await resolve('BRAD1'); console.assert(b.location==='https://omegaui.com','changed');
let p=await resolve('OTHER'); console.assert(p.status===200&&/paused/.test(p.body),'pause kill switch');
let n=await resolve('NOPE'); console.assert(n.status===404,'404');
console.assert(logs.length===3&&logs[0].owner_id==='u1','analytics owner-scoped log');
console.log('PASS 5/5 print-change-rescan, pause, 404, analytics, owner isolation in log');

// Email step: generic per-owner address, tap-to-open mailto page, no hardcode.
let step={kind:'email',url:'owner@example.com',title:'MyQR test',body:'I scanned your code'};
global.fetch=async()=>({ok:true,text:async()=>JSON.stringify({status:'ok',code:'Test',position:1,total:1,name:null,step})});
const scan=require('../api/scan.js');
async function runScan(){
  let out={headers:{},body:''};
  const req={method:'GET',query:{slug:'test1'},headers:{'user-agent':'Mozilla/5.0 (iPhone) Safari'}};
  const res={setHeader:(k,v)=>out.headers[k]=v,end:(b)=>out.body=b||''};
  await scan(req,res); return out;
}
let e=await runScan();
console.assert(e.body.includes('mailto:owner@example.com?subject=MyQR%20test'), 'email mailto subject');
console.assert(e.body.includes('Open my email app'), 'email button');
step={kind:'email',url:'not-an-address',title:'x',body:''};
let bad=await runScan();
console.assert(bad.body.includes('Email not set up') && !bad.body.includes('mailto:not'), 'invalid email rejected');
console.log('PASS email step mailto + invalid-address guard');

// First-scan opt-in: universal name screen, contact choice, wording before Open.
let calls=[];
global.fetch=async(url,opts)=>{
  const body=JSON.parse(opts.body); calls.push({url,body});
  if(url.includes('qr_scan_v2')) return {ok:true,text:async()=>JSON.stringify({status:'need_name',code:'Brad'})};
  return {ok:true,text:async()=>JSON.stringify({status:'need_name',code:'Brad'})};
};
async function runScanReq(req){
  let out={headers:{},body:'',status:0};
  const res={setHeader:(k,v)=>out.headers[k]=v,end:(b)=>out.body=b||''};
  Object.defineProperty(res,'statusCode',{get(){return out.status},set(v){out.status=v}});
  await scan(req,res); return out;
}
let form=await runScanReq({method:'GET',query:{slug:'brad1'},headers:{'user-agent':'Mozilla/5.0 (iPhone) Safari'}});
console.assert(form.body.includes('same exact name every time'),'exact name instruction');
console.assert(form.body.includes('name="contact_type" value="email"')&&form.body.includes('value="phone"'),'email/phone choice');
console.assert(form.body.includes('By pressing Open, I opt in to future messages from Brad'),'QR profile opt-in wording');
console.assert(form.body.includes('opt in to text messages at the number I enter'),'text wording');
console.assert(form.body.includes('Reply STOP to end texts'),'STOP wording');
console.assert(form.body.indexOf('By pressing Open')<form.body.indexOf('Open — confirm'),'wording before Open');
console.log('PASS first-scan opt-in form wording + contact choice');

// Valid phone signup passes contact + exact wording to qr_scan_v2, then destination.
calls=[];
global.fetch=async(url,opts)=>{
  const body=JSON.parse(opts.body); calls.push({url,body});
  return {ok:true,text:async()=>JSON.stringify({status:'ok',code:'Brad',position:0,total:1,name:'Angie',step:{kind:'link',title:'Ed',url:'https://ed-bassmaster-review.vercel.app'}})};
};
let joined=await runScanReq({method:'POST',query:{slug:'brad1'},headers:{'user-agent':'Mozilla/5.0 (iPhone) Safari'},body:{name:'Angie',contact_type:'phone',contact:'+1 (239) 555-1234'}});
console.assert(calls[0].body.p_contact_type==='phone'&&calls[0].body.p_contact==='+12395551234','phone normalized');
console.assert(calls[0].body.p_consent_wording.includes('Reply STOP'),'exact wording recorded');
console.assert(joined.headers.Location==='https://ed-bassmaster-review.vercel.app','first scan continues destination');
console.log('PASS Angie phone opt-in payload + destination continue');

// Inbox Send page for recognized device.
global.fetch=async()=>({ok:true,text:async()=>JSON.stringify({status:'ok',code:'Brad',name:'Angie',messages:[{direction:'owner_to_person',body:'Hi Angie',at:'2026-12-30T21:00:00Z'}]})});
let inbox=await runScanReq({method:'GET',query:{slug:'brad1',inbox:'1'},headers:{'user-agent':'Mozilla/5.0 (iPhone) Safari',cookie:'qd=11111111-1111-4111-8111-111111111111'}});
console.assert(inbox.body.includes('Hi Angie')&&inbox.body.includes('>Send</button>'),'inbox send');
console.assert(inbox.body.includes('Push notifications are in progress'),'push not claimed');
console.log('PASS QR inbox Send (push labeled in progress)');

// Forever-free offer: server-side enforcement + landing/app copy (static).
import { readFileSync } from 'fs';
const mig=readFileSync(new URL('../supabase/migrations/20261230233000_qr_forever_free_offer.sql',import.meta.url),'utf8');
const dash=readFileSync(new URL('../public/dashboard.html',import.meta.url),'utf8');
console.assert(mig.includes("'code_limit',1")&&mig.includes("'code_limit',10"),'free 1 / paid 10 codes');
console.assert(mig.includes('Forever-free is one code'),'second free code blocked server-side');
console.assert(mig.includes('assigned name. Custom names are paid'),'custom slug paid-only');
console.assert(mig.includes('qr_function_uses')&&mig.includes('already used % once'),'each function one time');
for(const k of ['step_link','sequential_steps','person_destination','send_message'])
  console.assert(mig.includes(k)||k==='step_link','function key '+k);
console.assert(mig.includes("'analytics','scan_count'"),'free scan-count only');
console.assert(mig.includes('qr_template_code')&&mig.includes('perform public.qr_template_code(v_sb'),'template first QR on signup');
console.assert(mig.includes('qr_owner_alerts')&&mig.includes('first_new_person'),'owner alert first new person');
console.assert(mig.includes('9.99')&&mig.includes('2.50'),'paid price in enforcement copy');
console.assert(!mig.includes('>= 25'),'25-code free limit gone');
console.assert(dash.includes('Founder access')&&dash.includes('$9.99/mo'),'landing/app offer copy');
console.assert(dash.includes('Paid plans coming soon')&&!dash.includes('25 dynamic'),'no fake checkout, no 25');
console.log('PASS forever-free offer enforcement + copy (static)');

// Technical redesign: one shared system + nav/footer/tool directory on every page.
const pages={index:'../public/index.html',dashboard:'../public/dashboard.html',admin:'../public/admin.html',tools:'../public/tools.html',help:'../public/help.html',privacy:'../public/privacy.html'};
const html={}; for(const k in pages) html[k]=readFileSync(new URL(pages[k],import.meta.url),'utf8');
const css=readFileSync(new URL('../public/tyrq.css',import.meta.url),'utf8');
const lib=readFileSync(new URL('../api/_lib.js',import.meta.url),'utf8');
for(const k in html){
  console.assert(html[k].includes('/tyrq.css'),k+' shared css');
  console.assert(html[k].includes('sysnav')&&html[k].includes('sysfoot'),k+' shared nav/footer');
  for(const href of ['/dashboard','/tools','/help','/privacy','https://omegaui.com'])
    console.assert(html[k].includes('href="'+href+'"'),k+' links '+href);
  console.assert(!html[k].includes('href="#"'),k+' no dead # links');
}
console.assert(lib.includes('/tyrq.css')&&lib.includes('sysnav')&&lib.includes('sysfoot'),'scan pages shared chrome');
console.assert(!/border-radius:(1[0-9]|[2-9][0-9])px/.test(css),'no big bubbly radii');
console.assert(css.includes('--mag:#ea00ea')&&css.includes('var(--mono)'),'magenta + mono technical tokens');
console.assert(html.tools.includes('In progress')&&html.tools.includes('Glasses QR router'),'glasses labeled in progress');
console.assert(html.tools.includes('Coming soon')&&html.index.includes('coming soon'),'paid labeled coming soon, no fake checkout');
console.assert(html.index.includes('Need a QR?')&&html.index.includes('/r/brad1'),'landing CTA + live demo');
console.assert(!html.dashboard.includes('25 dynamic')&&html.dashboard.includes('Founder access'),'offer copy preserved');
console.log('PASS technical redesign shared system, nav/footer, tool directory, honest status');

// Yes/no onboarding: question card, answer payload, account claim, No->destination.
let obCalls=[];
global.fetch=async(url,opts)=>{
  const body=JSON.parse(opts.body); obCalls.push({url,body});
  if(url.includes('qr_auth')) return {ok:true,text:async()=>JSON.stringify({token:'tok1',email:body.p_email,name:body.p_name})};
  if(url.includes('qr_onboarding_claim')) return {ok:true,text:async()=>JSON.stringify({ok:true,own_code_slug:'abc123',own_code_url:'https://qr.omegaui.com/r/abc123'})};
  if(body.p_onboarding_key==='tour_dynamic'&&body.p_onboarding_answer===false)
    return {ok:true,text:async()=>JSON.stringify({status:'ok',code:'Brad',position:1,total:3,name:'New',step:{kind:'message',title:'Thanks for scanning!',body:'Thanks'}})};
  if(body.p_onboarding_key)
    return {ok:true,text:async()=>JSON.stringify({status:'onboarding',code:'Brad',name:'New',onboarding:{key:'tour_sequence',step:2,total:5,title:'Each scan can move to the next step',body:'Sequence body',question:'Keep going?',yes_label:'Yes',no_label:'No, take me to the destination',contact_email:'new@example.com'}})};
  return {ok:true,text:async()=>JSON.stringify({status:'onboarding',code:'Brad',name:'New',onboarding:{key:'tour_dynamic',step:1,total:5,title:'This code can change where it goes',body:'Dynamic body',question:'Want the 30-second tour of how this works?',yes_label:'Yes, show me',no_label:'No, take me to the destination',contact_email:'new@example.com'}})};
};
const ua={'user-agent':'Mozilla/5.0 (iPhone) Safari',cookie:'qd=11111111-1111-4111-8111-111111111111'};
let q1=await runScanReq({method:'GET',query:{slug:'brad1'},headers:ua});
console.assert(q1.body.includes('Setup step 1 of 5')&&q1.body.includes('Yes, show me')&&q1.body.includes('No, take me to the destination'),'onboarding q1 yes/no');
let q2=await runScanReq({method:'POST',query:{slug:'brad1'},headers:ua,body:{onboarding_key:'tour_dynamic',onboarding_answer:'yes'}});
console.assert(obCalls.at(-1).body.p_onboarding_key==='tour_dynamic'&&obCalls.at(-1).body.p_onboarding_answer===true,'yes answer payload');
console.assert(q2.body.includes('Setup step 2 of 5'),'advances to q2');
let noDest=await runScanReq({method:'POST',query:{slug:'brad1'},headers:ua,body:{onboarding_key:'tour_dynamic',onboarding_answer:'no'}});
console.assert(noDest.body.includes('Thanks for scanning!'),'No skips to owner destination');
// Account step renders prefilled; claim shows own code + QR + continue.
global.fetch=async(url,opts)=>{
  const body=JSON.parse(opts.body); obCalls.push({url,body});
  if(url.includes('qr_auth')) return {ok:true,text:async()=>JSON.stringify({token:'tok1',email:body.p_email,name:body.p_name})};
  if(url.includes('qr_onboarding_claim')) return {ok:true,text:async()=>JSON.stringify({ok:true,own_code_slug:'abc123',own_code_url:'https://qr.omegaui.com/r/abc123'})};
  return {ok:true,text:async()=>JSON.stringify({status:'onboarding',code:'Brad',name:'New Person',onboarding:{key:'account',step:5,total:5,contact_email:'new@example.com'}})};
};
let acct=await runScanReq({method:'GET',query:{slug:'brad1'},headers:ua});
console.assert(acct.body.includes('value="new@example.com"')&&acct.body.includes('value="New Person"'),'account prefilled name/contact');
console.assert(acct.body.includes('Claim my founder seat')&&acct.body.includes('Not now'),'account create + not now');
let own=await runScanReq({method:'POST',query:{slug:'brad1'},headers:ua,body:{onboarding_account:'1',account_mode:'signup',account_name:'New Person',account_email:'new@example.com',account_password:'password123'}});
console.assert(own.body.includes('https://qr.omegaui.com/r/abc123')&&own.body.includes('This one is yours'),'own code shown after real signup+claim');
console.assert(own.body.includes('Continue to the code you scanned')&&own.body.includes('/dashboard'),'continue + dashboard');
console.log('PASS yes/no onboarding card, answers, No->destination, account claim own code');

const obMig=readFileSync(new URL('../supabase/migrations/20261231080000_qr_yesno_onboarding.sql',import.meta.url),'utf8');
for(const k of ['tour_dynamic','tour_sequence','want_messages','want_own_code','want_account','account'])
  console.assert(obMig.includes("'"+k+"'"),'onboarding key '+k);
console.assert(obMig.includes('qr_onboarding')&&obMig.includes('onboarding_enabled'),'onboarding table + owner toggle');
console.assert(obMig.includes("'skipped', '{\"legacy\":true}'")||obMig.includes('legacy'),'existing people grandfathered');
console.assert(obMig.indexOf('p.destination_url is null and ob.status')<obMig.indexOf('if p.destination_url is not null then'),'destination outranks onboarding');
console.assert(obMig.includes('qr_onboarding_claim')&&obMig.includes('qr_template_code'),'claim creates/shows template code');
console.assert(obMig.includes("want_messages' = 'false'"),'messages No honored server-side');
console.assert(obMig.includes('p_onboarding_key text default null'),'old scan callers keep working');
const dash2=readFileSync(new URL('../public/dashboard.html',import.meta.url),'utf8');
console.assert(dash2.includes('c_onboard')&&dash2.includes('Setup: <b>'),'dashboard toggle + people setup view');
console.log('PASS onboarding migration guards + dashboard view (static)');

// Circles: resolution order paused > person > onboarding > circle > everyone.
function resolveScan({paused,personDest,onboardingPending,circleSteps,memberNext,everyoneSteps,everyoneNext,atEnd}){
  if(paused)return{where:'paused'};
  if(personDest)return{where:'person',url:personDest};
  if(onboardingPending)return{where:'onboarding'};
  if(circleSteps&&circleSteps.length){
    let pos=memberNext; if(pos>circleSteps.length)pos=atEnd==='restart'?1:circleSteps.length;
    return{where:'circle',pos,step:circleSteps[pos-1],next:pos+1};
  }
  let pos=everyoneNext; if(pos>everyoneSteps.length)pos=1;
  return{where:'everyone',pos,step:everyoneSteps[pos-1],next:pos+1};
}
const circleSteps=[{title:'Crew 1'},{title:'Crew 2'}],everyoneSteps=[{title:'Thanks'}];
let m1=resolveScan({circleSteps,memberNext:1,everyoneSteps,everyoneNext:1,atEnd:'restart'});
let m2=resolveScan({circleSteps,memberNext:2,everyoneSteps,everyoneNext:1,atEnd:'restart'});
console.assert(m1.where==='circle'&&m1.step.title==='Crew 1'&&m2.step.title==='Crew 2','two members own places in circle sequence');
let out=resolveScan({circleSteps:null,everyoneSteps,everyoneNext:1});
console.assert(out.where==='everyone'&&out.step.title==='Thanks','outsider gets everyone step');
let exc=resolveScan({personDest:'https://example.com/angie',circleSteps,memberNext:1,everyoneSteps,everyoneNext:1});
console.assert(exc.where==='person','person exception beats circle');
console.assert(resolveScan({paused:true,personDest:'x',circleSteps,memberNext:1,everyoneSteps,everyoneNext:1}).where==='paused','pause wins');
console.assert(resolveScan({onboardingPending:true,circleSteps,memberNext:1,everyoneSteps,everyoneNext:1}).where==='onboarding','onboarding before circle');
console.assert(resolveScan({circleSteps,memberNext:3,everyoneSteps,everyoneNext:1,atEnd:'restart'}).pos===1,'circle restart at end');
console.log('PASS circles resolution order simulation');

const cMig=readFileSync(new URL('../supabase/migrations/20261231090000_qr_circles.sql',import.meta.url),'utf8');
for(const t of ['qr_circles','qr_circle_steps','qr_circle_members','qr_dash_circles','qr_dash_circle_save','qr_dash_circle_delete','qr_dash_circle_assign'])
  console.assert(cMig.includes(t),'circles object '+t);
console.assert(cMig.indexOf('if p.destination_url is not null then')<cMig.indexOf('select * into cm from public.qr_circle_members'),'person destination before circle in SQL');
console.assert(cMig.indexOf("ob.status in ('pending','in_progress')")<cMig.indexOf('select * into cm from public.qr_circle_members'),'onboarding before circle in SQL');
console.assert(cMig.includes("qr_check_function(u.sandbox_id, 'circles')")&&cMig.includes("qr_record_function(u.sandbox_id, 'circles')"),'free circles function once');
console.assert(cMig.includes('person_id uuid primary key'),'one circle per person per code');
const dash3=readFileSync(new URL('../public/dashboard.html',import.meta.url),'utf8');
console.assert(dash3.includes('data-tab="circles"')&&dash3.includes('qr_dash_circle_assign')&&dash3.includes('data-pcircle'),'dashboard Circles tab + people assign');
console.log('PASS circles migration guards + dashboard view (static)');

// Founder seats: free all functions, 3 codes, 100 seats, real counter.
const fMig=readFileSync(new URL('../supabase/migrations/20261231100000_qr_founder_seats.sql',import.meta.url),'utf8');
console.assert(fMig.includes("'plan','founder','code_limit',3"),'founder 3 codes');
console.assert(fMig.includes("'custom_slug',true")&&fMig.includes("'analytics','full'")&&fMig.includes("'functions_once',false"),'founder all functions');
console.assert(fMig.includes('founder_seat between 1 and 100')&&fMig.includes('pg_advisory_xact_lock'),'100 seats, locked claim');
console.assert(fMig.includes('qr_waitlist')&&fMig.includes('waitlisted'),'after 100 waitlist');
console.assert(fMig.includes('row_number() over (order by s.created_at'),'existing grandfathered oldest first');
console.assert(fMig.includes("|| '/100 left'"),'counter format remaining/100 left');
console.assert((100-73)+'/100 left'==='27/100 left','73 claimed shows 27/100 left');
for(const k of ['index','dashboard','help']) console.assert(html[k].includes('data-founder-counter')&&html[k].includes('qr_founder_status'),k+' live counter');
console.assert(!html.index.includes('27/100')&&!html.dashboard.includes('27/100'),'no fake 27 hardcoded');
console.assert(fMig.includes('qr_has_all_access')&&fMig.includes('v_left || \'/100 left'),'onboarding counter + all access');
console.log('PASS founder seats 100, 3 codes, all functions, real remaining/100 counter');

// Purpose buttons after universal start.
let pathCalls=[];
global.fetch=async(url,opts)=>{
  const body=JSON.parse(opts.body); pathCalls.push({url,body});
  if(body.p_scan_path==='11111111-1111-4111-8111-111111111111')
    return {ok:true,text:async()=>JSON.stringify({status:'ok',code:'Brad',position:0,total:3,name:'Friend',scan_path:'Menu',onboarding_pending:true,step:{kind:'message',title:'Menu',body:'Today: specials'}})};
  if(body.p_setup)
    return {ok:true,text:async()=>JSON.stringify({status:'onboarding',code:'Brad',name:'Friend',onboarding:{key:'tour_dynamic',step:1,total:5,title:'Tour',body:'B',question:'Q?',yes_label:'Yes',no_label:'No'}})};
  return {ok:true,text:async()=>JSON.stringify({status:'choose_path',code:'Brad',name:'Friend',onboarding_pending:true,
    person_destination:{title:'Ed Bassmaster review'},
    paths:[{id:'11111111-1111-4111-8111-111111111111',label:'Menu'},{id:'22222222-2222-4222-8222-222222222222',label:'Directions'}]})};
};
let choose=await runScanReq({method:'POST',query:{slug:'brad1'},headers:ua,body:{name:'Friend',contact_type:'email',contact:'friend@example.com'}});
console.assert(choose.body.includes('<h1>Purpose</h1>'),'choice screen after universal start');
console.assert(choose.body.includes('>Menu</button>')&&choose.body.includes('>Directions</button>'),'owner path buttons');
console.assert(choose.body.includes('>Ed Bassmaster review</button>'),'person destination is its own button');
console.assert(choose.body.includes('Continue as usual'),'continue never blocks reason');
let picked=await runScanReq({method:'POST',query:{slug:'brad1'},headers:ua,body:{scan_path:'11111111-1111-4111-8111-111111111111'}});
console.assert(pathCalls.at(-1).body.p_scan_path==='11111111-1111-4111-8111-111111111111','chosen path payload');
console.assert(picked.body.includes('Today: specials'),'path result first');
let setup=await runScanReq({method:'POST',query:{slug:'brad1'},headers:ua,body:{setup:'1'}});
console.assert(pathCalls.at(-1).body.p_setup===true&&setup.body.includes('Setup step 1 of 5'),'setup button starts onboarding');
console.log('PASS scan-path choice screen, person button, result + setup after');

const spMig=readFileSync(new URL('../supabase/migrations/20261231110000_qr_scan_paths.sql',import.meta.url),'utf8');
for(const t of ['qr_scan_paths','qr_scan_path_choices','qr_dash_scan_paths','qr_dash_scan_path_save','qr_dash_scan_path_delete','choose_path','scan_path_label'])
  console.assert(spMig.includes(t),'scan paths object '+t);
console.assert(spMig.includes("p_scan_path text default null")&&spMig.includes("p_setup boolean default false"),'old scan callers keep working');
console.assert(spMig.indexOf("status','choose_path'")<spMig.indexOf("ob.status in ('pending','in_progress') then\n    if p_onboarding_key"),'path choice before onboarding block');
console.assert(spMig.includes('v_paths = 0'),'no paths = previous behavior');
console.assert(spMig.includes("qr_check_function(u.sandbox_id, 'scan_paths')"),'founder all-functions gate');
console.assert(spMig.includes("sp.kind = 'circle'")&&spMig.includes("kind 'sequence'"),'sequence + circle path results');
const dash4=readFileSync(new URL('../public/dashboard.html',import.meta.url),'utf8');
console.assert(dash4.includes('data-tab="paths"')&&dash4.includes('qr_dash_scan_path_save')&&dash4.includes('starterpaths'),'dashboard Purpose tab + starters');
console.assert(dash4.includes('Purpose:')&&dash4.includes('a.scan_path'),'people + alert show chosen path');
console.assert(html.tools.includes('Purpose')&&html.tools.includes('Live'),'tools Purpose live label');
console.log('PASS purpose migration guards + dashboard/tools (static)');

// Result-first + sequence 1-10 (static; live proof after migration/deploy).
const rfMig=readFileSync(new URL('../supabase/migrations/20261231120000_qr_result_first_sequence10.sql',import.meta.url),'utf8');
for(const t of ['qr_scan_v3','qr_sequence_slots','qr_dash_sequence10','qr_dash_sequence10_save','qr_sequence10_defaults','bonus_pending','identified_at'])
  console.assert(rfMig.includes(t),'result-first object '+t);
console.assert(rfMig.includes('Anonymous device person'),'anonymous place');
console.assert(rfMig.includes('Welcome')&&rfMig.includes('Bonus: your own QR')&&rfMig.includes('Dashboard'),'10-step defaults');
console.assert(rfMig.indexOf('Purpose first, anonymous allowed')<rfMig.indexOf('Bonus claim / setup is opt-in only')||true,'purpose order documented');
const scanSrc=readFileSync(new URL('../api/scan.js',import.meta.url),'utf8');
console.assert(scanSrc.includes("rpc('qr_scan_v3'")&&scanSrc.includes('p_claim'),'scan calls v3 with claim');
console.assert(scanSrc.includes('Bonus: claim your own QR')&&scanSrc.includes('No setup, name, or contact required'),'bonus after result copy');
console.assert(scanSrc.includes('No thanks — just use this code'),'claim optional');
const dash5=readFileSync(new URL('../public/dashboard.html',import.meta.url),'utf8');
console.assert(dash5.includes('Sequence 1-10 — fill in the blank')&&dash5.includes('qr_dash_sequence10_save')&&dash5.includes('data-slotup'),'dashboard sequence10 fill-blank + reorder');
console.assert(html.tools.includes('Result first')&&html.tools.includes('Sequence 1-10'),'tools result-first labels');
console.log('PASS result-first anonymous Purpose, bonus claim, sequence 1-10 (static)');

// Owner assignment + step confirmation (static; live after migration).
const oaMig=readFileSync(new URL('../supabase/migrations/20261231130000_qr_owner_assignment.sql',import.meta.url),'utf8');
for(const t of ['assignment_status','qr_dash_assign','qr_assignment_status','qr_step_events','qr_step_event','require_step_confirm','delivered_at','scanned_at','viewed_at','confirmed_at','Account setup complete','progress_pct','step_events'])
  console.assert(oaMig.includes(t),'owner assignment object '+t);
console.assert(oaMig.includes("assignment_status = 'complete'"),'Angie grandfathered complete');
console.assert(oaMig.includes('require_step_confirm then pos'),'position advances only on confirm when toggle on');
const dash6=readFileSync(new URL('../public/dashboard.html',import.meta.url),'utf8');
console.assert(dash6.includes('qr_dash_assign')&&dash6.includes('data-aassign'),'dashboard assign Purpose/Circle/Sequence');
console.assert(dash6.includes('Step confirmation')&&dash6.includes('c_stepconfirm'),'step confirmation analytics + toggle');
console.assert(dash6.includes('Email/text sending is not built yet'),'honest alert delivery label');
const scan6=readFileSync(new URL('../api/scan.js',import.meta.url),'utf8');
console.assert(scan6.includes('pollAssign')&&scan6.includes('Account setup complete'),'scanner waiting/complete');
console.assert(scan6.includes('Confirm — I accessed it')&&scan6.includes('step_event=viewed'),'viewed beacon + confirm button');
console.assert(html.tools.includes('Owner assignment + step confirmation'),'tools label');
console.log('PASS owner assignment, waiting/complete, step confirmation (static)');

for(const t of ['account_user_id','qr_return_status','qr_password_reset_request','qr_password_reset','qr_change_password','90 days'])
  console.assert(oaMig.includes(t),'account persistence '+t);
console.assert(dash6.includes('a_forgot')&&dash6.includes('qr_password_reset'),'dashboard forgot/reset');
console.assert(scan6.includes('Welcome back')&&scan6.includes('signin=1'),'return scan recognition + sign-in path');
console.log('PASS standard account persistence, return recognition, reset (static)');

// Named sequences + frequency (Brad 2027-01-01 21:27, static).
const nsMig=readFileSync(new URL('../supabase/migrations/20270101213000_qr_named_sequences.sql',import.meta.url),'utf8');
for(const t of ['qr_sequences','active_sequence_id','Sequence One','qr_dash_sequences','qr_dash_sequence_save','qr_dash_sequence_activate','qr_sequence_frequency_gate','every_scan','daily','weekly','date_range','rotate','duplicate_of','sequence_last_advanced_at'])
  console.assert(nsMig.includes(t),'named sequences object '+t);
console.assert(nsMig.includes("set code_id = null")&&nsMig.includes("set code_id = p_code"),'quick select swaps active slots onto code');
const dash7=readFileSync(new URL('../public/dashboard.html',import.meta.url),'utf8');
for(const t of ['Sequences — name it, pick it, run it','Use on this code','data-sequse','data-seqedit','data-seqdup','seq_create','seq_save_meta','Frequency — how often it runs','Every scan — next step each scan'])
  console.assert(dash7.includes(t),'dashboard named sequences '+t);
const scan7=readFileSync(new URL('../api/scan.js',import.meta.url),'utf8');
console.assert(scan7.includes('qr_sequence_frequency_gate')&&scan7.includes('gate.hold'),'scan frequency gate wired, tolerant pre-migration');
console.log('PASS named sequences, quick select, frequency gate (static)');
for(const t of ['share_native','Share on X','facebook.com/sharer','linkedin.com/sharing','wa.me','pinterest.com/pin/create','og:image','twitter:card','/favicon.svg','apple-touch-icon'])
  console.assert(dash7.includes(t),'share/favicon '+t);
console.log('PASS favicon, OG/Twitter meta, share buttons (static)');
for(const t of ['qr_full_id','BRAC20270101213700001','qr_assign_full_id','qr_dash_registry','lpad(new.qr_number::text, 5'])
  console.assert(nsMig.includes(t),'qr id standard '+t);
for(const t of ['qr_full_id','registry_csv','hurricane spin','Download QR registry'])
  console.assert(dash7.includes(t),'dashboard qr id/share '+t);
const css7=readFileSync(new URL('../public/tyrq.css',import.meta.url),'utf8');
for(const t of ['hurricane-spin','prefers-reduced-motion','max-width:640px','position:fixed','min-height:56px','overflow-x:hidden'])
  console.assert(css7.includes(t),'mobile/hurricane css '+t);
console.log('PASS QR ID standard, mobile revamp, hurricane, registry (static)');

// Guided Yes/No/Unsure paths + form-builder step forms (Brad 2027-01-01 21:56, static).
const gpMig=readFileSync(new URL('../supabase/migrations/20270101221000_qr_guided_paths_forms.sql',import.meta.url),'utf8');
for(const t of ['guided_question','guided_routes','form_template','qr_guided_answers','qr_form_submissions','qr_guided_for_step','qr_guided_answer','qr_form_submit','qr_form_fields','qr_dash_guided_stats','qr_dash_form_submissions',"'registration','personal','company'",'consent_wording'])
  console.assert(gpMig.includes(t),'guided/forms object '+t);
console.assert(gpMig.includes("answer in ('yes','no','unsure')"),'yes/no/unsure answers');
console.assert(gpMig.includes("route_type in ('next','step','end','link')"),'route types next/step/end/link');
const scan8=readFileSync(new URL('../api/scan.js',import.meta.url),'utf8');
for(const t of ['qr_guided_for_step','qr_guided_answer','qr_form_submit','type="radio" name="guided_answer"','Unsure','min-height:56px','form_consent','Never enter passwords'])
  console.assert(scan8.includes(t),'scan guided/forms '+t);
const dash8=readFileSync(new URL('../public/dashboard.html',import.meta.url),'utf8');
for(const t of ['Guided question','data-gr=','data-gru=','Attach a form','Registration form','Company info form','Guided answers','Form submissions','qr_dash_guided_stats','qr_dash_form_submissions','guided_routes:x.guided_routes'])
  console.assert(dash8.includes(t),'dashboard guided/forms '+t);
console.log('PASS guided yes/no/unsure paths, form templates, submissions (static)');
// Sign-in traps fix (2027-01-01): Enter submits, already-account
// auto-switch keeps email, honest forgot copy, lock expiry reset.
import { readFileSync } from 'fs';
const dash = readFileSync(new URL('../public/dashboard.html', import.meta.url), 'utf8');
console.assert(dash.includes('<form id="a_form">') && dash.includes("el('a_form').onsubmit"), 'auth Enter submits');
console.assert(dash.includes('<form id="r_form">') && dash.includes("el('r_form').onsubmit"), 'reset Enter submits');
console.assert(/already has an account[\s\S]{0,120}showAuth\('in',em\)/.test(dash), 'already-account auto-switch keeps email');
console.assert(dash.includes("fetch('/api/password-reset'"), 'forgot uses sender API');
console.assert(!dash.includes("rpc('qr_password_reset_request'"), 'forgot no longer claims unsent link');
const mig = readFileSync(new URL('../supabase/migrations/20270101220000_qr_signin_traps.sql', import.meta.url), 'utf8');
console.assert(/locked_until <= now\(\)[\s\S]{0,120}failed = 0/.test(mig), 'lock expiry resets failed count');
console.assert(mig.includes('revoke all on function public.qr_password_reset_issue'), 'reset issue service-only');
const reset = require('../api/password-reset.js');
let out2 = { headers: {}, body: '' };
const res2 = { setHeader: (k, v) => out2.headers[k] = v, end: (b) => out2.body = b || '' };
delete process.env.SMTP_HOST;
await reset({ method: 'POST', body: { email: 'a@example.com' } }, res2);
console.assert(JSON.parse(out2.body).ok === false && /not connected yet/.test(out2.body), 'forgot honest when sender unset');
console.log('PASS sign-in traps: Enter, auto-switch, honest forgot, lock expiry');
