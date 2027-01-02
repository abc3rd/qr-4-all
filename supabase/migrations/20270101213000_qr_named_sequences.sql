-- MyQR named sequences + frequency (Brad, 2027-01-01 21:27 EST).
-- "the sequence you have for me now name it sequence one... the app needs
-- a place to name each sequence... quick sequence selection... change the
-- sequence on the code" + "each sequence has steps and may have a
-- frequency in which we run the sequence."
-- Apply AFTER result-first sequence10 (20261231120000) and standard
-- defaults (20261231140000). Scanner flow unchanged: qr_scan_v3 still
-- reads qr_sequence_slots by code_id; the ACTIVE sequence's slots carry
-- the code_id, inactive library sequences carry code_id null. Quick
-- select swaps that assignment in one transaction. No new QR codes;
-- brad1 destination untouched, its current slots become "Sequence One".

create table if not exists public.qr_sequences (
  id uuid primary key default gen_random_uuid(),
  sandbox_id uuid references public.qr_sandboxes(id) on delete cascade,
  code_id uuid references public.qr_codes(id) on delete set null,
  name text not null check (length(btrim(name)) between 1 and 60),
  frequency text not null default 'every_scan'
    check (frequency in ('every_scan','daily','weekly','date_range','rotate')),
  starts_on date,
  ends_on date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_on is null or starts_on is null or ends_on >= starts_on)
);
alter table public.qr_sequences enable row level security;
create unique index if not exists qr_sequences_sandbox_name
  on public.qr_sequences (sandbox_id, lower(btrim(name)))
  where sandbox_id is not null;

alter table public.qr_codes
  add column if not exists active_sequence_id uuid
    references public.qr_sequences(id) on delete set null;
alter table public.qr_sequence_slots
  add column if not exists sequence_id uuid
    references public.qr_sequences(id) on delete cascade;
alter table public.qr_sequence_slots alter column code_id drop not null;
alter table public.qr_sequence_slots
  drop constraint if exists qr_sequence_slots_code_id_position_key;
create unique index if not exists qr_sequence_slots_sequence_position
  on public.qr_sequence_slots (sequence_id, position)
  where sequence_id is not null;
create index if not exists qr_sequence_slots_code
  on public.qr_sequence_slots (code_id, position) where code_id is not null;

alter table public.qr_people
  add column if not exists sequence_last_advanced_at timestamptz,
  add column if not exists sequence_seen_id uuid;

-- Backfill: every code that already has slots gets its current sequence
-- preserved as "Sequence One" (brad1 included), active on that code.
-- Codes in the same sandbox share one library, so later codes get
-- "Sequence One (code name)" only when the plain name is taken.
do $$
declare c record; v_seq uuid; v_name text; n int;
begin
  for c in
    select distinct s.code_id, cd.sandbox_id, cd.name as code_name, cd.slug
      from public.qr_sequence_slots s
      join public.qr_codes cd on cd.id = s.code_id
     where s.sequence_id is null
  loop
    v_name := 'Sequence One';
    if c.sandbox_id is not null and exists (
        select 1 from public.qr_sequences q
         where q.sandbox_id = c.sandbox_id and lower(btrim(q.name)) = lower(v_name)) then
      v_name := left('Sequence One (' || coalesce(c.code_name, c.slug, 'code') || ')', 60);
      n := 2;
      while exists (select 1 from public.qr_sequences q
                     where q.sandbox_id = c.sandbox_id
                       and lower(btrim(q.name)) = lower(v_name)) loop
        v_name := left('Sequence One (' || coalesce(c.code_name, c.slug, 'code')
                       || ' ' || n || ')', 60);
        n := n + 1;
      end loop;
    end if;
    insert into public.qr_sequences(sandbox_id, code_id, name)
    values (c.sandbox_id, c.code_id, v_name) returning id into v_seq;
    update public.qr_sequence_slots set sequence_id = v_seq
     where code_id = c.code_id and sequence_id is null;
    update public.qr_codes set active_sequence_id = v_seq
     where id = c.code_id and active_sequence_id is null;
  end loop;
end $$;

-- Library + active sequence + slots for the dashboard Sequence tab.
create or replace function public.qr_dash_sequences(p_token text, p_code uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); c public.qr_codes;
begin
  select * into c from public.qr_codes where id = p_code and sandbox_id = u.sandbox_id;
  if not found then raise exception 'Code not found in your dashboard'; end if;
  return jsonb_build_object(
    'active_sequence_id', c.active_sequence_id,
    'sequences', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', q.id, 'name', q.name, 'frequency', q.frequency,
          'starts_on', q.starts_on, 'ends_on', q.ends_on,
          'code_id', q.code_id, 'active', q.id = c.active_sequence_id,
          'steps', (select count(*) from public.qr_sequence_slots s
                     where s.sequence_id = q.id and s.kind <> 'off'))
        order by q.created_at, q.name)
        from public.qr_sequences q where q.sandbox_id = u.sandbox_id), '[]'::jsonb));
