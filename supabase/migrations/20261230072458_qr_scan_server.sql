create table public.qr_admin (id int primary key default 1 check (id = 1), key text not null);
insert into public.qr_admin(key) values (replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-',''));

create table public.qr_codes (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null,
  name text not null,
  mode text not null default 'personal' check (mode in ('personal','rotate')),
  ask_name boolean not null default true,
  at_end text not null default 'stay' check (at_end in ('stay','restart')),
  paused boolean not null default false,
  rotate_pos int not null default 0,
  created_at timestamptz not null default now()
);

create table public.qr_files (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  mime text not null,
  data bytea not null,
  size int not null,
  created_at timestamptz not null default now()
);

create table public.qr_steps (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  position int not null,
  kind text not null check (kind in ('link','message','file','sms','call')),
  title text,
  body text,
  url text,
  phone text,
  file_id uuid references public.qr_files(id) on delete set null,
  unique (code_id, position)
);

create table public.qr_people (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  device_id uuid,
  name text,
  name_key text,
  next_step int not null default 1,
  last_step int,
  scan_count int not null default 0,
  device text,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now()
);
create index qr_people_device on public.qr_people(code_id, device_id);
create unique index qr_people_name on public.qr_people(code_id, name_key) where name_key is not null;

create table public.qr_scans (
  id bigint generated always as identity primary key,
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  person_id uuid references public.qr_people(id) on delete set null,
  position int,
  kind text,
  at timestamptz not null default now(),
  device text,
  browser text,
  country text,
  region text,
  city text
);
create index qr_scans_code_at on public.qr_scans(code_id, at desc);

alter table public.qr_admin enable row level security;
alter table public.qr_codes enable row level security;
alter table public.qr_files enable row level security;
alter table public.qr_steps enable row level security;
alter table public.qr_people enable row level security;
alter table public.qr_scans enable row level security;

create or replace function public.qr_scan(p_slug text, p_device uuid, p_name text default null, p_tag text default null, p_meta jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  c public.qr_codes; p public.qr_people; s public.qr_steps;
  total int; pos int; nk text; nm text;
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
      if found then
        update public.qr_people set device_id = p_device where id = p.id returning * into p;
      else
        insert into public.qr_people(code_id, device_id, name, name_key, device)
        values (c.id, p_device, nm, nk, p_meta->>'device') returning * into p;
      end if;
    else
      insert into public.qr_people(code_id, device_id, device)
      values (c.id, p_device, p_meta->>'device') returning * into p;
    end if;
  end if;

  if p.last_step is not null and p.last_seen > now() - interval '8 seconds' then
    pos := p.last_step;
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
    update public.qr_people
       set next_step = case when c.mode = 'rotate' then next_step else pos + 1 end,
           last_step = pos, scan_count = scan_count + 1, last_seen = now(),
           device = coalesce(p_meta->>'device', device)
     where id = p.id;
  end if;

  select * into s from public.qr_steps where code_id = c.id order by position offset pos - 1 limit 1;
  return jsonb_build_object(
    'status','ok','code',c.name,'position',pos,'total',total,'name',p.name,
    'step', jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id)
  );
end $$;

create or replace function public.qr_check(p_key text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_key is null or not exists (select 1 from public.qr_admin where key = p_key) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
end $$;

create or replace function public.qr_admin_list(p_key text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.qr_check(p_key);
  return coalesce((
    select jsonb_agg(x order by x->>'created_at' desc) from (
      select jsonb_build_object(
        'id', c.id, 'slug', c.slug, 'name', c.name, 'mode', c.mode, 'paused', c.paused, 'created_at', c.created_at,
        'steps', (select count(*) from public.qr_steps s where s.code_id = c.id),
        'people', (select count(*) from public.qr_people p where p.code_id = c.id),
        'scans', (select count(*) from public.qr_scans n where n.code_id = c.id),
        'last_scan', (select max(at) from public.qr_scans n where n.code_id = c.id)
      ) as x from public.qr_codes c
    ) t), '[]'::jsonb);
end $$;

create or replace function public.qr_admin_get(p_key text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c public.qr_codes;
begin
  perform public.qr_check(p_key);
  select * into c from public.qr_codes where id = p_id;
  if not found then return null; end if;
  return jsonb_build_object(
    'code', to_jsonb(c),
    'steps', coalesce((select jsonb_agg(jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,'url',s.url,'phone',s.phone,'file_id',s.file_id,
                 'file_name',(select f.name from public.qr_files f where f.id = s.file_id)) order by s.position)
               from public.qr_steps s where s.code_id = c.id), '[]'::jsonb),
    'totals', jsonb_build_object(
       'scans', (select count(*) from public.qr_scans where code_id = c.id),
       'people', (select count(*) from public.qr_people where code_id = c.id),
       'today', (select count(*) from public.qr_scans where code_id = c.id and at > now() - interval '24 hours')),
    'people', coalesce((select jsonb_agg(jsonb_build_object('name',p.name,'last_step',p.last_step,'scans',p.scan_count,'device',p.device,
                 'first_seen',p.first_seen,'last_seen',p.last_seen) order by p.last_seen desc)
               from (select * from public.qr_people where code_id = c.id order by last_seen desc limit 500) p), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('day',d,'scans',n) order by d)
               from (select (at at time zone 'America/New_York')::date as d, count(*) as n from public.qr_scans
                     where code_id = c.id and at > now() - interval '30 days' group by 1) t), '[]'::jsonb),
    'by_device', coalesce((select jsonb_agg(jsonb_build_object('label',d,'scans',n) order by n desc)
               from (select coalesce(device,'Unknown') as d, count(*) as n from public.qr_scans where code_id = c.id group by 1) t), '[]'::jsonb),
    'by_place', coalesce((select jsonb_agg(jsonb_build_object('label',d,'scans',n) order by n desc)
               from (select coalesce(nullif(concat_ws(', ', city, region, country),''),'Unknown') as d, count(*) as n
                     from public.qr_scans where code_id = c.id group by 1 order by 2 desc limit 15) t), '[]'::jsonb),
    'by_step', coalesce((select jsonb_agg(jsonb_build_object('position',d,'scans',n) order by d)
               from (select position as d, count(*) as n from public.qr_scans where code_id = c.id group by 1) t), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(jsonb_build_object('at',n.at,'position',n.position,'kind',n.kind,'device',n.device,'browser',n.browser,
                 'place',nullif(concat_ws(', ', n.city, n.region, n.country),''),'name',(select p.name from public.qr_people p where p.id = n.person_id)) order by n.at desc)
               from (select * from public.qr_scans where code_id = c.id order by at desc limit 50) n), '[]'::jsonb)
  );
