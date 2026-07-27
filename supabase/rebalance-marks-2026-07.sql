-- One-time rebalance of EXISTING marks to match the revised mode
-- multipliers (spelling 1x -> 2x, grouping 2x -> 1x; wordsearch and
-- true/false unchanged - see the comment above MODE_MULTIPLIERS in
-- js/gems.js for why). Run this once in the Supabase SQL editor, AFTER
-- deploying the code change, so player totals immediately reflect the new
-- weighting instead of sitting frozen at old values until their next find.
--
-- The rescale is exact, not an approximation: MODE_MULTIPLIERS is a flat
-- per-mode scalar applied uniformly across every tier, so
--   old_xxx_marks = raw_tier_sum * OLD_MULTIPLIER
-- always held, meaning raw_tier_sum = old_xxx_marks / OLD_MULTIPLIER, and
--   new_xxx_marks = raw_tier_sum * NEW_MULTIPLIER
--                 = old_xxx_marks * (NEW_MULTIPLIER / OLD_MULTIPLIER).
-- For spelling that's old_marks * 2 (1x -> 2x). For grouping that's
-- old_marks / 2 (2x -> 1x) - always an exact integer division, since
-- every individual grouping award was itself an even number (a tier's
-- base marks - 1, 3, or 6 - times the old 2x multiplier: 2, 6, or 12),
-- and a sum of even numbers is always even.
--
-- total_marks is recomputed as the sum of the four (rescaled) mode
-- columns, PLUS whatever "untracked" marks a player earned before
-- per-mode tracking existed at all (total_marks that isn't accounted for
-- by any of the four mode columns, e.g. from the very first days of the
-- app, before wordsearch_marks/spelling_marks/etc. were added). That
-- legacy portion can't be attributed to any mode, so it's carried forward
-- unchanged rather than dropped or guessed at - nobody's total shrinks.
--
-- Safe to run more than once: a `rebalanced_v1` marker column guards
-- against ever double-applying the rescale to a row that's already been
-- updated (running this a second time is a no-op, not data corruption).
-- Verified against a real local Postgres instance, including a mixed
-- scenario where some rows are already migrated and a new row isn't yet.

alter table dbms_scores add column if not exists rebalanced_v1 boolean not null default false;

update dbms_scores set
  total_marks = (wordsearch_marks * 1)
              + (spelling_marks * 2)
              + (truefalse_marks * 1)
              + (grouping_marks / 2)
              + (total_marks - (wordsearch_marks + spelling_marks + truefalse_marks + grouping_marks)),
  spelling_marks = spelling_marks * 2,
  grouping_marks = grouping_marks / 2,
  rebalanced_v1 = true
where rebalanced_v1 = false;
