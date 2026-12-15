-- DashLabada paper-alignment migration (MIS056 Ch.3-4)
-- Applied after schema.sql + migration_auth.sql + migration_hardening.sql.
-- Run order matters: the enum addition (ALIGN1) must commit before the new
-- value is used anywhere (ALIGN2), so apply ALIGN1 in its own call first.

-- ==ALIGN1==
alter type public.order_status add value if not exists 'waiting_to_fold';

-- ==ALIGN2==
-- Paper 3.2/3.4: item count checked at folding/release; promised/expected
-- release time given at drop-off; named person responsible for stock.
alter table public.job_orders add column if not exists item_count integer;
alter table public.job_orders add column if not exists expected_release_at timestamptz;
alter table public.job_orders add constraint job_orders_item_count_nonneg
  check (item_count is null or item_count >= 0);
alter table public.inventory_items add column if not exists responsible_by uuid references public.profiles(id);

-- Paper 4.1/5.x settings used by the AI panel and reconciliation.
insert into public.app_settings (key, value) values
  ('folding_minutes_per_kg_min', '2'),
  ('folding_minutes_per_kg_max', '3'),
  ('seasonal_factor_decjan', '1.2'),
  ('staff_hours_day', '12'),
  ('privacy_notice_version', '"2026-12"')
on conflict (key) do nothing;

-- Paper shop-visit pricing: add-ons are 10 per soap (editable in Settings).
insert into public.services (name, unit, unit_price)
select 'Detergent add-on', 'pc', 10.00
where not exists (select 1 from public.services s where s.name = 'Detergent add-on');

-- Paper 4.1 controls: owner Accept/Override decisions are logged, never automatic.
create table if not exists public.forecast_overrides (
  id              uuid primary key default gen_random_uuid(),
  forecast_date   date not null,
  expected_orders numeric(8,2),
  action          text not null check (action in ('accept', 'override')),
  note            text,
  created_by      uuid references public.profiles(id),
  created_at      timestamptz not null default now()
);
alter table public.forecast_overrides enable row level security;
drop policy if exists "owner full" on public.forecast_overrides;
create policy "owner full" on public.forecast_overrides for all
  using (public.current_role_name() = 'owner') with check (public.current_role_name() = 'owner');
drop policy if exists "staff read" on public.forecast_overrides;
create policy "staff read" on public.forecast_overrides for select
  using (public.current_role_name() in ('attendant', 'operator'));

-- Paper Fig.11 payments: attendants may record the POS daily total for
-- reconciliation (keys pos_total:YYYY-MM-DD only; everything else stays owner-only).
drop policy if exists "attendant pos total insert" on public.app_settings;
create policy "attendant pos total insert" on public.app_settings for insert
  with check (public.current_role_name() = 'attendant' and key like 'pos_total:%');
drop policy if exists "attendant pos total update" on public.app_settings;
create policy "attendant pos total update" on public.app_settings for update
  using (public.current_role_name() = 'attendant' and key like 'pos_total:%')
  with check (public.current_role_name() = 'attendant' and key like 'pos_total:%');

-- create_job_order v2 (paper 3.2/3.4): item count, expected release, soap add-on.
-- Replaces the Batch 8 signature; the frontend was updated in the same change.
drop function if exists public.create_job_order(uuid, uuid, numeric, numeric, text, public.order_priority);
create or replace function public.create_job_order(
  p_customer_id uuid, p_service_id uuid, p_quantity numeric,
  p_unit_price numeric, p_scent text, p_priority public.order_priority,
  p_item_count integer default null, p_expected_release_at timestamptz default null,
  p_soap_qty numeric default 0)
returns public.job_orders
language plpgsql security invoker as $$
declare v_order public.job_orders; v_soap public.services;
begin
  if p_quantity is null or p_quantity <= 0 then raise exception 'Quantity must be more than 0'; end if;
  if p_quantity > 10 then raise exception 'Maximum load is 10 kg per order'; end if;
  if p_item_count is not null and p_item_count < 0 then raise exception 'Item count cannot be negative'; end if;
  insert into public.job_orders (order_no, customer_id, weight_kg, scent, priority, status, total_amount, received_at, expected_release_at, item_count, created_by)
  values ('JO-' || lpad(nextval('public.job_order_no_seq')::text, 4, '0'),
          p_customer_id, p_quantity, p_scent, coalesce(p_priority, 'regular'),
          'received', 0, now(), p_expected_release_at, p_item_count, auth.uid())
  returning * into v_order;
  insert into public.job_order_items (job_order_id, service_id, quantity, unit_price)
  values (v_order.id, p_service_id, p_quantity, p_unit_price);
  if coalesce(p_soap_qty, 0) > 0 then
    select * into v_soap from public.services
    where name = 'Detergent add-on' and is_active
    order by unit_price limit 1;
    if not found then raise exception 'Detergent add-on service is not configured'; end if;
    insert into public.job_order_items (job_order_id, service_id, quantity, unit_price)
    values (v_order.id, v_soap.id, p_soap_qty, v_soap.unit_price);
  end if;
  select * into v_order from public.job_orders where id = v_order.id;
  return v_order;
end;
$$;
revoke all on function public.create_job_order(uuid, uuid, numeric, numeric, text, public.order_priority, integer, timestamptz, numeric) from public;
grant execute on function public.create_job_order(uuid, uuid, numeric, numeric, text, public.order_priority, integer, timestamptz, numeric) to authenticated;

-- Paper Fig.17 customer status page: order number lookup returning ONLY
-- stage/timing fields (no customer names, phones or amounts ever).
create or replace function public.get_customer_order_status(p_order_no text)
returns table (order_no text, status public.order_status, expected_release_at timestamptz,
               received_at timestamptz, ready_at timestamptz, released_at timestamptz)
language sql stable security definer set search_path = public as $$
  select o.order_no, o.status, o.expected_release_at, o.received_at, o.ready_at, o.released_at
  from public.job_orders o
  where upper(o.order_no) = upper(trim(coalesce(p_order_no, '')))
  limit 1
$$;
revoke all on function public.get_customer_order_status(text) from public;
grant execute on function public.get_customer_order_status(text) to anon, authenticated;
