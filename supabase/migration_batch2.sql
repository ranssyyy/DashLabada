-- Batch 2: formal DL codes for all orders, usage_per_kg, auto-deduct setting.
-- Historical JO-#### orders keep their numeric suffix as DL-<year>-#### so
-- printed tags map 1:1 (JO-1055 -> DL-2026-1055); the status RPC also
-- accepts the old JO- form as an alias.

update public.job_orders o
set order_no = 'DL-' || to_char(o.received_at, 'YYYY') || '-' || lpad(split_part(o.order_no, '-', 2), 4, '0')
where o.order_no like 'JO-%'
  and split_part(o.order_no, '-', 2) ~ '^[0-9]+$'
  and not exists (select 1 from public.job_orders x
                  where x.order_no = 'DL-' || to_char(o.received_at, 'YYYY') || '-' || lpad(split_part(o.order_no, '-', 2), 4, '0'));

do $$
declare v_max bigint;
begin
  select max(split_part(order_no, '-', 3)::bigint) into v_max
  from public.job_orders where order_no like 'DL-%';
  if v_max is not null then
    perform setval('public.job_order_no_seq', v_max, true);
  end if;
end $$;

-- usage_per_kg: owner-set consumption rate for optional auto-deduction.
alter table public.inventory_items add column if not exists usage_per_kg numeric(10,4) not null default 0;

insert into public.app_settings (key, value) values ('auto_stock_deduct', 'false')
on conflict (key) do nothing;

-- Staff (attendant/operator) may read the operational settings the UI needs.
drop policy if exists "staff read operational settings" on public.app_settings;
create policy "staff read operational settings" on public.app_settings for select
  using (public.current_role_name() in ('attendant', 'operator')
         and key in ('auto_stock_deduct', 'seasonal_factor_decjan', 'folding_minutes_per_kg_min', 'folding_minutes_per_kg_max', 'staff_hours_day'));

-- Status lookup: exact DL- match first, then legacy JO- alias by numeric suffix.
create or replace function public.get_customer_order_status(p_order_no text)
returns table (order_no text, status public.order_status, expected_release_at timestamptz,
               received_at timestamptz, ready_at timestamptz, released_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare
  v_in text := upper(trim(coalesce(p_order_no, '')));
  v_num text;
begin
  return query select o.order_no, o.status, o.expected_release_at, o.received_at, o.ready_at, o.released_at
             from public.job_orders o where upper(o.order_no) = v_in limit 1;
  if found then return; end if;
  if v_in like 'JO-%' then
    v_num := lpad(regexp_replace(v_in, '^JO-(?:[0-9]{4}-)?0*', ''), 4, '0');
    if v_num ~ '^[0-9]+$' then
      return query select o.order_no, o.status, o.expected_release_at, o.received_at, o.ready_at, o.released_at
                 from public.job_orders o where split_part(o.order_no, '-', 3) = v_num limit 1;
    end if;
  end if;
  return;
end;
$$;
revoke all on function public.get_customer_order_status(text) from public;
grant execute on function public.get_customer_order_status(text) to anon, authenticated;
