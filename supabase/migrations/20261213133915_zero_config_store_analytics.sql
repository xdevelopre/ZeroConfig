
create table public.store_analytics_events (
  id uuid primary key default gen_random_uuid(),
  event_type text not null check (event_type in ('page_view','product_view','add_to_cart','checkout_started','order_created')),
  page_path text not null,
  product_id uuid references public.products(id) on delete set null,
  visitor_id uuid,
  created_at timestamptz not null default now(),
  constraint store_analytics_path_length check (char_length(page_path) between 1 and 300),
  constraint store_analytics_event_shape check (
    (event_type in ('page_view','checkout_started') and visitor_id is not null and product_id is null)
    or (event_type in ('product_view','add_to_cart') and visitor_id is not null and product_id is not null)
    or (event_type = 'order_created' and visitor_id is null)
  )
);

create index store_analytics_created_at_idx on public.store_analytics_events(created_at desc);
create index store_analytics_type_created_idx on public.store_analytics_events(event_type, created_at desc);
create index store_analytics_product_type_idx on public.store_analytics_events(product_id, event_type, created_at desc);
create index store_analytics_visitor_created_idx on public.store_analytics_events(visitor_id, created_at desc);

alter table public.store_analytics_events enable row level security;

revoke all on public.store_analytics_events from public;
grant insert on public.store_analytics_events to anon, authenticated;
grant select on public.store_analytics_events to authenticated;

drop policy if exists "Public can record limited store analytics" on public.store_analytics_events;
create policy "Public can record limited store analytics"
on public.store_analytics_events
for insert
to anon, authenticated
with check (
  event_type in ('page_view','product_view','add_to_cart','checkout_started')
  and visitor_id is not null
  and char_length(page_path) between 1 and 300
  and (
    (event_type in ('page_view','checkout_started') and product_id is null)
    or (event_type in ('product_view','add_to_cart') and product_id is not null)
  )
);

drop policy if exists "Admins can read store analytics" on public.store_analytics_events;
create policy "Admins can read store analytics"
on public.store_analytics_events
for select
to authenticated
using ((select private.is_admin()));

create or replace function public.record_store_analytics_event(
  p_event_type text,
  p_page_path text,
  p_product_id uuid default null,
  p_visitor_id uuid default null
)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if p_event_type not in ('page_view','product_view','add_to_cart','checkout_started') then
    raise exception 'Unsupported analytics event';
  end if;
  if p_visitor_id is null then
    raise exception 'Visitor identifier is required';
  end if;
  if p_page_path is null or char_length(p_page_path) not between 1 and 300 then
    raise exception 'Invalid page path';
  end if;
  if (p_event_type in ('product_view','add_to_cart')) <> (p_product_id is not null) then
    raise exception 'Invalid product reference';
  end if;

  insert into public.store_analytics_events(event_type,page_path,product_id,visitor_id)
  values (p_event_type,p_page_path,p_product_id,p_visitor_id);
end;
$$;

revoke all on function public.record_store_analytics_event(text,text,uuid,uuid) from public;
grant execute on function public.record_store_analytics_event(text,text,uuid,uuid) to anon, authenticated;

create or replace function public.log_store_order_analytics()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  insert into public.store_analytics_events(event_type,page_path,product_id,visitor_id,created_at)
  values ('order_created','/order-created',null,null,new.created_at);
  return new;
end;
$$;

drop trigger if exists store_orders_analytics_after_insert on public.store_orders;
create trigger store_orders_analytics_after_insert
after insert on public.store_orders
for each row execute function public.log_store_order_analytics();

revoke all on function public.log_store_order_analytics() from public, anon, authenticated;

