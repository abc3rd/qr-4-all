-- TyRQ public free dashboard: immediate email/password signup, per-user
-- sandbox, sandbox-scoped code CRUD + analytics + per-person destination.
-- Generic for every owner. Legacy owner-key admin RPCs keep working.
-- Apply AFTER all prior migrations (person-destination columns re-asserted).

create extension if not exists pgcrypto;

alter table public.qr_people
  add column if not exists destination_url text,
  add column if not exists destination_title text;

create table if not exists public.qr_users (
  id uuid primary key default gen_random_uuid(),
  email text not null unique,
  pass_hash text not null,
  display_name text,
  sandbox_id uuid references public.qr_sandboxes(id) on delete set null,
  failed int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.qr_sessions (
  token_hash text primary key,
  user_id uuid not null references public.qr_users(id) on delete cascade,
  expires_at timestamptz not null default now() + interval '30 days',
  created_at timestamptz not null default now()
);
alter table public.qr_users enable row level security;
alter table public.qr_sessions enable row level security;
-- No policies: direct table access closed. RPCs only.

create or replace function public.qr_new_session(p_user uuid) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare v_tok text := replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','');
begin
  insert into public.qr_sessions(token_hash, user_id)
  values (encode(digest(v_tok,'sha256'),'hex'), p_user);
  return v_tok;
end $$;

-- Signup (p_signup true) or sign-in. Immediate session, no email gate.
create or replace function public.qr_auth(p_email text, p_password text, p_name text default null, p_signup boolean default false)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_email text := lower(btrim(coalesce(p_email,''))); u public.qr_users; v_sb uuid;
begin
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Enter a valid email address'; end if;
  if coalesce(length(p_password),0) < 8 then raise exception 'Password must be at least 8 characters'; end if;
  select * into u from public.qr_users where email = v_email;
  if p_signup then
    if found then raise exception 'That email already has an account. Sign in instead.'; end if;
    insert into public.qr_users(email, pass_hash, display_name)
    values (v_email, crypt(p_password, gen_salt('bf')), nullif(btrim(coalesce(p_name,'')),''))
    returning * into u;
    insert into public.qr_sandboxes(owner_user_id, owner_email, display_name)
    values (u.id, u.email, u.display_name) returning id into v_sb;
    insert into public.qr_sandbox_members(sandbox_id, user_id, role) values (v_sb, u.id, 'owner');
    update public.qr_users set sandbox_id = v_sb where id = u.id returning * into u;
  else
    if not found or u.pass_hash <> crypt(p_password, u.pass_hash) then
      if found then
        update public.qr_users set failed = failed + 1,
          locked_until = case when failed + 1 >= 10 then now() + interval '15 minutes' else locked_until end
        where id = u.id;
      end if;
      raise exception 'Email or password did not match' using errcode = '42501';
    end if;
    if u.locked_until is not null and u.locked_until > now() then
      raise exception 'Too many tries. Wait 15 minutes and sign in again.' using errcode = '42501';
    end if;
    update public.qr_users set failed = 0, locked_until = null where id = u.id;
  end if;
  return jsonb_build_object('token', public.qr_new_session(u.id), 'email', u.email,
    'name', u.display_name, 'sandbox_id', u.sandbox_id);
end $$;

create or replace function public.qr_session_user(p_token text) returns public.qr_users
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users;
begin
  select usr.* into u from public.qr_sessions s join public.qr_users usr on usr.id = s.user_id
   where s.token_hash = encode(digest(coalesce(p_token,''),'sha256'),'hex') and s.expires_at > now();
  if not found then raise exception 'Sign in required' using errcode = '42501'; end if;
  return u;
end $$;

create or replace function public.qr_me(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return jsonb_build_object('email', u.email, 'name', u.display_name, 'sandbox_id', u.sandbox_id);
end $$;

create or replace function public.qr_signout(p_token text) returns void
language sql security definer set search_path = public, extensions as $$
  delete from public.qr_sessions
   where token_hash = encode(digest(coalesce(p_token,''),'sha256'),'hex')
$$;

create or replace function public.qr_dash_list(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (
    select jsonb_build_object('id',c.id,'slug',c.slug,'name',c.name,'mode',c.mode,'paused',c.paused,
      'ask_name',c.ask_name,'created_at',c.created_at,
      'steps',(select count(*) from public.qr_steps s where s.code_id=c.id),
      'people',(select count(*) from public.qr_people p where p.code_id=c.id),
      'scans',(select count(*) from public.qr_scans n where n.code_id=c.id),
      'destination',(select s.url from public.qr_steps s where s.code_id=c.id and s.kind='link' order by s.position limit 1)) as x
    from public.qr_codes c where c.sandbox_id = u.sandbox_id) t), '[]'::jsonb);
end $$;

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
        'last_seen',p.last_seen,'destination_url',p.destination_url,'destination_title',p.destination_title) order by p.last_seen desc)
      from (select * from public.qr_people where code_id=c.id order by last_seen desc limit 500) p), '[]'::jsonb));
end $$;

