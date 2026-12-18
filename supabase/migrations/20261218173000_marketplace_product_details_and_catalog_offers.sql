alter table public.products
  add column if not exists model text not null default '',
  add column if not exists item_condition text not null default 'new',
  add column if not exists shipping_info text not null default '',
  add column if not exists source_product_id uuid null references public.products(id) on delete set null;

alter table public.products drop constraint if exists products_item_condition_check;
alter table public.products add constraint products_item_condition_check
  check (item_condition in ('new','used','refurbished'));
alter table public.products drop constraint if exists products_model_length_check;
alter table public.products add constraint products_model_length_check
  check (char_length(model) <= 120);
alter table public.products drop constraint if exists products_shipping_info_length_check;
alter table public.products add constraint products_shipping_info_length_check
  check (char_length(shipping_info) <= 600);

create index if not exists products_source_product_id_idx on public.products(source_product_id);
create unique index if not exists products_seller_source_offer_unique
  on public.products(seller_id,source_product_id)
  where seller_id is not null and source_product_id is not null;

create or replace function public.seller_clone_catalog_product(
  p_source_product_id uuid,
  p_price_toman bigint,
  p_stock integer default null
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_source public.products%rowtype;
  v_id uuid;
  v_slug text;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists(select 1 from public.seller_accounts where user_id=v_uid and status='active') then
    raise exception 'Seller account is not approved';
  end if;
  if p_price_toman is null or p_price_toman<0 or p_price_toman>100000000000 then
    raise exception 'Invalid price';
  end if;
  select * into v_source
  from public.products
  where id=p_source_product_id and is_active=true and seller_id is null;
  if not found then raise exception 'Pre-approved catalog product is unavailable'; end if;
  if exists(select 1 from public.products where seller_id=v_uid and source_product_id=p_source_product_id) then
    raise exception 'You already have an offer for this catalog product';
  end if;
  v_slug := 'seller-'||substr(replace(gen_random_uuid()::text,'-',''),1,20);
  insert into public.products(
    slug,title,short_description,description,image_urls,protocol,category_type,subscription_type,speed_tier,use_case,
    duration_days,traffic_gb,price_minor,currency,is_active,featured,sort_order,category_id,seller_id,seller_review_status,
    product_type,brand,warranty,specifications,stock,model,item_condition,shipping_info,source_product_id,updated_at
  ) values (
    v_slug,v_source.title,v_source.short_description,v_source.description,v_source.image_urls,v_source.protocol,
    v_source.category_type,v_source.subscription_type,v_source.speed_tier,v_source.use_case,
    v_source.duration_days,v_source.traffic_gb,p_price_toman*10,'IRR',false,false,0,v_source.category_id,v_uid,'pending',
    v_source.product_type,v_source.brand,v_source.warranty,v_source.specifications,
    coalesce(p_stock,v_source.stock),v_source.model,v_source.item_condition,v_source.shipping_info,v_source.id,now()
  ) returning id into v_id;
  return v_id;
end;
$function$;

drop function if exists public.seller_submit_store_product(
  text,text,text,text,uuid,bigint,integer,text,text,jsonb,jsonb
);

create function public.seller_submit_store_product(
  p_title text,
  p_short_description text,
  p_description text,
  p_product_type text,
  p_category_id uuid,
  p_price_toman bigint,
  p_stock integer default null,
  p_brand text default '',
  p_warranty text default '',
  p_image_urls jsonb default '[]'::jsonb,
  p_specifications jsonb default '{}'::jsonb,
  p_model text default '',
  p_condition text default 'new',
  p_shipping_info text default ''
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid:=auth.uid();
  v_id uuid;
  v_slug text;
  v_url text;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists(select 1 from public.seller_accounts where user_id=v_uid and status='active') then
    raise exception 'Seller account is not approved';
  end if;
  if p_title is null or char_length(btrim(p_title)) not between 3 and 160 then
    raise exception 'Product title must contain 3 to 160 characters';
  end if;
  if p_product_type not in ('physical','digital','service','config') then raise exception 'Invalid product type'; end if;
  if p_price_toman is null or p_price_toman<0 or p_price_toman>100000000000 then raise exception 'Invalid price'; end if;
  if p_stock is not null and p_stock<0 then raise exception 'Stock cannot be negative'; end if;
  if char_length(coalesce(p_brand,''))>100 or char_length(coalesce(p_warranty,''))>200 then raise exception 'Brand or warranty is too long'; end if;
  if char_length(coalesce(p_model,''))>120 or char_length(coalesce(p_shipping_info,''))>600 then raise exception 'Model or shipping information is too long'; end if;
  if coalesce(p_condition,'new') not in ('new','used','refurbished') then raise exception 'Invalid item condition'; end if;
  if char_length(coalesce(p_short_description,''))>250 or char_length(coalesce(p_description,''))>10000 then raise exception 'Product description is too long'; end if;
  if jsonb_typeof(coalesce(p_image_urls,'[]'::jsonb))<>'array' or jsonb_array_length(coalesce(p_image_urls,'[]'::jsonb))>8 then raise exception 'At most 8 product image URLs are allowed'; end if;
  if jsonb_typeof(coalesce(p_specifications,'{}'::jsonb))<>'object' or (select count(*) from jsonb_object_keys(coalesce(p_specifications,'{}'::jsonb)))>50 then raise exception 'Specifications must be an object with at most 50 entries'; end if;
  for v_url in select jsonb_array_elements_text(coalesce(p_image_urls,'[]'::jsonb)) loop
    if length(v_url)>2048 or v_url !~* '^https?://' then raise exception 'Every image must be an HTTP(S) URL'; end if;
  end loop;
  if p_category_id is not null and not exists(select 1 from public.product_categories where id=p_category_id and is_active) then
    raise exception 'Selected category is unavailable';
  end if;
  v_slug:='seller-'||substr(replace(gen_random_uuid()::text,'-',''),1,20);
  insert into public.products(
    slug,title,short_description,description,image_urls,protocol,category_type,subscription_type,speed_tier,use_case,
    price_minor,currency,is_active,featured,sort_order,category_id,seller_id,seller_review_status,
    product_type,brand,warranty,specifications,stock,model,item_condition,shipping_info,updated_at
  ) values (
    v_slug,btrim(p_title),coalesce(btrim(p_short_description),''),coalesce(btrim(p_description),''),coalesce(p_image_urls,'[]'::jsonb),
    'Other','seller','one_time','standard','general',p_price_toman*10,'IRR',false,false,0,p_category_id,v_uid,'pending',
    p_product_type,coalesce(btrim(p_brand),''),coalesce(btrim(p_warranty),''),coalesce(p_specifications,'{}'::jsonb),
    p_stock,coalesce(btrim(p_model),''),coalesce(p_condition,'new'),coalesce(btrim(p_shipping_info),''),now()
  ) returning id into v_id;
  return v_id;
end;
$function$;

revoke all on function public.seller_clone_catalog_product(uuid,bigint,integer) from public, anon;
grant execute on function public.seller_clone_catalog_product(uuid,bigint,integer) to authenticated;
revoke all on function public.seller_submit_store_product(text,text,text,text,uuid,bigint,integer,text,text,jsonb,jsonb,text,text,text) from public, anon;
grant execute on function public.seller_submit_store_product(text,text,text,text,uuid,bigint,integer,text,text,jsonb,jsonb,text,text,text) to authenticated;