create or replace function public.get_store_analytics_summary()
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  result jsonb;
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Administrator access required' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'page_views_total', (select count(*) from public.store_analytics_events where event_type='page_view'),
    'page_views_today', (select count(*) from public.store_analytics_events where event_type='page_view' and created_at >= date_trunc('day', now())),
    'visitors_total', (select count(distinct visitor_id) from public.store_analytics_events where event_type='page_view'),
    'visitors_today', (select count(distinct visitor_id) from public.store_analytics_events where event_type='page_view' and created_at >= date_trunc('day', now())),
    'product_views_total', (select count(*) from public.store_analytics_events where event_type='product_view'),
    'cart_additions_total', (select count(*) from public.store_analytics_events where event_type='add_to_cart'),
    'checkout_starts_total', (select count(*) from public.store_analytics_events where event_type='checkout_started'),
    'orders_total', (select count(*) from public.store_orders),
    'orders_today', (select count(*) from public.store_orders where created_at >= date_trunc('day', now())),
    'pending_orders', (select count(*) from public.store_orders where status='pending_review'),
    'paid_orders', (select count(*) from public.store_orders where status='paid'),
    'active_products', (select count(*) from public.products where is_active),
    'all_products', (select count(*) from public.products),
    'paid_revenue', coalesce((
      select jsonb_agg(jsonb_build_object('currency',currency,'minor_units',revenue_minor))
      from (
        select currency, sum(total_minor)::bigint as revenue_minor
        from public.store_orders
        where status='paid'
        group by currency
        order by currency
      ) revenue
    ), '[]'::jsonb),
    'product_popularity', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', ranked.id,
          'title', ranked.title,
          'is_active', ranked.is_active,
          'views', ranked.views,
          'adds_to_cart', ranked.adds_to_cart,
          'ordered_quantity', ranked.ordered_quantity,
          'score', ranked.popularity_score
        )
        order by ranked.popularity_score desc, ranked.title
      )
      from (
        select
          p.id,
          p.title,
          p.is_active,
          coalesce(v.views,0)::bigint as views,
          coalesce(a.adds,0)::bigint as adds_to_cart,
          coalesce(o.ordered_quantity,0)::bigint as ordered_quantity,
          (coalesce(v.views,0) + coalesce(a.adds,0)*3 + coalesce(o.ordered_quantity,0)*5)::bigint as popularity_score
        from public.products p
        left join (
          select product_id,count(*) as views
          from public.store_analytics_events
          where event_type='product_view' and product_id is not null
          group by product_id
        ) v on v.product_id=p.id
        left join (
          select product_id,count(*) as adds
          from public.store_analytics_events
          where event_type='add_to_cart' and product_id is not null
          group by product_id
        ) a on a.product_id=p.id
        left join (
          select product_id,sum(quantity) as ordered_quantity
          from public.store_order_items
          where product_id is not null
          group by product_id
        ) o on o.product_id=p.id
        order by (coalesce(v.views,0) + coalesce(a.adds,0)*3 + coalesce(o.ordered_quantity,0)*5) desc, p.title
        limit 10
      ) ranked
    ), '[]'::jsonb),
    'daily_activity', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'day', to_char(d.day,'YYYY-MM-DD'),
          'views', coalesce(e.views,0),
          'visitors', coalesce(e.visitors,0),
          'orders', coalesce(o.orders,0)
        )
        order by d.day
      )
      from generate_series(current_date - 6, current_date, interval '1 day') as d(day)
      left join lateral (
        select count(*) filter (where event_type='page_view')::bigint as views,
               count(distinct visitor_id) filter (where event_type='page_view')::bigint as visitors
        from public.store_analytics_events
        where created_at >= d.day and created_at < d.day + interval '1 day'
      ) e on true
      left join lateral (
        select count(*)::bigint as orders
        from public.store_orders
        where created_at >= d.day and created_at < d.day + interval '1 day'
      ) o on true
    ), '[]'::jsonb)
  ) into result;

  return result;
end;
$$;

revoke all on function public.get_store_analytics_summary() from public;
grant execute on function public.get_store_analytics_summary() to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname='supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname='supabase_realtime'
         and schemaname='public'
         and tablename='store_analytics_events'
     ) then
    alter publication supabase_realtime add table public.store_analytics_events;
  end if;
end;
$$;

notify pgrst, 'reload schema';
