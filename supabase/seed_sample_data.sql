-- DashLabada SAMPLE DATA seed (42 days) -------------------------------------
-- Clearly tagged everywhere (names/remarks/notes start with SAMPLE/Sample
-- data) so it can be removed in one cleanup pass (see bottom of this file).
-- Idempotent: re-running while sample customers exist is a no-op.
-- Applied via the Supabase Management API with the operator token.

-- 1) Sample customers (consent mixed, per paper 5.2 collect-only-needed)
insert into public.customers (full_name, phone, scent_preference, tier, consent_contact, consent_at, created_by)
select v.full_name, v.phone, v.scent, v.tier, v.consent,
       case when v.consent then now() - interval '30 days' else null end,
       (select id from public.profiles where username = 'angela_est')
from (values
  ('Maria Clara Reyes', '0917 555 0101', 'fresh',   'loyal',   true),
  ('Jose Rizal Santos', '0917 555 0102', 'floral',  'regular', true),
  ('Ana Marie Dela Cruz', '0917 555 0103', 'unscented', 'regular', false),
  ('Juan Miguel Torres', '0917 555 0104', 'fresh',   'new',     true),
  ('Rosa Villanueva',    '0917 555 0105', 'floral',  'loyal',   true),
  ('Carlo Mendoza',      '0917 555 0106', 'fresh',   'regular', false),
  ('Grace Lim',          '0917 555 0107', 'unscented', 'new',     true),
  ('Pedro Garcia',       '0917 555 0108', 'fresh',   'loyal',   false),
  ('Maria Santos',       '0917 555 0111', 'floral',  'regular', true),
  ('Juan Dela Rosa',     '0917 555 0112', 'fresh',   'new',     true),
  ('Karen Villanueva',   '0917 555 0113', 'unscented', 'regular', false),
  ('Mark Anthony Reyes', '0917 555 0114', 'fresh',   'loyal',   true),
  ('Jenny Rose Garcia',  '0917 555 0115', 'floral',  'new',     true),
  ('Christian Paul Lim', '0917 555 0116', 'fresh',   'regular', false),
  ('Angelica Torres',    '0917 555 0117', 'unscented', 'loyal',   true),
  ('Roberto Salazar',    '0917 555 0118', 'fresh',   'regular', true),
  ('Michelle Cruz',      '0917 555 0119', 'floral',  'new',     false),
  ('Daniel Flores',      '0917 555 0120', 'fresh',   'regular', true),
  ('Sarah Mae Mendoza',  '0917 555 0121', 'unscented', 'loyal',   true),
  ('Kevin John Bautista','0917 555 0122', 'fresh',   'new',     false)
) as v(full_name, phone, scent, tier, consent)
where not exists (select 1 from public.customers c where c.phone = v.phone);

-- 2) Sample orders over the last 42 days (skip entirely if already seeded)
insert into public.job_orders (order_no, customer_id, weight_kg, scent, priority, status,
  total_amount, received_at, expected_release_at, ready_at, released_at, item_count, remarks, created_by)
select
  'DL-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.job_order_no_seq')::text, 4, '0'),
  sc.id,
  2 + ((d.ago * 13 + d.i * 7) % 15) * 0.5,
  (array['fresh','floral','unscented'])[1 + ((d.ago + d.i) % 3)],
  case when (d.ago + d.i) % 10 = 0 then 'rush'::public.order_priority else 'regular'::public.order_priority end,
  case
    when d.ago >= 3 then 'released'::public.order_status
    when d.ago = 2 and d.i % 2 = 0 then 'released'::public.order_status
    when d.ago = 2 then 'ready'::public.order_status
    when d.ago = 1 then (array['washing','drying','waiting_to_fold','folding'])[1 + (d.i % 4)]::public.order_status
    else (array['received','washing','drying','waiting_to_fold','folding','ready'])[1 + (d.i % 6)]::public.order_status
  end,
  0,
  (current_date - d.ago) + make_time(8 + ((d.ago * 7 + d.i * 3) % 10), (d.ago * 37 + d.i * 17) % 60, 0),
  (current_date - d.ago) + interval '1 day' + make_time(15 + (d.i % 4), 0, 0),
  case
    when d.ago >= 3 or (d.ago = 2 and d.i % 2 = 0) then (current_date - d.ago) + interval '20 hours'
    when d.ago = 2 then (current_date - d.ago) + interval '20 hours'
    when d.ago = 0 and d.i % 6 = 5 then least(now(), (current_date - d.ago) + make_time(8 + ((d.ago * 7 + d.i * 3) % 10), 0, 0) + interval '6 hours')
    else null end,
  case
    when d.ago >= 3 or (d.ago = 2 and d.i % 2 = 0) then (current_date - d.ago) + interval '22 hours'
    else null end,
  4 + ((d.ago * 11 + d.i * 5) % 21),
  '',
  (select id from public.profiles where username = 'angela_est')
