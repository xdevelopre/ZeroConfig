-- ZERO Config: simple duration + traffic custom builder.
-- Keeps existing orders and historical pricing tables intact.
create table if not exists public.custom_builder_settings (
 id boolean primary key default true check (id = true),
 base_price_minor bigint not null default 0 check (base_price_minor >= 0),
 per_gb_minor bigint not null default 0 check (per_gb_minor >= 0),
 per_day_minor bigint not null default 0 check (per_day_minor >= 0),
 min_traffic_gb numeric(8,2) not null default 1 check (min_traffic_gb > 0),
 max_traffic_gb numeric(8,2) not null default 200 check (max_traffic_gb >= min_traffic_gb),
 min_duration_days integer not null default 1 check (min_duration_days > 0),
 max_duration_days integer not null default 365 check (max_duration_days >= min_duration_days),
 currency text not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
 is_active boolean not null default false,
 updated_at timestamptz not null default now()
);
insert into public.custom_builder_settings(id) values(true) on conflict(id) do nothing;
alter table public.custom_builder_settings enable row level security;
drop policy if exists "Public can read active custom builder settings" on public.custom_builder_settings;
create policy "Public can read active custom builder settings" on public.custom_builder_settings
 for select to anon,authenticated using (is_active or (select private.is_admin()));
drop policy if exists "Admins manage custom builder settings" on public.custom_builder_settings;
create policy "Admins manage custom builder settings" on public.custom_builder_settings
 for all to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
grant select on public.custom_builder_settings to anon,authenticated;
grant insert,update,delete on public.custom_builder_settings to authenticated;

create or replace function public.calculate_custom_config_price(p_config jsonb)
returns table(price_minor bigint,currency text)
language plpgsql stable set search_path=''
as $$
declare s public.custom_builder_settings%rowtype; d integer; g numeric;
begin
 d:=(p_config->>'duration_days')::integer;
 g:=(p_config->>'traffic_gb')::numeric;
 select * into s from public.custom_builder_settings
 where id=true and is_active and d between min_duration_days and max_duration_days
 and g between min_traffic_gb and max_traffic_gb;
 if not found then return; end if;
 return query select
 (s.base_price_minor + round(g*s.per_gb_minor) + d::bigint*s.per_day_minor)::bigint,
 s.currency;
end;
$$;
revoke all on function public.calculate_custom_config_price(jsonb) from public;
grant execute on function public.calculate_custom_config_price(jsonb) to anon,authenticated;
