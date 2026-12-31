-- TyRQ founder seats (Brad, 2026-12-31): free, ALL functions, 3 codes,
-- first 100 founder accounts/sandboxes only. Supersedes forever-free
-- one-code/each-function-once for founder signups. Paid $9.99/mo 10 codes
-- remains coming soon; billing NOT faked. Apply AFTER circles migration.
-- Existing user sandboxes grandfathered as founders, oldest first, counted
-- honestly in the 100. After 100: waitlist, no account/code, no charge.
-- Counter format everywhere: remaining/100 left (real DB count).

alter table public.qr_sandboxes
  add column if not exists founder_seat int unique check (founder_seat between 1 and 100),
  add column if not exists founder_claimed_at timestamptz;

create table if not exists public.qr_waitlist (
  email text primary key, display_name text,
  created_at timestamptz not null default now()
);
alter table public.qr_waitlist enable row level security;

with ranked as (
  select s.id, row_number() over (order by s.created_at, s.id) as rn
  from public.qr_sandboxes s
  where exists (select 1 from public.qr_users u where u.sandbox_id = s.id)
)
update public.qr_sandboxes s
   set founder_seat = r.rn, founder_claimed_at = coalesce(s.founder_claimed_at, now())
  from ranked r
 where s.id = r.id and r.rn <= 100 and s.founder_seat is null;

create or replace function public.qr_founder_status() returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select jsonb_build_object('total',100,
    'claimed',(select count(*) from public.qr_sandboxes where founder_seat is not null),
    'remaining',greatest(0,100-(select count(*) from public.qr_sandboxes where founder_seat is not null)),
    'label',greatest(0,100-(select count(*) from public.qr_sandboxes where founder_seat is not null))::text || '/100 left',
    'open',(select count(*) from public.qr_sandboxes where founder_seat is not null) < 100)
$$;

create or replace function public.qr_is_founder(p_sandbox uuid) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select founder_seat is not null from public.qr_sandboxes where id=p_sandbox),false)
$$;

create or replace function public.qr_has_all_access(p_sandbox uuid) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select public.qr_is_paid(p_sandbox) or public.qr_is_founder(p_sandbox)
$$;

create or replace function public.qr_plan_limits(p_sandbox uuid) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare v_paid boolean := public.qr_is_paid(p_sandbox); v_extra int; v_seat int;
begin
  select coalesce(extra_codes,0), founder_seat into v_extra, v_seat from public.qr_sandboxes where id=p_sandbox;
  if v_paid then
    return jsonb_build_object('plan','paid','code_limit',10+coalesce(v_extra,0),'custom_slug',true,
      'analytics','full','functions_once',false,'all_functions',true,'price_monthly',9.99,
      'extra_code_monthly',2.50,'founder',public.qr_founder_status());
  end if;
  if v_seat is not null then
    return jsonb_build_object('plan','founder','code_limit',3,'custom_slug',true,
      'analytics','full','functions_once',false,'all_functions',true,'founder_seat',v_seat,
      'price_monthly',0,'paid_price_monthly',9.99,'paid_codes',10,'extra_code_monthly',2.50,
      'founder',public.qr_founder_status());
  end if;
  return jsonb_build_object('plan','waitlist','code_limit',0,'custom_slug',false,
    'analytics','none','functions_once',true,'all_functions',false,'price_monthly',0,
    'paid_price_monthly',9.99,'paid_codes',10,'extra_code_monthly',2.50,
    'founder',public.qr_founder_status());
end $$;

