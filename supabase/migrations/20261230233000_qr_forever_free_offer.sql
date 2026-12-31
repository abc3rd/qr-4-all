-- TyRQ forever-free offer enforcement (Brad grill, 2026-12-30 night).
-- Forever free: ONE code, assigned name (slug), live scan-count only,
-- each function one time, then paid to keep using it.
-- Paid (billing checkout NOT in this slice; plan flags set by billing later):
-- $9.99/mo, 10 codes, all access; extra codes $2.50/mo each (extra_codes).
-- Server-side enforcement in RPCs, not UI only. Generic every sandbox.
-- Existing sandboxes with >1 code are grandfathered (nothing deleted);
-- they simply cannot create more while free. Unowned/legacy codes untouched.

alter table public.qr_sandboxes
  add column if not exists plan text not null default 'free'
    check (plan in ('free','paid')),
  add column if not exists paid_until timestamptz,
  add column if not exists extra_codes int not null default 0
    check (extra_codes >= 0);

create table if not exists public.qr_function_uses (
  sandbox_id uuid not null references public.qr_sandboxes(id) on delete cascade,
  function_key text not null,
  used_at timestamptz not null default now(),
  primary key (sandbox_id, function_key)
);
alter table public.qr_function_uses enable row level security;

create table if not exists public.qr_owner_alerts (
  id uuid primary key default gen_random_uuid(),
  sandbox_id uuid not null references public.qr_sandboxes(id) on delete cascade,
  code_id uuid references public.qr_codes(id) on delete cascade,
  person_id uuid references public.qr_people(id) on delete cascade,
  kind text not null default 'first_new_person',
  created_at timestamptz not null default now(),
  read_at timestamptz,
  unique (person_id, kind)
);
alter table public.qr_owner_alerts enable row level security;

create or replace function public.qr_is_paid(p_sandbox uuid) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select plan = 'paid' and (paid_until is null or paid_until > now())
                   from public.qr_sandboxes where id = p_sandbox), false)
$$;

create or replace function public.qr_plan_limits(p_sandbox uuid) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare v_paid boolean := public.qr_is_paid(p_sandbox); v_extra int;
begin
  select coalesce(extra_codes,0) into v_extra from public.qr_sandboxes where id = p_sandbox;
  if v_paid then
    return jsonb_build_object('plan','paid','code_limit',10 + coalesce(v_extra,0),
      'custom_slug',true,'analytics','full','functions_once',false,
      'price_monthly',9.99,'extra_code_monthly',2.50);
  end if;
  return jsonb_build_object('plan','free','code_limit',1,
    'custom_slug',false,'analytics','scan_count','functions_once',true,
    'price_monthly',0,'paid_price_monthly',9.99,'paid_codes',10,
    'extra_code_monthly',2.50);
end $$;

