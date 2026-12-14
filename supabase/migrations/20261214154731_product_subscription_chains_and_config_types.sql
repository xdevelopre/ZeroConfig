
-- Expand product credentials to an ordered list while preserving existing rows.
alter table public.product_configurations
  add column if not exists id uuid default gen_random_uuid(),
  add column if not exists sort_order integer not null default 0,
  add column if not exists is_active boolean not null default true,
  add column if not exists created_at timestamptz not null default now();

update public.product_configurations set id=gen_random_uuid() where id is null;
alter table public.product_configurations alter column id set not null;
alter table public.product_configurations alter column id set default gen_random_uuid();
alter table public.product_configurations drop constraint if exists product_configurations_pkey;
alter table public.product_configurations add constraint product_configurations_pkey primary key (id);
alter table public.product_configurations drop constraint if exists product_configurations_config_format_check;
alter table public.product_configurations add constraint product_configurations_config_format_check
  check (config_format in ('uri','json','mtproto','text','other','link','file'));
alter table public.product_configurations drop constraint if exists product_config_file_name_check;
alter table public.product_configurations add constraint product_config_file_name_check
  check (file_name is null or (length(trim(file_name)) between 1 and 180));
create index if not exists product_configurations_product_sort_idx
  on public.product_configurations(product_id, is_active desc, sort_order, created_at);

-- A purchased line item can own an ordered chain of credentials. Only the active
-- row is shown as the current connection; a queued row is activated when the
-- active connection expires or its remaining traffic reaches zero.
create table if not exists public.order_item_subscriptions (
  id uuid primary key default gen_random_uuid(),
  order_item_id uuid not null references public.store_order_items(id) on delete cascade,
  source_product_config_id uuid references public.product_configurations(id) on delete set null,
  sequence_no integer not null check (sequence_no > 0),
  config_format text not null check (config_format in ('uri','json','mtproto','text','other','link','file')),
  config_text text not null check (length(config_text) between 1 and 131072),
  file_name text check (file_name is null or length(trim(file_name)) between 1 and 180),
  ping_ms integer check (ping_ms is null or ping_ms between 1 and 5000),
  traffic_total_gb numeric check (traffic_total_gb is null or traffic_total_gb >= 0),
  traffic_remaining_gb numeric check (traffic_remaining_gb is null or traffic_remaining_gb >= 0),
  duration_days integer check (duration_days is null or duration_days between 1 and 3650),
  activated_at timestamptz,
  expires_at timestamptz,
  status text not null default 'queued' check (status in ('queued','active','exhausted','expired','revoked')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint order_item_subscriptions_sequence_key unique(order_item_id, sequence_no),
  constraint order_item_subscriptions_traffic_check
    check (traffic_total_gb is null or traffic_remaining_gb is null or traffic_remaining_gb <= traffic_total_gb)
);
create index if not exists order_item_subscriptions_order_idx
  on public.order_item_subscriptions(order_item_id, sequence_no);
create index if not exists order_item_subscriptions_status_idx
  on public.order_item_subscriptions(status, expires_at);

alter table public.order_item_subscriptions enable row level security;
revoke all on public.order_item_subscriptions from anon;
revoke all on public.order_item_subscriptions from authenticated;
grant select, insert, update, delete on public.order_item_subscriptions to authenticated;
drop policy if exists order_item_subscriptions_admin_all on public.order_item_subscriptions;
create policy order_item_subscriptions_admin_all
  on public.order_item_subscriptions for all to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));
drop policy if exists order_item_subscriptions_owner_read on public.order_item_subscriptions;
create policy order_item_subscriptions_owner_read
  on public.order_item_subscriptions for select to authenticated
  using (
    exists (
      select 1
      from public.store_order_items i
      join public.store_orders o on o.id=i.order_id
      where i.id=order_item_subscriptions.order_item_id
        and o.user_id=(select auth.uid())
        and o.status in ('paid','fulfilled')
    )
  );

create or replace function private.sync_order_item_subscription_chain(p_order_item_id uuid)
returns void
language plpgsql
security definer
set search_path=''
as $$
declare
  v_order_status text;
  v_user_id uuid;
  v_active_exists boolean;
  v_next_id uuid;
  v_next_days integer;
