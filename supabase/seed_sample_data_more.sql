-- DashLabada SAMPLE DATA extension: +12 customers (20 sample total) --------
-- Orders/payments/complaints for the NEW customers only (phones 0917 555 011x/012x).
-- Same SAMPLE/Sample-data tagging as seed_sample_data.sql, so the cleanup
-- block there removes this batch too. Idempotent (guarded by phone prefix).

insert into public.customers (full_name, phone, scent_preference, tier, consent_contact, consent_at, created_by)
select v.full_name, v.phone, v.scent, v.tier, v.consent,
       case when v.consent then now() - interval '20 days' else null end,
       (select id from public.profiles where username = 'angela_est')
from (values
  ('SAMPLE — Maria Santos',       '0917 555 0111', 'floral',    'regular', true),
  ('SAMPLE — Juan Dela Rosa',     '0917 555 0112', 'fresh',     'new',     true),
  ('SAMPLE — Karen Villanueva',   '0917 555 0113', 'unscented', 'regular', false),
  ('SAMPLE — Mark Anthony Reyes', '0917 555 0114', 'fresh',     'loyal',   true),
  ('SAMPLE — Jenny Rose Garcia',  '0917 555 0115', 'floral',    'new',     true),
  ('SAMPLE — Christian Paul Lim', '0917 555 0116', 'fresh',     'regular', false),
  ('SAMPLE — Angelica Torres',    '0917 555 0117', 'unscented', 'loyal',   true),
  ('SAMPLE — Roberto Salazar',    '0917 555 0118', 'fresh',     'regular', true),
  ('SAMPLE — Michelle Cruz',      '0917 555 0119', 'floral',    'new',     false),
  ('SAMPLE — Daniel Flores',      '0917 555 0120', 'fresh',     'regular', true),
  ('SAMPLE — Sarah Mae Mendoza',  '0917 555 0121', 'unscented', 'loyal',   true),
  ('SAMPLE — Kevin John Bautista','0917 555 0122', 'fresh',     'new',     false)
) as v(full_name, phone, scent, tier, consent)
where not exists (select 1 from public.customers c where c.phone = v.phone);

-- Generated orders for the new customers over the last 21 days
insert into public.job_orders (order_no, customer_id, weight_kg, scent, priority, status,
  total_amount, received_at, expected_release_at, ready_at, released_at, item_count, remarks, created_by)
select
  'DL-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.job_order_no_seq')::text, 4, '0'),
  sc.id,
  2 + ((d.ago * 11 + d.i * 5) % 15) * 0.5,
  (array['fresh','floral','unscented'])[1 + ((d.ago + d.i) % 3)],
  case when (d.ago + d.i) % 9 = 0 then 'rush'::public.order_priority else 'regular'::public.order_priority end,
  case
    when d.ago >= 4 then 'released'::public.order_status
    when d.ago = 3 and d.i % 2 = 0 then 'released'::public.order_status
    when d.ago = 3 then 'ready'::public.order_status
    when d.ago = 2 then (array['folding','waiting_to_fold','ready'])[1 + (d.i % 3)]::public.order_status
    when d.ago = 1 then (array['washing','drying','waiting_to_fold'])[1 + (d.i % 3)]::public.order_status
    else (array['received','washing','ready'])[1 + (d.i % 3)]::public.order_status
  end,
  0,
  (current_date - d.ago) + make_time(9 + ((d.ago * 5 + d.i * 2) % 8), (d.ago * 29 + d.i * 13) % 60, 0),
  (current_date - d.ago) + interval '1 day' + make_time(16 + (d.i % 3), 0, 0),
  case
    when d.ago >= 3 or (d.ago = 2 and d.i % 3 = 2) or (d.ago = 0 and d.i % 3 = 2)
      then least(now(), (current_date - d.ago) + interval '20 hours')
    else null end,
  case when d.ago >= 4 or (d.ago = 3 and d.i % 2 = 0) then (current_date - d.ago) + interval '22 hours' else null end,
  3 + ((d.ago * 7 + d.i * 3) % 18),
  'Sample data — delete anytime',
  (select id from public.profiles where username = 'angela_est')