-- Free: each function one time. Raises with the paid offer when spent.
create or replace function public.qr_check_function(p_sandbox uuid, p_key text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public.qr_is_paid(p_sandbox) then return; end if;
  if exists (select 1 from public.qr_function_uses
             where sandbox_id = p_sandbox and function_key = p_key) then
    raise exception 'Forever-free: you already used % once. Paid keeps every function open: $9.99/mo, 10 codes, all access (extra codes $2.50/mo each).', p_key;
  end if;
end $$;

create or replace function public.qr_record_function(p_sandbox uuid, p_key text) returns void
language sql security definer set search_path = public, extensions as $$
  insert into public.qr_function_uses(sandbox_id, function_key)
  values (p_sandbox, p_key) on conflict do nothing
$$;

-- Template sandbox first QR: assigned slug, ready to name/edit, no setup.
create or replace function public.qr_template_code(p_sandbox uuid, p_name text default null)
returns uuid language plpgsql security definer set search_path = public, extensions as $$
declare v_slug text; v_id uuid;
begin
  select id into v_id from public.qr_codes where sandbox_id = p_sandbox order by created_at limit 1;
  if found then return v_id; end if;
  loop
    v_slug := substr(md5(random()::text || clock_timestamp()::text),1,6);
    exit when not exists (select 1 from public.qr_codes where slug = v_slug);
  end loop;
  insert into public.qr_codes(slug,name,mode,ask_name,at_end,paused,sandbox_id)
  values (v_slug, coalesce(nullif(btrim(coalesce(p_name,'')),''),'My QR'),
          'personal', true, 'stay', false, p_sandbox)
  returning id into v_id;
  insert into public.qr_steps(code_id,position,kind,title,body)
  values (v_id,1,'message','Thanks for scanning!','Thanks for scanning - more coming soon.');
  return v_id;
end $$;

-- Backfill: existing account sandboxes with no code get their template QR.
do $$
declare r record;
begin
  for r in select s.id, s.display_name from public.qr_sandboxes s
           where exists (select 1 from public.qr_users u where u.sandbox_id = s.id)
             and not exists (select 1 from public.qr_codes c where c.sandbox_id = s.id)
  loop
    perform public.qr_template_code(r.id, r.display_name);
  end loop;
end $$;

-- Signup now creates template sandbox + first QR automatically.
create or replace function public.qr_auth(p_email text, p_password text, p_name text default null, p_signup boolean default false)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_email text := lower(btrim(coalesce(p_email,''))); u public.qr_users; v_sb uuid;
begin
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Enter a valid email address'; end if;
  if coalesce(length(p_password),0) < 8 then raise exception 'Password must be at least 8 characters'; end if;
  select * into u from public.qr_users where email = v_email;
  if p_signup then
    if found then raise exception 'That email already has an account. Sign in instead.'; end if;
    insert into public.qr_users(email, pass_hash, display_name)
    values (v_email, crypt(p_password, gen_salt('bf')), nullif(btrim(coalesce(p_name,'')),''))
    returning * into u;
    insert into public.qr_sandboxes(owner_user_id, owner_email, display_name)
    values (u.id, u.email, u.display_name) returning id into v_sb;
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
    'limits', public.qr_plan_limits(u.sandbox_id));
end $$;

create or replace function public.qr_me(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return jsonb_build_object('email', u.email, 'name', u.display_name,
    'sandbox_id', u.sandbox_id, 'limits', public.qr_plan_limits(u.sandbox_id),
    'alerts_unread', (select count(*) from public.qr_owner_alerts
                      where sandbox_id = u.sandbox_id and read_at is null),
    'functions_used', coalesce((select jsonb_agg(function_key order by used_at)
                      from public.qr_function_uses where sandbox_id = u.sandbox_id),'[]'::jsonb));
end $$;

create or replace function public.qr_dash_alerts(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id',a.id,'kind',a.kind,'at',a.created_at,'read',a.read_at is not null,
      'person_name',(select p.name from public.qr_people p where p.id=a.person_id),
      'code_name',(select c.name from public.qr_codes c where c.id=a.code_id),
      'code_slug',(select c.slug from public.qr_codes c where c.id=a.code_id))
      order by a.created_at desc)
    from (select * from public.qr_owner_alerts where sandbox_id = u.sandbox_id
          order by created_at desc limit 50) a), '[]'::jsonb);
end $$;

