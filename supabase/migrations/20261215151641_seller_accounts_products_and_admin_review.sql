create table if not exists public.seller_upgrade_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  store_name text not null check (char_length(btrim(store_name)) between 2 and 80),
  description text not null default '' check (char_length(description) <= 1200),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  admin_note text not null default '' check (char_length(admin_note) <= 1200),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists seller_upgrade_one_pending_per_user
  on public.seller_upgrade_requests(user_id) where status='pending';

create table if not exists public.seller_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  store_name text not null check (char_length(btrim(store_name)) between 2 and 80),
  description text not null default '' check (char_length(description) <= 1200),
  status text not null default 'active' check (status in ('active','suspended')),
  approved_by uuid references auth.users(id),
  approved_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.products
  add column if not exists seller_id uuid references auth.users(id) on delete set null,
  add column if not exists seller_review_status text not null default 'approved',
  add column if not exists seller_review_note text not null default '';
alter table public.products
  drop constraint if exists products_seller_review_status_check;
alter table public.products
  add constraint products_seller_review_status_check
  check (seller_review_status in ('pending','approved','rejected'));
create index if not exists products_seller_id_created_idx
  on public.products(seller_id, created_at desc) where seller_id is not null;
create index if not exists products_seller_review_status_idx
  on public.products(seller_review_status, created_at desc) where seller_id is not null;

alter table public.seller_upgrade_requests enable row level security;
alter table public.seller_accounts enable row level security;
drop policy if exists seller_requests_read_own_or_admin on public.seller_upgrade_requests;
create policy seller_requests_read_own_or_admin on public.seller_upgrade_requests
  for select to authenticated using (user_id=(select auth.uid()) or (select private.is_admin()));
drop policy if exists seller_requests_insert_own on public.seller_upgrade_requests;
create policy seller_requests_insert_own on public.seller_upgrade_requests
  for insert to authenticated with check (user_id=(select auth.uid()) and status='pending');
drop policy if exists seller_requests_admin_all on public.seller_upgrade_requests;
create policy seller_requests_admin_all on public.seller_upgrade_requests
  for all to authenticated using ((select private.is_admin()))
  with check ((select private.is_admin()));

drop policy if exists seller_accounts_read_own_or_admin on public.seller_accounts;
create policy seller_accounts_read_own_or_admin on public.seller_accounts
  for select to authenticated using (user_id=(select auth.uid()) or (select private.is_admin()));
drop policy if exists seller_accounts_admin_all on public.seller_accounts;
create policy seller_accounts_admin_all on public.seller_accounts
  for all to authenticated using ((select private.is_admin()))
  with check ((select private.is_admin()));

drop policy if exists products_seller_read_own on public.products;
create policy products_seller_read_own on public.products
  for select to authenticated using (seller_id=(select auth.uid()));

create or replace function public.seller_request_upgrade(p_store_name text, p_description text default '')
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare v_uid uuid := auth.uid(); v_id uuid;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if exists(select 1 from public.seller_accounts where user_id=v_uid and status='active') then
    raise exception 'This account is already an active seller';
  end if;
  if p_store_name is null or char_length(btrim(p_store_name)) not between 2 and 80 then
    raise exception 'Store name must contain 2 to 80 characters';
  end if;
  if char_length(coalesce(p_description,''))>1200 then raise exception 'Description is too long'; end if;
  insert into public.seller_upgrade_requests(user_id,store_name,description,status)
  values(v_uid,btrim(p_store_name),coalesce(btrim(p_description),''),'pending')
  returning id into v_id;
  return v_id;
exception when unique_violation then
  raise exception 'A seller request is already pending for this account';
end;
$function$;