begin
  if p_order_item_id is null then raise exception 'Order item is required'; end if;
  select o.status,o.user_id into v_order_status,v_user_id
  from public.store_order_items i
  join public.store_orders o on o.id=i.order_id
  where i.id=p_order_item_id;
  if not found then raise exception 'Order item not found'; end if;
  if not coalesce(private.is_admin(),false)
     and not (v_user_id=(select auth.uid()) and v_order_status in ('paid','fulfilled')) then
    raise exception 'Not authorized' using errcode='42501';
  end if;
  if v_order_status not in ('paid','fulfilled') then
    raise exception 'Order must be paid before subscriptions can activate';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_order_item_id::text,0));

  update public.order_item_subscriptions
  set status=case
      when expires_at is not null and expires_at<=now() then 'expired'
      when traffic_remaining_gb is not null and traffic_remaining_gb<=0 then 'exhausted'
      else status
    end,
    updated_at=now()
  where order_item_id=p_order_item_id and status='active'
    and ((expires_at is not null and expires_at<=now())
      or (traffic_remaining_gb is not null and traffic_remaining_gb<=0));

  select exists(select 1 from public.order_item_subscriptions
    where order_item_id=p_order_item_id and status='active') into v_active_exists;

  if not v_active_exists then
    select id,duration_days into v_next_id,v_next_days
    from public.order_item_subscriptions
    where order_item_id=p_order_item_id and status='queued'
    order by sequence_no
    limit 1
    for update;
    if v_next_id is not null then
      update public.order_item_subscriptions
      set status='active',
          activated_at=coalesce(activated_at,now()),
          expires_at=case
            when expires_at is not null then expires_at
            when v_next_days is not null then now()+make_interval(days=>v_next_days)
            else null
          end,
          updated_at=now()
      where id=v_next_id;
    end if;
  end if;
end;
$$;
revoke all on function private.sync_order_item_subscription_chain(uuid) from public, anon, authenticated;

create or replace function private.admin_replace_product_configurations(
  p_product_id uuid,
  p_configurations jsonb
) returns integer
language plpgsql
security definer
set search_path=''
as $$
declare
  v_row jsonb;
  v_count integer:=0;
  v_format text;
  v_text text;
  v_file text;
  v_ping integer;
  v_order integer;
begin
  if not coalesce(private.is_admin(),false) then
    raise exception 'Administrator access required' using errcode='42501';
  end if;
  if p_product_id is null then raise exception 'Product is required'; end if;
  if p_configurations is null or jsonb_typeof(p_configurations)<>'array' then
    raise exception 'Configuration list must be an array';
  end if;
  if jsonb_array_length(p_configurations)>20 then raise exception 'Maximum 20 subscriptions per product'; end if;
  if not exists(select 1 from public.products where id=p_product_id) then raise exception 'Product not found'; end if;

  for v_row in select value from jsonb_array_elements(p_configurations) loop
    v_format:=coalesce(v_row->>'config_format','');
    v_text:=coalesce(v_row->>'config_text','');
    v_file:=nullif(trim(v_row->>'file_name'),'');
    v_ping:=nullif(v_row->>'ping_ms','')::integer;
    v_order:=coalesce(nullif(v_row->>'sort_order','')::integer,v_count);
    if v_format not in ('uri','json','mtproto','text','other','link') then
      raise exception 'Unsupported product configuration format';
    end if;
    if length(trim(v_text)) not between 1 and 131072 then raise exception 'Configuration text must contain 1 to 131072 characters'; end if;
    if v_ping is not null and v_ping not between 1 and 5000 then raise exception 'Ping must be between 1 and 5000 ms'; end if;
    if v_format='json' then perform v_text::jsonb; end if;
    if v_format='uri' and v_text !~* '^(vless|vmess|trojan|ss|https?|socks5?)://' then
      raise exception 'Invalid URI format';
    end if;
    if v_format='link' and v_text !~* '^https?://' then raise exception 'Link must use HTTPS or HTTP'; end if;
    insert into public.product_configurations(product_id,config_format,config_text,file_name,ping_ms,sort_order,is_active,updated_at)
    values(p_product_id,v_format,v_text,v_file,v_ping,v_order,true,now());
    v_count:=v_count+1;
  end loop;

  delete from public.product_configurations
  where product_id=p_product_id
    and id not in (select id from public.product_configurations where product_id=p_product_id order by sort_order,created_at desc limit v_count);

  insert into public.admin_audit_logs(actor_id,action,entity,entity_id,details)
  values((select auth.uid()),'product.configurations_replace','product',p_product_id::text,
    jsonb_build_object('count',v_count));
  return v_count;
