-- MyQR scan paths (Brad, 2026-12-31). Apply AFTER founder seats
-- 20261231100000. Owner-defined Purpose press buttons shown after
-- the universal name/contact/opt-in start. Each path delivers its scan
-- result: link, message, email, text, call, the normal sequence, or a
-- circle sequence. Chosen path is recorded per person and per scan, and
-- on the first-new-person owner alert. Codes with no enabled paths keep
-- the previous behavior exactly. Founder/paid: all functions open.

create table if not exists public.qr_scan_paths (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  label text not null,
  sort_order int not null default 1,
  enabled boolean not null default true,
  kind text not null default 'link'
    check (kind in ('link','message','email','sms','call','sequence','circle')),
  title text, body text, url text, phone text,
  circle_id uuid references public.qr_circles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists qr_scan_paths_code_idx
  on public.qr_scan_paths(code_id, enabled, sort_order);
create table if not exists public.qr_scan_path_choices (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  person_id uuid not null references public.qr_people(id) on delete cascade,
  path_id uuid references public.qr_scan_paths(id) on delete set null,
  label text not null,
  chosen_at timestamptz not null default now()
);
create index if not exists qr_scan_path_choices_code_idx
  on public.qr_scan_path_choices(code_id, chosen_at desc);
alter table public.qr_scan_paths enable row level security;
alter table public.qr_scan_path_choices enable row level security;
alter table public.qr_scans add column if not exists scan_path_id uuid
  references public.qr_scan_paths(id) on delete set null;
alter table public.qr_scans add column if not exists scan_path_label text;
alter table public.qr_owner_alerts add column if not exists scan_path_label text;

create or replace function public.qr_dash_scan_paths(p_token text, p_code uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  if not exists (select 1 from public.qr_codes where id = p_code and sandbox_id = u.sandbox_id) then
    raise exception 'Code not found in your dashboard'; end if;
  return jsonb_build_object(
    'paths', coalesce((select jsonb_agg(jsonb_build_object(
      'id',x.id,'label',x.label,'sort_order',x.sort_order,'enabled',x.enabled,
      'kind',x.kind,'title',x.title,'body',x.body,'url',x.url,'phone',x.phone,
      'circle_id',x.circle_id,
      'choices',(select count(*) from public.qr_scan_path_choices ch where ch.path_id = x.id))
      order by x.sort_order, x.created_at)
      from public.qr_scan_paths x where x.code_id = p_code),'[]'::jsonb),
    'recent_choices', coalesce((select jsonb_agg(jsonb_build_object(
      'person_id',ch.person_id,'name',p.name,'label',ch.label,'at',ch.chosen_at)
      order by ch.chosen_at desc)
      from (select * from public.qr_scan_path_choices where code_id = p_code
            order by chosen_at desc limit 50) ch
      join public.qr_people p on p.id = ch.person_id),'[]'::jsonb));
end $$;

create or replace function public.qr_dash_scan_path_save(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  v_id uuid; v_code uuid := (p->>'code_id')::uuid; v_kind text := coalesce(nullif(p->>'kind',''),'link');
begin
  if not exists (select 1 from public.qr_codes where id = v_code and sandbox_id = u.sandbox_id) then
    raise exception 'Code not found in your dashboard'; end if;
  if nullif(btrim(coalesce(p->>'label','')),'') is null then
    raise exception 'Give the button a label, like: Menu'; end if;
  if v_kind not in ('link','message','email','sms','call','sequence','circle') then
    raise exception 'Unknown scan path type'; end if;
  if v_kind = 'link' and coalesce(p->>'url','') !~ '^https?://' then
    raise exception 'This path needs a destination web address'; end if;
  if v_kind = 'email' and coalesce(p->>'url','') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'This path needs a valid email address'; end if;
  if v_kind in ('sms','call') and length(regexp_replace(coalesce(p->>'phone',''),'\D','','g')) not between 10 and 15 then
    raise exception 'This path needs a full phone number'; end if;
  if v_kind = 'circle' and not exists (
      select 1 from public.qr_circles where id = nullif(p->>'circle_id','')::uuid and code_id = v_code) then
    raise exception 'Pick a circle on this code for this path'; end if;
  perform public.qr_check_function(u.sandbox_id, 'scan_paths');
  if nullif(p->>'id','') is not null then
    update public.qr_scan_paths set
      label = left(btrim(p->>'label'),80),
      sort_order = coalesce(nullif(p->>'sort_order','')::int, sort_order),
      enabled = coalesce((p->>'enabled')::boolean, enabled),
      kind = v_kind, title = nullif(p->>'title',''), body = nullif(p->>'body',''),
      url = nullif(p->>'url',''), phone = nullif(p->>'phone',''),
      circle_id = nullif(p->>'circle_id','')::uuid
     where id = (p->>'id')::uuid and code_id = v_code returning id into v_id;
    if v_id is null then raise exception 'Scan path not found'; end if;
  else
    insert into public.qr_scan_paths(code_id,label,sort_order,enabled,kind,title,body,url,phone,circle_id)
    values (v_code, left(btrim(p->>'label'),80),
      coalesce(nullif(p->>'sort_order','')::int,
        (select coalesce(max(sort_order),0)+1 from public.qr_scan_paths where code_id = v_code)),
      coalesce((p->>'enabled')::boolean,true), v_kind,
      nullif(p->>'title',''), nullif(p->>'body',''), nullif(p->>'url',''),
      nullif(p->>'phone',''), nullif(p->>'circle_id','')::uuid)
    returning id into v_id;
  end if;
  perform public.qr_record_function(u.sandbox_id, 'scan_paths');
  return jsonb_build_object('ok',true,'id',v_id);
end $$;

create or replace function public.qr_dash_scan_path_delete(p_token text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  delete from public.qr_scan_paths x using public.qr_codes c
   where x.id = p_id and c.id = x.code_id and c.sandbox_id = u.sandbox_id;
  if not found then raise exception 'Scan path not found'; end if;
  return jsonb_build_object('ok',true);
end $$;

-- Owner alerts now carry the chosen scan path.
create or replace function public.qr_dash_alerts(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id',a.id,'kind',a.kind,'at',a.created_at,'read',a.read_at is not null,
      'scan_path',a.scan_path_label,
      'person_name',(select p.name from public.qr_people p where p.id=a.person_id),
      'code_name',(select c.name from public.qr_codes c where c.id=a.code_id),
      'code_slug',(select c.slug from public.qr_codes c where c.id=a.code_id))
      order by a.created_at desc)
    from (select * from public.qr_owner_alerts where sandbox_id = u.sandbox_id
          order by created_at desc limit 50) a), '[]'::jsonb);
end $$;

drop function if exists public.qr_scan_v2(text,uuid,text,text,jsonb,text,text,text,text,text,boolean);

create or replace function public.qr_scan_v2(
  p_slug text, p_device uuid, p_name text default null, p_tag text default null,
  p_meta jsonb default '{}'::jsonb, p_contact_type text default null,
  p_contact text default null, p_consent_wording text default null,
  p_consent_source text default null,
  p_onboarding_key text default null, p_onboarding_answer boolean default null,
  p_scan_path text default null, p_setup boolean default false)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; s public.qr_steps;
  total int; pos int; nk text; nm text; contact text; channel text;
  ob public.qr_onboarding; v_new_person boolean := false; v_next_key text; v_status text;
  cm public.qr_circle_members; cc public.qr_circles; cs public.qr_circle_steps; ctotal int; cpos int;
  sp public.qr_scan_paths; v_paths int := 0; v_path_label text; v_path_id uuid;
  v_path_chosen boolean := false; v_onboard_first boolean := false; v_scan_id uuid;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then return jsonb_build_object('status','not_found'); end if;
  if c.paused then return jsonb_build_object('status','paused','code',c.name); end if;
  select count(*) into total from public.qr_steps where code_id = c.id;
  select count(*) into v_paths from public.qr_scan_paths where code_id = c.id and enabled;
  if total = 0 and v_paths = 0 then return jsonb_build_object('status','empty','code',c.name); end if;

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
        v_new_person := true;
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


  -- Default yes/no onboarding (new named scanners only). Order, decided:
  -- a person-specific destination outranks onboarding, so an exception
  -- destination (e.g. Angie) is never interrupted; onboarding resumes if
  -- that destination is cleared. Everyone else onboards first, then the
  -- owner sequence starts at their own next_step, untouched by onboarding.
  select * into ob from public.qr_onboarding where person_id = p.id;
  if not found then
    if v_new_person and c.ask_name and c.mode = 'personal' and coalesce(c.onboarding_enabled,true) then
      insert into public.qr_onboarding(person_id, code_id, status, current_key)
      values (p.id, c.id, 'pending', 'tour_dynamic') returning * into ob;
    else
      -- Returning/legacy/anonymous people are grandfathered: never ambushed.
      insert into public.qr_onboarding(person_id, code_id, status, current_key, answers, completed_at)
      values (p.id, c.id, 'skipped', null, '{"legacy":true}'::jsonb, now()) returning * into ob;
    end if;
  end if;


  -- Scan paths (Brad, 2026-12-31): after universal identity/opt-in, the
  -- scanner presses a Purpose button and gets that scan result/reason.
  -- Resolution: paused > identity > scan-path choice (person destination
  -- is its own button) > yes/no onboarding (setup button / after result,
  -- never blocks the reason they scanned) > circle > everyone sequence.
  -- No enabled paths = previous behavior unchanged.
  v_onboard_first := coalesce(p_setup,false) or p_onboarding_key is not null
    or coalesce(p_scan_path,'') = 'continue' or v_paths = 0;
  if v_paths > 0 and not v_onboard_first then
    if p_scan_path is null then
      insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
      values (c.id, p.id, 0, 'choose_path', p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
      update public.qr_people set scan_count = scan_count + 1, last_seen = now(),
        device = coalesce(p_meta->>'device', device) where id = p.id;
      return jsonb_build_object('status','choose_path','code',c.name,'slug',c.slug,'name',p.name,
        'person_destination', case when p.destination_url is not null
          then jsonb_build_object('title', coalesce(p.destination_title,'For you')) end,
        'onboarding_pending', ob.status in ('pending','in_progress'),
        'paths', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'label',x.label)
          order by x.sort_order, x.created_at)
          from public.qr_scan_paths x where x.code_id = c.id and x.enabled),'[]'::jsonb));
    end if;
    if p_scan_path = 'person' and p.destination_url is not null then
      v_path_label := coalesce(p.destination_title,'For you'); v_path_chosen := true;
      insert into public.qr_scan_path_choices(code_id, person_id, path_id, label)
      values (c.id, p.id, null, v_path_label);
      update public.qr_owner_alerts set scan_path_label = v_path_label
       where person_id = p.id and scan_path_label is null;
      update public.qr_scans set kind = 'link', scan_path_label = v_path_label
       where id = (select id from public.qr_scans where person_id = p.id and kind = 'choose_path'
                     and scan_path_label is null and at > now() - interval '1 hour'
                   order by at desc limit 1) returning id into v_scan_id;
      if v_scan_id is null then
        insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city, scan_path_label)
        values (c.id, p.id, 0, 'link', p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city', v_path_label);
        update public.qr_people set scan_count = scan_count + 1, last_seen = now() where id = p.id;
      end if;
      return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
        'scan_path', v_path_label, 'onboarding_pending', ob.status in ('pending','in_progress'),
        'step', jsonb_build_object('kind','link','title',v_path_label,'body',null,'url',p.destination_url,'phone',null,'file_id',null));
    end if;
    select * into sp from public.qr_scan_paths
     where code_id = c.id and enabled and id::text = p_scan_path;
    if found then
      v_path_chosen := true; v_path_label := sp.label; v_path_id := sp.id;
      insert into public.qr_scan_path_choices(code_id, person_id, path_id, label)
      values (c.id, p.id, sp.id, sp.label);
      update public.qr_owner_alerts set scan_path_label = sp.label
       where person_id = p.id and scan_path_label is null;
      if sp.kind in ('link','message','email','sms','call') then
        update public.qr_scans set kind = sp.kind, scan_path_id = sp.id, scan_path_label = sp.label
         where id = (select id from public.qr_scans where person_id = p.id and kind = 'choose_path'
                       and scan_path_label is null and at > now() - interval '1 hour'
                     order by at desc limit 1) returning id into v_scan_id;
        if v_scan_id is null then
          insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city, scan_path_id, scan_path_label)
          values (c.id, p.id, 0, sp.kind, p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city', sp.id, sp.label);
          update public.qr_people set scan_count = scan_count + 1, last_seen = now() where id = p.id;
        end if;
        return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
          'scan_path', sp.label, 'onboarding_pending', ob.status in ('pending','in_progress'),
          'step', jsonb_build_object('kind',sp.kind,'title',coalesce(sp.title,sp.label),'body',sp.body,'url',sp.url,'phone',sp.phone,'file_id',null));
      end if;
      if sp.kind = 'circle' and sp.circle_id is not null then
        -- Choosing a circle path joins that circle; own place is kept.
        insert into public.qr_circle_members(person_id, circle_id, next_step, last_step)
        values (p.id, sp.circle_id, 1, null)
        on conflict (person_id) do update set circle_id = excluded.circle_id,
          next_step = case when public.qr_circle_members.circle_id = excluded.circle_id
                           then public.qr_circle_members.next_step else 1 end,
          last_step = case when public.qr_circle_members.circle_id = excluded.circle_id
                           then public.qr_circle_members.last_step end;
      end if;
      -- kind 'sequence' / 'circle': fall through to circle/everyone below,
      -- with the chosen path recorded on the scan row there.
    end if;
  end if;

  if (p.destination_url is null or v_paths > 0) and not v_path_chosen and ob.status in ('pending','in_progress') then
    if p_onboarding_key is not null and p_onboarding_answer is not null
       and p_onboarding_key = ob.current_key then
      v_next_key := case ob.current_key
        when 'tour_dynamic' then case when p_onboarding_answer then 'tour_sequence' end
        when 'tour_sequence' then case when p_onboarding_answer then 'want_messages' end
        when 'want_messages' then 'want_own_code'
        when 'want_own_code' then case when p_onboarding_answer then 'want_account' end
        when 'want_account' then case when p_onboarding_answer then 'account' end
        when 'account' then null
      end;
      v_status := case
        when v_next_key is not null then 'in_progress'
        when ob.current_key in ('tour_dynamic','tour_sequence') then 'skipped'
        else 'completed' end;
      update public.qr_onboarding
         set answers = answers || jsonb_build_object(ob.current_key, p_onboarding_answer),
             current_key = v_next_key, status = v_status, updated_at = now(),
             completed_at = case when v_status in ('completed','skipped') then now() end
       where person_id = p.id returning * into ob;
    end if;
    if ob.status in ('pending','in_progress') then
      if p_onboarding_key is null then
        -- A fresh scan/join presenting onboarding counts once; answer taps don't.
        insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
        values (c.id, p.id, 0, 'onboarding', p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
        update public.qr_people set scan_count = scan_count + 1, last_seen = now(),
          device = coalesce(p_meta->>'device', device) where id = p.id;
      end if;
      return jsonb_build_object('status','onboarding','code',c.name,'slug',c.slug,'name',p.name,
        'onboarding', public.qr_onboarding_payload(ob.current_key) || jsonb_build_object(
          'answers', ob.answers, 'contact_email', p.contact_email,
          'contact_phone', p.contact_phone));
    end if;
  end if;

  if p.destination_url is not null and not v_path_chosen and v_paths = 0 then
    insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
    values (c.id, p.id, 0, 'link', p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
    update public.qr_people set scan_count = scan_count + 1, last_seen = now(),
      device = coalesce(p_meta->>'device', device) where id = p.id;
    return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
      'step', jsonb_build_object('kind','link','title',coalesce(p.destination_title,'For you'),'body',null,'url',p.destination_url,'phone',null,'file_id',null));
  end if;



  if v_paths > 0 and p_scan_path is null and not v_path_chosen then
    return jsonb_build_object('status','choose_path','code',c.name,'slug',c.slug,'name',p.name,
      'person_destination', case when p.destination_url is not null
        then jsonb_build_object('title', coalesce(p.destination_title,'For you')) end,
      'onboarding_pending', ob.status in ('pending','in_progress'),
      'paths', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'label',x.label)
        order by x.sort_order, x.created_at)
        from public.qr_scan_paths x where x.code_id = c.id and x.enabled),'[]'::jsonb));
  end if;

  -- Circles: person destination (above) > onboarding (above) > circle >
  -- everyone sequence. Members keep their own place in the circle sequence.
  select * into cm from public.qr_circle_members where person_id = p.id;
  if found then
    select * into cc from public.qr_circles where id = cm.circle_id and code_id = c.id;
    select count(*) into ctotal from public.qr_circle_steps where circle_id = cc.id;
    if cc.id is not null and ctotal > 0 then
      if cm.last_step is not null and p.last_seen > now() - interval '8 seconds' then cpos := cm.last_step;
      else
        cpos := cm.next_step;
        if cpos > ctotal then cpos := case when cc.at_end = 'restart' then 1 else ctotal end; end if;
        if cpos < 1 then cpos := 1; end if;
        select * into cs from public.qr_circle_steps where circle_id = cc.id order by position offset cpos - 1 limit 1;
        insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city, scan_path_id, scan_path_label)
        values (c.id, p.id, cpos, cs.kind, p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city', v_path_id, v_path_label);
        update public.qr_circle_members set next_step = cpos + 1, last_step = cpos where person_id = p.id;
        update public.qr_people set scan_count = scan_count + 1, last_seen = now(),
          device = coalesce(p_meta->>'device', device) where id = p.id;
      end if;
      select * into cs from public.qr_circle_steps where circle_id = cc.id order by position offset cpos - 1 limit 1;
      return jsonb_build_object('status','ok','code',c.name,'position',cpos,'total',ctotal,'name',p.name,
        'circle', cc.name, 'scan_path', v_path_label,
        'step', jsonb_build_object('kind',cs.kind,'title',cs.title,'body',cs.body,'url',cs.url,'phone',cs.phone,'file_id',cs.file_id));
    end if;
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
    insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city, scan_path_id, scan_path_label)
    values (c.id, p.id, pos, s.kind, p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city', v_path_id, v_path_label);
    update public.qr_people set next_step = case when c.mode = 'rotate' then next_step else pos + 1 end,
      last_step = pos, scan_count = scan_count + 1, last_seen = now(),
      device = coalesce(p_meta->>'device', device) where id = p.id;
  end if;
  select * into s from public.qr_steps where code_id = c.id order by position offset pos - 1 limit 1;
  return jsonb_build_object('status','ok','code',c.name,'position',pos,'total',total,'name',p.name,'scan_path',v_path_label,
    'step', jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id));
end $$;



grant execute on function public.qr_dash_scan_paths(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_scan_path_save(text,jsonb) to anon, authenticated;
grant execute on function public.qr_dash_scan_path_delete(text,uuid) to anon, authenticated;
grant execute on function public.qr_scan_v2(text,uuid,text,text,jsonb,text,text,text,text,text,boolean,text,boolean) to anon, authenticated;