create or replace function public.qr_check_function(p_sandbox uuid, p_key text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public.qr_has_all_access(p_sandbox) then return; end if;
  raise exception 'Founder seats are full or this account has no founder seat. Paid ($9.99/mo, 10 codes, all access) is coming soon.';
end $$;

create or replace function public.qr_auth(p_email text, p_password text, p_name text default null, p_signup boolean default false)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_email text := lower(btrim(coalesce(p_email,''))); u public.qr_users; v_sb uuid; v_seat int; v_claimed int;
begin
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Enter a valid email address'; end if;
  if coalesce(length(p_password),0) < 8 then raise exception 'Password must be at least 8 characters'; end if;
  select * into u from public.qr_users where email = v_email;
  if p_signup then
    if found then raise exception 'That email already has an account. Sign in instead.'; end if;
    insert into public.qr_users(email, pass_hash, display_name)
    values (v_email, crypt(p_password, gen_salt('bf')), nullif(btrim(coalesce(p_name,'')),''))
    returning * into u;
    perform pg_advisory_xact_lock(hashtext('tyrq_founder_seats'));
    select count(*) into v_claimed from public.qr_sandboxes where founder_seat is not null;
    if v_claimed >= 100 then
      insert into public.qr_waitlist(email,display_name) values (v_email,nullif(btrim(coalesce(p_name,'')),''))
      on conflict (email) do update set display_name=excluded.display_name;
      delete from public.qr_users where id=u.id;
      return jsonb_build_object('waitlisted',true,'email',v_email,
        'message','All 100 founder seats are claimed. You are on the waitlist — paid plans ($9.99/mo, 10 codes) are coming soon and nothing is charged today.',
        'founder',public.qr_founder_status());
    end if;
    v_seat := v_claimed + 1;
    insert into public.qr_sandboxes(owner_user_id, owner_email, display_name, founder_seat, founder_claimed_at)
    values (u.id, u.email, u.display_name, v_seat, now()) returning id into v_sb;
    insert into public.qr_sandbox_members(sandbox_id, user_id, role) values (v_sb, u.id, 'owner');
    update public.qr_users set sandbox_id = v_sb where id = u.id returning * into u;
    perform public.qr_template_code(v_sb, u.display_name);
  else
    if not found or u.pass_hash <> crypt(p_password, u.pass_hash) then
      if found then
        update public.qr_users set failed = failed + 1,
          locked_until = case when failed + 1 >= 10 then now() + interval '15 minutes' else locked_until end
        where id = u.id;
      end if;
      raise exception 'Email or password did not match' using errcode = '42501';
    end if;
    if u.locked_until is not null and u.locked_until > now() then
      raise exception 'Too many tries. Wait 15 minutes and sign in again.' using errcode = '42501';
    end if;
    update public.qr_users set failed = 0, locked_until = null where id = u.id;
  end if;
  return jsonb_build_object('token', public.qr_new_session(u.id), 'email', u.email,
    'name', u.display_name, 'sandbox_id', u.sandbox_id,
    'limits', public.qr_plan_limits(u.sandbox_id), 'founder', public.qr_founder_status());
end $$;

create or replace function public.qr_dash_save(p_token text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  v_id uuid := nullif(p->>'id','')::uuid; v_slug text; e jsonb; n int;
  v_paid boolean := public.qr_has_all_access(u.sandbox_id);
  v_limit int := (public.qr_plan_limits(u.sandbox_id)->>'code_limit')::int;
  v_keys text[] := '{}'; k text; v_old_n int := 0;
begin
  if nullif(btrim(coalesce(p->>'name','')),'') is null then raise exception 'A name is required'; end if;
  n := coalesce(jsonb_array_length(p->'steps'),0);
  if n < 1 or n > 20 then raise exception 'A code needs 1 to 20 steps'; end if;
  for e in select * from jsonb_array_elements(p->'steps') loop
    if e->>'kind' not in ('link','message','file','sms','call','email') then raise exception 'Unknown step kind'; end if;
    if e->>'kind' = 'link' and coalesce(e->>'url','') !~ '^https?://' then raise exception 'Link steps need an https:// address'; end if;
    if e->>'kind' = 'email' and coalesce(e->>'url','') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Email steps need a valid email address'; end if;
    if e->>'kind' in ('sms','call') and length(regexp_replace(coalesce(e->>'phone',''),'\D','','g')) < 7 then raise exception 'Text/call steps need a full phone number'; end if;
  end loop;

  if v_id is null then
    if (select count(*) from public.qr_codes where sandbox_id = u.sandbox_id) >= v_limit then
      if v_paid then
        raise exception 'Paid limit reached: % codes. Extra codes are $2.50/mo each.', v_limit;
      else
        raise exception 'Founder access is 3 codes, all functions free. Paid is $9.99/mo for 10 codes, all access (extra codes $2.50/mo each) — coming soon.';
      end if;
    end if;
    if nullif(btrim(coalesce(p->>'slug','')),'') is not null then
      if not v_paid then
        raise exception 'Custom names need founder or paid access. Founder seats: see qr.omegaui.com for seats left.';
      end if;
      v_slug := lower(btrim(p->>'slug'));
      if not public.qr_slug_ok(v_slug) then raise exception 'Slug must be 3-32 chars: lowercase letters, numbers, hyphens, and not reserved'; end if;
      if exists (select 1 from public.qr_codes where slug = v_slug) then raise exception 'That slug is already taken'; end if;
    else
      loop
        v_slug := substr(md5(random()::text || clock_timestamp()::text),1,6);
        exit when not exists (select 1 from public.qr_codes where slug = v_slug);
      end loop;
    end if;
    -- Creating with a function counts as that function's one free use.
    select coalesce(array_agg(distinct 'step_' || (x->>'kind')),'{}')
      into v_keys from jsonb_array_elements(p->'steps') x;
    if n > 1 then v_keys := v_keys || 'sequential_steps'; end if;
    foreach k in array v_keys loop perform public.qr_check_function(u.sandbox_id, k); end loop;
    insert into public.qr_codes(slug,name,mode,ask_name,at_end,paused,sandbox_id)
    values (v_slug, btrim(p->>'name'), coalesce(p->>'mode','personal'),
      coalesce((p->>'ask_name')::boolean,true), coalesce(p->>'at_end','stay'),
      coalesce((p->>'paused')::boolean,false), u.sandbox_id)
    returning id into v_id;
  else
    select count(*) into v_old_n from public.qr_steps where code_id = v_id;
    if not exists (select 1 from public.qr_codes where id=v_id and sandbox_id=u.sandbox_id) then
      raise exception 'Code not found in your dashboard';
    end if;
    -- A function is spent when its steps actually change (template message
    -- untouched does not spend message). Pause/name/ask-name never gated.
    select coalesce(array_agg(distinct 'step_' || kind),'{}') into v_keys from (
      select x->>'kind' as kind from jsonb_array_elements(p->'steps') x
      group by x->>'kind'
      having jsonb_agg(jsonb_build_object('kind',x->>'kind','title',nullif(x->>'title',''),
                 'body',nullif(x->>'body',''),'url',nullif(x->>'url',''),
                 'phone',nullif(x->>'phone',''),'file_id',nullif(x->>'file_id',''))
               order by jsonb_build_object('kind',x->>'kind','title',nullif(x->>'title',''),
                 'body',nullif(x->>'body',''),'url',nullif(x->>'url',''),
                 'phone',nullif(x->>'phone',''),'file_id',nullif(x->>'file_id',''))::text)
             is distinct from coalesce((
        select jsonb_agg(jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,
                 'url',s.url,'phone',s.phone,'file_id',s.file_id) order by
                 jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,
                 'url',s.url,'phone',s.phone,'file_id',s.file_id)::text)
        from public.qr_steps s where s.code_id = v_id and s.kind = x->>'kind'),'[]'::jsonb)
    ) changed;
    if n > 1 and v_old_n <= 1 then v_keys := v_keys || 'sequential_steps'; end if;
    foreach k in array v_keys loop perform public.qr_check_function(u.sandbox_id, k); end loop;
    update public.qr_codes set name=btrim(p->>'name'), mode=coalesce(p->>'mode',mode),
      ask_name=coalesce((p->>'ask_name')::boolean,ask_name), at_end=coalesce(p->>'at_end',at_end),
      paused=coalesce((p->>'paused')::boolean,paused)
     where id=v_id and sandbox_id=u.sandbox_id returning slug into v_slug;
  end if;
  delete from public.qr_steps where code_id = v_id;
  insert into public.qr_steps(code_id,position,kind,title,body,url,phone,file_id)
  select v_id, t.ord, t.e->>'kind', nullif(t.e->>'title',''), nullif(t.e->>'body',''),
         nullif(t.e->>'url',''), nullif(t.e->>'phone',''), nullif(t.e->>'file_id','')::uuid
    from jsonb_array_elements(p->'steps') with ordinality as t(e,ord);
  foreach k in array v_keys loop perform public.qr_record_function(u.sandbox_id, k); end loop;
  return jsonb_build_object('id',v_id,'slug',v_slug,'limits',public.qr_plan_limits(u.sandbox_id));
