-- Generic email step for every code owner/sandbox. No address is hardcoded:
-- the owner sets the address per step (stored in qr_steps.url, subject in
-- title, prefilled message in body, reusing existing columns/functions).
alter table public.qr_steps drop constraint qr_steps_kind_check;
alter table public.qr_steps add constraint qr_steps_kind_check
  check (kind in ('link','message','file','sms','call','email'));
