create table public.qr_jumps (
  token text primary key,
  person_id uuid not null references public.qr_people(id) on delete cascade,
  step int not null,
  created_at timestamptz not null default now()
);
alter table public.qr_jumps enable row level security;

create or replace function public.qr_admin_people(p_key text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public.qr_check(p_key);
  return coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'last_step',p.last_step,'next_step',p.next_step,
            'scans',p.scan_count,'device',p.device,'first_seen',p.first_seen,'last_seen',p.last_seen) order by p.last_seen desc)
          from (select * from public.qr_people where code_id = p_id order by last_seen desc limit 500) p), '[]'::jsonb);
end $$;

create or replace function public.qr_admin_person_step(p_key text, p_person uuid, p_step int) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.qr_check(p_key);
  update public.qr_people set next_step = greatest(1, p_step), last_step = case when p_step <= 1 then null else last_step end,
         last_seen = now() - interval '1 minute'
   where id = p_person;
  if not found then raise exception 'Person not found'; end if;
end $$;

create or replace function public.qr_admin_jump(p_key text, p_person uuid, p_step int) returns text
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  perform public.qr_check(p_key);
  if not exists (select 1 from public.qr_people where id = p_person) then raise exception 'Person not found'; end if;
  t := replace(gen_random_uuid()::text, '-', '');
  insert into public.qr_jumps(token, person_id, step) values (t, p_person, greatest(1, p_step));
  return t;
end $$;

create or replace function public.qr_use_jump(p_token text, p_device uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare j public.qr_jumps; c uuid;
begin
  delete from public.qr_jumps where token = p_token and created_at > now() - interval '30 days' returning * into j;
  if not found then return false; end if;
  select code_id into c from public.qr_people where id = j.person_id;
  update public.qr_people set device_id = null where code_id = c and device_id = p_device and id <> j.person_id;
  update public.qr_people set device_id = p_device, next_step = j.step, last_seen = now() - interval '1 minute' where id = j.person_id;
  return true;
end $$;

grant execute on function public.qr_admin_people(text, uuid) to anon, authenticated;
grant execute on function public.qr_admin_person_step(text, uuid, int) to anon, authenticated;
grant execute on function public.qr_admin_jump(text, uuid, int) to anon, authenticated;
grant execute on function public.qr_use_jump(text, uuid) to anon, authenticated;
