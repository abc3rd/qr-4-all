import fs from 'fs';import assert from 'assert';
const mig=fs.readFileSync('supabase/migrations/20270101224500_qr_sequence_advance_email_sms.sql','utf8');
const dash=fs.readFileSync('public/dashboard.html','utf8');
assert(!mig.includes("last_seen>now()-interval '8 seconds'"),'8s last_seen hold gone');
assert(mig.includes("sequence_last_advanced_at>now()-interval '3 seconds'"),'advance-keyed hold');
assert(mig.includes("'email','sms','call'"),'email/sms/call slots');
assert(mig.includes('qr_selftest'),'selftest');
assert(dash.includes('Test scan — full check')&&dash.includes("email:'Email an address'"),'dashboard');
console.log('PASS');
