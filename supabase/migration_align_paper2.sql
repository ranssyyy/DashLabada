-- Follow-up: attendants must be able to read back pos_total:* keys they
-- record for daily reconciliation (insert/update policies are in
-- migration_align_paper.sql).
drop policy if exists "attendant pos total read" on public.app_settings;
create policy "attendant pos total read" on public.app_settings for select
  using (public.current_role_name() = 'attendant' and key like 'pos_total:%');
