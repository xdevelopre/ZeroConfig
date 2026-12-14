create or replace function private.admin_set_user_suspension(p_user_id uuid, p_suspended boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  changed integer;
  revoked_sessions integer := 0;
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;
  if p_user_id is null or p_suspended is null then
    raise exception 'User and suspension state are required';
  end if;
  if p_user_id = (select auth.uid()) then
    raise exception 'You cannot suspend your own administrator account';
  end if;
  if exists (select 1 from private.admin_users a where a.user_id = p_user_id) then
    raise exception 'Administrator accounts cannot be suspended here';
  end if;

  update auth.users
     set banned_until = case when p_suspended then now() + interval '100 years' else null end,
         updated_at = now()
   where id = p_user_id and deleted_at is null;
  get diagnostics changed = row_count;
  if changed <> 1 then
    raise exception 'User not found';
  end if;

  if p_suspended then
    delete from auth.sessions where user_id = p_user_id;
    get diagnostics revoked_sessions = row_count;
  end if;

  insert into public.admin_audit_logs(actor_id, action, entity, entity_id, details)
  values (
    (select auth.uid()),
    case when p_suspended then 'user.suspend' else 'user.restore' end,
    'auth_user',
    p_user_id::text,
    jsonb_build_object('suspended', p_suspended, 'refresh_sessions_revoked', revoked_sessions)
  );
end;
$function$;
