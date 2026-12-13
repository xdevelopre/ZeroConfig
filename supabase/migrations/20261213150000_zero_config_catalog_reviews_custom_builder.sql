-- ZERO Config: dynamic catalog categories, customer reviews, slider-based pricing and bulk price management.
-- This migration is safe to apply to an existing store; it does not delete or reset products, orders, users or analytics.

create table if not exists public.product_categories (
 id uuid primary key default gen_random_uuid(),
 name text not null check (char_length(trim(name)) between 2 and 80),
 slug text not null unique check (slug ~ '^[a-z0-9-]{2,90}$'),
 description text not null default '',
 sort_order integer not null default 0,
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
alter table public.products add column if not exists category_id uuid references public.product_categories(id) on delete set null;
create index if not exists products_category_id_idx on public.products(category_id);
alter table public.product_categories enable row level security;
drop policy if exists "Public can read active product categories" on public.product_categories;
create policy "Public can read active product categories" on public.product_categories for select to anon, authenticated using (is_active or (select private.is_admin()));
drop policy if exists "Admins manage product categories" on public.product_categories;
create policy "Admins manage product categories" on public.product_categories for all to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
grant select on public.product_categories to anon, authenticated;
grant insert,update,delete on public.product_categories to authenticated;

create table if not exists public.product_reviews (
 id uuid primary key default gen_random_uuid(),
 product_id uuid not null references public.products(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 rating smallint not null check (rating between 1 and 5),
 title text not null default '' check (char_length(title)<=120),
 body text not null check (char_length(trim(body)) between 5 and 2000),
 status text not null default 'pending' check (status in ('pending','approved','rejected')),
 admin_reply text not null default '',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(product_id,user_id)
);
create index if not exists product_reviews_public_idx on public.product_reviews(product_id,status,created_at desc);
alter table public.product_reviews enable row level security;
drop policy if exists "Public can read approved product reviews" on public.product_reviews;
create policy "Public can read approved product reviews" on public.product_reviews for select to anon,authenticated using (status='approved' or user_id=(select auth.uid()) or (select private.is_admin()));
drop policy if exists "Customers can submit own product reviews" on public.product_reviews;
create policy "Customers can submit own product reviews" on public.product_reviews for insert to authenticated with check (user_id=(select auth.uid()) and status='pending');
drop policy if exists "Customers can edit pending own reviews" on public.product_reviews;
create policy "Customers can edit pending own reviews" on public.product_reviews for update to authenticated using (user_id=(select auth.uid()) and status='pending') with check (user_id=(select auth.uid()) and status='pending');
drop policy if exists "Admins manage product reviews" on public.product_reviews;
create policy "Admins manage product reviews" on public.product_reviews for all to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
grant select on public.product_reviews to anon,authenticated;
grant insert,update on public.product_reviews to authenticated;

create table if not exists public.custom_config_rates (
 id uuid primary key default gen_random_uuid(),
 protocol text not null check (protocol in ('VLESS','VMess','Trojan','Other')),
 subscription_type text not null,
 speed_tier text not null,
 use_case text not null,
 base_price_minor bigint not null default 0 check(base_price_minor>=0),
 per_gb_minor bigint not null default 0 check(per_gb_minor>=0),
 per_day_minor bigint not null default 0 check(per_day_minor>=0),
 min_traffic_gb numeric(8,2) not null default 1 check(min_traffic_gb>0),
 max_traffic_gb numeric(8,2) not null default 100 check(max_traffic_gb>=min_traffic_gb),
 min_duration_days integer not null default 1 check(min_duration_days>0),
 max_duration_days integer not null default 365 check(max_duration_days>=min_duration_days),
 currency text not null default 'USD' check(currency ~ '^[A-Z]{3}$'),
 is_active boolean not null default true,
 updated_at timestamptz not null default now(),
 unique(protocol,subscription_type,speed_tier,use_case,currency)
);
alter table public.custom_config_rates enable row level security;
drop policy if exists "Public can read active custom config rates" on public.custom_config_rates;
create policy "Public can read active custom config rates" on public.custom_config_rates for select to anon,authenticated using (is_active or (select private.is_admin()));
drop policy if exists "Admins manage custom config rates" on public.custom_config_rates;
create policy "Admins manage custom config rates" on public.custom_config_rates for all to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
grant select on public.custom_config_rates to anon,authenticated;
grant insert,update,delete on public.custom_config_rates to authenticated;

create or replace function public.calculate_custom_config_price(p_config jsonb)
returns table(price_minor bigint,currency text)
language plpgsql stable set search_path=''
as $$
declare r public.custom_config_rates%rowtype; d integer; g numeric;
begin
 d:=(p_config->>'duration_days')::integer; g:=(p_config->>'traffic_gb')::numeric;
 select * into r from public.custom_config_rates
 where is_active and protocol=p_config->>'protocol'
 and subscription_type=p_config->>'subscription_type'
 and speed_tier=p_config->>'speed_tier' and use_case=p_config->>'use_case'
 and d between min_duration_days and max_duration_days
 and g between min_traffic_gb and max_traffic_gb
 order by updated_at desc limit 1;
 if not found then
   return query select cp.price_minor,cp.currency from public.custom_config_prices cp
   where cp.is_active and cp.protocol=p_config->>'protocol'
   and cp.subscription_type=p_config->>'subscription_type'
   and cp.speed_tier=p_config->>'speed_tier' and cp.use_case=p_config->>'use_case'
   and cp.duration_days=d and cp.traffic_gb=g limit 1;
   return;
 end if;
 return query select (r.base_price_minor + round(g*r.per_gb_minor) + d::bigint*r.per_day_minor)::bigint,r.currency;
end;
$$;
revoke all on function public.calculate_custom_config_price(jsonb) from public;
grant execute on function public.calculate_custom_config_price(jsonb) to anon,authenticated;

create or replace function public.create_store_order(p_items jsonb,p_contact text,p_note text default '')
returns table(order_id uuid,tracking_code text,total_minor bigint,currency text)
language plpgsql set search_path=''
as $$
declare v_order public.store_orders%rowtype; v_item jsonb; v_product public.products%rowtype;
 v_qty integer; v_total bigint:=0; v_currency text; v_config jsonb; v_price bigint; v_item_currency text;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Cart is empty'; end if;
 if length(trim(coalesce(p_contact,'')))<5 then raise exception 'A valid contact is required'; end if;
 for v_item in select value from jsonb_array_elements(p_items) loop
  v_qty:=greatest(1,least(20,coalesce((v_item->>'quantity')::integer,1)));
  if coalesce(v_item->>'kind','product')='custom' then
   v_config:=coalesce(v_item->'configuration','{}'::jsonb);
   select x.price_minor,x.currency into v_price,v_item_currency from public.calculate_custom_config_price(v_config) x;
   if v_price is null then raise exception 'Custom configuration is unavailable'; end if;
  else
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid and is_active;
   if not found then raise exception 'A product is unavailable'; end if;
   if v_product.stock is not null and v_product.stock<v_qty then raise exception 'Insufficient stock'; end if;
   v_price:=v_product.price_minor;v_item_currency:=v_product.currency;
  end if;
  v_total:=v_total+(v_price*v_qty);
  if v_currency is null then v_currency:=v_item_currency;
  elsif v_currency<>v_item_currency then raise exception 'Mixed currencies are not allowed'; end if;
 end loop;
 insert into public.store_orders(user_id,contact,customer_note,currency,total_minor)
 values(auth.uid(),trim(p_contact),coalesce(p_note,''),coalesce(v_currency,'USD'),v_total) returning * into v_order;
 for v_item in select value from jsonb_array_elements(p_items) loop
  v_qty:=greatest(1,least(20,coalesce((v_item->>'quantity')::integer,1)));
  if coalesce(v_item->>'kind','product')='custom' then
   v_config:=coalesce(v_item->'configuration','{}'::jsonb);
   select x.price_minor,x.currency into v_price,v_item_currency from public.calculate_custom_config_price(v_config) x;
   insert into public.store_order_items(order_id,title_snapshot,quantity,unit_price_minor,configuration)
   values(v_order.id,'Custom configuration',v_qty,v_price,v_config||jsonb_build_object('currency',v_item_currency));
  else
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid and is_active;
   insert into public.store_order_items(order_id,product_id,title_snapshot,quantity,unit_price_minor)
   values(v_order.id,v_product.id,v_product.title,v_qty,v_product.price_minor);
  end if;
 end loop;
 return query select v_order.id,v_order.tracking_code,v_order.total_minor,v_order.currency;
end;
$$;
revoke all on function public.create_store_order(jsonb,text,text) from public,anon;
grant execute on function public.create_store_order(jsonb,text,text) to authenticated;

create or replace function public.bulk_update_store_product_prices(p_currency text,p_mode text,p_value numeric)
returns integer language plpgsql set search_path=''
as $$
declare changed integer;
begin
 if not coalesce(private.is_admin(),false) then raise exception 'Administrator access required' using errcode='42501'; end if;
 if p_currency !~ '^[A-Z]{3}$' or p_mode not in ('percent','fixed') or abs(p_value)>100000000 then raise exception 'Invalid bulk price adjustment'; end if;
 update public.products
 set price_minor=greatest(0,round(case when p_mode='percent' then price_minor*(1+(p_value/100)) else price_minor+p_value end))::bigint,
 updated_at=now() where currency=p_currency;
 get diagnostics changed=row_count;
 return changed;
end;
$$;
revoke all on function public.bulk_update_store_product_prices(text,text,numeric) from public,anon;
grant execute on function public.bulk_update_store_product_prices(text,text,numeric) to authenticated;
