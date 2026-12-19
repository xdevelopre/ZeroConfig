-- Seller application identity and contact details.
-- Existing applications remain readable; new submissions must provide all identity fields.
create or replace function private.is_valid_iranian_national_id(p_value text)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_sum integer;
  v_remainder integer;
  v_check integer;
begin
  if p_value !~ '^[0-9]{10}$' or p_value ~ '^([0-9])\\1{9}$' then
    return false;
  end if;
  v_sum :=
    substring(p_value,1,1)::integer * 10 +
    substring(p_value,2,1)::integer * 9 +
    substring(p_value,3,1)::integer * 8 +
    substring(p_value,4,1)::integer * 7 +
    substring(p_value,5,1)::integer * 6 +
    substring(p_value,6,1)::integer * 5 +
    substring(p_value,7,1)::integer * 4 +
    substring(p_value,8,1)::integer * 3 +
    substring(p_value,9,1)::integer * 2;
  v_remainder := mod(v_sum, 11);
  v_check := substring(p_value,10,1)::integer;
  return v_check = case when v_remainder < 2 then v_remainder else 11 - v_remainder end;
end;
$function$;

alter table public.seller_upgrade_requests
  add column if not exists first_name text,
  add column if not exists last_name text,
  add column if not exists phone text,
  add column if not exists national_id text;

alter table public.seller_upgrade_requests
  drop constraint if exists seller_upgrade_first_name_check,
  drop constraint if exists seller_upgrade_last_name_check,
  drop constraint if exists seller_upgrade_phone_check,
  drop constraint if exists seller_upgrade_national_id_check;

alter table public.seller_upgrade_requests
  add constraint seller_upgrade_first_name_check
    check (first_name is null or char_length(btrim(first_name)) between 2 and 80),
  add constraint seller_upgrade_last_name_check
    check (last_name is null or char_length(btrim(last_name)) between 2 and 80),
  add constraint seller_upgrade_phone_check
    check (phone is null or phone ~ '^09[0-9]{9}$'),
  add constraint seller_upgrade_national_id_check
    check (national_id is null or private.is_valid_iranian_national_id(national_id));

create unique index if not exists seller_upgrade_one_pending_per_national_id
  on public.seller_upgrade_requests(national_id)
  where status = 'pending' and national_id is not null;

drop function if exists public.seller_request_upgrade(text,text);

create function public.seller_request_upgrade(
  p_store_name text,
  p_description text,
  p_first_name text,
  p_last_name text,
  p_phone text,
  p_national_id text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if exists (
    select 1 from public.seller_accounts
    where user_id = v_uid and status = 'active'
  ) then
    raise exception 'This account is already an active seller';
  end if;
  if p_store_name is null or char_length(btrim(p_store_name)) not between 2 and 80 then
    raise exception 'Store name must contain 2 to 80 characters';
  end if;
  if p_description is not null and char_length(p_description) > 1200 then
    raise exception 'Description is too long';
  end if;
  if p_first_name is null or char_length(btrim(p_first_name)) not between 2 and 80 then
    raise exception 'First name must contain 2 to 80 characters';
  end if;
  if p_last_name is null or char_length(btrim(p_last_name)) not between 2 and 80 then
    raise exception 'Last name must contain 2 to 80 characters';
  end if;
  if p_phone is null or p_phone !~ '^09[0-9]{9}$' then
    raise exception 'Phone number must be a valid Iranian mobile number';
  end if;
  if p_national_id is null or not private.is_valid_iranian_national_id(p_national_id) then
    raise exception 'National ID is invalid';
  end if;

  insert into public.seller_upgrade_requests(
    user_id, store_name, description, first_name, last_name, phone, national_id, status
  ) values (
    v_uid, btrim(p_store_name), coalesce(btrim(p_description), ''),
    btrim(p_first_name), btrim(p_last_name), p_phone, p_national_id, 'pending'
  )
  returning id into v_id;
  return v_id;
exception
  when unique_violation then
    raise exception 'A pending seller request already exists for this account or national ID';
end;
$function$;

revoke all on function public.seller_request_upgrade(text,text,text,text,text,text) from public, anon;
grant execute on function public.seller_request_upgrade(text,text,text,text,text,text) to authenticated;
