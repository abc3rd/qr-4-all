-- MyQR owner assignment (Brad, 2026-12-31). Apply AFTER result-first
-- 20261231120000 (PR #18). Scan/signup -> owner notified in dashboard
-- inbox the moment identity is claimed -> owner sees name/contact in
-- People -> owner selects Purpose or Circle + Sequence -> scanner sees
-- "Account setup complete" and is taken to the reason they scanned.
-- Result-first preserved: no setup required to use a code; assignment
-- never blocks the result. Email/text/push sending is NOT built (no
-- sender in this repo): alert is in-app + owner tap-to-email/text links.

alter table public.qr_people
  add column if not exists assignment_status text not null default 'none'
    check (assignment_status in ('none','pending','assigned','complete')),
  add column if not exists assigned_purpose_id uuid references public.qr_scan_paths(id) on delete set null,
  add column if not exists assigned_circle_id uuid references public.qr_circles(id) on delete set null,
  add column if not exists assigned_sequence text
    check (assigned_sequence in ('everyone','circle','purpose','person')),
  add column if not exists assigned_at timestamptz,
  add column if not exists setup_complete_at timestamptz;

-- Grandfather identified people (Angie/brad1): never interrupt them.
update public.qr_people
   set assignment_status = 'complete',
       setup_complete_at = coalesce(setup_complete_at, identified_at, consent_at, first_seen)
 where name is not null and assignment_status = 'none';

-- New identity claim = pending owner assignment + owner alert.
-- (qr_scan_v3 already inserts the alert on identify; this trigger also
-- covers account claim paths and stamps pending exactly once.)
create or replace function public.qr_people_assignment_pending()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare v_sandbox uuid;
begin
  if new.name is not null and old.name is null
     and new.assignment_status = 'none' then
    new.assignment_status := 'pending';
    select sandbox_id into v_sandbox from public.qr_codes where id = new.code_id;
    if v_sandbox is not null then
      insert into public.qr_owner_alerts(sandbox_id, code_id, person_id)
      values (v_sandbox, new.code_id, new.id) on conflict do nothing;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists qr_people_assignment_pending on public.qr_people;
create trigger qr_people_assignment_pending
  before update of name on public.qr_people
  for each row execute function public.qr_people_assignment_pending();

-- Owner alert inbox: name + contact + Purpose + assignment state.
create or replace function public.qr_dash_alerts(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id',a.id,'kind',a.kind,'at',a.created_at,'read',a.read_at is not null,
      'scan_path',a.scan_path_label,'delivery','in_app',
      'person_id',a.person_id,'code_id',a.code_id,
      'person_name',p.name,'contact_email',p.contact_email,
      'contact_phone',p.contact_phone,
      'assignment_status',p.assignment_status,
      'position',p.last_step,'next_step',p.next_step,'scans',p.scan_count,
      'code_name',c.name,'code_slug',c.slug)
      order by a.created_at desc)
    from (select * from public.qr_owner_alerts where sandbox_id = u.sandbox_id
          order by created_at desc limit 50) a
    left join public.qr_people p on p.id = a.person_id
    left join public.qr_codes c on c.id = a.code_id), '[]'::jsonb);
end $$;

-- Owner selects Purpose or Circle + Sequence + start step for one person.
create or replace function public.qr_dash_assign(
  p_token text, p_person uuid, p_purpose uuid default null,
  p_circle uuid default null, p_sequence text default 'everyone',
  p_start_step int default 1)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  p public.qr_people; c public.qr_codes; sp public.qr_scan_paths;
  v_seq text := coalesce(nullif(p_sequence,''),'everyone');
  v_start int := greatest(1, coalesce(p_start_step,1));
