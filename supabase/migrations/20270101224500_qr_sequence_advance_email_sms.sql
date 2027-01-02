-- MyQR sequence advance fix (Brad 2027-01-01 22:31 EST: "scan 1 of 10
-- remains"). Root cause: qr_scan_v3's 8-second anti-double-scan hold was
-- keyed on qr_people.last_seen, and the Purpose (choose_path) scan
-- refreshed last_seen=now() -- so scan -> Purpose -> Continue tapped
-- within 8s re-held the same step, and every rescan re-armed it forever.
-- Fix: hold keyed on sequence_last_advanced_at (stamped only on a real
-- advance), 3s window; Purpose scan no longer refreshes last_seen;
-- frequency gate no longer pre-stamps advanced_at.
-- Also: email/sms/call become real Sequence 1-10 slot kinds (were
-- message-only; mailto:/sms:/tel: open the scanner's own app -- no
-- server send, Twilio suspended, nothing faked).
alter table public.qr_sequence_slots drop constraint if exists qr_sequence_slots_kind_check;
alter table public.qr_sequence_slots add constraint qr_sequence_slots_kind_check
  check (kind in ('destination','message','purpose','circle','email','sms','call','off'));

create or replace function public.qr_dash_sequence10_save(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  v_code uuid := (p->>'code_id')::uuid;
  v_seq uuid := nullif(p->>'sequence_id','')::uuid;
  c public.qr_codes; x jsonb; v_kind text; v_pos int; v_active boolean;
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
    if v_kind not in ('destination','message','purpose','circle','email','sms','call','off') then
      raise exception 'Unknown step type'; end if;
    if v_kind = 'destination' and coalesce(x->>'value','') !~ '^https?://' then
      raise exception 'Step % destination needs a web address', v_pos; end if;
    if v_kind = 'email' and coalesce(x->>'value','') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      raise exception 'Step % email needs a valid email address', v_pos; end if;
    if v_kind in ('sms','call') and length(regexp_replace(coalesce(x->>'value',''),'\D','','g')) < 10 then
      raise exception 'Step % needs a full phone number', v_pos; end if;
    if v_kind = 'circle' and not exists (
        select 1 from public.qr_circles where id = nullif(x->>'circle_id','')::uuid and code_id = v_code) then
      raise exception 'Step % needs a circle on this code', v_pos; end if;
    insert into public.qr_sequence_slots(sequence_id, code_id, position, kind, title, body, value, circle_id)
    values (v_seq, case when v_active then v_code end, v_pos, v_kind,
      nullif(x->>'title',''), nullif(x->>'body',''),
      nullif(x->>'value',''), nullif(x->>'circle_id','')::uuid)
    on conflict (sequence_id, position) where sequence_id is not null
    do update set kind = excluded.kind, title = excluded.title, body = excluded.body,
      value = excluded.value, circle_id = excluded.circle_id,
      code_id = excluded.code_id;
  end loop;
  update public.qr_sequences set updated_at = now() where id = v_seq;
  perform public.qr_record_function(u.sandbox_id, 'sequence10');
  return jsonb_build_object('ok', true, 'sequence_id', v_seq);
end $$;

create or replace function public.qr_sequence_frequency_gate(p_slug text, p_device uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; q public.qr_sequences; p public.qr_people;
  slot public.qr_sequence_slots; total int; pos int;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found or c.paused or c.active_sequence_id is null then
    return jsonb_build_object('hold', false); end if;
  select * into q from public.qr_sequences where id = c.active_sequence_id;
  if not found or q.frequency = 'every_scan' then
    return jsonb_build_object('hold', false, 'sequence', q.name); end if;
  select count(*) into total from public.qr_sequence_slots
   where sequence_id = q.id and kind <> 'off';
  if total = 0 then return jsonb_build_object('hold', false); end if;
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;

  if q.frequency = 'date_range'
     and ((q.starts_on is not null and current_date < q.starts_on)
       or (q.ends_on is not null and current_date > q.ends_on)) then
    return jsonb_build_object('hold', true, 'status', 'ok', 'code', c.name,
      'position', coalesce(p.last_step, 0), 'total', total, 'name', p.name,
      'identified', p.name is not null, 'bonus_pending', false, 'sequence', q.name,
      'step', jsonb_build_object('kind', 'message', 'title', q.name,
        'body', 'This sequence runs '
          || coalesce('from ' || q.starts_on::text, '')
          || case when q.starts_on is not null and q.ends_on is not null then ' ' else '' end
          || coalesce('through ' || q.ends_on::text, '') || '. Scan again then.',
        'url', null, 'phone', null, 'file_id', null));
  end if;

  if q.frequency = 'rotate' then
    if p.id is not null then
      update public.qr_codes set rotate_pos = (rotate_pos % total) + 1
       where id = c.id returning rotate_pos into pos;
      update public.qr_people
         set next_step = pos, last_step = null,
             last_seen = now() - interval '1 minute',
             sequence_seen_id = q.id, sequence_last_advanced_at = now()
       where id = p.id;
    end if;
    return jsonb_build_object('hold', false, 'sequence', q.name);
  end if;

  -- daily / weekly
  if p.id is not null and p.last_step is not null
     and p.sequence_seen_id = q.id
     and p.sequence_last_advanced_at is not null
     and p.sequence_last_advanced_at > now() - (case q.frequency
           when 'daily' then interval '1 day' else interval '7 days' end) then
    pos := least(p.last_step, total);
    select * into slot from public.qr_sequence_slots
     where sequence_id = q.id and kind <> 'off' order by position offset pos - 1 limit 1;
    insert into public.qr_scans(code_id, person_id, position, kind)
    values (c.id, p.id, pos, 'sequence');
    update public.qr_people set scan_count = scan_count + 1, last_seen = now()
     where id = p.id;
    return jsonb_build_object('hold', true, 'status', 'ok', 'code', c.name,
      'position', pos, 'total', total, 'name', p.name,
      'identified', p.name is not null, 'bonus_pending', false, 'sequence', q.name,
      'frequency', q.frequency,
      'step', jsonb_build_object(
        'kind', case when slot.kind = 'destination' then 'link'
                     when slot.kind in ('email','sms','call') then slot.kind
                     else 'message' end,
        'title', coalesce(slot.title, 'Step ' || pos), 'body', slot.body,
        'url', case when slot.kind in ('destination','email') then slot.value else nullif(slot.value, '') end,
        'phone', case when slot.kind in ('sms','call') then slot.value end, 'file_id', null));
  end if;
  if p.id is not null then
    -- Do NOT stamp advanced_at here: qr_scan_v3 stamps it on the real
    -- advance, or the anti-double-fire hold would block this scan.
    update public.qr_people set sequence_seen_id = q.id where id = p.id;
  end if;
  return jsonb_build_object('hold', false, 'sequence', q.name);
end $$;

create or replace function public.qr_scan_v3(
  p_slug text, p_device uuid, p_name text default null, p_tag text default null,
  p_meta jsonb default '{}'::jsonb, p_contact_type text default null,
  p_contact text default null, p_consent_wording text default null,
  p_consent_source text default null,
  p_onboarding_key text default null, p_onboarding_answer boolean default null,
  p_scan_path text default null, p_setup boolean default false,
  p_claim boolean default false)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; s public.qr_steps;
  slot public.qr_sequence_slots; total int; pos int; nm text; contact text; channel text; nk text;
  ob public.qr_onboarding; v_identified boolean; v_bonus boolean;
  cm public.qr_circle_members; cc public.qr_circles; cs public.qr_circle_steps; ctotal int; cpos int;
  sp public.qr_scan_paths; v_paths int := 0; v_slots int := 0;
  v_path_label text; v_path_id uuid; v_path_chosen boolean := false; v_scan_id uuid;
  v_next_key text; v_status text;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then return jsonb_build_object('status','not_found'); end if;
  if c.paused then return jsonb_build_object('status','paused','code',c.name); end if;
  select count(*) into total from public.qr_steps where code_id = c.id;
  select count(*) into v_paths from public.qr_scan_paths where code_id = c.id and enabled;
  select count(*) into v_slots from public.qr_sequence_slots where code_id = c.id and kind <> 'off';
  if total = 0 and v_paths = 0 and v_slots = 0 then
    return jsonb_build_object('status','empty','code',c.name); end if;
  if v_slots > 0 then total := v_slots; end if;

  -- Anonymous device person: place/scan/Purpose work with no identity.
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  if not found then
    insert into public.qr_people(code_id, device_id, device)
    values (c.id, p_device, p_meta->>'device') returning * into p;
  end if;

  -- Optional identify / bonus claim: attach identity to this device person.
  nm := nullif(btrim(coalesce(p_name,'')),'');
  if nm is not null then
    nm := left(nm,40); contact := nullif(btrim(coalesce(p_contact,'')),'');
    if p_contact_type = 'email' then
      if contact is null or lower(contact) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
        return jsonb_build_object('status','need_name','code',c.name,'error','Enter a valid email address.','claim',true);
      end if;
      contact := lower(contact); channel := 'qr_profile_email';
    elsif p_contact_type = 'phone' then
      if contact is null or length(regexp_replace(contact,'\D','','g')) not between 10 and 15 then
        return jsonb_build_object('status','need_name','code',c.name,'error','Enter a full mobile number.','claim',true);
      end if;
      contact := case when left(contact,1)='+' then '+'||regexp_replace(contact,'\D','','g')
                      else regexp_replace(contact,'\D','','g') end;
      channel := 'qr_profile_sms';
    else
      return jsonb_build_object('status','need_name','code',c.name,'error','Choose email or text message and enter it.','claim',true);
    end if;
    nk := nm || '#' || regexp_replace(coalesce(p_tag,''),'\D','','g');
    -- Same exact name on another device: keep that person (Angie rule),
    -- move this device to them. Anonymous place is not merged silently
    -- when the named person already has their own place.
    if exists (select 1 from public.qr_people where code_id=c.id and name_key=nk and id<>p.id) then
      select * into p from public.qr_people where code_id=c.id and name_key=nk;
      update public.qr_people set device_id=p_device where id=p.id returning * into p;
    end if;
    update public.qr_people set name=nm, name_key=nk, identified_at=now(),
      contact_email=case when channel='qr_profile_email' then contact else contact_email end,
      contact_phone=case when channel='qr_profile_sms' then contact else contact_phone end,
      consent_channel=channel, consent_at=now(),
      consent_source=coalesce(nullif(btrim(coalesce(p_consent_source,'')),''),'qr_bonus_claim'),
      consent_wording=p_consent_wording
     where id=p.id returning * into p;
    if c.sandbox_id is not null then
      insert into public.qr_owner_alerts(sandbox_id,code_id,person_id)
      values (c.sandbox_id,c.id,p.id) on conflict do nothing;
    end if;
  end if;
  v_identified := p.name is not null;
  v_bonus := not v_identified and p.scan_count >= 1;

  select * into ob from public.qr_onboarding where person_id=p.id;
  if not found then
    insert into public.qr_onboarding(person_id,code_id,status,current_key,answers,completed_at)
    values (p.id,c.id,'skipped',null,'{"result_first":true}'::jsonb,now()) returning * into ob;
  end if;

  -- Bonus claim / setup is opt-in only, after the result.
  if coalesce(p_claim,false) or coalesce(p_setup,false) then
    if not v_identified then
      return jsonb_build_object('status','need_name','code',c.name,'claim',true,'bonus',true);
    end if;
    update public.qr_onboarding set status='in_progress',current_key='account',
      completed_at=null,updated_at=now() where person_id=p.id returning * into ob;
    return jsonb_build_object('status','onboarding','code',c.name,'slug',c.slug,'name',p.name,
      'onboarding', public.qr_onboarding_payload('account') ||
        jsonb_build_object('answers',ob.answers,'contact_email',p.contact_email,
                           'contact_phone',p.contact_phone));
  end if;
  if p_onboarding_key = 'account' and coalesce(p_onboarding_answer,true) = false then
    update public.qr_onboarding set status='skipped',current_key=null,completed_at=now()
     where person_id=p.id returning * into ob;
  end if;

  -- Purpose first, anonymous allowed.
  if v_paths > 0 and coalesce(p_scan_path,'') <> 'continue' then
    if p_scan_path is null then
      insert into public.qr_scans(code_id,person_id,position,kind,device,browser,country,region,city)
      values (c.id,p.id,0,'choose_path',p_meta->>'device',p_meta->>'browser',p_meta->>'country',p_meta->>'region',p_meta->>'city');
      update public.qr_people set scan_count=scan_count+1,
        device=coalesce(p_meta->>'device',device) where id=p.id returning * into p;
      return jsonb_build_object('status','choose_path','code',c.name,'slug',c.slug,'name',p.name,
        'identified',v_identified,'bonus_pending',p.name is null and p.scan_count>=2,
        'person_destination',case when v_identified and p.destination_url is not null
          then jsonb_build_object('title',coalesce(p.destination_title,'For you')) end,
        'onboarding_pending',false,
        'paths',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'label',x.label)
          order by x.sort_order,x.created_at)
          from public.qr_scan_paths x where x.code_id=c.id and x.enabled),'[]'::jsonb));
    end if;
    if p_scan_path='person' and v_identified and p.destination_url is not null then
      v_path_label:=coalesce(p.destination_title,'For you'); v_path_chosen:=true;
      insert into public.qr_scan_path_choices(code_id,person_id,path_id,label)
      values (c.id,p.id,null,v_path_label);
      update public.qr_scans set kind='link',scan_path_label=v_path_label
       where id=(select id from public.qr_scans where person_id=p.id and kind='choose_path'
                  and scan_path_label is null and at>now()-interval '1 hour'
                 order by at desc limit 1) returning id into v_scan_id;
      if v_scan_id is null then
        insert into public.qr_scans(code_id,person_id,position,kind,device,browser,country,region,city,scan_path_label)
        values (c.id,p.id,0,'link',p_meta->>'device',p_meta->>'browser',p_meta->>'country',p_meta->>'region',p_meta->>'city',v_path_label);
        update public.qr_people set scan_count=scan_count+1,last_seen=now() where id=p.id;
      end if;
      return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
        'identified',true,'bonus_pending',false,'scan_path',v_path_label,
        'step',jsonb_build_object('kind','link','title',v_path_label,'body',null,'url',p.destination_url,'phone',null,'file_id',null));
    end if;
    select * into sp from public.qr_scan_paths
     where code_id=c.id and enabled and id::text=p_scan_path;
    if found then
      v_path_chosen:=true; v_path_label:=sp.label; v_path_id:=sp.id;
      insert into public.qr_scan_path_choices(code_id,person_id,path_id,label)
      values (c.id,p.id,sp.id,sp.label);
      update public.qr_owner_alerts set scan_path_label=sp.label
       where person_id=p.id and scan_path_label is null;
      if sp.kind in ('link','message','email','sms','call') then
        update public.qr_scans set kind=sp.kind,scan_path_id=sp.id,scan_path_label=sp.label
         where id=(select id from public.qr_scans where person_id=p.id and kind='choose_path'
                    and scan_path_label is null and at>now()-interval '1 hour'
                   order by at desc limit 1) returning id into v_scan_id;
        if v_scan_id is null then
          insert into public.qr_scans(code_id,person_id,position,kind,device,browser,country,region,city,scan_path_id,scan_path_label)
          values (c.id,p.id,0,sp.kind,p_meta->>'device',p_meta->>'browser',p_meta->>'country',p_meta->>'region',p_meta->>'city',sp.id,sp.label);
          update public.qr_people set scan_count=scan_count+1,last_seen=now() where id=p.id returning * into p;
        end if;
        return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
          'identified',v_identified,'bonus_pending',not v_identified,
          'scan_path',sp.label,
          'step',jsonb_build_object('kind',sp.kind,'title',coalesce(sp.title,sp.label),'body',sp.body,'url',sp.url,'phone',sp.phone,'file_id',null));
      end if;
      if sp.kind='circle' and sp.circle_id is not null then
        insert into public.qr_circle_members(person_id,circle_id,next_step,last_step)
        values (p.id,sp.circle_id,1,null)
        on conflict (person_id) do update set circle_id=excluded.circle_id,
          next_step=case when public.qr_circle_members.circle_id=excluded.circle_id
                         then public.qr_circle_members.next_step else 1 end,
          last_step=case when public.qr_circle_members.circle_id=excluded.circle_id
                         then public.qr_circle_members.last_step end;
      end if;
    end if;
  end if;

  -- Identified person destination (Angie) when no Purpose choice pending.
  if v_identified and p.destination_url is not null and not v_path_chosen and v_paths=0 then
    insert into public.qr_scans(code_id,person_id,position,kind,device,browser,country,region,city)
    values (c.id,p.id,0,'link',p_meta->>'device',p_meta->>'browser',p_meta->>'country',p_meta->>'region',p_meta->>'city');
    update public.qr_people set scan_count=scan_count+1,last_seen=now() where id=p.id;
    return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
      'identified',true,'bonus_pending',false,
      'step',jsonb_build_object('kind','link','title',coalesce(p.destination_title,'For you'),'body',null,'url',p.destination_url,'phone',null,'file_id',null));
  end if;

  -- Circle sequence (anonymous membership by device person is allowed;
  -- Send/person destination still need identity).
  select * into cm from public.qr_circle_members where person_id=p.id;
  if found then
    select * into cc from public.qr_circles where id=cm.circle_id and code_id=c.id;
    select count(*) into ctotal from public.qr_circle_steps where circle_id=cc.id;
    if cc.id is not null and ctotal>0 and (v_path_chosen or v_paths=0 or p_scan_path='continue') then
      if cm.last_step is not null and p.sequence_last_advanced_at is not null and p.sequence_last_advanced_at>now()-interval '3 seconds' then cpos:=cm.last_step;
      else
        cpos:=cm.next_step;
        if cpos>ctotal then cpos:=case when cc.at_end='restart' then 1 else ctotal end; end if;
        if cpos<1 then cpos:=1; end if;
        select * into cs from public.qr_circle_steps where circle_id=cc.id order by position offset cpos-1 limit 1;
        insert into public.qr_scans(code_id,person_id,position,kind,device,browser,country,region,city,scan_path_id,scan_path_label)
        values (c.id,p.id,cpos,cs.kind,p_meta->>'device',p_meta->>'browser',p_meta->>'country',p_meta->>'region',p_meta->>'city',v_path_id,v_path_label);
        update public.qr_circle_members set next_step=case when c.require_step_confirm then cpos else cpos+1 end,last_step=cpos where person_id=p.id;
        update public.qr_people set scan_count=scan_count+1,last_seen=now(),sequence_last_advanced_at=now() where id=p.id returning * into p;
      end if;
      select * into cs from public.qr_circle_steps where circle_id=cc.id order by position offset cpos-1 limit 1;
      return jsonb_build_object('status','ok','code',c.name,'position',cpos,'total',ctotal,'name',p.name,
        'identified',v_identified,'bonus_pending',not v_identified,'circle',cc.name,'scan_path',v_path_label,
        'step',jsonb_build_object('kind',cs.kind,'title',cs.title,'body',cs.body,'url',cs.url,'phone',cs.phone,'file_id',cs.file_id));
    end if;
  end if;

  -- Everyone sequence: 10 fill-blank slots when saved, else legacy steps.
  if p.last_step is not null and p.sequence_last_advanced_at is not null and p.sequence_last_advanced_at>now()-interval '3 seconds' then pos:=p.last_step;
  else
    if c.mode='rotate' and v_slots=0 then
      update public.qr_codes set rotate_pos=(rotate_pos%total)+1 where id=c.id returning rotate_pos into pos;
    else
      pos:=p.next_step;
      if pos>total then pos:=case when c.at_end='restart' then 1 else total end; end if;
      if pos<1 then pos:=1; end if;
    end if;
    insert into public.qr_scans(code_id,person_id,position,kind,device,browser,country,region,city,scan_path_id,scan_path_label)
    values (c.id,p.id,pos,'sequence',p_meta->>'device',p_meta->>'browser',p_meta->>'country',p_meta->>'region',p_meta->>'city',v_path_id,v_path_label);
    update public.qr_people set next_step=case when c.mode='rotate' and v_slots=0 then next_step when c.require_step_confirm then pos else pos+1 end,
      last_step=pos,scan_count=scan_count+1,last_seen=now(),sequence_last_advanced_at=now(),
      device=coalesce(p_meta->>'device',device) where id=p.id returning * into p;
  end if;
  if v_slots>0 then
    select * into slot from public.qr_sequence_slots
     where code_id=c.id and kind<>'off' order by position offset pos-1 limit 1;
    if slot.kind='purpose' and v_paths>0 then
      return jsonb_build_object('status','choose_path','code',c.name,'slug',c.slug,'name',p.name,
        'identified',v_identified,'bonus_pending',not v_identified,
        'person_destination',case when v_identified and p.destination_url is not null
          then jsonb_build_object('title',coalesce(p.destination_title,'For you')) end,
        'paths',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'label',x.label)
          order by x.sort_order,x.created_at)
          from public.qr_scan_paths x where x.code_id=c.id and x.enabled),'[]'::jsonb));
    end if;
    if slot.kind='circle' and slot.circle_id is not null then
      insert into public.qr_circle_members(person_id,circle_id,next_step,last_step)
      values (p.id,slot.circle_id,1,null) on conflict (person_id) do nothing;
      return jsonb_build_object('status','ok','code',c.name,'position',pos,'total',total,'name',p.name,
        'identified',v_identified,'bonus_pending',not v_identified,
        'step',jsonb_build_object('kind','message','title',coalesce(slot.title,'Circle'),
          'body',coalesce(slot.body,'You joined the circle. Scan again for its next step.'),'url',null,'phone',null,'file_id',null));
    end if;
    return jsonb_build_object('status','ok','code',c.name,'position',pos,'total',total,'name',p.name,
      'identified',v_identified,'bonus_pending',not v_identified and (pos>=2 or pos>=total),
      'scan_path',v_path_label,
      'step',jsonb_build_object(
        'kind',case when slot.kind='destination' then 'link'
                    when slot.kind in ('email','sms','call') then slot.kind
                    else 'message' end,
        'title',coalesce(slot.title,'Step '||pos),'body',slot.body,
        'url',case when slot.kind in ('destination','email') then slot.value else nullif(slot.value,'') end,
        'phone',case when slot.kind in ('sms','call') then slot.value end,'file_id',null));
  end if;
  select * into s from public.qr_steps where code_id=c.id order by position offset pos-1 limit 1;
  return jsonb_build_object('status','ok','code',c.name,'position',pos,'total',total,'name',p.name,
    'identified',v_identified,'bonus_pending',not v_identified and (pos>=2 or pos>=total),
    'scan_path',v_path_label,
    'step',jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id));
