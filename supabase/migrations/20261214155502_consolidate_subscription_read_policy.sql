
drop policy if exists order_item_subscriptions_admin_all on public.order_item_subscriptions;
drop policy if exists order_item_subscriptions_owner_read on public.order_item_subscriptions;

create policy order_item_subscriptions_read
  on public.order_item_subscriptions for select to authenticated
  using (
    (select private.is_admin())
    or exists (
      select 1
      from public.store_order_items i
      join public.store_orders o on o.id=i.order_id
      where i.id=order_item_subscriptions.order_item_id
        and o.user_id=(select auth.uid())
        and o.status in ('paid','fulfilled')
    )
  );

create policy order_item_subscriptions_admin_insert
  on public.order_item_subscriptions for insert to authenticated
  with check ((select private.is_admin()));
create policy order_item_subscriptions_admin_update
  on public.order_item_subscriptions for update to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));
create policy order_item_subscriptions_admin_delete
  on public.order_item_subscriptions for delete to authenticated
  using ((select private.is_admin()));

notify pgrst,'reload schema';
