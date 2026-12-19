-- Digi Zero marketplace messaging: buyer/seller conversations with participant-only RLS and Realtime.
create table if not exists public.store_conversations (
  id uuid primary key default gen_random_uuid(),
  buyer_id uuid not null references auth.users(id) on delete cascade,
  seller_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  subject text not null default '',
  created_at timestamptz not null default now(),
  last_message_at timestamptz not null default now(),
  constraint store_conversations_distinct_participants check (buyer_id <> seller_id),
  constraint store_conversations_subject_length check (char_length(subject) <= 180)
);
create unique index if not exists store_conversations_buyer_seller_product_unique
  on public.store_conversations (buyer_id, seller_id, product_id)
  where product_id is not null;
create unique index if not exists store_conversations_buyer_seller_no_product_unique
  on public.store_conversations (buyer_id, seller_id)
  where product_id is null;
create index if not exists store_conversations_buyer_last_message_idx
  on public.store_conversations (buyer_id, last_message_at desc);
create index if not exists store_conversations_seller_last_message_idx
  on public.store_conversations (seller_id, last_message_at desc);
create table if not exists public.store_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.store_conversations(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  body text not null,
  created_at timestamptz not null default now(),
  constraint store_messages_body_length check (char_length(btrim(body)) between 1 and 3000)
);
create index if not exists store_messages_conversation_created_idx
  on public.store_messages (conversation_id, created_at asc);
alter table public.store_conversations enable row level security;
alter table public.store_messages enable row level security;
drop policy if exists "store_conversations_participants_read" on public.store_conversations;
create policy "store_conversations_participants_read"
  on public.store_conversations for select to authenticated
  using ((select auth.uid()) = buyer_id or (select auth.uid()) = seller_id);
drop policy if exists "store_conversations_buyer_create_for_product_seller" on public.store_conversations;
create policy "store_conversations_buyer_create_for_product_seller"
  on public.store_conversations for insert to authenticated
  with check (
    buyer_id = (select auth.uid())
    and buyer_id <> seller_id
    and product_id is not null
    and exists (
      select 1 from public.products p
      where p.id = product_id and p.seller_id = seller_id and p.is_active = true
    )
  );
drop policy if exists "store_messages_participants_read" on public.store_messages;
create policy "store_messages_participants_read"
  on public.store_messages for select to authenticated
  using (
    exists (
      select 1 from public.store_conversations c
      where c.id = conversation_id
        and ((select auth.uid()) = c.buyer_id or (select auth.uid()) = c.seller_id)
    )
  );
drop policy if exists "store_messages_participants_send" on public.store_messages;
create policy "store_messages_participants_send"
  on public.store_messages for insert to authenticated
  with check (
    sender_id = (select auth.uid())
    and exists (
      select 1 from public.store_conversations c
      where c.id = conversation_id
        and ((select auth.uid()) = c.buyer_id or (select auth.uid()) = c.seller_id)
    )
  );
create or replace function private.bump_store_conversation_last_message()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  update public.store_conversations
  set last_message_at = greatest(last_message_at, new.created_at)
  where id = new.conversation_id;
  return new;
end;
$function$;
revoke all on function private.bump_store_conversation_last_message() from public, anon, authenticated;
drop trigger if exists store_messages_bump_conversation on public.store_messages;
create trigger store_messages_bump_conversation
  after insert on public.store_messages
  for each row execute function private.bump_store_conversation_last_message();
grant select, insert on public.store_conversations to authenticated;
grant select, insert on public.store_messages to authenticated;
do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'store_conversations') then
      alter publication supabase_realtime add table public.store_conversations;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'store_messages') then
      alter publication supabase_realtime add table public.store_messages;
    end if;
  end if;
end
$publication$;