begin
  select * into p from public.qr_people where id = p_person;
  if not found then raise exception 'Person not found'; end if;
  select * into c from public.qr_codes where id = p.code_id and sandbox_id = u.sandbox_id;
  if not found then raise exception 'Person not in your dashboard'; end if;
  if v_seq not in ('everyone','circle','purpose','person') then
    raise exception 'Unknown sequence'; end if;
  if p_purpose is not null then
    select * into sp from public.qr_scan_paths
     where id = p_purpose and code_id = c.id;
    if not found then raise exception 'Purpose not on this code'; end if;
  end if;
  if p_circle is not null and not exists (
      select 1 from public.qr_circles where id = p_circle and code_id = c.id) then
    raise exception 'Circle not on this code'; end if;
  if v_seq = 'circle' and p_circle is null then
    raise exception 'Pick a circle for the circle sequence'; end if;
  if v_seq = 'purpose' and p_purpose is null then
    raise exception 'Pick a Purpose for the Purpose sequence'; end if;

  update public.qr_people
     set assigned_purpose_id = p_purpose,
         assigned_circle_id = p_circle,
         assigned_sequence = v_seq,
         assignment_status = 'assigned',
         assigned_at = now(), setup_complete_at = now(),
         next_step = v_start, last_step = null
   where id = p.id returning * into p;

  if p_circle is not null then
    insert into public.qr_circle_members(person_id, circle_id, next_step, last_step)
    values (p.id, p_circle, v_start, null)
    on conflict (person_id) do update
      set circle_id = excluded.circle_id, next_step = excluded.next_step, last_step = null;
  else
    delete from public.qr_circle_members where person_id = p.id;
  end if;

  if sp.id is not null then
    insert into public.qr_scan_path_choices(code_id, person_id, path_id, label)
    values (c.id, p.id, sp.id, sp.label);
    update public.qr_owner_alerts set scan_path_label = sp.label, read_at = coalesce(read_at, now())
     where person_id = p.id;
  else
    update public.qr_owner_alerts set read_at = coalesce(read_at, now())
     where person_id = p.id;
  end if;

  return jsonb_build_object('ok',true,'assignment_status','assigned',
    'person_name',p.name,'sequence',v_seq,'start_step',v_start,
    'purpose',sp.label,
    'message','Account setup complete');
end $$;