end $$;

create or replace function public.qr_dash_get(p_token text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); c public.qr_codes;
  v_paid boolean := public.qr_has_all_access(u.sandbox_id);
begin
  select * into c from public.qr_codes where id = p_id and sandbox_id = u.sandbox_id;
  if not found then return null; end if;
  return jsonb_build_object(
    'code', to_jsonb(c),
    'limits', public.qr_plan_limits(u.sandbox_id),
    'steps', coalesce((select jsonb_agg(jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id,
        'file_name',(select f.name from public.qr_files f where f.id=s.file_id)) order by s.position)
      from public.qr_steps s where s.code_id=c.id), '[]'::jsonb),
    'totals', case when v_paid then jsonb_build_object(
      'scans',(select count(*) from public.qr_scans where code_id=c.id),
      'people',(select count(*) from public.qr_people where code_id=c.id),
      'today',(select count(*) from public.qr_scans where code_id=c.id and at > now() - interval '24 hours')))
      else jsonb_build_object(
      'scans',(select count(*) from public.qr_scans where code_id=c.id)) end,
    'by_day', case when v_paid then coalesce((select jsonb_agg(jsonb_build_object('day',d,'scans',n) order by d)
      from (select (at at time zone 'America/New_York')::date as d, count(*) as n from public.qr_scans
            where code_id=c.id and at > now() - interval '30 days' group by 1) t), '[]'::jsonb)
      else '[]'::jsonb end,
    'recent', case when v_paid then coalesce((select jsonb_agg(jsonb_build_object('at',n.at,'position',n.position,'kind',n.kind,'device',n.device,
        'place',nullif(concat_ws(', ',n.city,n.region,n.country),''),'name',(select p.name from public.qr_people p where p.id=n.person_id)) order by n.at desc)
      from (select * from public.qr_scans where code_id=c.id order by at desc limit 50) n), '[]'::jsonb)
      else '[]'::jsonb end,
    'people', coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'scans',p.scan_count,'device',p.device,
        'last_seen',p.last_seen,'destination_url',p.destination_url,'destination_title',p.destination_title,
        'contact_email',p.contact_email,'contact_phone',p.contact_phone,
        'consent_channel',p.consent_channel,'consent_at',p.consent_at,
        'consent_source',p.consent_source,'consent_wording',p.consent_wording,
        'onboarding',(select jsonb_build_object('status',o.status,'current_key',o.current_key,
          'answers',o.answers,'own_code_slug',o.own_code_slug,
          'started_at',o.started_at,'completed_at',o.completed_at)
          from public.qr_onboarding o where o.person_id = p.id),
        'messages', coalesce((select jsonb_agg(jsonb_build_object('direction',m.direction,'body',m.body,'at',m.at) order by m.at)
          from (select * from public.qr_messages where person_id = p.id order by at desc limit 20) m), '[]'::jsonb))
        order by p.last_seen desc)
      from (select * from public.qr_people where code_id=c.id order by last_seen desc limit 500) p), '[]'::jsonb));
