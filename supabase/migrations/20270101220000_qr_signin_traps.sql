-- MyQR sign-in traps fix (2027-01-01): lock expiry resets the failed
-- count, honest forgot-password copy, service-only reset token issue
-- for the /api/password-reset sender. Apply after 20270101213000.

create or replace function public.qr_auth(p_email text, p_password text, p_name text default null, p_signup boolean default false)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_email text := lower(btrim(coalesce(p_email,''))); u public.qr_users; v_sb uuid; v_seat int; v_claimed int;
begin
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Enter a valid email address'; end if;
  if coalesce(length(p_password),0) < 8 then raise exception 'Password must be at least 8 characters'; end if;
  select * into u from public.qr_users where email = v_email;
  if p_signup then
    if found then raise exception 'That email already has an account. Sign in instead.'; end if;
    insert into public.qr_users(email, pass_hash, display_name)
    values (v_email, crypt(p_password, gen_salt('bf')), nullif(btrim(coalesce(p_name,'')),''))
    returning * into u;
    perform pg_advisory_xact_lock(hashtext('tyrq_founder_seats'));
    select count(*) into v_claimed from public.qr_sandboxes where founder_seat is not null;
    if v_claimed >= 100 then
      insert into public.qr_waitlist(email,display_name) values (v_email,nullif(btrim(coalesce(p_name,'')),''))
      on conflict (email) do update set display_name=excluded.display_name;
      delete from public.qr_users where id=u.id;
      return jsonb_build_object('waitlisted',true,'email',v_email,
        'message','All 100 founder seats are claimed. You are on the waitlist — paid plans ($9.99/mo, 10 codes) are coming soon and nothing is charged today.',
        'founder',public.qr_founder_status());
    end if;
    v_seat := v_claimed + 1;
    insert into public.qr_sandboxes(owner_user_id, owner_email, display_name, founder_seat, founder_claimed_at)
    values (u.id, u.email, u.display_name, v_seat, now()) returning id into v_sb;
    insert into public.qr_sandbox_members(sandbox_id, user_id, role) values (v_sb, u.id, 'owner');
    update public.qr_users set sandbox_id = v_sb where id = u.id returning * into u;
    perform public.qr_template_code(v_sb, u.display_name);
  else
    -- Lock expiry clears the failed count: after the wait, the person
    -- starts fresh instead of re-locking on the very next mistake.
    if found and u.locked_until is not null and u.locked_until <= now() then
      update public.qr_users set failed = 0, locked_until = null
       where id = u.id returning * into u;
    end if;
    if found and u.locked_until is not null and u.locked_until > now() then
      raise exception 'Too many tries. Wait % minute(s) and sign in again.',
        greatest(1, ceil(extract(epoch from (u.locked_until - now())) / 60)::int)
        using errcode = '42501';
    end if;
    if not found or u.pass_hash <> crypt(p_password, u.pass_hash) then
      if found then
        update public.qr_users set failed = failed + 1,
          locked_until = case when failed + 1 >= 10 then now() + interval '15 minutes' else locked_until end
        where id = u.id;
      end if;
      raise exception 'Email or password did not match' using errcode = '42501';
    end if;
    update public.qr_users set failed = 0, locked_until = null where id = u.id;
  end if;
  return jsonb_build_object('token', public.qr_new_session(u.id), 'email', u.email,
    'name', u.display_name, 'sandbox_id', u.sandbox_id,
    'limits', public.qr_plan_limits(u.sandbox_id), 'founder', public.qr_founder_status());
end $$;

grant execute on function public.qr_auth(text,text,text,boolean) to anon, authenticated;

-- Honest copy: this RPC alone sends nothing. The dashboard calls
-- /api/password-reset, which emails the link when SMTP env is set and
-- says plainly when it is not. Generic answer either way (no account
-- enumeration); token stored hashed, never returned here.
create or replace function public.qr_password_reset_request(p_email text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users; v_tok text;
begin
  select * into u from public.qr_users where email = lower(btrim(coalesce(p_email,'')));
  if found then
    v_tok := replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','');
    insert into public.qr_password_resets(token_hash, user_id)
    values (encode(digest(v_tok,'sha256'),'hex'), u.id);
  end if;
  return jsonb_build_object('ok',false,
    'message','Reset email is not connected yet — sign in on a device that remembers you, or contact Omega UI support.');
end $$;
grant execute on function public.qr_password_reset_request(text) to anon, authenticated;

-- Sender-only: returns the raw token to the server API so it can email
-- the link. service_role only — anon/authenticated must never call this
-- (it would be an account-takeover button).
create or replace function public.qr_password_reset_issue(p_email text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u public.qr_users; v_tok text;
begin
  select * into u from public.qr_users where email = lower(btrim(coalesce(p_email,'')));
  if not found then return jsonb_build_object('ok',true,'sent',false); end if;
  v_tok := replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','');
  insert into public.qr_password_resets(token_hash, user_id)
  values (encode(digest(v_tok,'sha256'),'hex'), u.id);
  return jsonb_build_object('ok',true,'sent',true,'email',u.email,'token',v_tok);
end $$;
revoke all on function public.qr_password_reset_issue(text) from public, anon, authenticated;
grant execute on function public.qr_password_reset_issue(text) to service_role;