-- Scanner poll: waiting -> assigned -> reason they scanned.
create or replace function public.qr_assignment_status(p_slug text, p_device uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; sp public.qr_scan_paths;
  v_url text; v_title text; v_total int; v_pos int;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then return jsonb_build_object('status','not_found'); end if;
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  if not found or p.name is null then
    return jsonb_build_object('status','anonymous','code',c.name); end if;
  if p.assigned_purpose_id is not null then
    select * into sp from public.qr_scan_paths where id = p.assigned_purpose_id;
  end if;
  v_url := case
    when p.assigned_sequence = 'person' then p.destination_url
    when sp.kind = 'link' then sp.url
    else null end;
  v_title := coalesce(sp.title, sp.label, p.destination_title, c.name);
  select greatest(
    (select count(*) from public.qr_sequence_slots where code_id = c.id and kind <> 'off'),
    (select count(*) from public.qr_steps where code_id = c.id)) into v_total;
  v_pos := coalesce(p.last_step, greatest(1, coalesce(p.next_step,1) - 1));
  return jsonb_build_object(
    'status', p.assignment_status, 'code', c.name, 'slug', c.slug,
    'name', p.name, 'sequence', p.assigned_sequence,
    'purpose', sp.label, 'reason_url', v_url, 'reason_title', v_title,
    'position', v_pos, 'total', v_total,
    'message', case when p.assignment_status in ('assigned','complete')
                    then 'Account setup complete' else 'Owner is setting your Purpose' end);
end $$;

-- Claim also stamps pending assignment + alert (covers account-first path).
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
  update public.qr_people
     set account_user_id = u.id,
         bonus_claimed_at = coalesce(bonus_claimed_at, now()),
         assignment_status = case when assignment_status = 'none' and name is not null
                                  then 'pending' else assignment_status end
   where id = p.id returning * into p;
  if c.sandbox_id is not null and p.name is not null then
    insert into public.qr_owner_alerts(sandbox_id, code_id, person_id)
    values (c.sandbox_id, c.id, p.id) on conflict do nothing;
  end if;
  return jsonb_build_object('ok',true,'own_code_slug',v_slug,
    'own_code_url','https://myqr.omegaui.com/r/' || v_slug,
    'assignment_status',p.assignment_status,
    'email',u.email,'name',u.display_name,'limits',public.qr_plan_limits(u.sandbox_id));
end $$;

-- People analytics: assignment + progress/position per person.
create or replace function public.qr_dash_get(p_token text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); c public.qr_codes;
  v_paid boolean := public.qr_has_all_access(u.sandbox_id); v_total int;
begin
  select * into c from public.qr_codes where id = p_id and sandbox_id = u.sandbox_id;
  if not found then return null; end if;
  select greatest(
    (select count(*) from public.qr_sequence_slots where code_id = c.id and kind <> 'off'),
    (select count(*) from public.qr_steps where code_id = c.id)) into v_total;
  return jsonb_build_object(
    'code', to_jsonb(c),
    'limits', public.qr_plan_limits(u.sandbox_id),
    'steps', coalesce((select jsonb_agg(jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id,
        'file_name',(select f.name from public.qr_files f where f.id=s.file_id)) order by s.position)
      from public.qr_steps s where s.code_id=c.id), '[]'::jsonb),
    'totals', case when v_paid then jsonb_build_object(
      'scans',(select count(*) from public.qr_scans where code_id=c.id),
      'people',(select count(*) from public.qr_people where code_id=c.id),
      'pending_assignment',(select count(*) from public.qr_people where code_id=c.id and assignment_status='pending'),
      'today',(select count(*) from public.qr_scans where code_id=c.id and at > now() - interval '24 hours'))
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
        'assignment_status',p.assignment_status,
        'assigned_purpose_id',p.assigned_purpose_id,
        'assigned_circle_id',p.assigned_circle_id,
        'assigned_sequence',p.assigned_sequence,
        'assigned_purpose',(select sp.label from public.qr_scan_paths sp where sp.id=p.assigned_purpose_id),
        'assigned_circle',(select cc.name from public.qr_circles cc where cc.id=p.assigned_circle_id),
        'position',coalesce(p.last_step, greatest(1, coalesce(p.next_step,1)-1)),
        'next_step',p.next_step,'total',v_total,
        'progress_pct',case when v_total>0 then round(100.0*least(v_total,coalesce(p.last_step,0))/v_total) else 0 end,
        'step_events', coalesce((select jsonb_agg(jsonb_build_object('position',ev.position,'kind',ev.kind,'title',ev.title,
          'delivered_at',ev.delivered_at,'scanned_at',ev.scanned_at,
          'viewed_at',ev.viewed_at,'confirmed_at',ev.confirmed_at) order by ev.position)
          from public.qr_step_events ev where ev.person_id=p.id), '[]'::jsonb),
        'onboarding',(select jsonb_build_object('status',o.status,'current_key',o.current_key,
          'answers',o.answers,'own_code_slug',o.own_code_slug,
          'started_at',o.started_at,'completed_at',o.completed_at)
          from public.qr_onboarding o where o.person_id = p.id),
        'messages', coalesce((select jsonb_agg(jsonb_build_object('direction',m.direction,'body',m.body,'at',m.at) order by m.at)
          from (select * from public.qr_messages where person_id = p.id order by at desc limit 20) m), '[]'::jsonb))
        order by case when p.assignment_status='pending' then 0 else 1 end, p.last_seen desc)
      from (select * from public.qr_people where code_id=c.id order by last_seen desc limit 500) p), '[]'::jsonb));
end $$;

