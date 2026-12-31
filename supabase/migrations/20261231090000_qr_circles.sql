-- TyRQ circles (Brad, 2026-12-31). Stacked on yes/no onboarding PR #11;
-- apply AFTER 20261231080000_qr_yesno_onboarding.sql.
-- A circle is a named group of scanners on one code with its own
-- destination/sequence. One circle per person per code (assigning moves them).
-- Resolution order: paused > person-specific destination > onboarding >
-- circle sequence > everyone sequence. Each member keeps their own place.
-- Free model: creating/editing a circle is the 'circles' function, one time
-- on forever-free; assigning/removing members and deleting stay open so
-- setup can finish. Paid: all access. No billing faked.

create table if not exists public.qr_circles (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  name text not null,
  at_end text not null default 'restart' check (at_end in ('stay','restart')),
  created_at timestamptz not null default now()
);
create table if not exists public.qr_circle_steps (
  id uuid primary key default gen_random_uuid(),
  circle_id uuid not null references public.qr_circles(id) on delete cascade,
  position int not null,
  kind text not null check (kind in ('link','message','file','sms','call','email')),
  title text, body text, url text, phone text,
  file_id uuid references public.qr_files(id) on delete set null,
  unique (circle_id, position)
);
create table if not exists public.qr_circle_members (
  person_id uuid primary key references public.qr_people(id) on delete cascade,
  circle_id uuid not null references public.qr_circles(id) on delete cascade,
  next_step int not null default 1,
  last_step int,
  joined_at timestamptz not null default now()
);
alter table public.qr_circles enable row level security;
alter table public.qr_circle_steps enable row level security;
alter table public.qr_circle_members enable row level security;

create or replace function public.qr_dash_circles(p_token text, p_code uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  if not exists (select 1 from public.qr_codes where id = p_code and sandbox_id = u.sandbox_id) then
    raise exception 'Code not found in your dashboard'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',ci.id,'name',ci.name,'at_end',ci.at_end,
    'steps',coalesce((select jsonb_agg(jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id) order by s.position)
      from public.qr_circle_steps s where s.circle_id=ci.id),'[]'::jsonb),
    'members',coalesce((select jsonb_agg(jsonb_build_object('person_id',m.person_id,'name',p.name,'next_step',m.next_step) order by p.name)
      from public.qr_circle_members m join public.qr_people p on p.id=m.person_id where m.circle_id=ci.id),'[]'::jsonb))
    order by ci.created_at)
    from public.qr_circles ci where ci.code_id = p_code),'[]'::jsonb);
end $$;

create or replace function public.qr_dash_circle_save(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); v_id uuid; v_code uuid := (p->>'code_id')::uuid;
begin
  if not exists (select 1 from public.qr_codes where id = v_code and sandbox_id = u.sandbox_id) then
    raise exception 'Code not found in your dashboard'; end if;
  if nullif(btrim(coalesce(p->>'name','')),'') is null then raise exception 'Give the circle a name'; end if;
  perform public.qr_check_function(u.sandbox_id, 'circles');
  if nullif(p->>'id','') is not null then
    update public.qr_circles set name = left(btrim(p->>'name'),60),
      at_end = coalesce(nullif(p->>'at_end',''),'restart')
     where id = (p->>'id')::uuid and code_id = v_code returning id into v_id;
    if v_id is null then raise exception 'Circle not found'; end if;
  else
    insert into public.qr_circles(code_id,name,at_end)
    values (v_code, left(btrim(p->>'name'),60), coalesce(nullif(p->>'at_end',''),'restart'))
    returning id into v_id;
  end if;
  delete from public.qr_circle_steps where circle_id = v_id;
  insert into public.qr_circle_steps(circle_id,position,kind,title,body,url,phone,file_id)
  select v_id, (x->>'position')::int, x->>'kind', x->>'title', x->>'body', x->>'url', x->>'phone',
         nullif(x->>'file_id','')::uuid
    from jsonb_array_elements(coalesce(p->'steps','[]'::jsonb)) x;
  perform public.qr_record_function(u.sandbox_id, 'circles');
  return jsonb_build_object('ok',true,'id',v_id);
