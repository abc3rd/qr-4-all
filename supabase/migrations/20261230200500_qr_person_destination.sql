-- Generic per-person destination override (enterprise, every sandbox/code/person).
-- A recognized person with an override always lands on their own destination;
-- everyone else follows the code's shared steps. Owner sets/clears it per person.
alter table public.qr_people
  add column if not exists destination_url text,
  add column if not exists destination_title text;

create or replace function public.qr_admin_person_destination(
  p_key text, p_person uuid, p_url text, p_title text default null
) returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.qr_check(p_key);
  if p_url is not null and p_url !~ '^https?://' then
    raise exception 'Destination must start with http:// or https://';
  end if;
  update public.qr_people
     set destination_url = nullif(btrim(coalesce(p_url,'')),''),
         destination_title = nullif(btrim(coalesce(p_title,'')),'')
   where id = p_person;
  if not found then raise exception 'Person not found'; end if;
end $$;
grant execute on function public.qr_admin_person_destination(text, uuid, text, text) to anon, authenticated;

-- qr_scan: after person resolution, override wins. Full function is the
-- 20261230072458 version with the override block inserted before step lookup;
-- apply by re-creating qr_scan from that migration plus:
--   if p.destination_url is not null then
--     insert scan row (kind 'link', position 0);
--     update person scan_count/last_seen;
--     return {status:'ok', code, name, position:0, total,
--             step:{kind:'link', title:coalesce(p.destination_title,'For you'),
--                   url:p.destination_url}};
--   end if;
-- (Kept as patch note so this file never silently forks the scan function;
--  the repo PR carries the full re-created function.)

create or replace function public.qr_scan(p_slug text, p_device uuid, p_name text default null, p_tag text default null, p_meta jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c public.qr_codes; p public.qr_people; s public.qr_steps; total int; pos int; nk text; nm text;
begin
  select * into c from public.qr_codes where slug = lower(p_slug);
  if not found then return jsonb_build_object('status','not_found'); end if;
  if c.paused then return jsonb_build_object('status','paused','code',c.name); end if;
  select count(*) into total from public.qr_steps where code_id = c.id;
  if total = 0 then return jsonb_build_object('status','empty','code',c.name); end if;
  select * into p from public.qr_people where code_id = c.id and device_id = p_device order by last_seen desc limit 1;
  if not found then
    if c.ask_name and c.mode = 'personal' then
      nm := nullif(btrim(coalesce(p_name,'')),'');
      if nm is null then return jsonb_build_object('status','need_name','code',c.name); end if;
      nm := left(nm, 40);
      nk := lower(nm) || '#' || regexp_replace(coalesce(p_tag,''), '\D', '', 'g');
      select * into p from public.qr_people where code_id = c.id and name_key = nk;
      if found then update public.qr_people set device_id = p_device where id = p.id returning * into p;
      else insert into public.qr_people(code_id, device_id, name, name_key, device) values (c.id, p_device, nm, nk, p_meta->>'device') returning * into p; end if;
    else
      insert into public.qr_people(code_id, device_id, device) values (c.id, p_device, p_meta->>'device') returning * into p;
    end if;
  end if;
  if p.destination_url is not null then
    insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
    values (c.id, p.id, 0, 'link', p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
    update public.qr_people set scan_count = scan_count + 1, last_seen = now(), device = coalesce(p_meta->>'device', device) where id = p.id;
    return jsonb_build_object('status','ok','code',c.name,'position',0,'total',total,'name',p.name,
      'step', jsonb_build_object('kind','link','title',coalesce(p.destination_title,'For you'),'body',null,'url',p.destination_url,'phone',null,'file_id',null));
  end if;
  if p.last_step is not null and p.last_seen > now() - interval '8 seconds' then pos := p.last_step;
  else
    if c.mode = 'rotate' then update public.qr_codes set rotate_pos = (rotate_pos % total) + 1 where id = c.id returning rotate_pos into pos;
    else pos := p.next_step; if pos > total then pos := case when c.at_end = 'restart' then 1 else total end; end if; if pos < 1 then pos := 1; end if; end if;
    select * into s from public.qr_steps where code_id = c.id order by position offset pos - 1 limit 1;
    insert into public.qr_scans(code_id, person_id, position, kind, device, browser, country, region, city)
    values (c.id, p.id, pos, s.kind, p_meta->>'device', p_meta->>'browser', p_meta->>'country', p_meta->>'region', p_meta->>'city');
    update public.qr_people set next_step = case when c.mode = 'rotate' then next_step else pos + 1 end, last_step = pos, scan_count = scan_count + 1, last_seen = now(), device = coalesce(p_meta->>'device', device) where id = p.id;
  end if;
  select * into s from public.qr_steps where code_id = c.id order by position offset pos - 1 limit 1;
  return jsonb_build_object('status','ok','code',c.name,'position',pos,'total',total,'name',p.name,
    'step', jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id));
end $$;
grant execute on function public.qr_scan(text, uuid, text, text, jsonb) to anon, authenticated;