grant execute on function public.qr_dash_assign(text,uuid,uuid,uuid,text,int) to anon, authenticated;
grant execute on function public.qr_assignment_status(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_alerts(text) to anon, authenticated;
grant execute on function public.qr_dash_get(text,uuid) to anon, authenticated;
grant execute on function public.qr_onboarding_claim(text,uuid,text) to anon, authenticated;

-- Step confirmation (Brad, employee process): a step is confirmed when
-- the instruction/data was delivered, scanned, and the viewing entity
-- accessed it. Analytics per step: delivered/scanned/viewed/confirmed
-- timestamps. Position advances on confirmed access.
create table if not exists public.qr_step_events (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  person_id uuid not null references public.qr_people(id) on delete cascade,
  position int not null default 0,
  kind text, title text,
  delivered_at timestamptz, scanned_at timestamptz,
  viewed_at timestamptz, confirmed_at timestamptz,
  unique (person_id, position, kind)
);
alter table public.qr_step_events enable row level security;
alter table public.qr_codes
  add column if not exists require_step_confirm boolean not null default false;

-- Delivered + scanned are stamped server-side from every scan row.
create or replace function public.qr_scans_step_event()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.person_id is not null and coalesce(new.position,0) > 0 then
    insert into public.qr_step_events(code_id,person_id,position,kind,delivered_at,scanned_at)
    values (new.code_id,new.person_id,new.position,new.kind,new.at,new.at)
    on conflict (person_id,position,kind) do update
      set delivered_at = coalesce(public.qr_step_events.delivered_at, excluded.delivered_at),
          scanned_at = excluded.scanned_at;
  end if;
  return new;
end $$;
drop trigger if exists qr_scans_step_event on public.qr_scans;
create trigger qr_scans_step_event after insert on public.qr_scans
  for each row execute function public.qr_scans_step_event();

-- Viewed beacon + explicit Confirm. Confirmed access advances position.
create or replace function public.qr_step_event(
  p_slug text, p_device uuid, p_event text, p_position int default 0,
  p_kind text default 'sequence', p_title text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; v_kind text := coalesce(nullif(p_kind,''),'sequence');
begin
  if p_event not in ('viewed','confirmed') then raise exception 'Unknown step event'; end if;
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then return jsonb_build_object('ok',false,'status','not_found'); end if;
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  if not found then return jsonb_build_object('ok',false,'status','no_person'); end if;
  insert into public.qr_step_events(code_id,person_id,position,kind,title,
      delivered_at,scanned_at,viewed_at,confirmed_at)
  values (c.id,p.id,coalesce(p_position,0),v_kind,nullif(p_title,''),
      now(),now(),
      case when p_event='viewed' then now() end,
      case when p_event='confirmed' then now() end)
  on conflict (person_id,position,kind) do update set
      viewed_at = coalesce(public.qr_step_events.viewed_at,
                    case when p_event='viewed' then now() end),
      confirmed_at = coalesce(public.qr_step_events.confirmed_at,
                    case when p_event='confirmed' then now() end),
      title = coalesce(nullif(p_title,''), public.qr_step_events.title);
  if p_event = 'confirmed' and coalesce(p_position,0) > 0 then
    update public.qr_people
       set last_step = greatest(coalesce(last_step,0), p_position),
           next_step = greatest(coalesce(next_step,1), p_position + 1)
     where id = p.id returning * into p;
    update public.qr_circle_members
       set last_step = greatest(coalesce(last_step,0), p_position),
           next_step = greatest(coalesce(next_step,1), p_position + 1)
     where person_id = p.id;
  end if;
  return jsonb_build_object('ok',true,'event',p_event,'position',p_position,
    'next_step',p.next_step,'confirmed',p_event='confirmed');
end $$;

create or replace function public.qr_dash_step_confirm_toggle(
  p_token text, p_id uuid, p_enabled boolean)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  update public.qr_codes set require_step_confirm = coalesce(p_enabled,false)
   where id = p_id and sandbox_id = u.sandbox_id;
  if not found then raise exception 'Code not found in your dashboard'; end if;
  return jsonb_build_object('ok',true,'require_step_confirm',coalesce(p_enabled,false));
end $$;

grant execute on function public.qr_step_event(text,uuid,text,int,text,text) to anon, authenticated;
grant execute on function public.qr_dash_step_confirm_toggle(text,uuid,boolean) to anon, authenticated;

-- qr_scan_v3 with step-confirm enforcement: when the owner turns on
-- require_step_confirm (employee process), scanning delivers the step
-- but position does NOT advance until qr_step_event confirmed.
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
      update public.qr_people set scan_count=scan_count+1,last_seen=now(),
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
      if cm.last_step is not null and p.last_seen>now()-interval '8 seconds' then cpos:=cm.last_step;
      else
        cpos:=cm.next_step;
        if cpos>ctotal then cpos:=case when cc.at_end='restart' then 1 else ctotal end; end if;
        if cpos<1 then cpos:=1; end if;
        select * into cs from public.qr_circle_steps where circle_id=cc.id order by position offset cpos-1 limit 1;
        insert into public.qr_scans(code_id,person_id,position,kind,device,browser,country,region,city,scan_path_id,scan_path_label)
        values (c.id,p.id,cpos,cs.kind,p_meta->>'device',p_meta->>'browser',p_meta->>'country',p_meta->>'region',p_meta->>'city',v_path_id,v_path_label);
        update public.qr_circle_members set next_step=case when c.require_step_confirm then cpos else cpos+1 end,last_step=cpos where person_id=p.id;
        update public.qr_people set scan_count=scan_count+1,last_seen=now() where id=p.id returning * into p;
      end if;
      select * into cs from public.qr_circle_steps where circle_id=cc.id order by position offset cpos-1 limit 1;
      return jsonb_build_object('status','ok','code',c.name,'position',cpos,'total',ctotal,'name',p.name,
        'identified',v_identified,'bonus_pending',not v_identified,'circle',cc.name,'scan_path',v_path_label,
        'step',jsonb_build_object('kind',cs.kind,'title',cs.title,'body',cs.body,'url',cs.url,'phone',cs.phone,'file_id',cs.file_id));
    end if;
  end if;

  -- Everyone sequence: 10 fill-blank slots when saved, else legacy steps.
  if p.last_step is not null and p.last_seen>now()-interval '8 seconds' then pos:=p.last_step;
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
      last_step=pos,scan_count=scan_count+1,last_seen=now(),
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
        'kind',case when slot.kind='destination' then 'link' else 'message' end,
        'title',coalesce(slot.title,'Step '||pos),'body',slot.body,
        'url',case when slot.kind='destination' then slot.value else nullif(slot.value,'') end,
        'phone',null,'file_id',null));
  end if;
  select * into s from public.qr_steps where code_id=c.id order by position offset pos-1 limit 1;
  return jsonb_build_object('status','ok','code',c.name,'position',pos,'total',total,'name',p.name,
    'identified',v_identified,'bonus_pending',not v_identified and (pos>=2 or pos>=total),
    'scan_path',v_path_label,
    'step',jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id));