from (
  select dd.ago, gs.i
  from generate_series(20, 0, -1) as dd(ago)
  cross join lateral generate_series(1,
    (case extract(dow from current_date - dd.ago)
       when 0 then 3 when 6 then 3 when 5 then 2 else 1 end)
    + case when dd.ago % 4 = 0 then 1 else 0 end) as gs(i)
) d
join (
  select id, row_number() over (order by phone) - 1 as rn
  from public.customers where phone like '0917 555 011%' or phone like '0917 555 012%'
) sc on sc.rn = ((d.ago * 3 + d.i) % 12)
where not exists (select 1 from public.job_orders o
                  join public.customers c on c.id = o.customer_id
                  where c.phone like '0917 555 011%' or c.phone like '0917 555 012%');

-- Guaranteed active pipeline for the board: one waiting, one folding, one ready (new customers)
insert into public.job_orders (order_no, customer_id, weight_kg, scent, priority, status, total_amount, received_at, expected_release_at, item_count, remarks, created_by)
select 'DL-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.job_order_no_seq')::text, 4, '0'),
       c.id, 4.5, 'fresh', 'regular', 'waiting_to_fold', 0, now() - interval '1 day', now() + interval '4 hours', 12,
       'Sample data — delete anytime', (select id from public.profiles where username = 'angela_est')
from public.customers c where c.phone = '0917 555 0111'
  and not exists (select 1 from public.job_orders o where o.remarks = 'Sample data — delete anytime' and o.status = 'waiting_to_fold' and o.customer_id in (select id from public.customers where phone like '0917 555 011%' or phone like '0917 555 012%'));

insert into public.job_orders (order_no, customer_id, weight_kg, scent, priority, status, total_amount, received_at, expected_release_at, item_count, remarks, created_by)
select 'DL-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.job_order_no_seq')::text, 4, '0'),
       c.id, 6, 'floral', 'rush', 'folding', 0, now() - interval '1 day', now() + interval '3 hours', 15,
       'Sample data — delete anytime', (select id from public.profiles where username = 'angela_est')
from public.customers c where c.phone = '0917 555 0112'
  and not exists (select 1 from public.job_orders o where o.remarks = 'Sample data — delete anytime' and o.status = 'folding' and o.customer_id in (select id from public.customers where phone like '0917 555 011%' or phone like '0917 555 012%'));

insert into public.job_orders (order_no, customer_id, weight_kg, scent, priority, status, total_amount, received_at, expected_release_at, ready_at, item_count, remarks, created_by)
select 'DL-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.job_order_no_seq')::text, 4, '0'),
       c.id, 3.5, 'fresh', 'regular', 'ready', 0, now() - interval '12 hours', now() + interval '2 hours', now() - interval '1 hour', 9,
       'Sample data — delete anytime', (select id from public.profiles where username = 'angela_est')
from public.customers c where c.phone = '0917 555 0113'
  and not exists (select 1 from public.job_orders o where o.remarks = 'Sample data — delete anytime' and o.status = 'ready' and o.customer_id in (select id from public.customers where phone like '0917 555 011%' or phone like '0917 555 012%'));

-- Items for new-customer sample orders lacking items (same patterns as seed 1)
insert into public.job_order_items (job_order_id, service_id, quantity, unit_price)
select o.id, s.id, o.weight_kg, round(s.unit_price * case when o.priority = 'rush' then 1.5 else 1 end, 2)
from public.job_orders o
join public.customers c on c.id = o.customer_id and (c.phone like '0917 555 011%' or c.phone like '0917 555 012%')
join (
  select id, row_number() over (partition by received_at::date order by received_at) - 1 as idx
  from public.job_orders where remarks = 'Sample data — delete anytime'
) x on x.id = o.id
join public.services s on s.name = (array['Wash, dry and fold','Wash, dry and fold','Wash, dry and fold','Wash only','Dry only'])[1 + (x.idx % 5)]
where o.remarks = 'Sample data — delete anytime'
  and not exists (select 1 from public.job_order_items i where i.job_order_id = o.id);

