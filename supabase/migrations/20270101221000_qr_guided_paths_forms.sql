-- MyQR guided Yes/No/Unsure paths + form-builder step forms
-- (Brad, 2027-01-01 21:56 EST). Per sequence step (initial
-- thanks-for-scanning step included): optional question with radio
-- circles Yes / No / Unsure; each answer routes to next step, a chosen
-- step, end, or a link. Optional attached form (registration /
-- personal / company templates from the form builder): scanner fills
-- inline, owner sees submissions. Standard for all accounts; scanner
-- result-first (step content shows first, question/form below);
-- Sequence One, frequency, and brad1 untouched until owner sets routes.
-- Apply AFTER 20270101213000_qr_named_sequences.sql. api/scan.js and
-- the dashboard tolerate this migration being absent.

alter table public.qr_sequence_slots
  add column if not exists guided_question text,
  add column if not exists guided_routes jsonb not null default '{}'::jsonb,
  add column if not exists form_template text
    check (form_template is null or form_template in ('registration','personal','company'));

create table if not exists public.qr_guided_answers (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  person_id uuid references public.qr_people(id) on delete set null,
  sequence_id uuid references public.qr_sequences(id) on delete set null,
  position int not null,
  slot_position int,
  answer text not null check (answer in ('yes','no','unsure')),
  route_type text not null check (route_type in ('next','step','end','link')),
  route_position int,
  created_at timestamptz not null default now()
);
alter table public.qr_guided_answers enable row level security;
create index if not exists qr_guided_answers_code
  on public.qr_guided_answers (code_id, created_at desc);

create table if not exists public.qr_form_submissions (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  person_id uuid references public.qr_people(id) on delete set null,
  sequence_id uuid references public.qr_sequences(id) on delete set null,
  position int not null,
  slot_position int,
  template text not null check (template in ('registration','personal','company')),
  data jsonb not null default '{}'::jsonb,
  consent_wording text not null,
  created_at timestamptz not null default now()
);
alter table public.qr_form_submissions enable row level security;
create index if not exists qr_form_submissions_code
  on public.qr_form_submissions (code_id, created_at desc);

-- Form-builder templates. No secrets: never passwords, payment, SSN.
create or replace function public.qr_form_fields(p_template text)
returns jsonb language sql immutable as $$
  select case p_template
    when 'registration' then '[
      {"key":"name","label":"Full name","type":"text","required":true},
      {"key":"email","label":"Email","type":"email","required":true},
      {"key":"phone","label":"Phone","type":"tel","required":false},
      {"key":"company","label":"Company (if any)","type":"text","required":false},
      {"key":"notes","label":"Anything we should know?","type":"textarea","required":false}]'::jsonb
    when 'personal' then '[
      {"key":"name","label":"Full name","type":"text","required":true},
      {"key":"email","label":"Email","type":"email","required":true},
      {"key":"phone","label":"Phone","type":"tel","required":false},
      {"key":"city","label":"City","type":"text","required":false},
      {"key":"notes","label":"Message","type":"textarea","required":false}]'::jsonb
    when 'company' then '[
      {"key":"company","label":"Company name","type":"text","required":true},
      {"key":"name","label":"Contact name","type":"text","required":true},
      {"key":"email","label":"Work email","type":"email","required":true},
      {"key":"phone","label":"Phone","type":"tel","required":false},
      {"key":"website","label":"Website","type":"url","required":false},
      {"key":"notes","label":"What do you need?","type":"textarea","required":false}]'::jsonb
    else '[]'::jsonb end
$$;

-- What guided question / form (if any) sits on the step the scanner is
-- looking at. p_position is the ordinal among non-off slots, matching
-- qr_scan_v3 position. Empty object = plain step, nothing extra shows.
create or replace function public.qr_guided_for_step(p_slug text, p_position int)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; slot public.qr_sequence_slots;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found or c.paused then return '{}'::jsonb; end if;
  select * into slot from public.qr_sequence_slots
   where code_id = c.id and kind <> 'off'
   order by position offset greatest(p_position,1) - 1 limit 1;
  if not found then return '{}'::jsonb; end if;
  if nullif(btrim(coalesce(slot.guided_question,'')),'') is null
     and slot.form_template is null then return '{}'::jsonb; end if;
  return jsonb_build_object(
    'question', nullif(btrim(coalesce(slot.guided_question,'')),''),
    'form_template', slot.form_template,
    'fields', public.qr_form_fields(slot.form_template));
