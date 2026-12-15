-- DashLabada hardening migration (applied after schema.sql + migration_auth.sql)
-- Idempotent: safe to re-run. Applied via the Supabase Management API with a
-- personal access token held only in the operator's shell environment.

-- 1) Prevent privilege escalation via the "update own profile" policy:
--    non-owners may update their own profile row, but never role / is_active.
--    Direct database or service-role context (auth.uid() is null) is trusted
--    operator access and is allowed through (this is also what makes the
--    owner promotion below, and handle_new_user provisioning, work).
create or replace function public.profiles_guard_role()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if public.current_role_name() is distinct from 'owner'
     and (new.role is distinct from old.role or new.is_active is distinct from old.is_active) then
    raise exception 'Only the owner can change account roles or activation';
  end if;
  return new;
end;
$$;
drop trigger if exists profiles_guard_role_trg on public.profiles;
create trigger profiles_guard_role_trg
  before update on public.profiles
  for each row execute function public.profiles_guard_role();

-- 2) Idempotent seeds (no-ops where the rows already exist).
insert into public.services (name, unit, unit_price)
select v.name, v.unit, v.unit_price
from (values ('Wash, dry and fold', 'kg', 45.00),
             ('Wash only',          'kg', 30.00),
             ('Dry only',           'kg', 25.00)) as v(name, unit, unit_price)
where not exists (select 1 from public.services s where s.name = v.name);

insert into public.inventory_items (name, unit, on_hand, daily_use, lead_time_days, safety_stock)
select v.name, v.unit, v.on_hand, v.daily_use, v.lead_time_days, v.safety_stock
from (values ('Liquid detergent', 'L',   22::numeric,  1.5::numeric, 2::numeric, 3::numeric),
             ('Fabric softener',  'L',    6.5,          0.8,          3,          2),
             ('Bleach',           'L',    3,            0.4,          3,          1),
             ('Plastic bags',     'pcs',  420,          25,           5,          100),
             ('Laundry tags',     'pcs',  150,          40,           5,          100)) as v(name, unit, on_hand, daily_use, lead_time_days, safety_stock)
where not exists (select 1 from public.inventory_items i where i.name = v.name);

-- Placeholder suppliers so the purchase-order flow is usable; the owner
-- should replace these names/contacts with the real suppliers.
insert into public.suppliers (name, supplies, contact_no, lead_time_days)
select v.name, v.supplies, v.contact_no, v.lead_time_days
from (values ('PLACEHOLDER - Laundry Supply Co.',      'Detergent, fabric softener, bleach (replace with real supplier)', null::text, 2::numeric),
             ('PLACEHOLDER - Local Packaging Supplier', 'Plastic bags, laundry tags (replace with real supplier)',          null::text, 5::numeric)) as v(name, supplies, contact_no, lead_time_days)
where not exists (select 1 from public.suppliers s where s.name = v.name);

-- 3) Promote the shop owner account (decided by the owner, 2026-12-13).
update public.profiles set role = 'owner' where username = 'angela_est';

-- 4) Align number sequences with existing rows (fresh-start values when empty).
do $$
declare v_max bigint;
begin
  select max((regexp_replace(customer_code, '\D', '', 'g'))::bigint) into v_max from public.customers;
  if v_max is null then
    perform setval('public.customer_code_seq', 1, false);
  else
    perform setval('public.customer_code_seq', v_max, true);
  end if;

  select max((regexp_replace(order_no, '\D', '', 'g'))::bigint) into v_max from public.job_orders;
  if v_max is null then
    perform setval('public.job_order_no_seq', 1053, false);
  elsif v_max >= 1053 then
    perform setval('public.job_order_no_seq', v_max, true);
  end if;
end $$;
