-- MyQR standard-for-all defaults (Brad, 2026-12-31).
-- Every code, every sandbox: Purpose buttons + Sequence 1-10 seeded at
-- creation (template code and dashboard-created codes alike, via trigger
-- on qr_codes insert). Codes created before this migration are seeded
-- once on first scan (qr_ensure_code_defaults from api/scan.js), so a
-- fresh scanner never lands on a legacy Thanks step with no Purpose and
-- no onboarding sequence. Seeding is once-only per code
-- (defaults_seeded_at): if the owner later deletes every Purpose button
-- or turns steps off, they stay deleted/off. Existing Purpose buttons,
-- saved slots, people, destinations and places are never overwritten.
-- Brad's brad1 demo seed is separate (PR #20); this is the standard.

alter table public.qr_codes add column if not exists defaults_seeded_at timestamptz;

create or replace function public.qr_seed_code_defaults(p_code uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_paths int := 0; v_slots int := 0; v_seeded boolean := false;
begin
  -- Once only. Row lock makes concurrent first scans seed exactly once.
  perform 1 from public.qr_codes where id = p_code and defaults_seeded_at is null for update;
  if not found then
    return jsonb_build_object('seeded', false, 'reason', 'already_seeded_or_missing');
  end if;

  if not exists (select 1 from public.qr_scan_paths where code_id = p_code) then
    insert into public.qr_scan_paths(code_id,label,sort_order,enabled,kind,title,body,url) values
      (p_code,'Tools',1,true,'link','Tools',null,'https://myqr.omegaui.com/tools'),
      (p_code,'Dashboard',2,true,'link','Dashboard',null,'https://myqr.omegaui.com/dashboard'),
      (p_code,'Offer',3,true,'message','Offer','Founder access free: all functions, 3 codes, first 100 seats only. Claim your own QR after you use this code.',null),
      (p_code,'Help',4,true,'link','Help',null,'https://myqr.omegaui.com/help');
    v_paths := 4;
  end if;

  if not exists (select 1 from public.qr_sequence_slots where code_id = p_code) then
    insert into public.qr_sequence_slots(code_id,position,kind,title,body,value)
    select p_code, (x->>'position')::int, x->>'kind', x->>'title', x->>'body',
           nullif(x->>'value','')
      from jsonb_array_elements(public.qr_sequence10_defaults()) x;
    get diagnostics v_slots = row_count;
  end if;

  update public.qr_codes set defaults_seeded_at = now() where id = p_code;
  v_seeded := true;
  return jsonb_build_object('seeded', v_seeded, 'purpose_buttons', v_paths,
    'sequence_slots', v_slots);
end $$;

-- Creation: template code, dashboard new code, any future insert path.
create or replace function public.qr_codes_seed_defaults()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  perform public.qr_seed_code_defaults(new.id);
  return new;
end $$;

drop trigger if exists qr_codes_seed_defaults on public.qr_codes;
create trigger qr_codes_seed_defaults
  after insert on public.qr_codes
  for each row execute function public.qr_codes_seed_defaults();

-- Scan fallback for codes created before this migration (0 Purpose /
-- 0 slots, e.g. legacy codes): seed once, then qr_scan_v3 sees the
-- standard Purpose + Sequence 1-10 on the same scan.
create or replace function public.qr_ensure_code_defaults(p_slug text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid;
begin
  select id into v_id from public.qr_codes where slug = lower(p_slug);
  if v_id is null then return jsonb_build_object('seeded', false, 'reason', 'not_found'); end if;
  return public.qr_seed_code_defaults(v_id);
end $$;

grant execute on function public.qr_ensure_code_defaults(text) to anon, authenticated;
-- qr_seed_code_defaults / trigger function: no direct anon grant; called
-- only by trigger and qr_ensure_code_defaults (security definer).