end $$;

create or replace function public.qr_dash_circle_delete(p_token text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  delete from public.qr_circles ci using public.qr_codes c
   where ci.id = p_id and c.id = ci.code_id and c.sandbox_id = u.sandbox_id;
  if not found then raise exception 'Circle not found'; end if;
  return jsonb_build_object('ok',true);
end $$;

-- Assign/move/remove a scanned person. p_circle null removes. One circle
-- per person per code: assigning to a new circle moves them, place resets.
create or replace function public.qr_dash_circle_assign(p_token text, p_person uuid, p_circle uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); v_code uuid;
begin
  select p.code_id into v_code from public.qr_people p
   join public.qr_codes c on c.id = p.code_id
   where p.id = p_person and c.sandbox_id = u.sandbox_id;
  if v_code is null then raise exception 'Person not found in your dashboard'; end if;
  if p_circle is null then
    delete from public.qr_circle_members where person_id = p_person;
  else
    if not exists (select 1 from public.qr_circles where id = p_circle and code_id = v_code) then
      raise exception 'Circle not found on this code'; end if;
    insert into public.qr_circle_members(person_id,circle_id,next_step,last_step)
    values (p_person,p_circle,1,null)
    on conflict (person_id) do update set circle_id = excluded.circle_id, next_step = 1, last_step = null, joined_at = now();
  end if;
  return jsonb_build_object('ok',true);
end $$;

drop function if exists public.qr_scan_v2(text,uuid,text,text,jsonb,text,text,text,text);

create or replace function public.qr_scan_v2(
  p_slug text, p_device uuid, p_name text default null, p_tag text default null,
  p_meta jsonb default '{}'::jsonb, p_contact_type text default null,
  p_contact text default null, p_consent_wording text default null,
  p_consent_source text default null,
  p_onboarding_key text default null, p_onboarding_answer boolean default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; s public.qr_steps;
  total int; pos int; nk text; nm text; contact text; channel text;
  ob public.qr_onboarding; v_new_person boolean := false; v_next_key text; v_status text;
  cm public.qr_circle_members; cc public.qr_circles; cs public.qr_circle_steps; ctotal int; cpos int;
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

  if p.destination_url is null and ob.status in ('pending','in_progress') then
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

  if p.destination_url is not null then
    insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
    values (c.id, p.id, 0, 'link', p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
    update public.qr_people set scan_count = scan_count + 1, last_seen = now(),
      device = coalesce(p_meta->>'device', device) where id = p.id;
    return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
      'step', jsonb_build_object('kind','link','title',coalesce(p.destination_title,'For you'),'body',null,'url',p.destination_url,'phone',null,'file_id',null));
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
        insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
        values (c.id, p.id, cpos, cs.kind, p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
        update public.qr_circle_members set next_step = cpos + 1, last_step = cpos where person_id = p.id;
        update public.qr_people set scan_count = scan_count + 1, last_seen = now(),
          device = coalesce(p_meta->>'device', device) where id = p.id;
      end if;
      select * into cs from public.qr_circle_steps where circle_id = cc.id order by position offset cpos - 1 limit 1;
      return jsonb_build_object('status','ok','code',c.name,'position',cpos,'total',ctotal,'name',p.name,
        'circle', cc.name,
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


grant execute on function public.qr_dash_circles(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_circle_save(text,jsonb) to anon, authenticated;
grant execute on function public.qr_dash_circle_delete(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_circle_assign(text,uuid,uuid) to anon, authenticated;
grant execute on function public.qr_scan_v2(text,uuid,text,text,jsonb,text,text,text,text,text,boolean) to anon, authenticated;
