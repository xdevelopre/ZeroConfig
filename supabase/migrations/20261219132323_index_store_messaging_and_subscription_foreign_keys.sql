-- Add covering indexes for foreign keys used by subscription and store messaging flows.
create index if not exists order_item_subscriptions_source_product_config_id_idx
  on public.order_item_subscriptions(source_product_config_id);

create index if not exists store_conversations_product_id_idx
  on public.store_conversations(product_id);

create index if not exists store_messages_sender_id_idx
  on public.store_messages(sender_id);
