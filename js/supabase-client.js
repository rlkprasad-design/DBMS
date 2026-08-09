// Thin Supabase wrapper. All DBMS Quest tables are prefixed `dbms_` so they
// don't collide with any other app sharing this same Supabase project.
// If config.js is left blank, every function below becomes a no-op - the
// game still works fully offline (see README).
//
// The supabase-js import is loaded lazily (dynamic import), not at the
// top of the module: a static top-level import of a CDN URL would make
// the WHOLE APP fail to load the instant that CDN is unreachable - even
// for a player with no Supabase configured at all. Loading it only when
// SUPABASE_URL/KEY are actually set (and swallowing a failed fetch) is
// what makes "local-only mode" a real, working fallback rather than a
// comment that lies the moment the network misbehaves.
//
// Every exported function below is wrapped in try/catch, not just an
// `{ error }` check on the result: a missing table, a CORS failure, a
// paused/misconfigured project, or a bad URL can make the underlying
// fetch REJECT rather than resolve with an error field. An unhandled
// rejection here previously meant recordRound() could abort silently -
// which, when a caller awaited it before doing anything else, meant
// local UI updates that had nothing to do with Supabase never ran
// either. See main.js's onMarksEarned callback: local marks are now
// tracked and displayed independent of any of this ever succeeding.

import { SUPABASE_URL, SUPABASE_ANON_KEY } from './config.js';

// Maps a find's difficulty tier to the tally key each *-ui.js accumulates
// under during a round, before handing the whole tally to recordRound().
export const TIER_KEY = { easy: 'bronze', medium: 'silver', difficult: 'gold' };

// Caps how much elapsed wall-clock time a single puzzle/set/round
// completion can add to a player's total - without it, leaving a tab open
// (idle, backgrounded, laptop asleep) between starting and finishing one
// round would inflate "time spent" by however long the tab sat open, not
// how long the player was actually engaged.
const MAX_SECONDS_PER_COMPLETION = 60 * 60;

let clientPromise = null;

function getClient() {
  if (!SUPABASE_URL || !SUPABASE_ANON_KEY) return Promise.resolve(null);
  if (!clientPromise) {
    clientPromise = import('https://esm.sh/@supabase/supabase-js@2')
      .then(({ createClient }) => createClient(SUPABASE_URL, SUPABASE_ANON_KEY))
      .catch((err) => {
        console.warn('Supabase client unavailable, running in local-only mode:', err);
        return null;
      });
  }
  return clientPromise;
}

// Logs one completed round (puzzle/set) as a single append-only row,
// pairing everything earned in that round - tier counts and marks - with
// the wall-clock seconds it took, in dbms_progress. A plain insert, not a
// read-modify-write upsert: it can't race with itself the way updating a
// running total could if a player had two tabs open, and it means the
// database keeps a real history instead of only ever remembering "the
// current number" - see the "Append-only progress log" note in
// supabase/schema.sql for why that matters (a row with marks but no
// plausible time behind it is a visible tell, not just a bigger number).
//
// `tally` is { bronze, silver, gold, marks } accumulated locally across
// every find in the round (see each *-ui.js's onGenuineFind/
// checkCompletion) - only the round's own totals are sent, once, at
// completion.
export async function recordRound(playerName, mode, tally, secondsSpent) {
  try {
    const supabase = await getClient();
    if (!supabase) return { localOnly: true };

    const cappedSeconds = Math.max(0, Math.min(secondsSpent, MAX_SECONDS_PER_COMPLETION));
    const { error } = await supabase.from('dbms_progress').insert({
      player_name: playerName,
      mode,
      bronze_found: tally.bronze || 0,
      silver_found: tally.silver || 0,
      gold_found: tally.gold || 0,
      marks_earned: tally.marks || 0,
      seconds_spent: cappedSeconds,
    });
    if (error) console.error('recordRound insert failed:', error.message);
    return { localOnly: false };
  } catch (err) {
    console.warn('recordRound failed unexpectedly, continuing in local-only mode:', err);
    return { localOnly: true };
  }
}

export async function fetchLeaderboard(limit = 50) {
  try {
    const supabase = await getClient();
    if (!supabase) return [];
    const { data, error } = await supabase
      .from('dbms_leaderboard')
      .select(
        'player_name, bronze_count, silver_count, gold_count, total_marks, wordsearch_marks, spelling_marks, truefalse_marks, grouping_marks, total_seconds'
      )
      .order('total_marks', { ascending: false })
      .limit(limit);
    if (error) {
      console.error('fetchLeaderboard failed:', error.message);
      return [];
    }
    return data;
  } catch (err) {
    console.warn('fetchLeaderboard failed unexpectedly:', err);
    return [];
  }
}

// Rounds that earned marks but recorded zero seconds of play - real play
// always takes measurable time, so this is a near-zero-false-positive tell
// that a row was written directly (e.g. via the public anon key) rather
// than played. Not proof of anything on its own - just worth a look. See
// the Scoreboard's "Flagged for review" panel.
export async function fetchSuspiciousActivity(limit = 20) {
  try {
    const supabase = await getClient();
    if (!supabase) return [];
    const { data, error } = await supabase
      .from('dbms_progress')
      .select('player_name, mode, marks_earned, completed_at')
      .eq('is_baseline', false)
      .eq('seconds_spent', 0)
      .gt('marks_earned', 0)
      .order('completed_at', { ascending: false })
      .limit(limit);
    if (error) {
      console.error('fetchSuspiciousActivity failed:', error.message);
      return [];
    }
    return data;
  } catch (err) {
    console.warn('fetchSuspiciousActivity failed unexpectedly:', err);
    return [];
  }
}

export async function flagTerm({ word, meaning, difficulty, sourceMode, flaggedBy }) {
  try {
    const supabase = await getClient();
    if (!supabase) return { localOnly: true };
    const { error } = await supabase.from('dbms_flagged_terms').insert({
      word,
      meaning,
      difficulty,
      source_mode: sourceMode,
      flagged_by: flaggedBy,
    });
    if (error) console.error('flagTerm failed:', error.message);
    return { localOnly: false };
  } catch (err) {
    console.warn('flagTerm failed unexpectedly, continuing in local-only mode:', err);
    return { localOnly: true };
  }
}

export async function fetchFlaggedTerms(limit = 50) {
  try {
    const supabase = await getClient();
    if (!supabase) return [];
    const { data, error } = await supabase
      .from('dbms_flagged_terms')
      .select('*')
      .order('created_at', { ascending: false })
      .limit(limit);
    if (error) {
      console.error('fetchFlaggedTerms failed:', error.message);
      return [];
    }
    return data;
  } catch (err) {
    console.warn('fetchFlaggedTerms failed unexpectedly:', err);
    return [];
  }
}
