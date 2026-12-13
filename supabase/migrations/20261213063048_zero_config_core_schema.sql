create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create table if not exists private.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
revoke all on private.admin_users from public, anon, authenticated;

create or replace function private.is_admin()
returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from private.admin_users a where a.user_id = (select auth.uid())); $$;
revoke all on function private.is_admin() from public, anon;
grant execute on function private.is_admin() to authenticated;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.profiles enable row level security;
revoke all on public.profiles from anon;
grant select, insert, update on public.profiles to authenticated;
create policy "profile_select_own_or_admin" on public.profiles for select to authenticated using ((select auth.uid()) = id or (select private.is_admin()));
create policy "profile_insert_own" on public.profiles for insert to authenticated with check ((select auth.uid()) = id);
create policy "profile_update_own" on public.profiles for update to authenticated using ((select auth.uid()) = id) with check ((select auth.uid()) = id);

create table if not exists public.services (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  title text not null,
  description text not null default '',
  protocol text not null check (protocol in ('VLESS','VMess','Trojan','Other')),
  price_irr bigint check (price_irr is null or price_irr >= 0),
  duration_days integer check (duration_days is null or duration_days > 0),
  traffic_gb numeric(10,2) check (traffic_gb is null or traffic_gb > 0),
  status text not null default 'draft' check (status in ('draft','active','sold_out','archived')),
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists services_public_listing_idx on public.services(status, sort_order, created_at desc);
alter table public.services enable row level security;
grant select on public.services to anon, authenticated;
grant insert, update, delete on public.services to authenticated;
create policy "services_public_active_read" on public.services for select to anon, authenticated using (status = 'active' or (select private.is_admin()));
create policy "services_admin_insert" on public.services for insert to authenticated with check ((select private.is_admin()));
create policy "services_admin_update" on public.services for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "services_admin_delete" on public.services for delete to authenticated using ((select private.is_admin()));

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  service_id uuid references public.services(id) on delete set null,
  service_title text not null,
  amount_irr bigint not null check (amount_irr >= 0),
  contact text not null,
  customer_note text not null default '',
  status text not null default 'pending' check (status in ('pending','paid','cancelled','fulfilled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists orders_user_created_idx on public.orders(user_id, created_at desc);
create index if not exists orders_status_created_idx on public.orders(status, created_at desc);
alter table public.orders enable row level security;
grant select, insert, update on public.orders to authenticated;
create policy "orders_customer_read_own_or_admin" on public.orders for select to authenticated using ((select auth.uid()) = user_id or (select private.is_admin()));
create policy "orders_customer_create_pending" on public.orders for insert to authenticated with check ((select auth.uid()) = user_id and status = 'pending');
create policy "orders_admin_update" on public.orders for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));

create table if not exists public.admin_audit_logs (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id) on delete set null,
  action text not null,
  entity text not null,
  entity_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists admin_audit_created_idx on public.admin_audit_logs(created_at desc);
alter table public.admin_audit_logs enable row level security;
grant select, insert on public.admin_audit_logs to authenticated;
create policy "audit_admin_read" on public.admin_audit_logs for select to authenticated using ((select private.is_admin()));
create policy "audit_admin_insert" on public.admin_audit_logs for insert to authenticated with check ((select private.is_admin()) and actor_id = (select auth.uid()));

create or replace function private.set_updated_at()
returns trigger language plpgsql set search_path = ''
as $$ begin new.updated_at = now(); return new; end; $$;
create trigger profiles_set_updated_at before update on public.profiles for each row execute function private.set_updated_at();
create trigger services_set_updated_at before update on public.services for each row execute function private.set_updated_at();
create trigger orders_set_updated_at before update on public.orders for each row execute function private.set_updated_at();

create or replace function private.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles(id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', ''))
  on conflict (id) do nothing;
  return new;
end;
$$;
revoke all on function private.handle_new_user() from public, anon, authenticated;
create trigger on_auth_user_created_zero_config after insert on auth.users for each row execute function private.handle_new_user();
grant usage on schema public to anon, authenticated;
