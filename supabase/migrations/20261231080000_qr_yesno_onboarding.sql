-- TyRQ default yes/no onboarding sequence (Brad, 2026-12-31).
-- Each NEW named scanner gets their own onboarding progress on the code they
-- scanned: plain yes/no questions, one at a time, set up through the scan
-- itself, ending in their own free account + template code if they say yes.
-- Generic every sandbox/code (owner can turn it off per code). No fake
-- accounts: account step is real qr_auth signup/sign-in + claim.
-- Order: person-specific destination > onboarding > owner sequence.
-- Existing people are grandfathered skipped (Angie untouched).

alter table public.qr_codes
  add column if not exists onboarding_enabled boolean not null default true;

create table if not exists public.qr_onboarding (
  person_id uuid primary key references public.qr_people(id) on delete cascade,
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending','in_progress','completed','skipped','account_created')),
  current_key text,
  answers jsonb not null default '{}'::jsonb,
  account_user_id uuid references public.qr_users(id) on delete set null,
  own_code_slug text,
  started_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz
);
alter table public.qr_onboarding enable row level security;

insert into public.qr_onboarding(person_id, code_id, status, answers, completed_at)
select p.id, p.code_id, 'skipped', '{"legacy":true}'::jsonb, now()
from public.qr_people p
on conflict (person_id) do nothing;

create or replace function public.qr_onboarding_payload(p_key text) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select case p_key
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
      'body','Forever free: one dynamic code with an assigned name and live scan count. Each function one time on free; paid is $9.99/mo for 10 codes, all access. No card to start.',
      'question','Do you want your own free code?',
      'yes_label','Yes, set mine up','no_label','No thanks')
    when 'want_account' then jsonb_build_object('key',p_key,'step',5,'total',5,
      'title','Your dashboard keeps your code',
      'body','A free account gives you your own dashboard: change your destination, see your scan count, message your scanners. You set a password next — that is the whole setup.',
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
end $$;

create or replace function public.qr_dash_onboarding_toggle(p_token text, p_id uuid, p_enabled boolean)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  update public.qr_codes set onboarding_enabled = coalesce(p_enabled,true)
   where id = p_id and sandbox_id = u.sandbox_id;
  if not found then raise exception 'Code not found in your dashboard'; end if;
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
        'onboarding',(select jsonb_build_object('status',o.status,'current_key',o.current_key,
          'answers',o.answers,'own_code_slug',o.own_code_slug,
          'started_at',o.started_at,'completed_at',o.completed_at)
          from public.qr_onboarding o where o.person_id = p.id),
        'messages', coalesce((select jsonb_agg(jsonb_build_object('direction',m.direction,'body',m.body,'at',m.at) order by m.at)
          from (select * from public.qr_messages where person_id = p.id order by at desc limit 20) m), '[]'::jsonb))
        order by p.last_seen desc)
      from (select * from public.qr_people where code_id=c.id order by last_seen desc limit 500) p), '[]'::jsonb));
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
  if exists (select 1 from public.qr_onboarding o where o.person_id = p_person
             and o.answers->>'want_messages' = 'false') then
    raise exception 'This person said no to QR inbox messages in onboarding.';
  end if;
  perform public.qr_check_function(u.sandbox_id, 'send_message');
  insert into public.qr_messages(code_id, person_id, direction, body)
  values (v_code, p_person, 'owner_to_person', left(btrim(p_body),1000));
  perform public.qr_record_function(u.sandbox_id, 'send_message');
  return jsonb_build_object('ok', true);
end $$;


revoke execute on function public.qr_onboarding_payload(text) from public, anon, authenticated;
grant execute on function public.qr_onboarding_claim(text,uuid,text) to anon, authenticated;
grant execute on function public.qr_dash_onboarding_toggle(text,uuid,boolean) to anon, authenticated;
grant execute on function public.qr_dash_get(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_send_message(text,uuid,text) to anon, authenticated;
grant execute on function public.qr_scan_v2(text,uuid,text,text,jsonb,text,text,text,text,text,boolean) to anon, authenticated;
