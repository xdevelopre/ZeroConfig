
create or replace function private.admin_replace_product_configurations(p_product_id uuid,p_configurations jsonb)
returns integer
language plpgsql
security definer
set search_path=''
as $$
declare
  v_row jsonb; v_count integer:=0; v_format text; v_text text; v_file text;
  v_ping integer; v_order integer;
begin
  if not coalesce(private.is_admin(),false) then raise exception 'Administrator access required' using errcode='42501'; end if;
  if p_product_id is null or not exists(select 1 from public.products where id=p_product_id) then raise exception 'Product not found'; end if;
  if p_configurations is null or jsonb_typeof(p_configurations)<>'array' then raise exception 'Configuration list must be an array'; end if;
  if jsonb_array_length(p_configurations)>20 then raise exception 'Maximum 20 subscriptions per product'; end if;
  for v_row in select value from jsonb_array_elements(p_configurations) loop
    v_format:=coalesce(v_row->>'config_format',''); v_text:=coalesce(v_row->>'config_text','');
    v_ping:=nullif(v_row->>'ping_ms','')::integer;
    if v_format not in ('uri','json','mtproto','text','other','link') then raise exception 'Unsupported product configuration format'; end if;
    if length(trim(v_text)) not between 1 and 131072 then raise exception 'Configuration text must contain 1 to 131072 characters'; end if;
    if v_ping is not null and v_ping not between 1 and 5000 then raise exception 'Ping must be between 1 and 5000 ms'; end if;
    if v_format='json' then perform v_text::jsonb; end if;
    if v_format='uri' and v_text !~* '^(vless|vmess|trojan|ss|https?|socks5?)://' then raise exception 'Invalid URI format'; end if;
    if v_format='link' and v_text !~* '^https?://' then raise exception 'Link must use HTTPS or HTTP'; end if;
  end loop;
  delete from public.product_configurations where product_id=p_product_id;
  for v_row in select value from jsonb_array_elements(p_configurations) with ordinality as x(value,ord) order by ord loop
    v_format:=v_row->>'config_format'; v_text:=v_row->>'config_text';
    v_file:=nullif(trim(v_row->>'file_name'),''); v_ping:=nullif(v_row->>'ping_ms','')::integer;
    v_order:=coalesce(nullif(v_row->>'sort_order','')::integer,(v_count+1)*10);
    insert into public.product_configurations(product_id,config_format,config_text,file_name,ping_ms,sort_order,is_active,updated_at)
    values(p_product_id,v_format,v_text,v_file,v_ping,v_order,true,now());
    v_count:=v_count+1;
  end loop;
  insert into public.admin_audit_logs(actor_id,action,entity,entity_id,details)
  values((select auth.uid()),'product.configurations_replace','product',p_product_id::text,jsonb_build_object('count',v_count));
  return v_count;
end;
$$;
notify pgrst,'reload schema';