end $$;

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
      insert into public.qr_sequence_slots(sequence_id, code_id, position, kind, title, body, value, circle_id)
      select v_seq, null, position, kind, title, body, value, circle_id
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

-- Quick select: one tap makes a library sequence the code's active
-- sequence. Slots swap code_id so qr_scan_v3 / analytics position keep
-- working unchanged. Scanner place (next_step) is preserved.
create or replace function public.qr_dash_sequence_activate(p_token text, p_code uuid, p_sequence uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); c public.qr_codes; q public.qr_sequences;
begin
  select * into c from public.qr_codes where id = p_code and sandbox_id = u.sandbox_id for update;
  if not found then raise exception 'Code not found in your dashboard'; end if;
  select * into q from public.qr_sequences where id = p_sequence and sandbox_id = u.sandbox_id;
  if not found then raise exception 'Sequence not found in your library'; end if;
  update public.qr_sequence_slots set code_id = null
   where code_id = p_code and sequence_id is distinct from p_sequence;
  -- Circle slots only make sense on their own code; keep them, scan
  -- falls through to a message when the circle is not on this code.
  update public.qr_sequence_slots set code_id = p_code where sequence_id = p_sequence;
  update public.qr_codes set active_sequence_id = p_sequence where id = p_code;
  update public.qr_sequences set updated_at = now() where id = p_sequence;
  return jsonb_build_object('ok', true, 'active_sequence_id', p_sequence, 'name', q.name);
end $$;

-- Sequence tab load/save now target a named sequence. Without
-- p_sequence they keep the old behavior on the code's active sequence,
-- creating "Sequence One" from defaults on first save.
drop function if exists public.qr_dash_sequence10(text, uuid);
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
        'circle_id',x.circle_id) order by x.position)
      into v from public.qr_sequence_slots x where x.sequence_id = v_seq;
  else
    select jsonb_agg(jsonb_build_object('position',x.position,'kind',x.kind,
        'title',coalesce(x.title,''),'body',coalesce(x.body,''),'value',coalesce(x.value,''),
        'circle_id',x.circle_id) order by x.position)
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

-- Frequency gate, called by api/scan.js before qr_scan_v3 on a plain
-- scan (no Purpose choice / claim / setup). Returns hold=true with the
-- step to show when the sequence must not advance yet; otherwise marks
-- the advance and lets qr_scan_v3 deliver result-first as usual.
-- daily/weekly: one advance per person per day/week, rescans repeat
-- the current step. date_range: outside the range the sequence rests
-- (message step, no advance). rotate: each scan takes the next step
-- in rotation for everybody. every_scan: no gate.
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
        'kind', case when slot.kind = 'destination' then 'link' else 'message' end,
        'title', coalesce(slot.title, 'Step ' || pos), 'body', slot.body,
        'url', case when slot.kind = 'destination' then slot.value else nullif(slot.value, '') end,
        'phone', null, 'file_id', null));
  end if;
  if p.id is not null then
    update public.qr_people
       set sequence_seen_id = q.id, sequence_last_advanced_at = now()
     where id = p.id;
  end if;
  return jsonb_build_object('hold', false, 'sequence', q.name);
end $$;

