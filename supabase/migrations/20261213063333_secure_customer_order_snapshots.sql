create or replace function private.prepare_zero_config_order()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare svc public.services%rowtype;
begin
  if new.service_id is null then raise exception 'A service must be selected'; end if;
  select * into svc from public.services where id = new.service_id and status = 'active';
  if not found then raise exception 'The selected service is unavailable'; end if;
  new.service_title := svc.title;
  new.amount_irr := coalesce(svc.price_irr, 0);
  new.status := 'pending';
  new.user_id := auth.uid();
  return new;
end;
$$;
revoke all on function private.prepare_zero_config_order() from public, anon, authenticated;
create trigger prepare_zero_config_order before insert on public.orders for each row execute function private.prepare_zero_config_order();
