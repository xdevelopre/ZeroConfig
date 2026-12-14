create index if not exists admin_audit_logs_actor_id_idx on public.admin_audit_logs(actor_id);
create index if not exists orders_service_id_idx on public.orders(service_id);
create index if not exists product_reviews_user_id_idx on public.product_reviews(user_id);