insert into public.job_order_items (job_order_id, service_id, quantity, unit_price)
select o.id, s.id, ((x.days_ago + x.idx) % 2) + 1, s.unit_price
from public.job_orders o
join public.customers c on c.id = o.customer_id and (c.phone like '0917 555 011%' or c.phone like '0917 555 012%')
join (
  select id, (current_date - received_at::date) as days_ago,
         row_number() over (partition by received_at::date order by received_at) - 1 as idx
  from public.job_orders where remarks = 'Sample data — delete anytime'
) x on x.id = o.id
join public.services s on s.name = 'Detergent add-on'
where o.remarks = 'Sample data — delete anytime'
  and (x.days_ago + x.idx) % 4 = 0
  and not exists (select 1 from public.job_order_items i where i.job_order_id = o.id and i.service_id = s.id);

-- Payments for new-customer sample orders lacking payments
insert into public.payments (job_order_id, method, amount_paid, amount_tendered, change_given, reference_no, paid_at, received_by)
select o.id,
  case when x.idx % 2 = 0 then 'cash'::public.pay_method else 'ewallet'::public.pay_method end,
  round(o.total_amount * x.payfrac, 2),
  case when x.idx % 2 = 0 then round(o.total_amount * x.payfrac, 2) else null end,
  0,
  case when x.idx % 2 = 1 then 'SAMPLE-' || o.order_no else null end,
  least(now(), o.received_at + interval '2 hours'),
  (select id from public.profiles where username = 'angela_est')
from public.job_orders o
join public.customers c on c.id = o.customer_id and (c.phone like '0917 555 011%' or c.phone like '0917 555 012%')
join (
  select id,
         row_number() over (partition by received_at::date order by received_at) - 1 as idx,
         case
           when status = 'released' then 1.0
           when status = 'ready' and (row_number() over (partition by received_at::date order by received_at) - 1) % 3 = 0 then 1.0
           when status = 'ready' and (row_number() over (partition by received_at::date order by received_at) - 1) % 3 = 1 then 0.5
           when (current_date - received_at::date) <= 1 and (row_number() over (partition by received_at::date order by received_at) - 1) % 4 = 0 then 0.4
           else 0.0 end as payfrac
  from public.job_orders where remarks = 'Sample data — delete anytime'
) x on x.id = o.id
where o.remarks = 'Sample data — delete anytime' and x.payfrac > 0
  and not exists (select 1 from public.payments p where p.job_order_id = o.id);

-- Two more sample complaints tied to new customers
insert into public.complaints (job_order_id, customer_id, description, status, resolution, created_at, resolved_at)
select o.id, o.customer_id, 'SAMPLE — Scent too strong for sensitive skin', 'resolved',
       'Resolved — rewashed unscented free of charge.', o.received_at + interval '1 day', o.received_at + interval '2 days'
from public.job_orders o
join public.customers c on c.id = o.customer_id and (c.phone like '0917 555 011%' or c.phone like '0917 555 012%')
where o.remarks = 'Sample data — delete anytime' and o.status = 'released'
  and not exists (select 1 from public.complaints cm where cm.description = 'SAMPLE — Scent too strong for sensitive skin')
order by o.received_at desc limit 1;

insert into public.complaints (job_order_id, customer_id, description, status, created_at)
select null, c.id, 'SAMPLE — Asked if same-day pickup is possible', 'open', now() - interval '3 hours'
from public.customers c where c.phone = '0917 555 0114'
  and not exists (select 1 from public.complaints cm where cm.description = 'SAMPLE — Asked if same-day pickup is possible');
