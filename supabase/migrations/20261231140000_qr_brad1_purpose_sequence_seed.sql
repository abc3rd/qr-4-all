-- Brad live test 2026-12-31: fresh scanner on brad1 got legacy
-- "Thanks for scanning" because brad1 had 0 Purpose buttons and
-- 0 Sequence 1-10 slots, so qr_scan_v3 fell back to legacy steps.
-- Seed brad1 only: Purpose buttons + Sequence 1-10 defaults.
-- Idempotent: only inserts when none exist. Legacy steps untouched.
do $$
declare c public.qr_codes;
begin
  select * into c from public.qr_codes where slug='brad1';
  if not found then raise exception 'brad1 not found'; end if;
  if not exists (select 1 from public.qr_scan_paths where code_id=c.id) then
    insert into public.qr_scan_paths(code_id,label,kind,title,body,url,sort_order,enabled) values
      (c.id,'Tools','link','Tools',null,'https://myqr.omegaui.com/tools',1,true),
      (c.id,'Dashboard','link','Dashboard',null,'https://myqr.omegaui.com/dashboard',2,true),
      (c.id,'Offer','message','Founder offer','Founder access free: all functions, 3 codes, first 100 seats only. Claim your bonus QR to get your own code.',null,3,true),
      (c.id,'Help','link','Help',null,'https://myqr.omegaui.com/help',4,true);
  end if;
  if not exists (select 1 from public.qr_sequence_slots where code_id=c.id) then
    insert into public.qr_sequence_slots(code_id,position,kind,title,body,value)
    select c.id,(x->>'position')::int,x->>'kind',x->>'title',x->>'body',coalesce(x->>'value','')
    from jsonb_array_elements(public.qr_sequence10_defaults()) x;
  end if;
end $$;