-- Create/update a code in the caller's sandbox only. Custom slug on create.
create or replace function public.qr_dash_save(p_token text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  v_id uuid := nullif(p->>'id','')::uuid; v_slug text; e jsonb; n int;
begin
  if nullif(btrim(coalesce(p->>'name','')),'') is null then raise exception 'A name is required'; end if;
  n := coalesce(jsonb_array_length(p->'steps'),0);
  if n < 1 or n > 20 then raise exception 'A code needs 1 to 20 steps'; end if;
  for e in select * from jsonb_array_elements(p->'steps') loop
    if e->>'kind' not in ('link','message','file','sms','call','email') then raise exception 'Unknown step kind'; end if;
    if e->>'kind' = 'link' and coalesce(e->>'url','') !~ '^https?://' then raise exception 'Link steps need an https:// address'; end if;
    if e->>'kind' = 'email' and coalesce(e->>'url','') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Email steps need a valid email address'; end if;
    if e->>'kind' in ('sms','call') and length(regexp_replace(coalesce(e->>'phone',''),'\D','','g')) < 7 then raise exception 'Text/call steps need a full phone number'; end if;
  end loop;
  if v_id is null then
    if (select count(*) from public.qr_codes where sandbox_id = u.sandbox_id) >= 25 then
      raise exception 'Free dashboard limit: 25 codes per account';
    end if;
    if nullif(btrim(coalesce(p->>'slug','')),'') is not null then
      v_slug := lower(btrim(p->>'slug'));
      if not public.qr_slug_ok(v_slug) then raise exception 'Slug must be 3-32 chars: lowercase letters, numbers, hyphens, and not reserved'; end if;
      if exists (select 1 from public.qr_codes where slug = v_slug) then raise exception 'That slug is already taken'; end if;
    else
      loop
        v_slug := substr(md5(random()::text || clock_timestamp()::text),1,6);
        exit when not exists (select 1 from public.qr_codes where slug = v_slug);
      end loop;
    end if;
    insert into public.qr_codes(slug,name,mode,ask_name,at_end,paused,sandbox_id)
    values (v_slug, btrim(p->>'name'), coalesce(p->>'mode','personal'),
      coalesce((p->>'ask_name')::boolean,true), coalesce(p->>'at_end','stay'),
      coalesce((p->>'paused')::boolean,false), u.sandbox_id)
    returning id into v_id;
  else
    update public.qr_codes set name=btrim(p->>'name'), mode=coalesce(p->>'mode',mode),
      ask_name=coalesce((p->>'ask_name')::boolean,ask_name), at_end=coalesce(p->>'at_end',at_end),
      paused=coalesce((p->>'paused')::boolean,paused)
     where id=v_id and sandbox_id=u.sandbox_id returning slug into v_slug;
    if not found then raise exception 'Code not found in your dashboard'; end if;
  end if;
  delete from public.qr_steps where code_id = v_id;
  insert into public.qr_steps(code_id,position,kind,title,body,url,phone,file_id)
  select v_id, t.ord, t.e->>'kind', nullif(t.e->>'title',''), nullif(t.e->>'body',''),
         nullif(t.e->>'url',''), nullif(t.e->>'phone',''), nullif(t.e->>'file_id','')::uuid
    from jsonb_array_elements(p->'steps') with ordinality as t(e,ord);
  return jsonb_build_object('id',v_id,'slug',v_slug);
end $$;

create or replace function public.qr_dash_delete(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  delete from public.qr_codes where id=p_id and sandbox_id=u.sandbox_id;
  if not found then raise exception 'Code not found in your dashboard'; end if;
end $$;

-- Per-person destination (e.g. one named scanner lands on their own page).
create or replace function public.qr_dash_person_destination(p_token text, p_person uuid, p_url text, p_title text default null)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  if nullif(btrim(coalesce(p_url,'')),'') is not null and btrim(p_url) !~ '^https?://' then
    raise exception 'Destination must start with https://';
  end if;
  update public.qr_people pp
     set destination_url = nullif(btrim(coalesce(p_url,'')),''),
         destination_title = nullif(btrim(coalesce(p_title,'')),''),
         last_seen = now() - interval '1 minute'
   where pp.id = p_person
     and exists (select 1 from public.qr_codes c where c.id=pp.code_id and c.sandbox_id=u.sandbox_id);
  if not found then raise exception 'Person not found in your dashboard'; end if;
end $$;

revoke execute on function public.qr_new_session(uuid) from public, anon, authenticated;
revoke execute on function public.qr_session_user(text) from public, anon, authenticated;
grant execute on function public.qr_auth(text,text,text,boolean) to anon, authenticated;
grant execute on function public.qr_me(text) to anon, authenticated;
grant execute on function public.qr_signout(text) to anon, authenticated;
grant execute on function public.qr_dash_list(text) to anon, authenticated;
grant execute on function public.qr_dash_get(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_save(text,jsonb) to anon, authenticated;
grant execute on function public.qr_dash_delete(text,uuid) to anon, authenticated;
grant execute on function public.qr_dash_person_destination(text,uuid,text,text) to anon, authenticated;