from (
  select dd.ago, gs.i
  from generate_series(41, 0, -1) as dd(ago)
  cross join lateral generate_series(1,
    (case extract(dow from current_date - dd.ago)
       when 0 then 3 when 6 then 3 when 5 then 2 else 1 end)
    + case when dd.ago % 3 = 0 then 1 else 0 end) as gs(i)
) d
join (
  select id, row_number() over (order by full_name) - 1 as rn
  from public.customers where phone like '0917 555 01%'
) sc on sc.rn = ((d.ago * 3 + d.i) % (select count(*) from public.customers where phone like '0917 555 01%'))
where not exists (select 1 from public.customers c where c.phone like '0917 555 01%' and c.created_at > now() - interval '2 days' and exists (select 1 from public.job_orders o join public.customers oc on oc.id = o.customer_id where oc.phone like '0917 555 01%'));

-- 3) Order items (main service per deterministic pattern + soap add-on lines).
--    The job_order_items trigger recomputes job_orders.total_amount.
insert into public.job_order_items (job_order_id, service_id, quantity, unit_price)
select o.id, s.id, o.weight_kg,
       round(s.unit_price * case when o.priority = 'rush' then 1.5 else 1 end, 2)
from public.job_orders o
join (
  select o2.id, (current_date - received_at::date) as days_ago,
         row_number() over (partition by received_at::date order by received_at) - 1 as idx
  from public.job_orders o2 join public.customers cc on cc.id = o2.customer_id where cc.phone like '0917 555 01%'
) x on x.id = o.id
join public.services s on s.name = (array['Wash, dry and fold','Wash, dry and fold','Wash, dry and fold','Wash only','Dry only'])[1 + (x.idx % 5)]
where o.customer_id in (select id from public.customers where phone like '0917 555 01%')
  and not exists (select 1 from public.job_order_items i where i.job_order_id = o.id);

insert into public.job_order_items (job_order_id, service_id, quantity, unit_price)
select o.id, s.id, ((x.days_ago + x.idx) % 2) + 1, s.unit_price
from public.job_orders o
join (
  select o2.id, (current_date - received_at::date) as days_ago,
         row_number() over (partition by received_at::date order by received_at) - 1 as idx
  from public.job_orders o2 join public.customers cc on cc.id = o2.customer_id where cc.phone like '0917 555 01%'
) x on x.id = o.id
join public.services s on s.name = 'Detergent add-on'
where o.customer_id in (select id from public.customers where phone like '0917 555 01%')
  and (x.days_ago + x.idx) % 4 = 0
  and not exists (select 1 from public.job_order_items i where i.job_order_id = o.id and i.service_id = s.id);

-- 4) Payments matched to order totals (full / partial / unpaid mix)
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
join (
  select o2.id, (current_date - received_at::date) as days_ago,
         row_number() over (partition by received_at::date order by received_at) - 1 as idx,
         case
           when status = 'released' then 1.0
           when status = 'ready' and (row_number() over (partition by received_at::date order by received_at) - 1) % 3 = 0 then 1.0
           when status = 'ready' and (row_number() over (partition by received_at::date order by received_at) - 1) % 3 = 1 then 0.5
           when (current_date - received_at::date) <= 1 and (row_number() over (partition by received_at::date order by received_at) - 1) % 4 = 0 then 0.4
           else 0.0 end as payfrac
  from public.job_orders o2 join public.customers cc on cc.id = o2.customer_id where cc.phone like '0917 555 01%'
) x on x.id = o.id
where o.customer_id in (select id from public.customers where phone like '0917 555 01%') and x.payfrac > 0
  and not exists (select 1 from public.payments p where p.job_order_id = o.id);

