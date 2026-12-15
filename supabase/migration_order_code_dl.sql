-- Formal order codes: DL-YYYY-#### (DashLabada) from 2026-12-16.
-- Existing JO-#### orders are historical and unchanged; the sequence is
-- restarted at 1 because the DL- namespace cannot collide with JO- numbers.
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
  values ('DL-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.job_order_no_seq')::text, 4, '0'),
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

select setval('public.job_order_no_seq', 1, false);
