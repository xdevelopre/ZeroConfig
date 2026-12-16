drop index if exists public.store_ads_one_active_ad;

create or replace function public.admin_save_store_ad(
  p_id uuid,
  p_title text,
  p_image_path text,
  p_target_url text,
  p_alt_text text,
  p_is_active boolean,
  p_sort_order integer default 0
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_id uuid := coalesce(p_id, gen_random_uuid());
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;

  if p_title is null or char_length(btrim(p_title)) not between 2 and 120 then
    raise exception 'Ad title must contain 2 to 120 characters';
  end if;

  if p_image_path is null
    or char_length(btrim(p_image_path)) not between 1 and 250
    or p_image_path !~ '^[A-Za-z0-9._/-]+$'
    or p_image_path like '/%'
    or p_image_path like '%..%' then
    raise exception 'Invalid ad image path';
  end if;

  if p_target_url is null
    or char_length(p_target_url) > 500
    or p_target_url ~* '^\\s*javascript:' then
    raise exception 'Invalid ad target URL';
  end if;

  if p_target_url !~* '^https://[^[:space:]]+$'
    and p_target_url !~ '^index[.]html[?]page=[a-z0-9_-]+$' then
    raise exception 'Ad target must be an HTTPS URL or an internal ZERO Config page';
  end if;

  if coalesce(p_is_active, false)
    and (select count(*) from public.store_ads where is_active is true and id <> v_id) >= 10 then
    raise exception 'A maximum of 10 advertisements can be active at once';
  end if;

  insert into public.store_ads(
    id, title, image_path, target_url, alt_text,
    is_active, sort_order, updated_at, updated_by
  )
  values(
    v_id, btrim(p_title), btrim(p_image_path), p_target_url,
    btrim(coalesce(p_alt_text, '')), coalesce(p_is_active, false),
    coalesce(p_sort_order, 0), now(), auth.uid()
  )
  on conflict(id) do update set
    title = excluded.title,
    image_path = excluded.image_path,
    target_url = excluded.target_url,
    alt_text = excluded.alt_text,
    is_active = excluded.is_active,
    sort_order = excluded.sort_order,
    updated_at = now(),
    updated_by = auth.uid();

  insert into public.admin_audit_logs(actor_id, action, entity, entity_id, details)
  values(
    auth.uid(),
    'store_ad.save',
    'store_ad',
    v_id::text,
    jsonb_build_object(
      'active', coalesce(p_is_active, false),
      'sort_order', coalesce(p_sort_order, 0)
    )
  );

  return v_id;
end;
$function$;

create or replace function public.admin_set_store_ad_active(p_id uuid, p_active boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;

  if p_id is null or p_active is null then
    raise exception 'Ad and active state are required';
  end if;

  if p_active
    and (select count(*) from public.store_ads where is_active is true and id <> p_id) >= 10 then
    raise exception 'A maximum of 10 advertisements can be active at once';
  end if;

  update public.store_ads
  set is_active = p_active,
      updated_at = now(),
      updated_by = auth.uid()
  where id = p_id;

  if not found then
    raise exception 'Ad not found';
  end if;

  insert into public.admin_audit_logs(actor_id, action, entity, entity_id, details)
  values(
    auth.uid(),
    case when p_active then 'store_ad.activate' else 'store_ad.deactivate' end,
    'store_ad',
    p_id::text,
    jsonb_build_object('active', p_active)
  );
end;
$function$;
