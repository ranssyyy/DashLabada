-- Batch 3: CRUD completion (customer soft-deactivate) + de-SAMPLE names.
-- Sample rows remain identifiable for cleanup by their fictional phone
-- pattern (0917 555 01xx), not by name prefix.

alter table public.customers add column if not exists is_active boolean not null default true;

update public.customers
set full_name = trim(substring(full_name from char_length('SAMPLE — ') + 1))
where full_name like 'SAMPLE — %';

update public.complaints
set description = trim(substring(description from char_length('SAMPLE — ') + 1))
where description like 'SAMPLE — %';

update public.job_orders set remarks = ''
where remarks = 'Sample data — delete anytime';
