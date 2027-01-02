-- MyQR draft autosave + history/reuse (Brad, 2027-01-01 22:12 EST).
-- In-progress QR/sequence work autosaves as a draft (local device
-- immediately in the dashboard; account copy here when signed in) so
-- backing out, app close, or a phone call never loses it. History
-- lists sequences created + the QR codes using each, for one-tap
-- reuse with or without edit. Standard for all accounts/sandboxes.
-- Apply after named sequences 20270101213000 + guided 20270101221000
-- + malformed-array fix 20270101221500. Dashboard is tolerant
-- pre-migration: local draft + derived history still work.

create table if not exists public.qr_drafts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.qr_users(id) on delete cascade,
  sandbox_id uuid references public.qr_sandboxes(id) on delete cascade,
  draft_key text not null default 'dashboard',
  payload jsonb not null,
  updated_at timestamptz not null default now(),
  unique (user_id, draft_key)
);
alter table public.qr_drafts enable row level security;

create or replace function public.qr_dash_draft_save(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  if p is null or pg_column_size(p) > 200000 then
    raise exception 'Draft too large to save';
  end if;
  -- Never store credentials in a draft, even if a client sends them.
  p := p - 'password' - 'token' - 'qrtok';
  insert into public.qr_drafts(user_id, sandbox_id, draft_key, payload, updated_at)
  values (u.id, u.sandbox_id, 'dashboard', p, now())
  on conflict (user_id, draft_key)
  do update set payload = excluded.payload, sandbox_id = excluded.sandbox_id,
                updated_at = now();
  return jsonb_build_object('ok', true, 'saved_at', now());
end $$;

create or replace function public.qr_dash_draft_get(p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token); d public.qr_drafts;
begin
  select * into d from public.qr_drafts
   where user_id = u.id and draft_key = 'dashboard';
  if not found then return jsonb_build_object('draft', null); end if;
  return jsonb_build_object('draft', d.payload, 'saved_at', d.updated_at);
end $$;

create or replace function public.qr_dash_draft_delete(p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  delete from public.qr_drafts where user_id = u.id and draft_key = 'dashboard';
  return jsonb_build_object('ok', true);
end $$;

-- History: every sequence created in this sandbox + QR codes using it
-- (active on the code, or holding its slots), newest first.
create or replace function public.qr_dash_history(p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
begin
  return jsonb_build_object(
    'sequences', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', q.id, 'name', q.name, 'frequency', q.frequency,
          'created_at', q.created_at, 'updated_at', q.updated_at,
          'steps', (select count(*) from public.qr_sequence_slots s
                     where s.sequence_id = q.id and s.kind <> 'off'),
          'codes', coalesce((
            select jsonb_agg(jsonb_build_object(
                'id', c.id, 'name', c.name, 'slug', c.slug,
                'qr_full_id', c.qr_full_id,
                'active', c.active_sequence_id = q.id)
              order by c.created_at)
              from public.qr_codes c
             where c.sandbox_id = u.sandbox_id
               and (c.active_sequence_id = q.id
                    or exists (select 1 from public.qr_sequence_slots s2
                                where s2.sequence_id = q.id
                                  and s2.code_id = c.id))), '[]'::jsonb))
        order by q.updated_at desc, q.created_at desc)
        from public.qr_sequences q where q.sandbox_id = u.sandbox_id),
      '[]'::jsonb),
    'codes', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', c.id, 'name', c.name, 'slug', c.slug,
          'qr_full_id', c.qr_full_id, 'paused', c.paused,
          'active_sequence_id', c.active_sequence_id,
          'created_at', c.created_at)
        order by c.created_at desc)
        from public.qr_codes c where c.sandbox_id = u.sandbox_id),
      '[]'::jsonb));
end $$;

grant execute on function public.qr_dash_draft_save(text, jsonb) to anon, authenticated;
grant execute on function public.qr_dash_draft_get(text) to anon, authenticated;
grant execute on function public.qr_dash_draft_delete(text) to anon, authenticated;
grant execute on function public.qr_dash_history(text) to anon, authenticated;