end;
$$;
revoke all on function private.admin_replace_product_configurations(uuid,jsonb) from public,anon,authenticated;

create or replace function public.admin_replace_product_configurations(p_product_id uuid,p_configurations jsonb)
returns integer language sql security invoker set search_path=''
as $$ select private.admin_replace_product_configurations(p_product_id,p_configurations); $$;
revoke all on function public.admin_replace_product_configurations(uuid,jsonb) from public,anon;
grant execute on function public.admin_replace_product_configurations(uuid,jsonb) to authenticated;

create or replace function private.admin_issue_order_item_subscriptions(p_order_item_id uuid)
returns integer
language plpgsql
security definer
set search_path=''
as $$
declare
  v_product_id uuid;
  v_status text;
  v_duration integer;
  v_traffic numeric;
  v_inserted integer;
begin
  if not coalesce(private.is_admin(),false) then
    raise exception 'Administrator access required' using errcode='42501';
  end if;
  select i.product_id,o.status,p.duration_days,p.traffic_gb
    into v_product_id,v_status,v_duration,v_traffic
  from public.store_order_items i
  join public.store_orders o on o.id=i.order_id
  left join public.products p on p.id=i.product_id
  where i.id=p_order_item_id;
  if not found then raise exception 'Order item not found'; end if;
  if v_status not in ('paid','fulfilled') then raise exception 'Order must be paid before delivery'; end if;
  if v_product_id is null then raise exception 'This is a custom order; use manual subscription delivery'; end if;
  if exists(select 1 from public.order_item_subscriptions where order_item_id=p_order_item_id) then
    raise exception 'Subscriptions already issued for this order item';
  end if;
  insert into public.order_item_subscriptions(
    order_item_id,source_product_config_id,sequence_no,config_format,config_text,file_name,ping_ms,
    traffic_total_gb,traffic_remaining_gb,duration_days,status
  )
  select p_order_item_id,pc.id,row_number() over(order by pc.sort_order,pc.created_at,pc.id)::integer,
         pc.config_format,pc.config_text,pc.file_name,pc.ping_ms,
         v_traffic,v_traffic,v_duration,'queued'
  from public.product_configurations pc
  where pc.product_id=v_product_id and pc.is_active=true
  order by pc.sort_order,pc.created_at,pc.id;
  get diagnostics v_inserted=row_count;
  if v_inserted=0 then raise exception 'No active subscription configurations are registered for this product'; end if;
  perform private.sync_order_item_subscription_chain(p_order_item_id);
  insert into public.admin_audit_logs(actor_id,action,entity,entity_id,details)
  values((select auth.uid()),'subscriptions.issue','order_item',p_order_item_id::text,
    jsonb_build_object('count',v_inserted,'duration_days',v_duration,'traffic_gb',v_traffic));
  return v_inserted;
end;
$$;
revoke all on function private.admin_issue_order_item_subscriptions(uuid) from public,anon,authenticated;

create or replace function public.admin_issue_order_item_subscriptions(p_order_item_id uuid)
returns integer language sql security invoker set search_path=''
as $$ select private.admin_issue_order_item_subscriptions(p_order_item_id); $$;
revoke all on function public.admin_issue_order_item_subscriptions(uuid) from public,anon;
grant execute on function public.admin_issue_order_item_subscriptions(uuid) to authenticated;

create or replace function private.admin_add_order_item_subscription(
  p_order_item_id uuid,p_config_format text,p_config_text text,p_file_name text default null,p_ping_ms integer default null
) returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
  v_user uuid;
  v_status text;
  v_duration integer;
  v_traffic numeric;
  v_sequence integer;
  v_id uuid;
