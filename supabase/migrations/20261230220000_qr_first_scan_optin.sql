-- TyRQ first-scan opt-in/signup (generic, every sandbox/code/person).
-- First scan: universal name screen. The exact name entered first is the
-- profile key thereafter (case/spelling preserved). Pressing Open with a
-- name + one chosen contact channel records opt-in: QR profile/Home Screen
-- messages always, plus ONLY the chosen channel (email OR text message).
-- SMS consent exists only when a phone number was entered under the text
-- wording shown before Open. Consent timestamp/source/exact wording stored.
-- Built-in Send inbox: qr_messages + person/owner RPCs. Push is NOT live;
-- the inbox is opened from the QR/Home Screen link (in progress).

alter table public.qr_people
  add column if not exists contact_email text,
  add column if not exists contact_phone text,
  add column if not exists consent_channel text
    check (consent_channel in ('qr_profile','qr_profile_email','qr_profile_sms')),
  add column if not exists consent_at timestamptz,
  add column if not exists consent_source text,
  add column if not exists consent_wording text;

-- Preserve existing people under their exact entered name.
update public.qr_people
   set name_key = name || substring(name_key from position('#' in name_key))
 where name is not null and name_key is not null and position('#' in name_key) > 0;

create table if not exists public.qr_messages (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  person_id uuid not null references public.qr_people(id) on delete cascade,
  direction text not null check (direction in ('owner_to_person','person_to_owner')),
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists qr_messages_person_at on public.qr_messages(person_id, at desc);
alter table public.qr_messages enable row level security;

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
      -- Exact same name thereafter: no lower-casing of the profile key.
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
grant execute on function public.qr_scan_v2(text,uuid,text,text,jsonb,text,text,text,text) to anon, authenticated;

-- Person inbox (Send): recognized device only. Optional p_body sends a reply.
create or replace function public.qr_person_inbox(p_slug text, p_device uuid, p_body text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c public.qr_codes; p public.qr_people;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then return jsonb_build_object('status','not_found'); end if;
  select * into p from public.qr_people
   where code_id = c.id and device_id = p_device and name is not null
   order by last_seen desc limit 1;
  if not found then return jsonb_build_object('status','need_name','code',c.name); end if;
  if nullif(btrim(coalesce(p_body,'')),'') is not null then
    insert into public.qr_messages(code_id, person_id, direction, body)
    values (c.id, p.id, 'person_to_owner', left(btrim(p_body),1000));
  end if;
  update public.qr_messages set read_at = now()
   where person_id = p.id and direction = 'owner_to_person' and read_at is null;
  return jsonb_build_object('status','ok','code',c.name,'name',p.name,
    'messages', coalesce((select jsonb_agg(jsonb_build_object(
        'direction',m.direction,'body',m.body,'at',m.at) order by m.at)
      from (select * from public.qr_messages where person_id = p.id order by at desc limit 100) m),
      '[]'::jsonb));
end $$;
grant execute on function public.qr_person_inbox(text,uuid,text) to anon, authenticated;

-- Owner sends into the person's QR inbox (dashboard People -> Send).
create or replace function public.qr_dash_send_message(p_token text, p_person uuid, p_body text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); v_code uuid;
begin
  if nullif(btrim(coalesce(p_body,'')),'') is null then raise exception 'Message is empty'; end if;
  select pp.code_id into v_code from public.qr_people pp
   where pp.id = p_person
     and exists (select 1 from public.qr_codes c where c.id = pp.code_id and c.sandbox_id = u.sandbox_id);
  if not found then raise exception 'Person not found in your dashboard'; end if;
  insert into public.qr_messages(code_id, person_id, direction, body)
  values (v_code, p_person, 'owner_to_person', left(btrim(p_body),1000));
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.qr_dash_send_message(text,uuid,text) to anon, authenticated;

-- qr_dash_get: same as public dashboard version, people now carry contact,
-- consent record, and latest inbox messages for the owner.
create or replace function public.qr_dash_get(p_token text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); c public.qr_codes;
begin
  select * into c from public.qr_codes where id = p_id and sandbox_id = u.sandbox_id;
  if not found then return null; end if;
  return jsonb_build_object(
    'code', to_jsonb(c),
    'steps', coalesce((select jsonb_agg(jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id,
        'file_name',(select f.name from public.qr_files f where f.id=s.file_id)) order by s.position)
      from public.qr_steps s where s.code_id=c.id), '[]'::jsonb),
    'totals', jsonb_build_object(
      'scans',(select count(*) from public.qr_scans where code_id=c.id),
      'people',(select count(*) from public.qr_people where code_id=c.id),
      'today',(select count(*) from public.qr_scans where code_id=c.id and at > now() - interval '24 hours')),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('day',d,'scans',n) order by d)
      from (select (at at time zone 'America/New_York')::date as d, count(*) as n from public.qr_scans
            where code_id=c.id and at > now() - interval '30 days' group by 1) t), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(jsonb_build_object('at',n.at,'position',n.position,'kind',n.kind,'device',n.device,
        'place',nullif(concat_ws(', ',n.city,n.region,n.country),''),'name',(select p.name from public.qr_people p where p.id=n.person_id)) order by n.at desc)
      from (select * from public.qr_scans where code_id=c.id order by at desc limit 50) n), '[]'::jsonb),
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
grant execute on function public.qr_dash_get(text,uuid) to anon, authenticated;
