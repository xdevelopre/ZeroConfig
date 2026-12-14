create or replace function private.admin_list_users(p_search text default null, p_limit integer default 100)
returns table (
  user_id uuid,
  email text,
  display_name text,
  created_at timestamptz,
  last_sign_in_at timestamptz,
  email_confirmed_at timestamptz,
  banned_until timestamptz,
  is_admin boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;
  return query
    select u.id, u.email::text, coalesce(pr.display_name,''), u.created_at,
           u.last_sign_in_at, u.email_confirmed_at, u.banned_until,
           exists(select 1 from private.admin_users a where a.user_id=u.id)
    from auth.users u
    left join public.profiles pr on pr.id = u.id
    where u.deleted_at is null
      and (
        nullif(trim(left(coalesce(p_search,''),100)),'') is null
        or lower(coalesce(u.email,'')) like '%' || lower(trim(left(p_search,100))) || '%'
        or lower(coalesce(pr.display_name,'')) like '%' || lower(trim(left(p_search,100))) || '%'
      )
    order by u.created_at desc
    limit greatest(1, least(coalesce(p_limit,100),200));
end;
$function$;

create or replace function private.admin_set_user_suspension(p_user_id uuid, p_suspended boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  changed integer;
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

  insert into public.admin_audit_logs(actor_id, action, entity, entity_id, details)
  values (
    (select auth.uid()),
    case when p_suspended then 'user.suspend' else 'user.restore' end,
    'auth_user',
    p_user_id::text,
    jsonb_build_object('suspended', p_suspended)
  );
end;
$function$;

grant usage on schema private to authenticated;
revoke all on function private.admin_list_users(text, integer) from public, anon;
grant execute on function private.admin_list_users(text, integer) to authenticated;
revoke all on function private.admin_set_user_suspension(uuid, boolean) from public, anon;
grant execute on function private.admin_set_user_suspension(uuid, boolean) to authenticated;

create or replace function public.admin_list_users(p_search text default null, p_limit integer default 100)
returns table (
  user_id uuid,
  email text,
  display_name text,
  created_at timestamptz,
  last_sign_in_at timestamptz,
  email_confirmed_at timestamptz,
  banned_until timestamptz,
  is_admin boolean
)
language sql
stable
security invoker
set search_path = ''
as $function$
  select * from private.admin_list_users(p_search, p_limit);
$function$;

create or replace function public.admin_set_user_suspension(p_user_id uuid, p_suspended boolean)
returns void
language sql
security invoker
set search_path = ''
as $function$
  select private.admin_set_user_suspension(p_user_id, p_suspended);
$function$;

revoke all on function public.admin_list_users(text, integer) from public, anon;
grant execute on function public.admin_list_users(text, integer) to authenticated;
revoke all on function public.admin_set_user_suspension(uuid, boolean) from public, anon;
grant execute on function public.admin_set_user_suspension(uuid, boolean) to authenticated;
