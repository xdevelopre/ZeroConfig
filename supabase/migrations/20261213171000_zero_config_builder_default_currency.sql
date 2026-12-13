-- Use Iranian Rial as the initial display currency for the Persian storefront.
-- The builder stays inactive until an administrator enters real prices and enables it.
alter table public.custom_builder_settings alter column currency set default 'IRR';
update public.custom_builder_settings
set currency='IRR',updated_at=now()
where id=true and is_active=false
  and base_price_minor=0 and per_gb_minor=0 and per_day_minor=0;
