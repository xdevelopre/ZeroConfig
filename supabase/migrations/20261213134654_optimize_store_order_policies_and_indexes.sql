
create index if not exists store_order_items_order_id_idx
  on public.store_order_items(order_id);
create index if not exists store_order_items_product_id_idx
  on public.store_order_items(product_id);

drop policy if exists config_prices_admin_write on public.custom_config_prices;
create policy config_prices_admin_insert
  on public.custom_config_prices
  for insert to authenticated
  with check ((select private.is_admin()));
create policy config_prices_admin_update
  on public.custom_config_prices
  for update to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));
create policy config_prices_admin_delete
  on public.custom_config_prices
  for delete to authenticated
  using ((select private.is_admin()));

drop policy if exists store_items_admin_read on public.store_order_items;