create or replace function public.seller_submit_product(
  p_title text, p_slug text, p_short_description text, p_description text,
  p_protocol text, p_category_id uuid, p_duration_days integer,
  p_traffic_gb numeric, p_price_toman bigint
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare v_uid uuid := auth.uid(); v_id uuid; v_slug text;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists(select 1 from public.seller_accounts where user_id=v_uid and status='active') then
    raise exception 'Seller account is not approved';
  end if;
  if p_title is null or char_length(btrim(p_title)) not between 3 and 120 then raise exception 'Product title must contain 3 to 120 characters'; end if;
  if p_slug is null or p_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' or char_length(p_slug)>120 then raise exception 'Invalid product URL slug'; end if;
  if p_protocol not in ('VLESS','VMess','Trojan','Other') then raise exception 'Unsupported protocol'; end if;
  if p_duration_days is not null and p_duration_days not between 1 and 3650 then raise exception 'Duration must be between 1 and 3650 days'; end if;
  if p_traffic_gb is not null and (p_traffic_gb<=0 or p_traffic_gb>100000) then raise exception 'Traffic amount is invalid'; end if;
  if p_price_toman is null or p_price_toman<0 or p_price_toman>100000000000 then raise exception 'Price is invalid'; end if;
  if p_category_id is not null and not exists(select 1 from public.product_categories where id=p_category_id and is_active) then
    raise exception 'Selected category is unavailable';
  end if;
  v_slug:=p_slug;
  if exists(select 1 from public.products where slug=v_slug) then
    v_slug:=left(v_slug,100)||'-'||substr(replace(gen_random_uuid()::text,'-',''),1,8);
  end if;
  insert into public.products(
    slug,title,short_description,description,protocol,category_type,
    subscription_type,speed_tier,use_case,duration_days,traffic_gb,
    price_minor,currency,is_active,featured,sort_order,category_id,
    seller_id,seller_review_status,seller_review_note,updated_at
  ) values (
    v_slug,btrim(p_title),coalesce(btrim(p_short_description),''),coalesce(btrim(p_description),''),
    p_protocol,'seller','monthly','standard','general',p_duration_days,p_traffic_gb,
    p_price_toman*10,'IRR',false,false,0,p_category_id,
    v_uid,'pending','',now()
  ) returning id into v_id;
  return v_id;
end;
$function$;

create or replace function public.seller_dashboard_stats()
returns table(
  product_id uuid, title text, slug text, price_minor bigint, currency text,
  is_active boolean, review_status text, review_note text,
  views bigint, unique_visitors bigint, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists(select 1 from public.seller_accounts where user_id=v_uid and status='active') then
    raise exception 'Seller account is not approved';
  end if;
  return query
    select p.id,p.title,p.slug,p.price_minor,p.currency,p.is_active,p.seller_review_status,p.seller_review_note,
      count(e.id) filter (where e.event_type='product_view')::bigint,
      count(distinct e.visitor_id) filter (where e.event_type='product_view')::bigint,
      p.created_at
    from public.products p
    left join public.store_analytics_events e on e.product_id=p.id
    where p.seller_id=v_uid
    group by p.id
    order by p.created_at desc;
end;
$function$;

create or replace function public.admin_review_seller_upgrade(
  p_request_id uuid, p_decision text, p_admin_note text default ''
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare v_request public.seller_upgrade_requests%rowtype;
begin
  if not coalesce(private.is_admin(),false) then raise exception 'Administrator access required' using errcode='42501'; end if;
  if p_decision not in ('approved','rejected') then raise exception 'Invalid decision'; end if;
  if char_length(coalesce(p_admin_note,''))>1200 then raise exception 'Admin note is too long'; end if;
  select * into v_request from public.seller_upgrade_requests where id=p_request_id for update;
  if not found then raise exception 'Seller request not found'; end if;
  if v_request.status<>'pending' then raise exception 'Seller request has already been reviewed'; end if;
  update public.seller_upgrade_requests
    set status=p_decision,admin_note=coalesce(btrim(p_admin_note),''),updated_at=now()
    where id=p_request_id;
  if p_decision='approved' then
    insert into public.seller_accounts(user_id,store_name,description,status,approved_by,approved_at,updated_at)
    values(v_request.user_id,v_request.store_name,v_request.description,'active',auth.uid(),now(),now())
    on conflict(user_id) do update set store_name=excluded.store_name,description=excluded.description,
      status='active',approved_by=excluded.approved_by,approved_at=now(),updated_at=now();
  end if;
  insert into public.admin_audit_logs(actor_id,action,entity,entity_id,details)
  values(auth.uid(),'seller.request_review','seller_upgrade_request',p_request_id::text,
    jsonb_build_object('decision',p_decision,'user_id',v_request.user_id,'store_name',v_request.store_name));
end;
$function$;

create or replace function public.admin_review_seller_product(
  p_product_id uuid, p_decision text, p_admin_note text default ''
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare v_seller_id uuid;
begin
  if not coalesce(private.is_admin(),false) then raise exception 'Administrator access required' using errcode='42501'; end if;
  if p_decision not in ('approved','rejected') then raise exception 'Invalid decision'; end if;
  if char_length(coalesce(p_admin_note,''))>1200 then raise exception 'Admin note is too long'; end if;
  update public.products
    set seller_review_status=p_decision,seller_review_note=coalesce(btrim(p_admin_note),''),
        is_active=(p_decision='approved'),updated_at=now()
    where id=p_product_id and seller_id is not null
    returning seller_id into v_seller_id;
  if not found then raise exception 'Seller product not found'; end if;
  insert into public.admin_audit_logs(actor_id,action,entity,entity_id,details)
  values(auth.uid(),'seller.product_review','product',p_product_id::text,
    jsonb_build_object('decision',p_decision,'seller_id',v_seller_id));
end;
$function$;

revoke all on function public.seller_request_upgrade(text,text) from public, anon;
revoke all on function public.seller_submit_product(text,text,text,text,text,uuid,integer,numeric,bigint) from public, anon;
revoke all on function public.seller_dashboard_stats() from public, anon;
revoke all on function public.admin_review_seller_upgrade(uuid,text,text) from public, anon;
revoke all on function public.admin_review_seller_product(uuid,text,text) from public, anon;
grant execute on function public.seller_request_upgrade(text,text) to authenticated;
grant execute on function public.seller_submit_product(text,text,text,text,text,uuid,integer,numeric,bigint) to authenticated;
grant execute on function public.seller_dashboard_stats() to authenticated;
grant execute on function public.admin_review_seller_upgrade(uuid,text,text) to authenticated;
grant execute on function public.admin_review_seller_product(uuid,text,text) to authenticated;