end $$;

create or replace function public.qr_onboarding_payload(p_key text) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare v_left int := (public.qr_founder_status()->>'remaining')::int;
begin
  return case p_key
    when 'tour_dynamic' then jsonb_build_object('key',p_key,'step',1,'total',5,
      'title','This code can change where it goes',
      'body','The printed picture never changes. The owner can change the destination behind it any time, and the same code follows. No app needed to scan.',
      'question','Want the 30-second tour of how this works?',
      'yes_label','Yes, show me','no_label','No, take me to the destination')
    when 'tour_sequence' then jsonb_build_object('key',p_key,'step',2,'total',5,
      'title','Each scan can move to the next step',
      'body','A code can hold a sequence. Scan once, get step one. Scan again, get what is next. Your place is yours — it does not move anyone else.',
      'question','Keep going?',
      'yes_label','Yes','no_label','No, take me to the destination')
    when 'want_messages' then jsonb_build_object('key',p_key,'step',3,'total',5,
      'title','The owner can message you here',
      'body','Messages land in your QR inbox (Send), opened from this same code. No app to install. You already chose how they may contact you when you joined.',
      'question','Do you want messages in your QR inbox?',
      'yes_label','Yes','no_label','No messages')
    when 'want_own_code' then jsonb_build_object('key',p_key,'step',4,'total',5,
      'title','You can have your own code',
      'body','Founder access is free with all functions and 3 codes — ' || v_left || '/100 left. Sign up now to claim a seat. Paid is $9.99/mo for 10 codes, coming soon. No card to start.',
      'question','Do you want your own free code?',
      'yes_label','Yes, set mine up','no_label','No thanks')
    when 'want_account' then jsonb_build_object('key',p_key,'step',5,'total',5,
      'title','Your dashboard keeps your code',
      'body','A founder account gives you your own dashboard: 3 codes, every function, full analytics. ' || v_left || '/100 left. You set a password next — that is the whole setup.',
      'question','Create your free dashboard account?',
      'yes_label','Yes, create it','no_label','Not now')
    when 'account' then jsonb_build_object('key',p_key,'step',5,'total',5,
      'title','Set your password',
      'body','Your name and contact are filled in from joining. Set a password and your free code is created for you, ready to print or save.',
      'question','Create my free account',
      'yes_label','Create my free account','no_label','Not now')
    else jsonb_build_object('key',p_key)
  end
