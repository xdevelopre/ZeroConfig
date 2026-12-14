insert into public.product_categories(name,slug,description,sort_order,is_active)
values
 ('کانفیگ اینترنت','internet-config','سرویس‌های اتصال امن و پرسرعت برای استفاده روزمره',1,true),
 ('تحریم‌شکن','filter-breaker','دسترسی به سرویس‌ها و ابزارهای محدودشده',2,true),
 ('پروکسی','proxy','پروکسی‌های سریع برای پیام‌رسان‌ها و ابزارهای آنلاین',3,true)
on conflict (slug) do update set
 name=excluded.name,description=excluded.description,sort_order=excluded.sort_order,is_active=true,updated_at=now();

update public.products p
set category_id=c.id,is_active=true,updated_at=now()
from public.product_categories c
where p.slug='ProxyTelegram' and c.slug='proxy';

create or replace function private.admin_save_order_item_delivery(
 p_order_item_id uuid,
 p_config_format text,
 p_config_text text,
 p_file_name text default null,
 p_traffic_total_gb numeric default null,
 p_traffic_remaining_gb numeric default null,
 p_duration_days integer default null,
 p_ping_ms integer default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
 v_order_status text;
 v_total numeric;
 v_remaining numeric;
 v_expiry timestamptz;
 v_activated timestamptz;
begin
 if not coalesce(private.is_admin(),false) then
  raise exception 'Administrator access required' using errcode='42501';
 end if;
 if p_order_item_id is null then raise exception 'Order item is required'; end if;
 if p_config_format is null or p_config_format not in ('uri','json','file') then raise exception 'Choose URI, JSON or text file format'; end if;
 if p_config_text is null or length(trim(p_config_text))=0 or length(p_config_text)>131072 then
  raise exception 'Configuration text must contain 1 to 131072 characters';
 end if;
 if p_config_format='json' then
  perform p_config_text::jsonb;
 elsif p_config_format='uri' and p_config_text !~* '^(vless|vmess|trojan|ss|https?)://' then
  raise exception 'Invalid configuration URI';
 end if;
 if p_config_format='file' and (p_file_name is null or length(trim(p_file_name))=0 or length(p_file_name)>180) then
  raise exception 'A valid text file name is required';
 end if;
 if p_config_format<>'file' then p_file_name:=null; end if;
 if p_traffic_total_gb is not null and p_traffic_total_gb<0 then raise exception 'Total traffic cannot be negative'; end if;
 if p_traffic_remaining_gb is not null and p_traffic_remaining_gb<0 then raise exception 'Remaining traffic cannot be negative'; end if;
 if p_duration_days is not null and p_duration_days not between 1 and 3650 then raise exception 'Duration must be between 1 and 3650 days'; end if;
 if p_ping_ms is not null and p_ping_ms not between 1 and 5000 then raise exception 'Ping must be between 1 and 5000 ms'; end if;
 select o.status into v_order_status
 from public.store_order_items i join public.store_orders o on o.id=i.order_id
 where i.id=p_order_item_id;
 if not found then raise exception 'Order item not found'; end if;
 if v_order_status not in ('paid','fulfilled') then raise exception 'The order must be marked paid before delivery'; end if;

 select traffic_total_gb,traffic_remaining_gb,expires_at,activated_at
 into v_total,v_remaining,v_expiry,v_activated
 from public.order_item_deliveries where order_item_id=p_order_item_id for update;
 if not found then
  v_total:=p_traffic_total_gb;
  v_remaining:=coalesce(p_traffic_remaining_gb,p_traffic_total_gb);
  v_activated:=now();
  v_expiry:=case when p_duration_days is not null then now()+make_interval(days=>p_duration_days) else null end;
 else
  v_total:=coalesce(p_traffic_total_gb,v_total);
  v_remaining:=coalesce(p_traffic_remaining_gb,v_remaining,v_total);
  if v_total is not null then v_remaining:=least(coalesce(v_remaining,v_total),v_total); end if;
  v_activated:=coalesce(v_activated,now());
  if p_duration_days is not null then v_expiry:=now()+make_interval(days=>p_duration_days); end if;
 end if;
 insert into public.order_item_deliveries(
  order_item_id,config_format,config_text,file_name,ping_ms,
  traffic_total_gb,traffic_remaining_gb,activated_at,expires_at,updated_at
 ) values(
  p_order_item_id,p_config_format,p_config_text,p_file_name,p_ping_ms,
  v_total,v_remaining,v_activated,v_expiry,now()
 )
 on conflict(order_item_id) do update set
  config_format=excluded.config_format,config_text=excluded.config_text,file_name=excluded.file_name,
  ping_ms=coalesce(excluded.ping_ms,public.order_item_deliveries.ping_ms),
  traffic_total_gb=excluded.traffic_total_gb,traffic_remaining_gb=excluded.traffic_remaining_gb,
  activated_at=excluded.activated_at,expires_at=excluded.expires_at,updated_at=now();
 insert into public.admin_audit_logs(actor_id,action,entity,entity_id,details)
 values((select auth.uid()),'delivery.save','order_item',p_order_item_id::text,
 jsonb_build_object('format',p_config_format,'file_name',p_file_name,'traffic_total_gb',v_total,
 'traffic_remaining_gb',v_remaining,'duration_days',p_duration_days,'ping_ms',p_ping_ms));
end;
$function$;
grant usage on schema private to authenticated;
revoke all on function private.admin_save_order_item_delivery(uuid,text,text,text,numeric,numeric,integer,integer) from public,anon;
grant execute on function private.admin_save_order_item_delivery(uuid,text,text,text,numeric,numeric,integer,integer) to authenticated;

create or replace function public.admin_save_order_item_delivery(
 p_order_item_id uuid,
 p_config_format text,
 p_config_text text,
 p_file_name text default null,
 p_traffic_total_gb numeric default null,
 p_traffic_remaining_gb numeric default null,
 p_duration_days integer default null,
 p_ping_ms integer default null
)
returns void
language sql
security invoker
set search_path = ''
as $function$
 select private.admin_save_order_item_delivery(
  p_order_item_id,p_config_format,p_config_text,p_file_name,
  p_traffic_total_gb,p_traffic_remaining_gb,p_duration_days,p_ping_ms
 );
$function$;
revoke all on function public.admin_save_order_item_delivery(uuid,text,text,text,numeric,numeric,integer,integer) from public,anon;
grant execute on function public.admin_save_order_item_delivery(uuid,text,text,text,numeric,numeric,integer,integer) to authenticated;
