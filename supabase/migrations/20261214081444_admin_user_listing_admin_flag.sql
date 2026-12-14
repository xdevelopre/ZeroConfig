drop function public.admin_list_users(text, integer);
create function public.admin_list_users(p_search text default null, p_limit integer default 100)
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
revoke all on function public.admin_list_users(text, integer) from public, anon;
grant execute on function public.admin_list_users(text, integer) to authenticated;
