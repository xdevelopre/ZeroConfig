-- Adds hierarchical product categories without changing existing category or product IDs.
alter table public.product_categories
  add column if not exists parent_id uuid
  references public.product_categories(id) on delete restrict;
create index if not exists product_categories_parent_sort_idx
  on public.product_categories(parent_id, sort_order, name);
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'product_categories_parent_not_self'
      and conrelid = 'public.product_categories'::regclass
  ) then
    alter table public.product_categories
      add constraint product_categories_parent_not_self
      check (parent_id is null or parent_id <> id);
  end if;
end $$;
