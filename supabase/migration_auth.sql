-- DashLabada Batch 8: real auth (email-or-username login, Google-ready),
-- profile provisioning, order status history, activity logging, order RPCs.
-- Applied via the Supabase Management API with a token held only in the
-- operator's shell environment -- never committed here.

-- ==BATCH8==
alter table public.profiles add column email text;
alter table public.profiles add column avatar_url text;
alter table public.profiles add column auth_provider text;
create unique index profiles_lower_email_idx on public.profiles (lower(email)) where email is not null;
create unique index profiles_lower_username_idx on public.profiles (lower(username));

update public.profiles p set email = u.email
from auth.users u where u.id = p.id and p.email is null;

create or replace function public.sanitize_username(input text) returns text
language sql immutable as $$
  select left(regexp_replace(regexp_replace(lower(coalesce(input, '')), '[^a-z0-9_]', '_', 'g'), '^_+|_+$', '', 'g'), 24)
$$;

-- Auto-create a profiles row for every new auth user (email signup or OAuth).
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(coalesce(new.email, ''));
  v_name text;
  v_username text;
  v_role public.user_role := 'attendant';
  v_avatar text := coalesce(new.raw_user_meta_data ->> 'avatar_url', new.raw_user_meta_data ->> 'picture');
  v_provider text := coalesce(new.raw_app_meta_data ->> 'provider', 'email');
begin
  v_name := coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''),
                     nullif(new.raw_user_meta_data ->> 'name', ''),
                     nullif(split_part(v_email, '@', 1), ''), 'Staff user');
  if coalesce(new.raw_user_meta_data ->> 'role', '') in ('attendant', 'operator') then
    v_role := (new.raw_user_meta_data ->> 'role')::public.user_role;
  end if;
  v_username := public.sanitize_username(coalesce(
    nullif(new.raw_user_meta_data ->> 'preferred_username', ''),
    nullif(new.raw_user_meta_data ->> 'username', ''),
    split_part(v_email, '@', 1)));
  if v_username = '' then v_username := 'user'; end if;
  while exists (select 1 from public.profiles where lower(username) = v_username) loop
    v_username := left(v_username, 18) || '_' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 4);
  end loop;
  insert into public.profiles (id, full_name, username, email, avatar_url, auth_provider, role)
  values (new.id, v_name, v_username, nullif(v_email, ''), v_avatar, v_provider, v_role)
  on conflict (id) do update set
    email = excluded.email,
    avatar_url = coalesce(excluded.avatar_url, public.profiles.avatar_url),
    auth_provider = excluded.auth_provider;
  return new;
end;
$$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Login identifier resolution: accepts a full email OR a staff username.
create or replace function public.login_email_for_identifier(identifier text) returns text
language sql stable security definer set search_path = public as $$
  select case
    when position('@' in identifier) > 0 then lower(trim(identifier))
    else (select email from public.profiles
          where lower(username) = lower(trim(identifier)) and is_active and email is not null
          limit 1)
  end
$$;
revoke all on function public.login_email_for_identifier(text) from public;
grant execute on function public.login_email_for_identifier(text) to anon, authenticated;

create or replace function public.username_available(p_username text) returns boolean
language sql stable security definer set search_path = public as $$
  select not exists (select 1 from public.profiles where lower(username) = lower(trim(p_username)))
$$;
revoke all on function public.username_available(text) from public;
grant execute on function public.username_available(text) to anon, authenticated;

create policy "update own profile" on public.profiles
  for update using (auth.uid() = id) with check (auth.uid() = id);

-- Order status history (powers the timeline) + activity log triggers.
create table public.job_order_status_history (
  id          bigint generated always as identity primary key,
  job_order_id uuid not null references public.job_orders(id) on delete cascade,
  status      public.order_status not null,
  changed_by  uuid references public.profiles(id),
  created_at  timestamptz not null default now()
);
create index job_order_status_history_order_idx on public.job_order_status_history (job_order_id, created_at);
alter table public.job_order_status_history enable row level security;
create policy "owner full" on public.job_order_status_history for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.job_order_status_history for select using (public.current_role_name() in ('attendant', 'operator'));

create or replace function public.log_order_status() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_by uuid := case when exists (select 1 from public.profiles where id = auth.uid()) then auth.uid() else null end;
begin
  insert into public.job_order_status_history (job_order_id, status, changed_by)
  values (new.id, new.status, v_by);
  return new;
end;
$$;
create trigger job_orders_status_history_trg
  after insert or update of status on public.job_orders
  for each row execute function public.log_order_status();
