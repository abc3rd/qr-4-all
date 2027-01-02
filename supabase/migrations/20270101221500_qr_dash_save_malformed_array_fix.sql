-- Fix: malformed array literal: "sequential_steps" on Create my QR code
-- with Add step (Angie, 2027-01-01 22:08 EST, mobile dashboard).
-- qr_dash_save did v_keys || 'sequential_steps' (text[] || untyped
-- literal). Postgres resolves || as array||array there and casts the
-- literal as an array literal -> malformed array literal, every time
-- a code is created/saved with more than one step.
-- Explicit text[] everywhere: coalesce guards + array[...] append.
-- Function body otherwise identical to 20261231100000 founder version.
-- Apply after 20270101221000 guided paths (order-independent: replaces
-- qr_dash_save only).

create or replace function public.qr_dash_save(p_token text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users := public.qr_session_user(p_token);
  v_id uuid := nullif(p->>'id','')::uuid; v_slug text; e jsonb; n int;
  v_paid boolean := public.qr_has_all_access(u.sandbox_id);
  v_limit int := (public.qr_plan_limits(u.sandbox_id)->>'code_limit')::int;
  v_keys text[] := '{}'; k text; v_old_n int := 0;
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
    if (select count(*) from public.qr_codes where sandbox_id = u.sandbox_id) >= v_limit then
      if v_paid then
        raise exception 'Paid limit reached: % codes. Extra codes are $2.50/mo each.', v_limit;
      else
        raise exception 'Founder access is 3 codes, all functions free. Paid is $9.99/mo for 10 codes, all access (extra codes $2.50/mo each) — coming soon.';
      end if;
    end if;
    if nullif(btrim(coalesce(p->>'slug','')),'') is not null then
      if not v_paid then
        raise exception 'Custom names need founder or paid access. Founder seats: see qr.omegaui.com for seats left.';
      end if;
      v_slug := lower(btrim(p->>'slug'));
      if not public.qr_slug_ok(v_slug) then raise exception 'Slug must be 3-32 chars: lowercase letters, numbers, hyphens, and not reserved'; end if;
      if exists (select 1 from public.qr_codes where slug = v_slug) then raise exception 'That slug is already taken'; end if;
    else
      loop
        v_slug := substr(md5(random()::text || clock_timestamp()::text),1,6);
        exit when not exists (select 1 from public.qr_codes where slug = v_slug);
      end loop;
    end if;
    -- Creating with a function counts as that function's one free use.
    select coalesce(array_agg(distinct 'step_' || (x->>'kind')),'{}'::text[])
      into v_keys from jsonb_array_elements(p->'steps') x;
    if n > 1 then v_keys := coalesce(v_keys,'{}'::text[]) || array['sequential_steps']; end if;
    foreach k in array coalesce(v_keys,'{}'::text[]) loop perform public.qr_check_function(u.sandbox_id, k); end loop;
    insert into public.qr_codes(slug,name,mode,ask_name,at_end,paused,sandbox_id)
    values (v_slug, btrim(p->>'name'), coalesce(p->>'mode','personal'),
      coalesce((p->>'ask_name')::boolean,true), coalesce(p->>'at_end','stay'),
      coalesce((p->>'paused')::boolean,false), u.sandbox_id)
    returning id into v_id;
  else
    select count(*) into v_old_n from public.qr_steps where code_id = v_id;
    if not exists (select 1 from public.qr_codes where id=v_id and sandbox_id=u.sandbox_id) then
      raise exception 'Code not found in your dashboard';
    end if;
    -- A function is spent when its steps actually change (template message
    -- untouched does not spend message). Pause/name/ask-name never gated.
    select coalesce(array_agg(distinct 'step_' || kind),'{}'::text[]) into v_keys from (
      select x->>'kind' as kind from jsonb_array_elements(p->'steps') x
      group by x->>'kind'
      having jsonb_agg(jsonb_build_object('kind',x->>'kind','title',nullif(x->>'title',''),
                 'body',nullif(x->>'body',''),'url',nullif(x->>'url',''),
                 'phone',nullif(x->>'phone',''),'file_id',nullif(x->>'file_id',''))
               order by jsonb_build_object('kind',x->>'kind','title',nullif(x->>'title',''),
                 'body',nullif(x->>'body',''),'url',nullif(x->>'url',''),
                 'phone',nullif(x->>'phone',''),'file_id',nullif(x->>'file_id',''))::text)
             is distinct from coalesce((
        select jsonb_agg(jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,
                 'url',s.url,'phone',s.phone,'file_id',s.file_id) order by
                 jsonb_build_object('kind',s.kind,'title',s.title,'body',s.body,
                 'url',s.url,'phone',s.phone,'file_id',s.file_id)::text)
        from public.qr_steps s where s.code_id = v_id and s.kind = x->>'kind'),'[]'::jsonb)
    ) changed;
    if n > 1 and v_old_n <= 1 then v_keys := coalesce(v_keys,'{}'::text[]) || array['sequential_steps']; end if;
    foreach k in array coalesce(v_keys,'{}'::text[]) loop perform public.qr_check_function(u.sandbox_id, k); end loop;
    update public.qr_codes set name=btrim(p->>'name'), mode=coalesce(p->>'mode',mode),
      ask_name=coalesce((p->>'ask_name')::boolean,ask_name), at_end=coalesce(p->>'at_end',at_end),
      paused=coalesce((p->>'paused')::boolean,paused)
     where id=v_id and sandbox_id=u.sandbox_id returning slug into v_slug;
  end if;
  delete from public.qr_steps where code_id = v_id;
  insert into public.qr_steps(code_id,position,kind,title,body,url,phone,file_id)
  select v_id, t.ord, t.e->>'kind', nullif(t.e->>'title',''), nullif(t.e->>'body',''),
         nullif(t.e->>'url',''), nullif(t.e->>'phone',''), nullif(t.e->>'file_id','')::uuid
    from jsonb_array_elements(p->'steps') with ordinality as t(e,ord);
  foreach k in array coalesce(v_keys,'{}'::text[]) loop perform public.qr_record_function(u.sandbox_id, k); end loop;
  return jsonb_build_object('id',v_id,'slug',v_slug,'limits',public.qr_plan_limits(u.sandbox_id));
end $$;

grant execute on function public.qr_dash_save(text,jsonb) to anon, authenticated;
