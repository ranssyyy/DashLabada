-- DashLabada / GET Clean Laundry Lounge -- Supabase schema (Part 3 of the plan)
-- Run order: enums -> tables -> views -> RLS/policies -> seed.
-- Applied via the Supabase Management API using a personal access token held
-- only in the operator's shell environment -- never committed here.

-- ==BATCH1==
create type public.user_role as enum ('owner', 'attendant', 'operator');
create type public.order_status as enum ('received', 'washing', 'drying', 'folding', 'ready', 'released', 'cancelled');
create type public.order_priority as enum ('regular', 'rush');
create type public.pay_method as enum ('cash', 'ewallet');
create type public.pay_status as enum ('unpaid', 'partial', 'paid', 'refunded');
create type public.move_type as enum ('stock_in', 'usage', 'adjustment', 'waste');
create type public.po_status as enum ('draft', 'approved', 'sent', 'received', 'cancelled');
create type public.complaint_status as enum ('open', 'in_progress', 'resolved');

-- ==BATCH2==
create table public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  full_name   text not null,
  username    text unique not null,
  role        public.user_role not null default 'attendant',
  is_active   boolean not null default true,
  created_at  timestamptz not null default now()
);

create table public.customers (
  id               uuid primary key default gen_random_uuid(),
  customer_code    text unique not null,
  full_name        text not null,
  phone            text,
  scent_preference text,
  consent_contact  boolean not null default false,
  consent_at       timestamptz,
  tier             text not null default 'new',
  notes            text,
  created_by       uuid references public.profiles(id),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create index customers_full_name_idx on public.customers (full_name);
create index customers_phone_idx on public.customers (phone);

create table public.services (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  unit        text not null default 'kg',
  unit_price  numeric(10,2) not null check (unit_price >= 0),
  is_active   boolean not null default true
);

create table public.job_orders (
  id              uuid primary key default gen_random_uuid(),
  order_no        text unique not null,
  customer_id     uuid not null references public.customers(id),
  weight_kg       numeric(6,2) not null check (weight_kg > 0),
  scent           text,
  priority        public.order_priority not null default 'regular',
  status          public.order_status not null default 'received',
  total_amount    numeric(10,2) not null default 0,
  received_at     timestamptz not null default now(),
  ready_at        timestamptz,
  released_at     timestamptz,
  released_to     text,
  remarks         text,
  created_by      uuid references public.profiles(id),
  updated_at      timestamptz not null default now()
);
create index job_orders_status_idx on public.job_orders (status);
create index job_orders_customer_idx on public.job_orders (customer_id);
create index job_orders_received_idx on public.job_orders (received_at);

-- ==BATCH3==
create table public.job_order_items (
  id            uuid primary key default gen_random_uuid(),
  job_order_id  uuid not null references public.job_orders(id) on delete cascade,
  service_id    uuid not null references public.services(id),
  quantity      numeric(8,2) not null check (quantity > 0),
  unit_price    numeric(10,2) not null,
  line_total    numeric(10,2) generated always as (quantity * unit_price) stored
);

create table public.payments (
  id            uuid primary key default gen_random_uuid(),
  job_order_id  uuid not null references public.job_orders(id),
  method        public.pay_method not null,
  amount_paid   numeric(10,2) not null check (amount_paid > 0),
  amount_tendered numeric(10,2),
  change_given  numeric(10,2),
  reference_no  text,
  paid_at       timestamptz not null default now(),
  received_by   uuid references public.profiles(id)
);
create index payments_order_idx on public.payments (job_order_id);
create index payments_paid_idx on public.payments (paid_at);

create table public.complaints (
  id            uuid primary key default gen_random_uuid(),
  job_order_id  uuid references public.job_orders(id),
  customer_id   uuid references public.customers(id),
  description   text not null,
  status        public.complaint_status not null default 'open',
  assigned_to   uuid references public.profiles(id),
  resolution    text,
  created_at    timestamptz not null default now(),
  resolved_at   timestamptz
);

create table public.inventory_items (
  id             uuid primary key default gen_random_uuid(),
  name           text not null,
  unit           text not null,
  on_hand        numeric(10,2) not null default 0,
  daily_use      numeric(10,2) not null default 0,
  lead_time_days numeric(5,1) not null default 2,
  safety_stock   numeric(10,2) not null default 0,
  reorder_point  numeric(10,2) generated always as (daily_use * lead_time_days + safety_stock) stored,
  preferred_supplier_id uuid,
  is_active      boolean not null default true,
  updated_at     timestamptz not null default now()
);

create table public.suppliers (
  id            uuid primary key default gen_random_uuid(),
  name          text not null,
  supplies      text,
  contact_no    text,
  lead_time_days numeric(5,1),
  is_active     boolean not null default true
);
alter table public.inventory_items
  add constraint fk_pref_supplier foreign key (preferred_supplier_id) references public.suppliers(id);

-- ==BATCH4==
create table public.stock_movements (
  id            uuid primary key default gen_random_uuid(),
  item_id       uuid not null references public.inventory_items(id),
  move_type     public.move_type not null,
  quantity      numeric(10,2) not null,
  job_order_id  uuid references public.job_orders(id),
  note          text,
  moved_at      timestamptz not null default now(),
  moved_by      uuid references public.profiles(id)
);
create index stock_movements_item_time_idx on public.stock_movements (item_id, moved_at);

create table public.purchase_orders (
  id            uuid primary key default gen_random_uuid(),
  po_no         text unique not null,
  supplier_id   uuid not null references public.suppliers(id),
  status        public.po_status not null default 'draft',
  total_amount  numeric(10,2) not null default 0,
  suggested_by_system boolean not null default false,
  approved_by   uuid references public.profiles(id),
  created_at    timestamptz not null default now(),
  received_at   timestamptz
);

create table public.purchase_order_items (
  id          uuid primary key default gen_random_uuid(),
  po_id       uuid not null references public.purchase_orders(id) on delete cascade,
  item_id     uuid not null references public.inventory_items(id),
  quantity    numeric(10,2) not null check (quantity > 0),
  unit_cost   numeric(10,2) not null default 0
);

create table public.forecasts (
  id              uuid primary key default gen_random_uuid(),
  forecast_date   date not null,
  expected_orders integer not null,
  expected_kg     numeric(8,2),
  method          text not null default 'weekday_average_4w',
  generated_at    timestamptz not null default now(),
  unique (forecast_date, method)
);

create table public.activity_logs (
  id          bigint generated always as identity primary key,
  user_id     uuid references public.profiles(id),
  action      text not null,
  table_name  text,
  record_id   uuid,
  details     jsonb,
  created_at  timestamptz not null default now()
);
create index activity_logs_created_idx on public.activity_logs (created_at);

create table public.app_settings (
  key         text primary key,
  value       jsonb not null,
  updated_by  uuid references public.profiles(id),
  updated_at  timestamptz not null default now()
);

create table public.backup_logs (
  id          uuid primary key default gen_random_uuid(),
  backed_up_at timestamptz not null default now(),
  status      text not null,
  size_mb     numeric(8,2),
  note        text
);

-- ==BATCH5==
-- Business-rule triggers (Part 3.5 rules 1 and 3)
create or replace function public.recompute_order_total(p_order uuid)
returns void language sql as $$
  update public.job_orders o
  set total_amount = coalesce((select sum(line_total) from public.job_order_items where job_order_id = p_order), 0),
      updated_at = now()
  where o.id = p_order;
$$;

create or replace function public.job_order_items_touch()
returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' then perform public.recompute_order_total(old.job_order_id); return old; end if;
  perform public.recompute_order_total(new.job_order_id); return new;
end;
$$;
create trigger job_order_items_touch_trg
  after insert or update or delete on public.job_order_items
  for each row execute function public.job_order_items_touch();

create or replace function public.stock_movements_apply()
-- SECURITY DEFINER: attendants/operators have no direct UPDATE policy on
-- inventory_items (by design); the trigger must still maintain on_hand.
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.inventory_items
  set on_hand = on_hand + new.quantity, updated_at = now()
  where id = new.item_id;
  return new;
end;
$$;
create trigger stock_movements_apply_trg
  after insert on public.stock_movements
  for each row execute function public.stock_movements_apply();

-- Views (Part 3.4). security_invoker so caller's RLS policies apply.
create view public.v_dashboard_today with (security_invoker = true) as
select
  (select count(*) from public.job_orders where received_at::date = current_date)                     as orders_today,
  (select coalesce(sum(amount_paid),0) from public.payments where paid_at::date = current_date)       as sales_today,
  (select count(*) from public.job_orders where status = 'ready')                                     as ready_count,
  (select count(*) from public.job_orders where status = 'ready'
        and ready_at < now() - interval '2 days')                                                     as ready_overdue_count;

create view public.v_sales_by_day with (security_invoker = true) as
select paid_at::date as day, sum(amount_paid) as sales
from public.payments
where paid_at >= current_date - 6
group by 1 order by 1;

create view public.v_inventory_status with (security_invoker = true) as
select id, name, unit, on_hand, reorder_point,
  case
    when on_hand <= reorder_point * 0.5 then 'critical'
    when on_hand <= reorder_point       then 'low'
    else 'ok'
  end as status
from public.inventory_items
where is_active;

create view public.v_order_balance with (security_invoker = true) as
select o.id, o.order_no, o.total_amount,
       coalesce(sum(p.amount_paid),0) as paid,
       o.total_amount - coalesce(sum(p.amount_paid),0) as balance
from public.job_orders o left join public.payments p on p.job_order_id = o.id
group by o.id;

-- ==BATCH6==
-- Row Level Security (Part 3.6). Enable BEFORE any real data is entered.
create or replace function public.current_role_name() returns public.user_role
language sql stable security definer set search_path = public as
$$ select role from public.profiles where id = auth.uid() and is_active $$;

alter table public.profiles enable row level security;
alter table public.customers enable row level security;
alter table public.services enable row level security;
alter table public.job_orders enable row level security;
alter table public.job_order_items enable row level security;
alter table public.payments enable row level security;
alter table public.complaints enable row level security;
alter table public.inventory_items enable row level security;
alter table public.stock_movements enable row level security;
alter table public.suppliers enable row level security;
alter table public.purchase_orders enable row level security;
alter table public.purchase_order_items enable row level security;
alter table public.forecasts enable row level security;
alter table public.activity_logs enable row level security;
alter table public.app_settings enable row level security;
alter table public.backup_logs enable row level security;

create policy "owner full" on public.profiles for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "read own profile" on public.profiles for select using (auth.uid() = id);
create policy "insert own profile" on public.profiles for insert with check (auth.uid() = id);

create policy "owner full" on public.app_settings for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "owner full" on public.backup_logs for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "owner full" on public.activity_logs for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');

create policy "owner full" on public.customers for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.customers for select using (public.current_role_name() in ('attendant','operator'));
create policy "attendant insert" on public.customers for insert with check (public.current_role_name() = 'attendant');
create policy "attendant update" on public.customers for update using (public.current_role_name() = 'attendant') with check (public.current_role_name() = 'attendant');

create policy "owner full" on public.services for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.services for select using (public.current_role_name() in ('attendant','operator'));

create policy "owner full" on public.job_orders for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.job_orders for select using (public.current_role_name() in ('attendant','operator'));
create policy "attendant insert" on public.job_orders for insert with check (public.current_role_name() = 'attendant');
create policy "attendant update" on public.job_orders for update using (public.current_role_name() = 'attendant') with check (public.current_role_name() = 'attendant');
create policy "operator update" on public.job_orders for update using (public.current_role_name() = 'operator') with check (public.current_role_name() = 'operator');

create policy "owner full" on public.job_order_items for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.job_order_items for select using (public.current_role_name() in ('attendant','operator'));
create policy "attendant insert" on public.job_order_items for insert with check (public.current_role_name() = 'attendant');
create policy "attendant update" on public.job_order_items for update using (public.current_role_name() = 'attendant') with check (public.current_role_name() = 'attendant');
create policy "operator update" on public.job_order_items for update using (public.current_role_name() = 'operator') with check (public.current_role_name() = 'operator');

create policy "owner full" on public.payments for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "attendant read" on public.payments for select using (public.current_role_name() = 'attendant');
create policy "attendant insert" on public.payments for insert with check (public.current_role_name() = 'attendant');

create policy "owner full" on public.complaints for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.complaints for select using (public.current_role_name() in ('attendant','operator'));
create policy "attendant insert" on public.complaints for insert with check (public.current_role_name() = 'attendant');
create policy "attendant update" on public.complaints for update using (public.current_role_name() = 'attendant') with check (public.current_role_name() = 'attendant');

create policy "owner full" on public.inventory_items for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.inventory_items for select using (public.current_role_name() in ('attendant','operator'));

create policy "owner full" on public.stock_movements for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.stock_movements for select using (public.current_role_name() in ('attendant','operator'));
create policy "operator insert" on public.stock_movements for insert with check (public.current_role_name() = 'operator');

create policy "owner full" on public.suppliers for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "operator read" on public.suppliers for select using (public.current_role_name() = 'operator');

create policy "owner full" on public.purchase_orders for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "operator read" on public.purchase_orders for select using (public.current_role_name() = 'operator');

create policy "owner full" on public.purchase_order_items for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "operator read" on public.purchase_order_items for select using (public.current_role_name() = 'operator');

create policy "owner full" on public.forecasts for all using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
create policy "staff read" on public.forecasts for select using (public.current_role_name() in ('attendant','operator'));

-- ==BATCH7==
-- Seed data (Part 3.7) -- placeholder prices, confirm with the owner.
insert into public.services (name, unit, unit_price) values
  ('Wash, dry and fold', 'kg', 45.00),
  ('Wash only',          'kg', 30.00),
  ('Dry only',           'kg', 25.00);

insert into public.inventory_items (name, unit, on_hand, daily_use, lead_time_days, safety_stock) values
  ('Liquid detergent', 'L',   22,  1.5, 2, 3),
  ('Fabric softener',  'L',   6.5, 0.8, 3, 2),
  ('Bleach',           'L',   3,   0.4, 3, 1),
  ('Plastic bags',     'pcs', 420, 25,  5, 100),
  ('Laundry tags',     'pcs', 150, 40,  5, 100);

-- ==BATCH8== (real auth + live-data support)
-- Full SQL lives in supabase/migration_auth.sql (kept as the single source for
-- this batch): profiles.email/avatar_url/auth_provider, handle_new_user
-- provisioning trigger, login_email_for_identifier + username_available RPCs,
-- job_order_status_history + activity triggers, create_job_order /
-- release_job_order RPCs, attendant stock-usage policy, app_settings seed.
