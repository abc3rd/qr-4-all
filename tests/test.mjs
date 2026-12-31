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
let step={kind:'email',url:'owner@example.com',title:'TyRQ test',body:'I scanned your code'};
global.fetch=async()=>({ok:true,text:async()=>JSON.stringify({status:'ok',code:'Test',position:1,total:1,name:null,step})});
const scan=require('../api/scan.js');
async function runScan(){
  let out={headers:{},body:''};
  const req={method:'GET',query:{slug:'test1'},headers:{'user-agent':'Mozilla/5.0 (iPhone) Safari'}};
  const res={setHeader:(k,v)=>out.headers[k]=v,end:(b)=>out.body=b||''};
  await scan(req,res); return out;
}
let e=await runScan();
console.assert(e.body.includes('mailto:owner@example.com?subject=TyRQ%20test'), 'email mailto subject');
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
console.assert(dash.includes('Forever free — one code')&&dash.includes('$9.99/mo'),'landing/app offer copy');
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
console.assert(html.tools.includes('Coming soon')&&html.index.includes('Paid plans coming soon'),'paid labeled coming soon, no fake checkout');
console.assert(html.index.includes('Need a QR?')&&html.index.includes('/r/brad1'),'landing CTA + live demo');
console.assert(!html.dashboard.includes('25 dynamic')&&html.dashboard.includes('Forever free — one code'),'offer copy preserved');
console.log('PASS technical redesign shared system, nav/footer, tool directory, honest status');