$$;

-- After real qr_auth signup/sign-in, link this scanner to their account and
-- report their own template code. Device must match the joined person.
create or replace function public.qr_onboarding_claim(p_slug text, p_device uuid, p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  c public.qr_codes; p public.qr_people; v_slug text;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then raise exception 'Code not found'; end if;
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  if not found then raise exception 'Scan the code and join first'; end if;
  select slug into v_slug from public.qr_codes
   where sandbox_id = u.sandbox_id order by created_at limit 1;
  if v_slug is null then
    perform public.qr_template_code(u.sandbox_id, u.display_name);
    select slug into v_slug from public.qr_codes
     where sandbox_id = u.sandbox_id order by created_at limit 1;
  end if;
  insert into public.qr_onboarding(person_id, code_id, status, current_key, account_user_id, own_code_slug, completed_at)
  values (p.id, c.id, 'account_created', null, u.id, v_slug, now())
  on conflict (person_id) do update
    set status = 'account_created', current_key = null,
        account_user_id = u.id, own_code_slug = v_slug,
        completed_at = now(), updated_at = now();
  return jsonb_build_object('ok',true,'own_code_slug',v_slug,
    'own_code_url','https://qr.omegaui.com/r/' || v_slug,
    'email',u.email,'name',u.display_name,'limits',public.qr_plan_limits(u.sandbox_id));
  end;
end $$;

grant execute on function public.qr_founder_status() to anon, authenticated;
revoke execute on function public.qr_is_founder(uuid) from public, anon, authenticated;
revoke execute on function public.qr_has_all_access(uuid) from public, anon, authenticated;