begin
  if not coalesce(private.is_admin(),false) then raise exception 'Administrator access required' using errcode='42501'; end if;
  if p_config_format not in ('uri','json','mtproto','text','other','link') then raise exception 'Unsupported content type'; end if;
  if p_config_text is null or length(trim(p_config_text)) not between 1 and 131072 then raise exception 'Configuration content is invalid'; end if;
  if p_config_format='json' then perform p_config_text::jsonb; end if;
  if p_config_format='uri' and p_config_text !~* '^(vless|vmess|trojan|ss|https?|socks5?)://' then raise exception 'Invalid URI'; end if;
  if p_config_format='link' and p_config_text !~* '^https?://' then raise exception 'Invalid link'; end if;
  if p_ping_ms is not null and p_ping_ms not between 1 and 5000 then raise exception 'Invalid ping'; end if;
  if p_file_name is not null and length(trim(p_file_name)) not between 1 and 180 then raise exception 'Invalid file name'; end if;
  select o.user_id,o.status,
         coalesce(p.duration_days,nullif(i.configuration->>'duration_days','')::integer),
         coalesce(p.traffic_gb,nullif(i.configuration->>'traffic_gb','')::numeric)
    into v_user,v_status,v_duration,v_traffic
  from public.store_order_items i join public.store_orders o on o.id=i.order_id
  left join public.products p on p.id=i.product_id where i.id=p_order_item_id;
  if not found then raise exception 'Order item not found'; end if;
  if v_status not in ('paid','fulfilled') then raise exception 'Order must be paid before delivery'; end if;
  select coalesce(max(sequence_no),0)+1 into v_sequence from public.order_item_subscriptions where order_item_id=p_order_item_id;
  insert into public.order_item_subscriptions(order_item_id,sequence_no,config_format,config_text,file_name,ping_ms,
    traffic_total_gb,traffic_remaining_gb,duration_days,status)
  values(p_order_item_id,v_sequence,p_config_format,p_config_text,p_file_name,p_ping_ms,v_traffic,v_traffic,v_duration,'queued')
  returning id into v_id;
  perform private.sync_order_item_subscription_chain(p_order_item_id);
  insert into public.admin_audit_logs(actor_id,action,entity,entity_id,details)
  values((select auth.uid()),'subscriptions.add_manual','order_item',p_order_item_id::text,
    jsonb_build_object('sequence_no',v_sequence,'format',p_config_format,'duration_days',v_duration,'traffic_gb',v_traffic));
  return v_id;
end;
$$;
revoke all on function private.admin_add_order_item_subscription(uuid,text,text,text,integer) from public,anon,authenticated;

create or replace function public.admin_add_order_item_subscription(
  p_order_item_id uuid,p_config_format text,p_config_text text,p_file_name text default null,p_ping_ms integer default null
) returns uuid language sql security invoker set search_path=''
as $$ select private.admin_add_order_item_subscription(p_order_item_id,p_config_format,p_config_text,p_file_name,p_ping_ms); $$;
revoke all on function public.admin_add_order_item_subscription(uuid,text,text,text,integer) from public,anon;
grant execute on function public.admin_add_order_item_subscription(uuid,text,text,text,integer) to authenticated;

create or replace function public.sync_my_order_item_subscriptions()
returns void
language plpgsql
security definer
set search_path=''
as $$
declare r record;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  for r in
    select i.id from public.store_order_items i
    join public.store_orders o on o.id=i.order_id
    where o.user_id=(select auth.uid()) and o.status in ('paid','fulfilled')
      and exists(select 1 from public.order_item_subscriptions s where s.order_item_id=i.id)
  loop
    perform private.sync_order_item_subscription_chain(r.id);
  end loop;
end;
$$;
revoke all on function public.sync_my_order_item_subscriptions() from public,anon;
grant execute on function public.sync_my_order_item_subscriptions() to authenticated;

-- Public product metadata remains public, but private config payloads stay admin-only.
notify pgrst,'reload schema';