create or replace function public.qr_dash_alerts_read(p_token text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  update public.qr_owner_alerts set read_at = now()
   where sandbox_id = u.sandbox_id and read_at is null;
end $$;

-- Create/update with forever-free enforcement.
create or replace function public.qr_dash_save(p_token text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  v_id uuid := nullif(p->>'id','')::uuid; v_slug text; e jsonb; n int;
  v_paid boolean := public.qr_is_paid(u.sandbox_id);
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
        raise exception 'Forever-free is one code. Paid is $9.99/mo for 10 codes, all access (extra codes $2.50/mo each).';
      end if;
    end if;
    if nullif(btrim(coalesce(p->>'slug','')),'') is not null then
      if not v_paid then
        raise exception 'Forever-free uses an assigned name. Custom names are paid: $9.99/mo, 10 codes, all access.';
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

create or replace function public.qr_dash_person_destination(p_token text, p_person uuid, p_url text, p_title text default null)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); v_cur text;
begin
  if nullif(btrim(coalesce(p_url,'')),'') is not null and btrim(p_url) !~ '^https?://' then
    raise exception 'Destination must start with https://';
  end if;
  select pp.destination_url into v_cur from public.qr_people pp
   where pp.id = p_person
     and exists (select 1 from public.qr_codes c where c.id=pp.code_id and c.sandbox_id=u.sandbox_id);
  if not found then raise exception 'Person not found in your dashboard'; end if;
  -- Setting/changing a person destination is one free use; clearing is free.
  if nullif(btrim(coalesce(p_url,'')),'') is not null
     and btrim(p_url) is distinct from v_cur then
    perform public.qr_check_function(u.sandbox_id, 'person_destination');
    perform public.qr_record_function(u.sandbox_id, 'person_destination');
  end if;
  update public.qr_people pp
     set destination_url = nullif(btrim(coalesce(p_url,'')),''),
         destination_title = nullif(btrim(coalesce(p_title,'')),''),
         last_seen = now() - interval '1 minute'
   where pp.id = p_person;
end $$;

create or replace function public.qr_dash_send_message(p_token text, p_person uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); v_code uuid;
begin
  if nullif(btrim(coalesce(p_body,'')),'') is null then raise exception 'Message is empty'; end if;
  select pp.code_id into v_code from public.qr_people pp
   where pp.id = p_person
     and exists (select 1 from public.qr_codes c where c.id = pp.code_id and c.sandbox_id = u.sandbox_id);
  if not found then raise exception 'Person not found in your dashboard'; end if;
  perform public.qr_check_function(u.sandbox_id, 'send_message');
  insert into public.qr_messages(code_id, person_id, direction, body)
  values (v_code, p_person, 'owner_to_person', left(btrim(p_body),1000));
  perform public.qr_record_function(u.sandbox_id, 'send_message');
  return jsonb_build_object('ok', true);
end $$;

-- Analytics: free = live scan count only. Paid = full.
create or replace function public.qr_dash_get(p_token text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); c public.qr_codes;
  v_paid boolean := public.qr_is_paid(u.sandbox_id);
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
        'messages', coalesce((select jsonb_agg(jsonb_build_object('direction',m.direction,'body',m.body,'at',m.at) order by m.at)
          from (select * from public.qr_messages where person_id = p.id order by at desc limit 20) m), '[]'::jsonb))
        order by p.last_seen desc)
      from (select * from public.qr_people where code_id=c.id order by last_seen desc limit 500) p), '[]'::jsonb));
end $$;

