-- One-time migration to the append-only dbms_progress log (see the
-- "Append-only progress log" section of schema.sql for why). Run this
-- AFTER re-running schema.sql (which creates dbms_progress/
-- dbms_leaderboard) and AFTER deploying the code change, in the Supabase
-- SQL editor.
--
-- Seeds one is_baseline=true row per existing player, carrying their
-- current dbms_scores totals forward as a starting point - so switching
-- to the new log doesn't zero out anyone's rank or marks. From this point
-- on, every further round is logged as its own row by the app; dbms_scores
-- itself is no longer written to and can eventually be dropped once
-- everyone's comfortable the new leaderboard looks right.
--
-- Safe to re-run: a player who already has a baseline row is skipped, so
-- running this twice does not double-count anyone.
insert into dbms_progress (player_name, mode, bronze_found, silver_found, gold_found, marks_earned, seconds_spent, is_baseline, completed_at)
select
  s.player_name,
  null,
  s.bronze_count,
  s.silver_count,
  s.gold_count,
  s.total_marks,
  s.total_seconds,
  true,
  now()
from dbms_scores s
where not exists (
  select 1 from dbms_progress p where p.player_name = s.player_name and p.is_baseline
);
