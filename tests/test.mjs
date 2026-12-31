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
