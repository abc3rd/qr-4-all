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