-- qr_scan_v2: same first-scan opt-in, plus owner alert on first new person.
create or replace function public.qr_scan_v2(
  p_slug text, p_device uuid, p_name text default null, p_tag text default null,
  p_meta jsonb default '{}'::jsonb, p_contact_type text default null,
  p_contact text default null, p_consent_wording text default null,
  p_consent_source text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; s public.qr_steps;
  total int; pos int; nk text; nm text; contact text; channel text;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then return jsonb_build_object('status','not_found'); end if;
  if c.paused then return jsonb_build_object('status','paused','code',c.name); end if;
  select count(*) into total from public.qr_steps where code_id = c.id;
  if total = 0 then return jsonb_build_object('status','empty','code',c.name); end if;

  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  if not found then
    if c.ask_name and c.mode = 'personal' then
      nm := nullif(btrim(coalesce(p_name,'')),'');
      if nm is null then return jsonb_build_object('status','need_name','code',c.name); end if;
      nm := left(nm, 40);
      contact := nullif(btrim(coalesce(p_contact,'')),'');
      if p_contact_type = 'email' then
        if contact is null or lower(contact) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
          return jsonb_build_object('status','need_name','code',c.name,'error','Enter a valid email address.');
        end if;
        contact := lower(contact); channel := 'qr_profile_email';
      elsif p_contact_type = 'phone' then
        if contact is null or length(regexp_replace(contact,'\D','','g')) not between 10 and 15 then
          return jsonb_build_object('status','need_name','code',c.name,'error','Enter a full mobile number.');
        end if;
        contact := case when left(contact,1) = '+'
          then '+' || regexp_replace(contact,'\D','','g')
          else regexp_replace(contact,'\D','','g') end;
        channel := 'qr_profile_sms';
      else
        return jsonb_build_object('status','need_name','code',c.name,'error','Choose email or text message and enter it.');
      end if;
      if nullif(btrim(coalesce(p_consent_wording,'')),'') is null then
        return jsonb_build_object('status','need_name','code',c.name,'error','Opt-in wording missing. Please try again.');
      end if;
      nk := nm || '#' || regexp_replace(coalesce(p_tag,''), '\D', '', 'g');
      select * into p from public.qr_people where code_id = c.id and name_key = nk;
      if found then
        update public.qr_people set device_id = p_device,
          contact_email = case when channel='qr_profile_email' then contact else contact_email end,
          contact_phone = case when channel='qr_profile_sms' then contact else contact_phone end,
          consent_channel = channel, consent_at = now(),
          consent_source = coalesce(nullif(btrim(coalesce(p_consent_source,'')),''),'qr_first_scan_open'),
          consent_wording = p_consent_wording
         where id = p.id returning * into p;
      else
        insert into public.qr_people(code_id, device_id, name, name_key, device,
          contact_email, contact_phone, consent_channel, consent_at, consent_source, consent_wording)
        values (c.id, p_device, nm, nk, p_meta->>'device',
          case when channel='qr_profile_email' then contact end,
          case when channel='qr_profile_sms' then contact end,
          channel, now(),
          coalesce(nullif(btrim(coalesce(p_consent_source,'')),''),'qr_first_scan_open'),
          p_consent_wording)
        returning * into p;
        -- Owner alert: first time a new person scans (in-app; no email/SMS yet).
        if c.sandbox_id is not null then
          insert into public.qr_owner_alerts(sandbox_id, code_id, person_id)
          values (c.sandbox_id, c.id, p.id) on conflict do nothing;
        end if;
      end if;
    else
      insert into public.qr_people(code_id, device_id, device)
      values (c.id, p_device, p_meta->>'device') returning * into p;
    end if;
  end if;

  if p.destination_url is not null then
    insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
    values (c.id, p.id, 0, 'link', p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
    update public.qr_people set scan_count = scan_count + 1, last_seen = now(),
      device = coalesce(p_meta->>'device', device) where id = p.id;
    return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
      'step', jsonb_build_object('kind','link','title',coalesce(p.destination_title,'For you'),'body',null,'url',p.destination_url,'phone',null,'file_id',null));
  end if;

  if p.last_step is not null and p.last_seen > now() - interval '8 seconds' then pos := p.last_step;
  else
    if c.mode = 'rotate' then
      update public.qr_codes set rotate_pos = (rotate_pos % total) + 1 where id = c.id returning rotate_pos into pos;
    else
      pos := p.next_step;
      if pos > total then pos := case when c.at_end = 'restart' then 1 else total end; end if;
      if pos < 1 then pos := 1; end if;
    end if;
    select * into s from public.qr_steps where code_id = c.id order by position offset pos - 1 limit 1;
    insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
    values (c.id, p.id, pos, s.kind, p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
    update public.qr_people set next_step = case when c.mode = 'rotate' then next_step else pos + 1 end,
      last_step = pos, scan_count = scan_count + 1, last_seen = now(),
      device = coalesce(p_meta->>'device', device) where id = p.id;
  end if;
  select * into s from public.qr_steps where code_id = c.id order by position offset pos - 1 limit 1;
  return jsonb_build_object('status','ok','code',c.name,'position',pos,'total',total,'name',p.name,
    'step', jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id));
end $$;

revoke execute on function public.qr_is_paid(uuid) from public, anon, authenticated;
revoke execute on function public.qr_plan_limits(uuid) from public, anon, authenticated;
revoke execute on function public.qr_check_function(uuid,text) from public, anon, authenticated;
revoke execute on function public.qr_record_function(uuid,text) from public, anon, authenticated;
revoke execute on function public.qr_template_code(uuid,text) from public, anon, authenticated;
grant execute on function public.qr_auth(text,text,text,boolean) to anon, authenticated;
grant execute on function public.qr_me(text) to anon, authenticated;
grant execute on function public.qr_dash_alerts(text) to anon, authenticated;
grant execute on function public.qr_dash_alerts_read(text) to anon, authenticated;
grant execute on function public.qr_dash_save(text,jsonb) to anon, authenticated;
grant execute on function public.qr_dash_get(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_person_destination(text,uuid,text,text) to anon, authenticated;
grant execute on function public.qr_dash_send_message(text,uuid,text) to anon, authenticated;
grant execute on function public.qr_scan_v2(text,uuid,text,text,jsonb,text,text,text,text) to anon, authenticated;