end $$;

-- Scanner answered Yes / No / Unsure. Records the path for analytics,
-- moves their place to the routed step, and returns that step in the
-- same shape qr_scan_v3 returns, so result-first rendering is shared.
create or replace function public.qr_guided_answer(
  p_slug text, p_device uuid, p_position int, p_answer text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; slot public.qr_sequence_slots;
  target public.qr_sequence_slots; route jsonb; rtype text; total int;
  tpos int; tord int;
begin
  if p_answer not in ('yes','no','unsure') then
    raise exception 'Pick Yes, No, or Unsure'; end if;
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found or c.paused then raise exception 'This code is not active'; end if;
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  select count(*) into total from public.qr_sequence_slots
   where code_id = c.id and kind <> 'off';
  select * into slot from public.qr_sequence_slots
   where code_id = c.id and kind <> 'off'
   order by position offset greatest(p_position,1) - 1 limit 1;
  if not found then raise exception 'Step not found'; end if;
  route := coalesce(slot.guided_routes -> p_answer, '{"type":"next"}'::jsonb);
  rtype := coalesce(route->>'type','next');
  if rtype not in ('next','step','end','link') then rtype := 'next'; end if;

  insert into public.qr_guided_answers
    (code_id, person_id, sequence_id, position, slot_position, answer, route_type, route_position)
  values (c.id, p.id, slot.sequence_id, p_position, slot.position, p_answer, rtype,
          nullif(route->>'position','')::int);
  insert into public.qr_scans(code_id, person_id, position, kind)
  values (c.id, p.id, p_position, 'guided');

  if rtype = 'link' and coalesce(route->>'url','') ~ '^https?://' then
    if p.id is not null then
      update public.qr_people set next_step = p_position + 1, last_step = p_position,
        last_seen = now() where id = p.id; end if;
    return jsonb_build_object('status','guided_link','code',c.name,
      'position',p_position,'total',total,'name',p.name,'url',route->>'url',
      'guided',jsonb_build_object('answer',p_answer,'from_position',p_position));
  end if;

  if rtype = 'step' then
    tpos := nullif(route->>'position','')::int;
    select * into target from public.qr_sequence_slots
     where code_id = c.id and kind <> 'off' and position = tpos;
    if found then
      select count(*) into tord from public.qr_sequence_slots
       where code_id = c.id and kind <> 'off' and position <= tpos;
    else rtype := 'next'; end if;
  end if;
  if rtype = 'next' then
    tord := p_position + 1;
    if tord > total then rtype := 'end';
    else select * into target from public.qr_sequence_slots
          where code_id = c.id and kind <> 'off'
          order by position offset tord - 1 limit 1; end if;
  end if;

  if rtype = 'end' or target.id is null then
    if p.id is not null then
      update public.qr_people set next_step = total + 1, last_step = p_position,
        scan_count = scan_count + 1, last_seen = now() where id = p.id; end if;
    return jsonb_build_object('status','guided_end','code',c.name,
      'position',p_position,'total',total,'name',p.name,
      'guided',jsonb_build_object('answer',p_answer,'from_position',p_position));
  end if;

  insert into public.qr_scans(code_id, person_id, position, kind)
  values (c.id, p.id, tord, 'sequence');
  if p.id is not null then
    update public.qr_people set next_step = tord + 1, last_step = tord,
      scan_count = scan_count + 1, last_seen = now(),
      sequence_seen_id = coalesce(c.active_sequence_id, sequence_seen_id)
     where id = p.id; end if;
  return jsonb_build_object('status','ok','code',c.name,'position',tord,
    'total',total,'name',p.name,'identified',p.name is not null,
    'bonus_pending',false,
    'guided',jsonb_build_object('answer',p_answer,'from_position',p_position),
    'step',jsonb_build_object(
      'kind',case when target.kind='destination' then 'link' else 'message' end,
      'title',coalesce(target.title,'Step '||tord),'body',target.body,
      'url',case when target.kind='destination' then target.value
                 else nullif(target.value,'') end,
      'phone',null,'file_id',null));
end $$;

-- Inline form submission from a sequence step. Whitelisted template
-- fields only, consent required, no secrets collected.
create or replace function public.qr_form_submit(
  p_slug text, p_device uuid, p_position int, p_data jsonb, p_consent boolean)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; slot public.qr_sequence_slots;
  f jsonb; clean jsonb := '{}'::jsonb; v text; wording text;
begin
  if not coalesce(p_consent,false) then
    raise exception 'Please check the consent box so the owner may contact you'; end if;
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found or c.paused then raise exception 'This code is not active'; end if;
  select * into slot from public.qr_sequence_slots
   where code_id = c.id and kind <> 'off'
   order by position offset greatest(p_position,1) - 1 limit 1;
  if not found or slot.form_template is null then
    raise exception 'No form on this step'; end if;
  for f in select * from jsonb_array_elements(public.qr_form_fields(slot.form_template)) loop
    v := btrim(coalesce(p_data->>(f->>'key'),''));
    if (f->>'required')::boolean and v = '' then
      raise exception '% is required', f->>'label'; end if;
    if length(v) > (case when f->>'type'='textarea' then 1000 else 200 end) then
      raise exception '% is too long', f->>'label'; end if;
    if f->>'type' = 'email' and v <> '' and v !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      raise exception 'Enter a valid email address'; end if;
    if v <> '' then clean := clean || jsonb_build_object(f->>'key', v); end if;
  end loop;
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  wording := 'I agree the owner of ' || c.name ||
    ' may contact me about this submission. No passwords, payment details, or ID numbers were asked for or sent.';
  insert into public.qr_form_submissions
    (code_id, person_id, sequence_id, position, slot_position, template, data, consent_wording)
  values (c.id, p.id, slot.sequence_id, p_position, slot.position,
          slot.form_template, clean, wording);
  insert into public.qr_scans(code_id, person_id, position, kind)
  values (c.id, p.id, p_position, 'form');
  return jsonb_build_object('ok',true,'template',slot.form_template);
end $$;

-- Owner views: guided path counts + form submissions for one code.
create or replace function public.qr_dash_guided_stats(p_token text, p_code uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  if not exists (select 1 from public.qr_codes
                  where id = p_code and sandbox_id = u.sandbox_id) then
    raise exception 'Code not found in your dashboard'; end if;
  return jsonb_build_object('answers', coalesce((
    select jsonb_agg(jsonb_build_object('position',a.position,'answer',a.answer,
             'route_type',a.route_type,'route_position',a.route_position,'n',a.n)
             order by a.position, a.answer)
      from (select position, answer, route_type, route_position, count(*) as n
              from public.qr_guided_answers where code_id = p_code
             group by position, answer, route_type, route_position) a),
    '[]'::jsonb));
end $$;

create or replace function public.qr_dash_form_submissions(p_token text, p_code uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  if not exists (select 1 from public.qr_codes
                  where id = p_code and sandbox_id = u.sandbox_id) then
    raise exception 'Code not found in your dashboard'; end if;
  return jsonb_build_object('submissions', coalesce((
    select jsonb_agg(jsonb_build_object('id',s.id,'template',s.template,
             'position',s.position,'data',s.data,'at',s.created_at)
             order by s.created_at desc)
      from (select * from public.qr_form_submissions
             where code_id = p_code order by created_at desc limit 100) s),
    '[]'::jsonb));
end $$;

-- Dashboard sequence load/save carry guided question, routes, form.
create or replace function public.qr_dash_sequence10(p_token text, p_code uuid, p_sequence uuid default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); c public.qr_codes; v jsonb; v_seq uuid;
begin
  select * into c from public.qr_codes where id = p_code and sandbox_id = u.sandbox_id;
  if not found then raise exception 'Code not found in your dashboard'; end if;
  v_seq := coalesce(p_sequence, c.active_sequence_id);
  if v_seq is not null and not exists (
      select 1 from public.qr_sequences where id = v_seq and sandbox_id = u.sandbox_id) then
    raise exception 'Sequence not found in your library'; end if;
  if v_seq is not null then
    select jsonb_agg(jsonb_build_object('position',x.position,'kind',x.kind,
        'title',coalesce(x.title,''),'body',coalesce(x.body,''),'value',coalesce(x.value,''),
        'circle_id',x.circle_id,'guided_question',coalesce(x.guided_question,''),
        'guided_routes',coalesce(x.guided_routes,'{}'::jsonb),
        'form_template',x.form_template) order by x.position)
      into v from public.qr_sequence_slots x where x.sequence_id = v_seq;
  else
    select jsonb_agg(jsonb_build_object('position',x.position,'kind',x.kind,
        'title',coalesce(x.title,''),'body',coalesce(x.body,''),'value',coalesce(x.value,''),
        'circle_id',x.circle_id,'guided_question',coalesce(x.guided_question,''),
        'guided_routes',coalesce(x.guided_routes,'{}'::jsonb),
        'form_template',x.form_template) order by x.position)
      into v from public.qr_sequence_slots x where x.code_id = p_code;
  end if;
  return jsonb_build_object('slots', coalesce(v, public.qr_sequence10_defaults()),
    'saved', v is not null, 'sequence_id', v_seq,
    'active_sequence_id', c.active_sequence_id);
end $$;

create or replace function public.qr_dash_sequence10_save(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  v_code uuid := (p->>'code_id')::uuid;
  v_seq uuid := nullif(p->>'sequence_id','')::uuid;
  c public.qr_codes; x jsonb; v_kind text; v_pos int; v_active boolean;
  ans text; route jsonb; routes jsonb;
begin
  select * into c from public.qr_codes where id = v_code and sandbox_id = u.sandbox_id;
  if not found then raise exception 'Code not found in your dashboard'; end if;
  if jsonb_array_length(coalesce(p->'slots','[]'::jsonb)) <> 10 then
    raise exception 'Sequence needs exactly 10 steps'; end if;
  perform public.qr_check_function(u.sandbox_id, 'sequence10');
  v_seq := coalesce(v_seq, c.active_sequence_id);
  if v_seq is null then
    insert into public.qr_sequences(sandbox_id, code_id, name)
    values (u.sandbox_id, v_code, 'Sequence One')
    on conflict (sandbox_id, lower(btrim(name))) where sandbox_id is not null
      do update set updated_at = now()
    returning id into v_seq;
    update public.qr_codes set active_sequence_id = v_seq where id = v_code;
    c.active_sequence_id := v_seq;
  elsif not exists (select 1 from public.qr_sequences
                     where id = v_seq and sandbox_id = u.sandbox_id) then
    raise exception 'Sequence not found in your library';
  end if;
  v_active := (v_seq = c.active_sequence_id);
  for x in select * from jsonb_array_elements(p->'slots') loop
    v_pos := (x->>'position')::int; v_kind := coalesce(nullif(x->>'kind',''),'off');
    if v_pos not between 1 and 10 then raise exception 'Step position must be 1-10'; end if;
    if v_kind not in ('destination','message','purpose','circle','off') then
      raise exception 'Unknown step type'; end if;
    if v_kind = 'destination' and coalesce(x->>'value','') !~ '^https?://' then
      raise exception 'Step % destination needs a web address', v_pos; end if;
    if v_kind = 'circle' and not exists (
        select 1 from public.qr_circles where id = nullif(x->>'circle_id','')::uuid and code_id = v_code) then
      raise exception 'Step % needs a circle on this code', v_pos; end if;
    if nullif(x->>'form_template','') is not null
       and (x->>'form_template') not in ('registration','personal','company') then
      raise exception 'Step % unknown form template', v_pos; end if;
    routes := '{}'::jsonb;
    foreach ans in array array['yes','no','unsure'] loop
      route := coalesce(x->'guided_routes'->ans, '{"type":"next"}'::jsonb);
      if coalesce(route->>'type','next') not in ('next','step','end','link') then
        raise exception 'Step % % route is unknown', v_pos, ans; end if;
      if route->>'type' = 'step'
         and coalesce(nullif(route->>'position','')::int,0) not between 1 and 10 then
        raise exception 'Step % % route needs a step 1-10', v_pos, ans; end if;
      if route->>'type' = 'link' and coalesce(route->>'url','') !~ '^https?://' then
        raise exception 'Step % % route needs a web address', v_pos, ans; end if;
      routes := routes || jsonb_build_object(ans, route);
    end loop;
    insert into public.qr_sequence_slots(sequence_id, code_id, position, kind, title, body, value, circle_id,
        guided_question, guided_routes, form_template)
    values (v_seq, case when v_active then v_code end, v_pos, v_kind,
      nullif(x->>'title',''), nullif(x->>'body',''),
      nullif(x->>'value',''), nullif(x->>'circle_id','')::uuid,
      nullif(btrim(coalesce(x->>'guided_question','')),''),
      routes, nullif(x->>'form_template',''))
    on conflict (sequence_id, position) where sequence_id is not null
    do update set kind = excluded.kind, title = excluded.title, body = excluded.body,
      value = excluded.value, circle_id = excluded.circle_id,
      code_id = excluded.code_id, guided_question = excluded.guided_question,
      guided_routes = excluded.guided_routes, form_template = excluded.form_template;
  end loop;
  update public.qr_sequences set updated_at = now() where id = v_seq;
  perform public.qr_record_function(u.sandbox_id, 'sequence10');
  return jsonb_build_object('ok', true, 'sequence_id', v_seq);
end $$;

grant execute on function public.qr_form_fields(text) to anon, authenticated;
grant execute on function public.qr_guided_for_step(text,int) to anon, authenticated;
grant execute on function public.qr_guided_answer(text,uuid,int,text) to anon, authenticated;
grant execute on function public.qr_form_submit(text,uuid,int,jsonb,boolean) to anon, authenticated;
grant execute on function public.qr_dash_guided_stats(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_form_submissions(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_sequence10(text,uuid,uuid) to anon, authenticated;

-- Duplicate keeps guided routes + attached form.
-- Create / rename / frequency / duplicate. p: {code_id, sequence_id?,
-- name, frequency, starts_on, ends_on, duplicate_of?}
-- New sequences start from the 10 defaults, or copy duplicate_of slots.
create or replace function public.qr_dash_sequence_save(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  v_code uuid := (p->>'code_id')::uuid;
  v_seq uuid := nullif(p->>'sequence_id','')::uuid;
  v_dup uuid := nullif(p->>'duplicate_of','')::uuid;
  v_name text := btrim(coalesce(p->>'name',''));
  v_freq text := coalesce(nullif(p->>'frequency',''),'every_scan');
  x jsonb;
begin
  if not exists (select 1 from public.qr_codes
                  where id = v_code and sandbox_id = u.sandbox_id) then
    raise exception 'Code not found in your dashboard'; end if;
  if length(v_name) not between 1 and 60 then
    raise exception 'Give the sequence a name (1-60 characters)'; end if;
  if v_freq not in ('every_scan','daily','weekly','date_range','rotate') then
    raise exception 'Unknown frequency'; end if;
  if v_freq = 'date_range' and (p->>'starts_on') is null and (p->>'ends_on') is null then
    raise exception 'Date range needs a start or end date'; end if;
  perform public.qr_check_function(u.sandbox_id, 'sequence10');
  if v_seq is not null then
    update public.qr_sequences
       set name = v_name, frequency = v_freq,
           starts_on = nullif(p->>'starts_on','')::date,
           ends_on = nullif(p->>'ends_on','')::date, updated_at = now()
     where id = v_seq and sandbox_id = u.sandbox_id;
    if not found then raise exception 'Sequence not found in your library'; end if;
  else
    insert into public.qr_sequences(sandbox_id, code_id, name, frequency, starts_on, ends_on)
    values (u.sandbox_id, v_code, v_name, v_freq,
            nullif(p->>'starts_on','')::date, nullif(p->>'ends_on','')::date)
    returning id into v_seq;
    if v_dup is not null then
      if not exists (select 1 from public.qr_sequences
                      where id = v_dup and sandbox_id = u.sandbox_id) then
        raise exception 'Sequence to duplicate not found'; end if;
      insert into public.qr_sequence_slots(sequence_id, code_id, position, kind, title, body, value, circle_id, guided_question, guided_routes, form_template)
      select v_seq, null, position, kind, title, body, value, circle_id, guided_question, guided_routes, form_template
        from public.qr_sequence_slots where sequence_id = v_dup;
    else
      for x in select * from jsonb_array_elements(public.qr_sequence10_defaults()) loop
        insert into public.qr_sequence_slots(sequence_id, code_id, position, kind, title, body, value)
        values (v_seq, null, (x->>'position')::int, x->>'kind', x->>'title', x->>'body',
                nullif(x->>'value',''));
      end loop;
    end if;
  end if;
  perform public.qr_record_function(u.sandbox_id, 'sequence10');
  return jsonb_build_object('ok', true, 'sequence_id', v_seq, 'name', v_name);
end $$;