end $$;

grant execute on function public.qr_scan_v3(text,uuid,text,text,jsonb,text,text,text,text,text,boolean,text,boolean,boolean) to anon, authenticated;

-- Standard account persistence for ALL accounts (Brad correction):
-- persistent identity, return scan recognizes you, sign-in path,
-- dashboard return, password reset. Same in every sandbox.
alter table public.qr_people
  add column if not exists account_user_id uuid references public.qr_users(id) on delete set null;
update public.qr_people p set account_user_id = o.account_user_id
  from public.qr_onboarding o
 where o.person_id = p.id and o.account_user_id is not null
   and p.account_user_id is null;

-- Longer return window: sessions last 90 days, refreshed on sign-in.
alter table public.qr_sessions
  alter column expires_at set default now() + interval '90 days';

create table if not exists public.qr_password_resets (
  token_hash text primary key,
  user_id uuid not null references public.qr_users(id) on delete cascade,
  expires_at timestamptz not null default now() + interval '1 hour',
  used_at timestamptz, created_at timestamptz not null default now()
);
alter table public.qr_password_resets enable row level security;

-- Request: always generic answer (no account enumeration). Token is
-- stored hashed; email delivery needs a sender (not built yet), so the
-- dashboard labels reset delivery honestly until a sender exists.
create or replace function public.qr_password_reset_request(p_email text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users; v_tok text;
begin
  select * into u from public.qr_users where email = lower(btrim(coalesce(p_email,'')));
  if found then
    v_tok := replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','');
    insert into public.qr_password_resets(token_hash, user_id)
    values (encode(digest(v_tok,'sha256'),'hex'), u.id);
    -- Delivery hook: send https://myqr.omegaui.com/dashboard?reset=<token>
    -- by email once an email sender is connected. Token never returned here.
  end if;
  return jsonb_build_object('ok',true,
    'message','If that email has an account, a reset link is on its way. Reset email delivery is being connected — if nothing arrives, sign in on a device that remembers you.');
end $$;

create or replace function public.qr_password_reset(p_token text, p_password text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r public.qr_password_resets; u public.qr_users;
begin
  if coalesce(length(p_password),0) < 8 then raise exception 'Password must be at least 8 characters'; end if;
  select * into r from public.qr_password_resets
   where token_hash = encode(digest(coalesce(p_token,''),'sha256'),'hex')
     and used_at is null and expires_at > now();
  if not found then raise exception 'Reset link expired. Request a new one.'; end if;
  update public.qr_users set pass_hash = crypt(p_password, gen_salt('bf')),
      failed = 0, locked_until = null
   where id = r.user_id returning * into u;
  update public.qr_password_resets set used_at = now() where token_hash = r.token_hash;
  delete from public.qr_sessions where user_id = u.id;
  return jsonb_build_object('ok',true,'token',public.qr_new_session(u.id),
    'email',u.email,'name',u.display_name,
    'message','Password reset. You are signed in.');
end $$;

create or replace function public.qr_change_password(
  p_token text, p_current text, p_password text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  if u.pass_hash <> crypt(coalesce(p_current,''), u.pass_hash) then
    raise exception 'Current password did not match'; end if;
  if coalesce(length(p_password),0) < 8 then raise exception 'Password must be at least 8 characters'; end if;
  update public.qr_users set pass_hash = crypt(p_password, gen_salt('bf')) where id = u.id;
  return jsonb_build_object('ok',true,'message','Password changed.');
end $$;

-- Return scan recognition: this device person, account link, own QR,
-- position preserved, sign-in path. No contact values returned.
create or replace function public.qr_return_status(p_slug text, p_device uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people; v_own text; v_total int;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then return jsonb_build_object('status','not_found'); end if;
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  if not found then return jsonb_build_object('status','new','code',c.name); end if;
  if p.account_user_id is not null then
    select slug into v_own from public.qr_codes
     where sandbox_id = (select sandbox_id from public.qr_users where id = p.account_user_id)
     order by created_at limit 1;
  end if;
  select greatest(
    (select count(*) from public.qr_sequence_slots where code_id = c.id and kind <> 'off'),
    (select count(*) from public.qr_steps where code_id = c.id)) into v_total;
  return jsonb_build_object(
    'status', case when p.account_user_id is not null then 'account'
                   when p.name is not null then 'identified' else 'anonymous' end,
    'code',c.name,'name',p.name,'own_code_slug',v_own,
    'own_code_url',case when v_own is not null then 'https://myqr.omegaui.com/r/'||v_own end,
    'assignment_status',p.assignment_status,
    'position',coalesce(p.last_step, greatest(1,coalesce(p.next_step,1)-1)),
    'next_step',p.next_step,'total',v_total,'scans',p.scan_count,
    'dashboard_url','https://myqr.omegaui.com/dashboard',
    'signin_url','https://myqr.omegaui.com/dashboard?signin=1');
end $$;

grant execute on function public.qr_password_reset_request(text) to anon, authenticated;
grant execute on function public.qr_password_reset(text,text) to anon, authenticated;
grant execute on function public.qr_change_password(text,text,text) to anon, authenticated;
grant execute on function public.qr_return_status(text,uuid) to anon, authenticated;