-- 5) Sample complaints (resolved / in-progress / open)
insert into public.complaints (job_order_id, customer_id, description, status, resolution, created_at, resolved_at)
select o.id, o.customer_id, 'One shirt came back damp', 'resolved',
       'Resolved — rewashed free of charge.', o.received_at + interval '1 day', o.received_at + interval '2 days'
from public.job_orders o where o.customer_id in (select id from public.customers where phone like '0917 555 01%') and o.status = 'released'
order by o.received_at desc limit 1;

insert into public.complaints (job_order_id, customer_id, description, status, created_at)
select o.id, o.customer_id, 'Customer asked for extra folding', 'in_progress', now() - interval '1 day'
from public.job_orders o where o.customer_id in (select id from public.customers where phone like '0917 555 01%') and o.status in ('ready', 'folding')
order by o.received_at desc limit 1;

insert into public.complaints (job_order_id, customer_id, description, status, created_at)
select null, c.id, 'Preferred unscented detergent next time', 'open', now() - interval '2 hours'
from public.customers c where c.phone like '0917 555 01%' order by c.full_name limit 1;

-- 6) Stock movements: weekly usage batches + restocks (net zero per item)
insert into public.stock_movements (item_id, move_type, quantity, note, moved_at, moved_by)
select i.id, 'usage'::public.move_type, -round(i.daily_use * 7, 2), 'Sample data usage',
       (current_date - w.ago) + make_time(10, 0, 0),
       (select id from public.profiles where username = 'angela_est')
from public.inventory_items i
cross join (values (35), (28), (21), (14), (7), (1)) as w(ago)
where i.is_active and not exists (select 1 from public.stock_movements m where m.note = 'Sample data usage');

insert into public.stock_movements (item_id, move_type, quantity, note, moved_at, moved_by)
select i.id, 'stock_in'::public.move_type, round(i.daily_use * 14, 2), 'Sample data restock',
       (current_date - w.ago) + make_time(11, 0, 0),
       (select id from public.profiles where username = 'angela_est')
from public.inventory_items i
cross join (values (34), (20), (6)) as w(ago)
where i.is_active and not exists (select 1 from public.stock_movements m where m.note = 'Sample data restock');

-- 7) Today's POS total from sample payments today + one sample forecast decision
insert into public.app_settings (key, value, updated_by)
select 'pos_total:' || current_date::text,
       (select to_jsonb(coalesce(sum(amount_paid), 0)) from public.payments where paid_at::date = current_date),
       (select id from public.profiles where username = 'angela_est')
on conflict (key) do nothing;

insert into public.forecast_overrides (forecast_date, expected_orders, action, note, created_by)
select current_date, 24, 'accept', 'Sample data — accepted forecast', (select id from public.profiles where username = 'angela_est')
where not exists (select 1 from public.forecast_overrides f where f.note like 'Sample data%');

-- == CLEANUP (uncomment to remove ALL sample data; restores stock first) ==
-- delete from public.payments where job_order_id in (select o2.id from public.job_orders o2 join public.customers cc on cc.id = o2.customer_id where cc.phone like '0917 555 01%');
-- update public.inventory_items i set on_hand = i.on_hand - coalesce((select sum(m.quantity) from public.stock_movements m where m.item_id = i.id and m.note like 'Sample data%'), 0) where exists (select 1 from public.stock_movements m where m.item_id = i.id and m.note like 'Sample data%');
-- delete from public.stock_movements where note like 'Sample data%';
-- delete from public.complaints where customer_id in (select id from public.customers where phone like '0917 555 01%');
-- delete from public.job_orders where customer_id in (select id from public.customers where phone like '0917 555 01%');
-- delete from public.customers where phone like '0917 555 01%';
-- delete from public.forecast_overrides where note like 'Sample data%';
-- delete from public.app_settings where key like 'pos_total:%';