grant execute on function public.qr_dash_sequences(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_sequence_save(text,jsonb) to anon, authenticated;
grant execute on function public.qr_dash_sequence_activate(text,uuid,uuid) to anon, authenticated;
grant execute on function public.qr_dash_sequence10(text,uuid,uuid) to anon, authenticated;
grant execute on function public.qr_sequence_frequency_gate(text,uuid) to anon, authenticated;

-- QR ID standard (Brad 2027-01-01, final): 4-letter entity + YYYYMMDD +
-- HHMM (24h print time) + 5-digit sequential, no dashes, no purpose,
-- no personal name. Example BRAC20270101213700001 (21 chars). Sequential
-- grows past 5 digits later. Stable per code, unique, printed on card.
alter table public.qr_codes
  add column if not exists qr_entity_code text,
  add column if not exists qr_number int,
  add column if not exists qr_printed_at timestamptz,
  add column if not exists qr_full_id text;
create unique index if not exists qr_codes_full_id on public.qr_codes(qr_full_id)
  where qr_full_id is not null;
create unique index if not exists qr_codes_sandbox_number
  on public.qr_codes(sandbox_id, qr_number)
  where sandbox_id is not null and qr_number is not null;

create or replace function public.qr_entity_letters(p_sandbox uuid, p_name text)
returns text language plpgsql stable security definer set search_path = public as $$
declare v text;
begin
  select display_name into v from public.qr_sandboxes where id = p_sandbox;
  v := upper(regexp_replace(coalesce(v, p_name, 'MYQR'), '[^A-Za-z]', '', 'g'));
  if length(v) < 4 then v := v || 'MYQR'; end if;
  return left(v, 4);
end $$;

create or replace function public.qr_assign_full_id()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.qr_full_id is not null then return new; end if;
  new.qr_entity_code := coalesce(new.qr_entity_code,
    public.qr_entity_letters(new.sandbox_id, new.name));
  new.qr_printed_at := coalesce(new.qr_printed_at, now());
  if new.qr_number is null then
    select coalesce(max(qr_number), 0) + 1 into new.qr_number
      from public.qr_codes
     where sandbox_id is not distinct from new.sandbox_id;
  end if;
  new.qr_full_id := new.qr_entity_code
    || to_char(new.qr_printed_at at time zone 'America/New_York', 'YYYYMMDDHH24MI')
    || lpad(new.qr_number::text, 5, '0');
  return new;
end $$;
drop trigger if exists qr_codes_assign_full_id on public.qr_codes;
create trigger qr_codes_assign_full_id before insert on public.qr_codes
  for each row execute function public.qr_assign_full_id();

-- Backfill in created order per sandbox. brad1 is QR code 1:
-- BRAC20270101213700001, printed 2027-01-01 21:37 ET, name off card.
do $$
declare c record; n int;
begin
  update public.qr_codes
     set qr_entity_code = 'BRAC', qr_number = 1,
         qr_printed_at = timestamptz '2027-01-01 21:37:00-05',
         qr_full_id = 'BRAC20270101213700001'
   where slug = 'brad1' and qr_full_id is null;
  for c in select * from public.qr_codes where qr_full_id is null
            order by sandbox_id nulls last, created_at, slug loop
    select coalesce(max(qr_number), 0) + 1 into n from public.qr_codes
     where sandbox_id is not distinct from c.sandbox_id;
    update public.qr_codes
       set qr_entity_code = public.qr_entity_letters(c.sandbox_id, c.name),
           qr_number = n,
           qr_printed_at = coalesce(qr_printed_at, created_at),
           qr_full_id = public.qr_entity_letters(c.sandbox_id, c.name)
             || to_char(coalesce(qr_printed_at, created_at)
                          at time zone 'America/New_York', 'YYYYMMDDHH24MI')
             || lpad(n::text, 5, '0')
     where id = c.id;
  end loop;
end $$;

-- Dashboard list carries QR ID + link together (number/link/code trio).
create or replace function public.qr_dash_list(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return coalesce((select jsonb_agg(x order by x->>'qr_full_id') from (
    select jsonb_build_object('id',c.id,'slug',c.slug,'name',c.name,'mode',c.mode,'paused',c.paused,
      'ask_name',c.ask_name,'created_at',c.created_at,
      'qr_full_id',c.qr_full_id,'qr_number',c.qr_number,'qr_entity_code',c.qr_entity_code,
      'active_sequence_id',c.active_sequence_id,
      'steps',(select count(*) from public.qr_steps s where s.code_id=c.id),
      'people',(select count(*) from public.qr_people p where p.code_id=c.id),
      'scans',(select count(*) from public.qr_scans n where n.code_id=c.id),
      'destination',(select s.url from public.qr_steps s where s.code_id=c.id and s.kind='link' order by s.position limit 1)) as x
    from public.qr_codes c where c.sandbox_id = u.sandbox_id) t), '[]'::jsonb);
end $$;

-- Registry export: one line per account/code, no secrets. The app cannot
-- write Dropbox directly; dashboard exports CSV, team registry lives in
-- Dropbox /QR Registry/ (index CSV + XLSX, filename = full QR ID).
create or replace function public.qr_dash_registry(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return coalesce((select jsonb_agg(jsonb_build_object(
      'qr_id', c.qr_full_id, 'entity', c.qr_entity_code, 'number', c.qr_number,
      'account', u.email, 'slug', c.slug,
      'link', 'https://myqr.omegaui.com/r/' || c.slug,
      'sequence', q.name, 'frequency', q.frequency,
      'status', case when c.paused then 'paused' else 'active' end,
      'printed_at', c.qr_printed_at, 'created_at', c.created_at)
    order by c.qr_full_id)
    from public.qr_codes c
    left join public.qr_sequences q on q.id = c.active_sequence_id
    where c.sandbox_id = u.sandbox_id), '[]'::jsonb);
end $$;
grant execute on function public.qr_dash_registry(text) to anon, authenticated;