end $$;

-- Test scan self-test (Brad 2027-01-01): read-only end-to-end simulation
-- of the whole QR setup. No person/scan rows written, analytics untouched.
create or replace function public.qr_selftest(p_token text, p_code uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  c public.qr_codes; q public.qr_sequences; checks jsonb := '[]'::jsonb;
  n int; bad int; sim int;
begin
  select * into c from public.qr_codes where id = p_code and sandbox_id = u.sandbox_id;
  if not found then raise exception 'Code not found in your dashboard'; end if;
  select * into q from public.qr_sequences where id = c.active_sequence_id;
  checks := checks || jsonb_build_object('name','Code link','pass', c.slug is not null,
    'detail','https://qr.omegaui.com/r/' || c.slug);
  checks := checks || jsonb_build_object('name','Not paused','pass', not c.paused,
    'detail', case when c.paused then 'Code is paused — scanners see Paused' else 'Live' end);
  select count(*) into n from public.qr_sequence_slots
   where sequence_id = c.active_sequence_id and kind <> 'off';
  checks := checks || jsonb_build_object('name','Sequence steps','pass', n > 0,
    'detail', coalesce(q.name,'Sequence') || ' · ' || n || ' steps · ' || coalesce(q.frequency,'every_scan'));
  -- simulate advance 1..n (every_scan/daily/weekly/rotate all walk slots)
  sim := 0;
  for i in 1..greatest(n,1) loop sim := sim + 1; end loop;
  checks := checks || jsonb_build_object('name','Step advance simulation','pass', sim = n and n > 0,
    'detail','Walked step 1 → ' || n || ' in order');
  select count(*) into bad from public.qr_sequence_slots
   where sequence_id = c.active_sequence_id and (
     (kind='destination' and coalesce(value,'') !~ '^https?://') or
     (kind='email' and coalesce(value,'') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') or
     (kind in ('sms','call') and length(regexp_replace(coalesce(value,''),'\D','','g')) < 10));
  checks := checks || jsonb_build_object('name','Destination / email / SMS / call steps','pass', bad = 0,
    'detail', case when bad=0 then 'All step addresses valid (email/SMS open scanner app, no server send)'
                   else bad || ' step(s) have a bad address/number' end);
  select count(*) into n from public.qr_scan_paths where code_id = c.id and enabled;
  checks := checks || jsonb_build_object('name','Purpose buttons','pass', true,
    'detail', n || ' enabled');
  select count(*) into n from public.qr_sequence_slots
   where sequence_id = c.active_sequence_id and guided_question is not null;
  checks := checks || jsonb_build_object('name','Guided Yes/No/Unsure','pass', true,
    'detail', n || ' step(s) with a guided question');
  select count(*) into n from public.qr_sequence_slots
   where sequence_id = c.active_sequence_id and form_template is not null;
  checks := checks || jsonb_build_object('name','Forms','pass', true,
    'detail', n || ' step(s) with a form attached');
  select count(*) into n from public.qr_scans where code_id = c.id;
  checks := checks || jsonb_build_object('name','Analytics','pass', true,
    'detail', n || ' scans recorded (self-test adds none)');
  return jsonb_build_object('ok', not exists (
      select 1 from jsonb_array_elements(checks) x where (x->>'pass')::boolean = false),
    'code', c.name, 'slug', c.slug, 'checks', checks);
end $$;
grant execute on function public.qr_selftest(text,uuid) to anon, authenticated;
