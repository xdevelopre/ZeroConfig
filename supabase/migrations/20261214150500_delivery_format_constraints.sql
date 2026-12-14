alter table public.order_item_deliveries drop constraint if exists delivery_file_name_consistency;
alter table public.order_item_deliveries drop constraint if exists order_item_deliveries_config_format_check;
alter table public.order_item_deliveries add constraint order_item_deliveries_config_format_check check (config_format is null or config_format in ('uri','json'));
alter table public.order_item_deliveries add constraint delivery_source_file_name_check check (file_name is null or (length(trim(file_name)) between 1 and 180));
notify pgrst,'reload schema';