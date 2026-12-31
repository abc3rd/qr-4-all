-- TyRQ enterprise slice: custom slugs, per-user sandboxes, claim flow.
-- Generic for every owner. Nothing is hardcoded to one person or code.
-- Apply AFTER 20261230072458, 20261230073819, 20261230191500 (email step).
-- Legacy single-owner key (qr_admin) keeps working during transition;
-- sandbox RPCs below are the per-user path and never share rows across owners.

create extension if not exists pgcrypto;

create table if not exists public.qr_sandboxes (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null unique,          -- Supabase Auth user id
  owner_email text,
  display_name text,
  created_at timestamptz not null default now()
);

create table if not exists public.qr_sandbox_members (
  sandbox_id uuid not null references public.qr_sandboxes(id) on delete cascade,
  user_id uuid not null,
  role text not null default 'owner' check (role in ('owner','editor','viewer')),
  created_at timestamptz not null default now(),
  primary key (sandbox_id, user_id)
);

alter table public.qr_codes add column if not exists sandbox_id uuid references public.qr_sandboxes(id) on delete set null;
alter table public.qr_files add column if not exists sandbox_id uuid references public.qr_sandboxes(id) on delete set null;
create index if not exists qr_codes_sandbox on public.qr_codes(sandbox_id);
create index if not exists qr_files_sandbox on public.qr_files(sandbox_id);

-- One-time claim tokens: only the SHA-256 hash is stored, never the token.
create table if not exists public.qr_claims (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.qr_codes(id) on delete cascade,
  token_hash text not null unique,
  expires_at timestamptz not null default now() + interval '7 days',
  claimed_at timestamptz,
  claimed_by uuid,
  created_at timestamptz not null default now()
);

alter table public.qr_sandboxes enable row level security;
alter table public.qr_sandbox_members enable row level security;
alter table public.qr_claims enable row level security;
-- No policies: direct table access stays closed. All access via RPCs below.

create or replace function public.qr_slug_ok(p_slug text) returns boolean
language sql immutable as $$
  select p_slug ~ '^[a-z0-9][a-z0-9-]{2,31}$'
     and p_slug not in ('admin','api','r','s','f','login','signup','qr','omega','tyrq','help','support')
$$;

-- Custom slug on create (e.g. an owner-chosen personal slug). Existing
-- qr_admin_save keeps random slugs when p.slug is absent; when present it is
-- validated, lowercased, reserved-checked and uniqueness-checked here.
create or replace function public.qr_admin_save_v2(p_key text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_slug text; v_id uuid;
begin
  perform public.qr_check(p_key);
  v_id := nullif(p->>'id','')::uuid;
  if v_id is null and nullif(btrim(coalesce(p->>'slug','')),'') is not null then
    v_slug := lower(btrim(p->>'slug'));
    if not public.qr_slug_ok(v_slug) then
      raise exception 'Slug must be 3-32 chars: lowercase letters, numbers, hyphens, and not reserved';
    end if;
    if exists (select 1 from public.qr_codes where slug = v_slug) then
      raise exception 'That slug is already taken';
    end if;
    -- Create through the existing save, then rename the random slug once.
    v_id := (public.qr_admin_save(p_key, p - 'slug')->>'id')::uuid;
    update public.qr_codes set slug = v_slug where id = v_id;
    return jsonb_build_object('id', v_id, 'slug', v_slug);
  end if;
  return public.qr_admin_save(p_key, p - 'slug');
end $$;

-- Per-user sandbox: called with a Supabase Auth session (auth.uid()).
create or replace function public.qr_my_sandbox() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v public.qr_sandboxes;
begin
  if v_uid is null then raise exception 'Sign in required' using errcode = '42501'; end if;
  select * into v from public.qr_sandboxes where owner_user_id = v_uid;
  if not found then
    insert into public.qr_sandboxes(owner_user_id, owner_email)
    values (v_uid, nullif(auth.jwt()->>'email','')) returning * into v;
    insert into public.qr_sandbox_members(sandbox_id, user_id, role)
    values (v.id, v_uid, 'owner') on conflict do nothing;
  end if;
  return to_jsonb(v);
end $$;

create or replace function public.qr_sandbox_list() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Sign in required' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(x order by x->>'created_at' desc) from (
      select jsonb_build_object('id',c.id,'slug',c.slug,'name',c.name,'mode',c.mode,
        'paused',c.paused,'created_at',c.created_at,
        'steps',(select count(*) from public.qr_steps s where s.code_id=c.id),
        'scans',(select count(*) from public.qr_scans n where n.code_id=c.id)) as x
      from public.qr_codes c
      join public.qr_sandbox_members m on m.sandbox_id = c.sandbox_id and m.user_id = v_uid
    ) t), '[]'::jsonb);
end $$;

-- Claim a legacy/unassigned code into the caller's sandbox with a one-time token.
create or replace function public.qr_claim_code(p_token text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_sandbox uuid; v_claim public.qr_claims;
begin
  if v_uid is null then raise exception 'Sign in required' using errcode = '42501'; end if;
  v_sandbox := (public.qr_my_sandbox()->>'id')::uuid;
  update public.qr_claims
     set claimed_at = now(), claimed_by = v_uid
   where token_hash = encode(digest(coalesce(p_token,''), 'sha256'), 'hex')
     and claimed_at is null and expires_at > now()
   returning * into v_claim;
  if not found then raise exception 'Claim link is invalid, expired, or already used'; end if;
  update public.qr_codes set sandbox_id = v_sandbox where id = v_claim.code_id;
  return jsonb_build_object('code_id', v_claim.code_id, 'sandbox_id', v_sandbox);
end $$;

revoke execute on function public.qr_slug_ok(text) from public, anon;
grant execute on function public.qr_admin_save_v2(text, jsonb) to anon, authenticated;
grant execute on function public.qr_my_sandbox() to authenticated;
grant execute on function public.qr_sandbox_list() to authenticated;
grant execute on function public.qr_claim_code(text) to authenticated;
