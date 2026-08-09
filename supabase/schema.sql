-- DBMS Quest schema. Tables are prefixed `dbms_` because this project is
-- shared with other apps (BA Quest, and the original VOM game) - keeps
-- everything independent, no collisions.
-- Run this once in the Supabase SQL editor (Project > SQL Editor > New query).

create table if not exists dbms_scores (
  player_name text primary key,
  bronze_count integer not null default 0,
  silver_count integer not null default 0,
  gold_count integer not null default 0,
  total_marks integer not null default 0,
  wordsearch_marks integer not null default 0,
  spelling_marks integer not null default 0,
  truefalse_marks integer not null default 0,
  grouping_marks integer not null default 0,
  total_seconds integer not null default 0,
  updated_at timestamptz not null default now()
);

-- Safe to re-run against an already-created table: `create table if not
-- exists` above never adds columns to a table that already exists, so an
-- existing deployment needs these explicitly. Each one is itself
-- idempotent, so running this whole file again is always safe.
alter table dbms_scores add column if not exists wordsearch_marks integer not null default 0;
alter table dbms_scores add column if not exists spelling_marks integer not null default 0;
alter table dbms_scores add column if not exists truefalse_marks integer not null default 0;
alter table dbms_scores add column if not exists grouping_marks integer not null default 0;
alter table dbms_scores add column if not exists total_seconds integer not null default 0;

create table if not exists dbms_flagged_terms (
  id bigint generated always as identity primary key,
  word text not null,
  meaning text,
  difficulty text,
  source_mode text,
  flagged_by text,
  created_at timestamptz not null default now()
);

alter table dbms_scores enable row level security;
alter table dbms_flagged_terms enable row level security;

-- No login, so every visitor uses the anon (publishable) key. Anyone can
-- read the scoreboard and flagged-terms panel; anyone can write their own
-- score row or submit a flag. This matches the "no accounts, trusted
-- display name" identity model described in the brief - there is no
-- server-side way to verify identity, so RLS here is intentionally open
-- rather than pretending otherwise.
--
-- `create policy` has no `if not exists` form, unlike the table/column
-- statements above - re-running this file against an already-set-up
-- project would otherwise fail with "policy already exists" the moment it
-- reached these. `drop policy if exists` immediately before each one makes
-- the whole file safely re-runnable end to end.
drop policy if exists "Anyone can read scores" on dbms_scores;
create policy "Anyone can read scores" on dbms_scores
  for select using (true);
drop policy if exists "Anyone can upsert their own score row" on dbms_scores;
create policy "Anyone can upsert their own score row" on dbms_scores
  for insert with check (true);
drop policy if exists "Anyone can update score rows" on dbms_scores;
create policy "Anyone can update score rows" on dbms_scores
  for update using (true);

drop policy if exists "Anyone can read flagged terms" on dbms_flagged_terms;
create policy "Anyone can read flagged terms" on dbms_flagged_terms
  for select using (true);
drop policy if exists "Anyone can submit a flag" on dbms_flagged_terms;
create policy "Anyone can submit a flag" on dbms_flagged_terms
  for insert with check (true);

-- Append-only progress log -------------------------------------------
-- Replaces `dbms_scores` as the scoreboard's source of truth. `dbms_scores`
-- was a running total updated in place on every find - convenient, but
-- it means the database only ever remembers the current number, not how
-- it was reached, so there's nothing to distinguish a real player's
-- marks from someone pushing a plausible-looking number straight at the
-- anon key (see the "can DB marks be manipulated" discussion - the anon
-- key is necessarily public for a backend-less static site, so the only
-- real defense is making tampering visible after the fact, not
-- preventing the write itself).
--
-- One row per completed round (puzzle/set), not per find - marks_earned
-- and seconds_spent both land on the SAME row, so a round can be judged
-- on its own: real play always takes measurable time to earn marks, so a
-- row with marks_earned > 0 and seconds_spent = 0 is a strong tell that
-- it was written directly rather than played (see the
-- "flagged for review" section on the Scoreboard). A plain insert also
-- can't race with itself the way the old select-then-upsert could if a
-- player had two tabs open.
create table if not exists dbms_progress (
  id bigint generated always as identity primary key,
  player_name text not null,
  mode text check (mode in ('wordsearch', 'spelling', 'truefalse', 'grouping')),
  bronze_found integer not null default 0,
  silver_found integer not null default 0,
  gold_found integer not null default 0,
  marks_earned integer not null default 0,
  seconds_spent integer not null default 0,
  -- One row per player, inserted once by the migration that introduced
  -- this table, carrying that player's pre-migration dbms_scores totals
  -- so switching to this log doesn't reset anyone's rank to zero. mode is
  -- deliberately null on a baseline row (it isn't any one mode's marks),
  -- which is also why the per-mode columns in dbms_leaderboard below
  -- don't include it - same "untracked legacy marks" idea dbms_scores
  -- itself used for marks earned before per-mode tracking existed.
  is_baseline boolean not null default false,
  completed_at timestamptz not null default now(),
  constraint dbms_progress_mode_or_baseline check (is_baseline or mode is not null)
);

alter table dbms_progress enable row level security;

drop policy if exists "Anyone can read progress" on dbms_progress;
create policy "Anyone can read progress" on dbms_progress
  for select using (true);
drop policy if exists "Anyone can log progress" on dbms_progress;
create policy "Anyone can log progress" on dbms_progress
  for insert with check (true);

-- Leaderboard view -----------------------------------------------------
-- Column names match what dbms_scores used to expose so the scoreboard's
-- query barely has to change. Dropped and recreated rather than `create
-- or replace` in case this view's columns ever need to be reordered
-- later - `create or replace` only allows appending trailing columns.
drop view if exists dbms_leaderboard;
create view dbms_leaderboard as
select
  player_name,
  coalesce(sum(bronze_found), 0) as bronze_count,
  coalesce(sum(silver_found), 0) as silver_count,
  coalesce(sum(gold_found), 0) as gold_count,
  coalesce(sum(marks_earned), 0) as total_marks,
  coalesce(sum(marks_earned) filter (where mode = 'wordsearch'), 0) as wordsearch_marks,
  coalesce(sum(marks_earned) filter (where mode = 'spelling'), 0) as spelling_marks,
  coalesce(sum(marks_earned) filter (where mode = 'truefalse'), 0) as truefalse_marks,
  coalesce(sum(marks_earned) filter (where mode = 'grouping'), 0) as grouping_marks,
  coalesce(sum(seconds_spent), 0) as total_seconds
from dbms_progress
group by player_name
order by total_marks desc;