insert into public.job_order_status_history (job_order_id, status, changed_by, created_at)
select id, status, created_by, received_at from public.job_orders;

create or replace function public.log_activity() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_by uuid := case when exists (select 1 from public.profiles where id = auth.uid()) then auth.uid() else null end;
  v_id uuid;
begin
  v_id := coalesce((to_jsonb(new) ->> 'id')::uuid, (to_jsonb(old) ->> 'id')::uuid);
  insert into public.activity_logs (user_id, action, table_name, record_id, details)
  values (v_by, lower(tg_op) || '_' || tg_table_name, tg_table_name, v_id,
          to_jsonb(coalesce(new, old)));
  return coalesce(new, old);
end;
$$;
create trigger customers_activity_trg after insert or update on public.customers
  for each row execute function public.log_activity();
create trigger job_orders_activity_trg after insert or update on public.job_orders
  for each row execute function public.log_activity();
create trigger payments_activity_trg after insert on public.payments
  for each row execute function public.log_activity();
create trigger stock_movements_activity_trg after insert on public.stock_movements
  for each row execute function public.log_activity();

create policy "authenticated insert own activity" on public.activity_logs
  for insert with check (auth.uid() = user_id);

-- Atomic order creation + guarded release.
create sequence public.job_order_no_seq start 1053;

create or replace function public.create_job_order(
  p_customer_id uuid, p_service_id uuid, p_quantity numeric,
  p_unit_price numeric, p_scent text, p_priority public.order_priority)
returns public.job_orders
language plpgsql security invoker as $$
declare v_order public.job_orders;
begin
  if p_quantity is null or p_quantity <= 0 then raise exception 'Quantity must be more than 0'; end if;
  insert into public.job_orders (order_no, customer_id, weight_kg, scent, priority, status, total_amount, received_at, created_by)
  values ('JO-' || lpad(nextval('public.job_order_no_seq')::text, 4, '0'),
          p_customer_id, p_quantity, p_scent, coalesce(p_priority, 'regular'),
          'received', 0, now(), auth.uid())
  returning * into v_order;
  insert into public.job_order_items (job_order_id, service_id, quantity, unit_price)
  values (v_order.id, p_service_id, p_quantity, p_unit_price);
  select * into v_order from public.job_orders where id = v_order.id;
  return v_order;
end;
$$;
revoke all on function public.create_job_order(uuid, uuid, numeric, numeric, text, public.order_priority) from public;
grant execute on function public.create_job_order(uuid, uuid, numeric, numeric, text, public.order_priority) to authenticated;

create or replace function public.release_job_order(p_order_id uuid, p_released_to text)
returns public.job_orders
language plpgsql security invoker as $$
declare v_order public.job_orders; v_paid numeric;
begin
  select * into v_order from public.job_orders where id = p_order_id for update;
  if not found then raise exception 'Order not found'; end if;
  if v_order.status <> 'ready' then raise exception 'Order is not ready for pickup'; end if;
  select coalesce(sum(amount_paid), 0) into v_paid from public.payments where job_order_id = p_order_id;
  if v_paid < v_order.total_amount then raise exception 'Order still has an outstanding balance'; end if;
  update public.job_orders
  set status = 'released', released_at = now(), released_to = p_released_to, updated_at = now()
  where id = p_order_id returning * into v_order;
  return v_order;
end;
$$;
revoke all on function public.release_job_order(uuid, text) from public;
grant execute on function public.release_job_order(uuid, text) to authenticated;

-- Attendants may record stock usage; stock-in stays operator/owner.
drop policy if exists "operator insert" on public.stock_movements;
create policy "operator insert" on public.stock_movements
  for insert with check (public.current_role_name() = 'operator');
create policy "attendant usage insert" on public.stock_movements
  for insert with check (public.current_role_name() = 'attendant' and move_type = 'usage');

insert into public.app_settings (key, value) values
  ('shop_name', '"GET Clean Laundry Lounge"'),
  ('shop_hours', '{"open": 7, "close": 19}'),
  ('timezone', '"Asia/Manila"')
on conflict (key) do nothing;

-- Customer codes (C-0001, C-0002, ...) generated by the database.
create sequence if not exists public.customer_code_seq start 1;
alter table public.customers alter column customer_code
  set default 'C-' || lpad(nextval('public.customer_code_seq')::text, 4, '0');

-- Fix found in live testing: the stock trigger must run as definer, otherwise
-- RLS silently blocks its UPDATE of inventory_items for non-owner roles.
alter function public.stock_movements_apply() security definer set search_path = public;
