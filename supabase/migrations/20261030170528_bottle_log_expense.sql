-- Expense rows: bottle_log.note and the 'expense' source; the printer rolls (-5.80 EUR) moved from 'carry' to
-- 'expense'. Applied to project yvsjchzvoikqlpbqsphs on 2026-10-30 (version 20261030170528) with no file in any
-- repo; restored on 2026-12-07 (sync_hub plans/045, D2) with the exact SQL from
-- supabase_migrations.schema_migrations.statements (md5 of the statement: bc33662b683b777c121bc352e5262fc0).
-- The source check is rebuilt by 20261030120000_phase1_rpcs_and_cleanup.sql; only the note column survives as schema.
-- Already applied; kept here as a record. Live order: this ran before phase1 (applied as 20261030172437), but
-- the phase1 file's 120000 prefix sorts it first, so do not replay this folder in file-name order.
alter table public.bottle_log add column note text;
alter table public.bottle_log drop constraint bottle_log_source_check;
alter table public.bottle_log add constraint bottle_log_source_check
  check (source = any (array['profit','deposit','no_profit','seed','carry','expense']));
update public.bottle_log
  set source='expense', qty=3, note='Rolos Impressora', value=-5.80, unit_value=-5.80/3
  where id='257c0831-fab6-478d-8f8b-165989d9ff3d' and source='carry' and invested_at is null;