end $$;

create or replace function public.qr_admin_save(p_key text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_slug text;
begin
  perform public.qr_check(p_key);
  if nullif(btrim(coalesce(p->>'name','')),'') is null then raise exception 'A name is required'; end if;
  v_id := nullif(p->>'id','')::uuid;
  if v_id is null then
    loop
      v_slug := substr(md5(random()::text || clock_timestamp()::text), 1, 6);
      exit when not exists (select 1 from public.qr_codes where slug = v_slug);
    end loop;
    insert into public.qr_codes(slug, name, mode, ask_name, at_end, paused)
    values (v_slug, btrim(p->>'name'), coalesce(p->>'mode','personal'), coalesce((p->>'ask_name')::boolean, true),
            coalesce(p->>'at_end','stay'), coalesce((p->>'paused')::boolean, false))
    returning id into v_id;
  else
    update public.qr_codes set name = btrim(p->>'name'), mode = coalesce(p->>'mode', mode),
           ask_name = coalesce((p->>'ask_name')::boolean, ask_name), at_end = coalesce(p->>'at_end', at_end),
           paused = coalesce((p->>'paused')::boolean, paused)
     where id = v_id returning slug into v_slug;
    if not found then raise exception 'Code not found'; end if;
  end if;
  if p ? 'steps' then
    delete from public.qr_steps where code_id = v_id;
    insert into public.qr_steps(code_id, position, kind, title, body, url, phone, file_id)
    select v_id, t.ord, t.e->>'kind', nullif(t.e->>'title',''), nullif(t.e->>'body',''), nullif(t.e->>'url',''),
           nullif(t.e->>'phone',''), nullif(t.e->>'file_id','')::uuid
      from jsonb_array_elements(p->'steps') with ordinality as t(e, ord);
  end if;
  return jsonb_build_object('id', v_id, 'slug', v_slug);
end $$;

create or replace function public.qr_admin_delete(p_key text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.qr_check(p_key);
  delete from public.qr_codes where id = p_id;
end $$;

create or replace function public.qr_admin_reset(p_key text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.qr_check(p_key);
  delete from public.qr_scans where code_id = p_id;
  delete from public.qr_people where code_id = p_id;
  update public.qr_codes set rotate_pos = 0 where id = p_id;
end $$;

create or replace function public.qr_admin_upload(p_key text, p_name text, p_mime text, p_b64 text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v bytea; v_id uuid;
begin
  perform public.qr_check(p_key);
  v := decode(p_b64, 'base64');
  if octet_length(v) > 4000000 then raise exception 'File is over the 4 MB limit'; end if;
  insert into public.qr_files(name, mime, data, size)
  values (left(coalesce(nullif(btrim(p_name),''),'file'), 200), coalesce(nullif(p_mime,''),'application/octet-stream'), v, octet_length(v))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'name', p_name);
end $$;

create or replace function public.qr_file(p_id uuid) returns jsonb
language sql security definer set search_path = public as $$
  select jsonb_build_object('name', name, 'mime', mime, 'b64', translate(encode(data, 'base64'), E'\n', ''))
    from public.qr_files where id = p_id
$$;

revoke execute on function public.qr_check(text) from public, anon, authenticated;
grant execute on function public.qr_scan(text, uuid, text, text, jsonb) to anon, authenticated;
grant execute on function public.qr_admin_list(text) to anon, authenticated;
grant execute on function public.qr_admin_get(text, uuid) to anon, authenticated;
grant execute on function public.qr_admin_save(text, jsonb) to anon, authenticated;
grant execute on function public.qr_admin_delete(text, uuid) to anon, authenticated;
grant execute on function public.qr_admin_reset(text, uuid) to anon, authenticated;
grant execute on function public.qr_admin_upload(text, text, text, text) to anon, authenticated;
grant execute on function public.qr_file(uuid) to anon, authenticated;
