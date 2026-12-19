-- Prevent buyers from opening conversations that impersonate a different seller.
-- The old policy resolved the unqualified seller_id to products.seller_id on both sides.
drop policy if exists "store_conversations_buyer_create_for_product_seller"
  on public.store_conversations;

create policy "store_conversations_buyer_create_for_product_seller"
  on public.store_conversations
  for insert
  to authenticated
  with check (
    buyer_id = (select auth.uid())
    and buyer_id <> store_conversations.seller_id
    and store_conversations.product_id is not null
    and exists (
      select 1
      from public.products as p
      where p.id = store_conversations.product_id
        and p.seller_id = store_conversations.seller_id
        and p.is_active = true
    )
  );
