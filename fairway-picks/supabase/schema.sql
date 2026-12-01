-- ═════════════════════════════════════════════════════════════════════════════
-- Fore Picks — complete schema for a FRESH Supabase project.
--
-- GENERATED FILE — do not edit. Rebuild with `npm run schema:build`.
-- Source: supabase/migrations/ (001–012, skipping 004).
--
-- Usage: Supabase dashboard → SQL Editor → paste this whole file → Run.
-- Only for a new, empty project. To upgrade an existing database, run the
-- individual migrations instead.
-- ═════════════════════════════════════════════════════════════════════════════

-- ▼▼▼ 001_initial_schema.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Supabase Schema
-- Run this in the Supabase SQL editor (Database → SQL Editor → New Query)
-- ─────────────────────────────────────────────────────────────────────────────

-- Players table (the 5 friends)
CREATE TABLE IF NOT EXISTS players (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT UNIQUE NOT NULL,
  email TEXT UNIQUE,
  is_admin BOOLEAN DEFAULT false,
  created_at TIMESTAMPTZ DEFAULT now()
);

-- Tournaments table
CREATE TABLE IF NOT EXISTS tournaments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  course TEXT,
  date DATE,
  status TEXT DEFAULT 'upcoming', -- upcoming | active | finalized
  draft_order TEXT[], -- ordered list of player names for snake draft
  created_at TIMESTAMPTZ DEFAULT now()
);

-- Picks table (each player's 4 golfers per tournament)
CREATE TABLE IF NOT EXISTS picks (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tournament_id UUID REFERENCES tournaments(id) ON DELETE CASCADE,
  player_name TEXT NOT NULL,
  golfer_name TEXT NOT NULL,
  pick_order INTEGER NOT NULL, -- 1-4
  created_at TIMESTAMPTZ DEFAULT now(),
  UNIQUE(tournament_id, player_name, pick_order)
);

-- Tournament results (finalized scores per player per tournament)
CREATE TABLE IF NOT EXISTS results (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tournament_id UUID REFERENCES tournaments(id) ON DELETE CASCADE,
  player_name TEXT NOT NULL,
  total_score INTEGER, -- strokes relative to par
  rank INTEGER,
  has_winner BOOLEAN DEFAULT false,
  has_top3 BOOLEAN DEFAULT false,
  money_won INTEGER DEFAULT 0, -- in dollars, can be negative
  created_at TIMESTAMPTZ DEFAULT now(),
  UNIQUE(tournament_id, player_name)
);

-- Season money summary (running totals)
CREATE TABLE IF NOT EXISTS season_money (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  player_name TEXT UNIQUE NOT NULL,
  total INTEGER DEFAULT 0,
  updated_at TIMESTAMPTZ DEFAULT now()
);

-- Seed players
INSERT INTO players (name, is_admin) VALUES
  ('Eric', true),
  ('Max', false),
  ('Hayden', false),
  ('Andrew', false),
  ('Brennan', false)
ON CONFLICT (name) DO NOTHING;

-- Seed season money rows
INSERT INTO season_money (player_name, total) VALUES
  ('Eric', 0), ('Max', 0), ('Hayden', 0), ('Andrew', 0), ('Brennan', 0)
ON CONFLICT (player_name) DO NOTHING;

-- ─── Row Level Security ───────────────────────────────────────────────────────
-- Enable RLS but keep public read access so anyone with the URL can view
ALTER TABLE players ENABLE ROW LEVEL SECURITY;
ALTER TABLE tournaments ENABLE ROW LEVEL SECURITY;
ALTER TABLE picks ENABLE ROW LEVEL SECURITY;
ALTER TABLE results ENABLE ROW LEVEL SECURITY;
ALTER TABLE season_money ENABLE ROW LEVEL SECURITY;

-- Public read for everything
CREATE POLICY "public_read_players" ON players FOR SELECT USING (true);
CREATE POLICY "public_read_tournaments" ON tournaments FOR SELECT USING (true);
CREATE POLICY "public_read_picks" ON picks FOR SELECT USING (true);
CREATE POLICY "public_read_results" ON results FOR SELECT USING (true);
CREATE POLICY "public_read_season" ON season_money FOR SELECT USING (true);

-- Write access: allow anon (we use a simple name-based "login", not Supabase Auth)
-- In production you can tighten this with Supabase Auth magic links
CREATE POLICY "anon_write_tournaments" ON tournaments FOR ALL USING (true);
CREATE POLICY "anon_write_picks" ON picks FOR ALL USING (true);
CREATE POLICY "anon_write_results" ON results FOR ALL USING (true);
CREATE POLICY "anon_write_season" ON season_money FOR ALL USING (true);

-- ▼▼▼ 002_auth.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Auth Migration
-- Adds profiles and player_aliases tables for Supabase Auth integration.
-- Run after 001_initial_schema.sql
-- ─────────────────────────────────────────────────────────────────────────────

-- ── Profiles ─────────────────────────────────────────────────────────────────
-- One row per authenticated user. display_name is what shows in the app.
CREATE TABLE IF NOT EXISTS profiles (
  id           UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name TEXT NOT NULL,
  email        TEXT NOT NULL,
  is_admin     BOOLEAN DEFAULT false,
  created_at   TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Profiles are publicly readable"
  ON profiles FOR SELECT USING (true);

CREATE POLICY "Users can insert their own profile"
  ON profiles FOR INSERT WITH CHECK (auth.uid() = id);

CREATE POLICY "Users can update their own profile"
  ON profiles FOR UPDATE USING (auth.uid() = id);

-- ── Player Aliases ────────────────────────────────────────────────────────────
-- Maps an auth user to a legacy player_name (e.g., "Eric", "Max").
-- When an existing league member signs up, they claim their historical name here.
-- This preserves all picks/results/season_money tied to that player_name.
CREATE TABLE IF NOT EXISTS player_aliases (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  player_name TEXT NOT NULL,
  created_at  TIMESTAMPTZ DEFAULT now(),
  UNIQUE(player_name)   -- each legacy name can only be claimed once
);

ALTER TABLE player_aliases ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Aliases are publicly readable"
  ON player_aliases FOR SELECT USING (true);

CREATE POLICY "Users can insert their own alias"
  ON player_aliases FOR INSERT WITH CHECK (auth.uid() = user_id);

-- ▼▼▼ 003_multi_league.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Multi-League Migration
-- Adds leagues, league_members, golfer_results tables.
-- Adds league_id + rules_snapshot to tournaments.
-- Creates a "founding league" for the original friend group so all existing
-- history is preserved under a real league row.
-- Run after 002_auth.sql
-- ─────────────────────────────────────────────────────────────────────────────

-- ── golfer_results ────────────────────────────────────────────────────────────
-- Referenced in page.tsx but was missing from the initial schema migration.
CREATE TABLE IF NOT EXISTS golfer_results (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tournament_id UUID REFERENCES tournaments(id) ON DELETE CASCADE,
  player_name   TEXT NOT NULL,
  golfer_name   TEXT NOT NULL,
  position      TEXT,
  score         INTEGER,
  adj_score     INTEGER,
  status        TEXT DEFAULT 'active',   -- 'active' | 'cut' | 'wd'
  rounds        INTEGER[],               -- [R1, R2, R3, R4] strokes
  created_at    TIMESTAMPTZ DEFAULT now(),
  UNIQUE(tournament_id, player_name, golfer_name)
);

ALTER TABLE golfer_results ENABLE ROW LEVEL SECURITY;
CREATE POLICY "golfer_results are publicly readable" ON golfer_results FOR SELECT USING (true);
CREATE POLICY "golfer_results anon insert"           ON golfer_results FOR INSERT WITH CHECK (true);
CREATE POLICY "golfer_results anon update"           ON golfer_results FOR UPDATE USING (true);
CREATE POLICY "golfer_results anon delete"           ON golfer_results FOR DELETE USING (true);

-- ── leagues ───────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS leagues (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name             TEXT NOT NULL,
  invite_code      TEXT NOT NULL UNIQUE,
  commissioner_id  UUID REFERENCES profiles(id) ON DELETE SET NULL,
  rules            JSONB NOT NULL DEFAULT '{
    "picks_per_player": 4,
    "draft_format": "snake",
    "scoring": {"weekly_winner": 10, "outright_winner": 10, "top3_bonus": 5},
    "penalties": {"cut_handling": "average", "wd_handling": "use_actual"},
    "multipliers": {"major": 1},
    "tiebreaker": "best_position"
  }'::jsonb,
  created_at       TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE leagues ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Leagues are publicly readable" ON leagues FOR SELECT USING (true);
CREATE POLICY "Authenticated users can create leagues" ON leagues FOR INSERT WITH CHECK (auth.uid() IS NOT NULL);
CREATE POLICY "Commissioner can update league"         ON leagues FOR UPDATE USING (auth.uid() = commissioner_id);

-- ── league_members ────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS league_members (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  league_id  UUID NOT NULL REFERENCES leagues(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  joined_at  TIMESTAMPTZ DEFAULT now(),
  UNIQUE(league_id, user_id)
);

ALTER TABLE league_members ENABLE ROW LEVEL SECURITY;
CREATE POLICY "League members are publicly readable" ON league_members FOR SELECT USING (true);
CREATE POLICY "Authenticated users can join leagues" ON league_members FOR INSERT WITH CHECK (auth.uid() = user_id);
CREATE POLICY "Members can leave leagues"            ON league_members FOR DELETE USING (auth.uid() = user_id);

-- ── Add league_id + rules_snapshot to tournaments ─────────────────────────────
ALTER TABLE tournaments
  ADD COLUMN IF NOT EXISTS league_id      UUID REFERENCES leagues(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS rules_snapshot JSONB;   -- frozen copy of rules at activation time

-- ── Founding League ───────────────────────────────────────────────────────────
-- Creates a league for the original private group (Eric, Max, Hayden, Andrew,
-- Brennan, Chase) so all existing tournament history is preserved.
-- The commissioner_id is left NULL until one of the founding members claims it.
INSERT INTO leagues (id, name, invite_code, commissioner_id, rules)
VALUES (
  '00000000-0000-0000-0000-000000000001',
  'The Original League',
  'EAGLE1',
  NULL,
  '{
    "picks_per_player": 4,
    "draft_format": "snake",
    "scoring": {"weekly_winner": 10, "outright_winner": 10, "top3_bonus": 5},
    "penalties": {"cut_handling": "average", "wd_handling": "use_actual"},
    "multipliers": {"major": 1},
    "tiebreaker": "best_position"
  }'::jsonb
)
ON CONFLICT (id) DO NOTHING;

-- Associate all existing tournaments with the founding league
UPDATE tournaments
  SET league_id = '00000000-0000-0000-0000-000000000001'
WHERE league_id IS NULL;

-- ▼▼▼ 005_add_missing_columns.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Migration 005: Add missing columns
--
-- WHAT THIS DOES:
--   1. Adds `is_major` (BOOLEAN) to tournaments — used by the league-data API
--      when joining results to tournament rows. Without this column, PostgREST
--      returns a 400 error and the API silently returns empty results/history.
--
--   2. Adds `golfers_cut` (INTEGER) to results — tracks how many of a player's
--      golfers were cut in a tournament. Written during finalize, read in stats.
--
--   3. Back-fills any tournaments that have a NULL league_id so they are
--      associated with the founding league and appear in the History tab.
--
-- RUN THIS in: Supabase Dashboard → SQL Editor → New Query → Run
-- It is safe to run multiple times (IF NOT EXISTS / ON CONFLICT guards).
-- ─────────────────────────────────────────────────────────────────────────────

-- 1. Add is_major to tournaments (safe if already exists)
ALTER TABLE tournaments
  ADD COLUMN IF NOT EXISTS is_major BOOLEAN NOT NULL DEFAULT false;

-- 2. Add golfers_cut to results (safe if already exists)
ALTER TABLE results
  ADD COLUMN IF NOT EXISTS golfers_cut INTEGER NOT NULL DEFAULT 0;

-- 3. Associate any un-linked tournaments with the founding league
--    (covers tournaments created before the league_id column existed)
UPDATE tournaments
  SET league_id = '00000000-0000-0000-0000-000000000001'
  WHERE league_id IS NULL;

-- ▼▼▼ 006_league_isolation.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Migration 006: Custom league isolation
--
-- WHAT THIS DOES:
--   1. Adds `is_public_view` to `leagues`. When TRUE, non-members can read the
--      league's tournaments/picks/results (the EAGLE1 /view/EAGLE1 use case).
--      When FALSE (default for new custom leagues), only members can read.
--
--   2. Grandfathers "The Original League" (EAGLE1) as is_public_view = true so
--      existing shareable view links keep working and no history is hidden.
--
--   3. Replaces the permissive public-read / anon-write RLS policies on
--      `tournaments`, `picks`, `results`, `golfer_results`, `season_money`,
--      and `league_members` with membership-scoped policies. This is the
--      database-level enforcement that prevents a custom league from ever
--      querying or touching another league's data.
--
-- DATA SAFETY:
--   * This migration is ADDITIVE and RLS-only. No existing row is modified,
--     moved, or deleted.
--   * All queries that reach this database through the service_role key
--     (server API routes) continue to work — service_role bypasses RLS.
--   * The migration runs inside a single transaction — any failure mid-way
--     rolls back everything.
--   * It is idempotent: re-running the file has the same end state.
--
-- RUN INSTRUCTIONS:
--   1. First, run verification/006_preflight.sql and save the output.
--   2. Open Supabase Dashboard → SQL Editor → New Query.
--   3. Paste this entire file, click Run.
--   4. Then run verification/006_postflight.sql and confirm every row count
--      matches the pre-flight numbers exactly.
-- ─────────────────────────────────────────────────────────────────────────────

BEGIN;

-- ── 1. Schema: is_public_view on leagues ─────────────────────────────────────
ALTER TABLE leagues
  ADD COLUMN IF NOT EXISTS is_public_view BOOLEAN NOT NULL DEFAULT false;

-- ── 2. Grandfather the founding league ───────────────────────────────────────
-- EAGLE1 keeps its public viewability so /view/EAGLE1 bookmarks stay working.
UPDATE leagues
   SET is_public_view = true
 WHERE id = '00000000-0000-0000-0000-000000000001';

-- ── 3. Drop the permissive legacy policies ───────────────────────────────────
-- These are being replaced with membership-scoped equivalents below.
DROP POLICY IF EXISTS "public_read_tournaments"  ON tournaments;
DROP POLICY IF EXISTS "anon_write_tournaments"   ON tournaments;
DROP POLICY IF EXISTS "public_read_picks"        ON picks;
DROP POLICY IF EXISTS "anon_write_picks"         ON picks;
DROP POLICY IF EXISTS "public_read_results"      ON results;
DROP POLICY IF EXISTS "anon_write_results"       ON results;
DROP POLICY IF EXISTS "public_read_season"       ON season_money;
DROP POLICY IF EXISTS "anon_write_season"        ON season_money;
DROP POLICY IF EXISTS "golfer_results are publicly readable" ON golfer_results;
DROP POLICY IF EXISTS "golfer_results anon insert"           ON golfer_results;
DROP POLICY IF EXISTS "golfer_results anon update"           ON golfer_results;
DROP POLICY IF EXISTS "golfer_results anon delete"           ON golfer_results;
DROP POLICY IF EXISTS "League members are publicly readable" ON league_members;

-- Also drop any re-runs of the new policies so this file is idempotent:
DROP POLICY IF EXISTS "tournaments_select_member_or_public" ON tournaments;
DROP POLICY IF EXISTS "tournaments_insert_member"           ON tournaments;
DROP POLICY IF EXISTS "tournaments_update_member"           ON tournaments;
DROP POLICY IF EXISTS "tournaments_delete_member"           ON tournaments;
DROP POLICY IF EXISTS "picks_select_member_or_public"       ON picks;
DROP POLICY IF EXISTS "picks_insert_member"                 ON picks;
DROP POLICY IF EXISTS "picks_update_member"                 ON picks;
DROP POLICY IF EXISTS "picks_delete_member"                 ON picks;
DROP POLICY IF EXISTS "results_select_member_or_public"     ON results;
DROP POLICY IF EXISTS "results_insert_member"               ON results;
DROP POLICY IF EXISTS "results_update_member"               ON results;
DROP POLICY IF EXISTS "results_delete_member"               ON results;
DROP POLICY IF EXISTS "golfer_results_select_member_or_public" ON golfer_results;
DROP POLICY IF EXISTS "golfer_results_insert_member"        ON golfer_results;
DROP POLICY IF EXISTS "golfer_results_update_member"        ON golfer_results;
DROP POLICY IF EXISTS "golfer_results_delete_member"        ON golfer_results;
DROP POLICY IF EXISTS "season_money_select_public"          ON season_money;
DROP POLICY IF EXISTS "season_money_write_founding_member"  ON season_money;
DROP POLICY IF EXISTS "league_members_select_self_leagues"  ON league_members;

-- ── 4. tournaments: read if member or league is public_view ──────────────────
CREATE POLICY "tournaments_select_member_or_public" ON tournaments
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM leagues l
       WHERE l.id = tournaments.league_id
         AND l.is_public_view = true
    )
    OR EXISTS (
      SELECT 1 FROM league_members m
       WHERE m.league_id = tournaments.league_id
         AND m.user_id  = auth.uid()
    )
  );

-- Write: only authenticated members of that league.
CREATE POLICY "tournaments_insert_member" ON tournaments
  FOR INSERT WITH CHECK (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1 FROM league_members m
       WHERE m.league_id = tournaments.league_id
         AND m.user_id  = auth.uid()
    )
  );

CREATE POLICY "tournaments_update_member" ON tournaments
  FOR UPDATE USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1 FROM league_members m
       WHERE m.league_id = tournaments.league_id
         AND m.user_id  = auth.uid()
    )
  );

CREATE POLICY "tournaments_delete_member" ON tournaments
  FOR DELETE USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1 FROM league_members m
       WHERE m.league_id = tournaments.league_id
         AND m.user_id  = auth.uid()
    )
  );

-- ── 5. picks: scoped by the parent tournament's league ───────────────────────
CREATE POLICY "picks_select_member_or_public" ON picks
  FOR SELECT USING (
    EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN leagues     l ON l.id = t.league_id
       WHERE t.id = picks.tournament_id
         AND (
           l.is_public_view = true
           OR EXISTS (
             SELECT 1 FROM league_members m
              WHERE m.league_id = t.league_id
                AND m.user_id  = auth.uid()
           )
         )
    )
  );

CREATE POLICY "picks_insert_member" ON picks
  FOR INSERT WITH CHECK (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = picks.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

CREATE POLICY "picks_update_member" ON picks
  FOR UPDATE USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = picks.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

CREATE POLICY "picks_delete_member" ON picks
  FOR DELETE USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = picks.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

-- ── 6. results: same pattern as picks ────────────────────────────────────────
CREATE POLICY "results_select_member_or_public" ON results
  FOR SELECT USING (
    EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN leagues     l ON l.id = t.league_id
       WHERE t.id = results.tournament_id
         AND (
           l.is_public_view = true
           OR EXISTS (
             SELECT 1 FROM league_members m
              WHERE m.league_id = t.league_id
                AND m.user_id  = auth.uid()
           )
         )
    )
  );

CREATE POLICY "results_insert_member" ON results
  FOR INSERT WITH CHECK (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = results.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

CREATE POLICY "results_update_member" ON results
  FOR UPDATE USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = results.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

CREATE POLICY "results_delete_member" ON results
  FOR DELETE USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = results.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

-- ── 7. golfer_results: same pattern as picks ─────────────────────────────────
CREATE POLICY "golfer_results_select_member_or_public" ON golfer_results
  FOR SELECT USING (
    EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN leagues     l ON l.id = t.league_id
       WHERE t.id = golfer_results.tournament_id
         AND (
           l.is_public_view = true
           OR EXISTS (
             SELECT 1 FROM league_members m
              WHERE m.league_id = t.league_id
                AND m.user_id  = auth.uid()
           )
         )
    )
  );

CREATE POLICY "golfer_results_insert_member" ON golfer_results
  FOR INSERT WITH CHECK (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = golfer_results.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

CREATE POLICY "golfer_results_update_member" ON golfer_results
  FOR UPDATE USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = golfer_results.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

CREATE POLICY "golfer_results_delete_member" ON golfer_results
  FOR DELETE USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
        FROM tournaments t
        JOIN league_members m ON m.league_id = t.league_id
       WHERE t.id       = golfer_results.tournament_id
         AND m.user_id  = auth.uid()
    )
  );

-- ── 8. season_money: legacy table, founding-league-only data ─────────────────
-- Keep public SELECT (the founding league is public_view) but restrict writes
-- to authenticated members of the founding league.
CREATE POLICY "season_money_select_public" ON season_money
  FOR SELECT USING (true);

CREATE POLICY "season_money_write_founding_member" ON season_money
  FOR ALL USING (
    auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1 FROM league_members m
       WHERE m.league_id = '00000000-0000-0000-0000-000000000001'
         AND m.user_id  = auth.uid()
    )
  );

-- ── 9. league_members: only see memberships in leagues you belong to ─────────
-- Prevents a stranger from enumerating who is in a private league.
-- (The /view/EAGLE1 page reads membership via the service-role API route.)
CREATE POLICY "league_members_select_self_leagues" ON league_members
  FOR SELECT USING (
    user_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM league_members m2
       WHERE m2.league_id = league_members.league_id
         AND m2.user_id  = auth.uid()
    )
  );

-- ── 10. Index support for the new RLS subqueries ─────────────────────────────
-- league_members(league_id, user_id) already unique (migration 003).
-- tournaments(league_id) benefits from an explicit index for RLS joins.
CREATE INDEX IF NOT EXISTS tournaments_league_id_idx ON tournaments(league_id);

COMMIT;

-- ─────────────────────────────────────────────────────────────────────────────
-- DONE. Now run verification/006_postflight.sql and confirm all row counts
-- match the pre-flight baseline exactly.
-- ─────────────────────────────────────────────────────────────────────────────

-- ▼▼▼ 007_fix_league_members_rls_recursion.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Migration 007: Fix infinite recursion in league_members RLS
--
-- WHAT THIS DOES:
--   Migration 006 added `league_members_select_self_leagues`, which contained
--   a self-referencing EXISTS subquery on `league_members`. Postgres evaluates
--   the SELECT policy whenever the table is queried (including the implicit
--   SELECT that supabase-js does after an INSERT/UPSERT), causing:
--
--     ERROR: infinite recursion detected in policy for relation "league_members"
--
--   This migration replaces the bad policy with one that uses a
--   SECURITY DEFINER helper function. The function runs with the owner's
--   privileges and therefore bypasses RLS, so the internal lookup doesn't
--   re-trigger the policy.
--
-- DATA SAFETY:
--   * RLS-only change, no row is modified, moved, or deleted.
--   * Transactional — all-or-nothing.
--   * Idempotent — safe to re-run.
--
-- RUN INSTRUCTIONS:
--   Paste this entire file into the Supabase SQL editor and Run.
--   Then run the verification query at the bottom.
-- ─────────────────────────────────────────────────────────────────────────────

BEGIN;

-- ── 1. Drop the broken policy ───────────────────────────────────────────────
DROP POLICY IF EXISTS "league_members_select_self_leagues" ON league_members;

-- ── 2. Helper function that bypasses RLS ────────────────────────────────────
-- SECURITY DEFINER runs the body as the function owner (postgres superuser),
-- so its internal query against league_members is not subject to RLS and
-- cannot recurse. STABLE lets the planner cache the result within a query.
-- Marked as search_path-safe via the SET to prevent a schema hijack attack.
CREATE OR REPLACE FUNCTION public.is_league_member(
  p_league_id uuid,
  p_user_id   uuid
) RETURNS boolean
  LANGUAGE sql
  SECURITY DEFINER
  STABLE
  SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.league_members
     WHERE league_id = p_league_id
       AND user_id   = p_user_id
  );
$$;

-- Grant execute to the roles that run RLS checks.
GRANT EXECUTE ON FUNCTION public.is_league_member(uuid, uuid) TO anon, authenticated;

-- ── 3. New recursion-free SELECT policy ─────────────────────────────────────
-- A user can see a league_members row if:
--   (a) it's their own row (user_id = auth.uid()), OR
--   (b) they're a member of the same league — checked via the helper.
CREATE POLICY "league_members_select_self_or_peers" ON league_members
  FOR SELECT USING (
    user_id = auth.uid()
    OR public.is_league_member(league_id, auth.uid())
  );

COMMIT;

-- ─────────────────────────────────────────────────────────────────────────────
-- VERIFICATION — run this after the migration above to confirm it applied.
-- Row counts must still match the baseline; the broken policy is gone;
-- the new policy + function exist.
-- ─────────────────────────────────────────────────────────────────────────────
SELECT
  'league_members_select_self_leagues dropped' AS check_name,
  NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public'
       AND tablename  = 'league_members'
       AND policyname = 'league_members_select_self_leagues'
  ) AS passed
UNION ALL
SELECT
  'league_members_select_self_or_peers exists',
  EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public'
       AND tablename  = 'league_members'
       AND policyname = 'league_members_select_self_or_peers'
  )
UNION ALL
SELECT
  'is_league_member() function exists',
  EXISTS (
    SELECT 1 FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname = 'is_league_member'
  )
UNION ALL
SELECT
  'founding league has members',
  (SELECT COUNT(*) FROM league_members
    WHERE league_id = '00000000-0000-0000-0000-000000000001') >= 3;

-- ▼▼▼ 008_security.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Migration 008: Security lockdown
--
-- WHAT THIS DOES:
--   1. profiles: adds WITH CHECK to the self-update policy and locks the
--      is_admin column at the SQL-privilege level so no anon-key client can
--      grant itself admin (previously any signed-in user could set
--      is_admin = true on their own row).
--   2. leagues: replaces the public SELECT (USING true) — which let anyone
--      enumerate every league's invite code — with member-or-commissioner
--      visibility. Guest/public reads go through the service-role API, which
--      redacts invite codes for non-members. Binds INSERT to the creator
--      (commissioner_id must be auth.uid()) and adds a commissioner DELETE
--      policy.
--   3. league_members: joining now requires knowing the invite code, enforced
--      in the database via the SECURITY DEFINER function
--      join_league_by_code(). Direct INSERT is only allowed for a league's
--      commissioner adding themself (the create-league flow). Adds a
--      commissioner DELETE policy (remove member) alongside the existing
--      self-delete (leave league).
--   4. player_aliases: adds the UNIQUE(user_id) constraint the app's upserts
--      have always assumed (onConflict: 'user_id'), plus self UPDATE/DELETE
--      policies.
--   5. Backfills: is_admin for the users aliased to Eric/Chase (the client
--      will no longer write this flag itself), and the founding league's
--      commissioner (the user aliased to Chase) so commissioner-gated
--      actions — including the rules editor, which has silently never worked
--      for the founding league — function.
--
-- DATA SAFETY:
--   * Begins with backup snapshots of every table it touches.
--   * The only row updates are the two additive backfills (is_admin,
--     commissioner_id) plus an idempotent re-assert of the founding league's
--     is_public_view. No row is deleted.
--   * Transactional and idempotent.
--
-- RUN INSTRUCTIONS:
--   1. Run verification/008_preflight.sql first and save the output.
--   2. Paste this entire file into the Supabase SQL editor and Run.
--   3. Run verification/008_postflight.sql and compare.
-- ─────────────────────────────────────────────────────────────────────────────

BEGIN;

-- ── 0. Backup snapshots ──────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS backup_profiles_008       AS SELECT * FROM profiles;
CREATE TABLE IF NOT EXISTS backup_leagues_008        AS SELECT * FROM leagues;
CREATE TABLE IF NOT EXISTS backup_league_members_008 AS SELECT * FROM league_members;
CREATE TABLE IF NOT EXISTS backup_player_aliases_008 AS SELECT * FROM player_aliases;

-- ── 0b. Live-DB drift cleanup ────────────────────────────────────────────────
-- The production database accumulated ad-hoc policies that exist in no
-- migration file. Policies OR together, so any permissive stray silently
-- defeats the scoped policies below. Found during the pre-apply audit:
--   * anon_write_golfer_results — FOR ALL USING (true): golfer_results was
--     world-WRITABLE despite migration 006's member-scoped policies.
--   * leagues_select / members_select / aliases_select — USING (true) reads
--     for authenticated that would defeat this migration's lockdowns.
--   * public_read_golfer_results, profiles_select/insert/update,
--     members_insert, aliases_write — redundant duplicates of policies that
--     already exist (or that this migration recreates properly).
DROP POLICY IF EXISTS "anon_write_golfer_results"  ON golfer_results;
DROP POLICY IF EXISTS "public_read_golfer_results" ON golfer_results;
DROP POLICY IF EXISTS "leagues_select"             ON leagues;
DROP POLICY IF EXISTS "members_select"             ON league_members;
DROP POLICY IF EXISTS "members_insert"             ON league_members;
DROP POLICY IF EXISTS "aliases_select"             ON player_aliases;
DROP POLICY IF EXISTS "aliases_write"              ON player_aliases;
DROP POLICY IF EXISTS "profiles_select"            ON profiles;
DROP POLICY IF EXISTS "profiles_insert"            ON profiles;
DROP POLICY IF EXISTS "profiles_update"            ON profiles;

-- ── 1. profiles: self-update only, is_admin unwritable via API roles ─────────
DROP POLICY IF EXISTS "Users can update their own profile" ON profiles;
CREATE POLICY "Users can update their own profile" ON profiles
  FOR UPDATE
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

-- Column-level lockdown: the anon/authenticated roles may only touch the
-- columns the app legitimately writes. is_admin is excluded, so even a policy
-- bug can never allow self-promotion. (SELECT/DELETE privileges untouched.)
-- (id stays in the UPDATE grant because PostgREST upserts include every
-- payload column in the ON CONFLICT SET list; the WITH CHECK above still
-- pins the row to auth.uid().)
REVOKE INSERT, UPDATE ON profiles FROM anon, authenticated;
GRANT INSERT (id, display_name, email) ON profiles TO authenticated;
GRANT UPDATE (id, display_name, email) ON profiles TO authenticated;

-- Backfill: the two historical admins, previously self-asserted client-side.
UPDATE profiles
   SET is_admin = true
 WHERE id IN (
   SELECT user_id FROM player_aliases WHERE player_name IN ('Eric', 'Chase')
 );

-- ── 2. leagues: no more public enumeration ───────────────────────────────────
DROP POLICY IF EXISTS "Leagues are publicly readable"          ON leagues;
DROP POLICY IF EXISTS "Authenticated users can create leagues" ON leagues;
DROP POLICY IF EXISTS "Commissioner can update league"         ON leagues;
DROP POLICY IF EXISTS "leagues_select_member_or_commissioner"  ON leagues;
DROP POLICY IF EXISTS "leagues_insert_as_commissioner"         ON leagues;
DROP POLICY IF EXISTS "leagues_update_commissioner"            ON leagues;
DROP POLICY IF EXISTS "leagues_delete_commissioner"            ON leagues;

CREATE POLICY "leagues_select_member_or_commissioner" ON leagues
  FOR SELECT USING (
    commissioner_id = auth.uid()
    OR public.is_league_member(id, auth.uid())
  );

-- Creating a league binds the creator as commissioner — you cannot create a
-- league on someone else's behalf.
CREATE POLICY "leagues_insert_as_commissioner" ON leagues
  FOR INSERT WITH CHECK (
    auth.uid() IS NOT NULL AND commissioner_id = auth.uid()
  );

CREATE POLICY "leagues_update_commissioner" ON leagues
  FOR UPDATE
  USING (auth.uid() = commissioner_id)
  WITH CHECK (auth.uid() = commissioner_id);

CREATE POLICY "leagues_delete_commissioner" ON leagues
  FOR DELETE USING (auth.uid() = commissioner_id);

-- Founding-league backfills (idempotent):
--   * commissioner = the user aliased to Chase (repo owner). Eric keeps
--     platform admin via profiles.is_admin.
--   * is_public_view stays true (guests can watch, never write).
UPDATE leagues
   SET commissioner_id = (
     SELECT user_id FROM player_aliases WHERE player_name = 'Chase' LIMIT 1
   )
 WHERE id = '00000000-0000-0000-0000-000000000001'
   AND commissioner_id IS NULL;

UPDATE leagues
   SET is_public_view = true
 WHERE id = '00000000-0000-0000-0000-000000000001'
   AND is_public_view = false;

-- ── 3. league_members: join only via invite code (or commissioner self-join) ─
DROP POLICY IF EXISTS "Authenticated users can join leagues"   ON league_members;
DROP POLICY IF EXISTS "league_members_insert_commissioner_self" ON league_members;
DROP POLICY IF EXISTS "league_members_delete_commissioner"      ON league_members;

-- Direct INSERT is reserved for the create-league flow: the commissioner
-- adding themself. Everyone else joins through join_league_by_code(), which
-- runs as SECURITY DEFINER and bypasses this policy after validating the code.
CREATE POLICY "league_members_insert_commissioner_self" ON league_members
  FOR INSERT WITH CHECK (
    auth.uid() = user_id
    AND EXISTS (
      SELECT 1 FROM leagues l
       WHERE l.id = league_members.league_id
         AND l.commissioner_id = auth.uid()
    )
  );

-- Commissioner can remove members ("Members can leave leagues" self-delete
-- from migration 003 remains in place).
CREATE POLICY "league_members_delete_commissioner" ON league_members
  FOR DELETE USING (
    EXISTS (
      SELECT 1 FROM leagues l
       WHERE l.id = league_members.league_id
         AND l.commissioner_id = auth.uid()
    )
  );

-- Membership lookups by user ("my leagues") get a proper index — the existing
-- UNIQUE(league_id, user_id) can't serve user_id-leading scans.
CREATE INDEX IF NOT EXISTS league_members_user_id_idx ON league_members(user_id);

-- ── 4. join_league_by_code() ─────────────────────────────────────────────────
-- The one sanctioned way to join a league: present a valid invite code.
-- SECURITY DEFINER so it can read leagues and insert membership regardless of
-- the caller's RLS visibility. Raises on bad codes; idempotent on re-join.
CREATE OR REPLACE FUNCTION public.join_league_by_code(p_code text)
RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  v_league leagues%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'authentication required';
  END IF;

  SELECT * INTO v_league
    FROM leagues l
   WHERE upper(l.invite_code) = upper(trim(p_code));

  IF NOT FOUND THEN
    RAISE EXCEPTION 'invalid invite code';
  END IF;

  INSERT INTO league_members (league_id, user_id)
  VALUES (v_league.id, auth.uid())
  ON CONFLICT (league_id, user_id) DO NOTHING;

  RETURN jsonb_build_object('league_id', v_league.id, 'league_name', v_league.name);
END;
$$;

REVOKE ALL ON FUNCTION public.join_league_by_code(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.join_league_by_code(text) TO authenticated;

-- ── 5. player_aliases: make the app's upserts actually work ──────────────────
-- The app has always written aliases with onConflict: 'user_id', but only
-- UNIQUE(player_name) existed — those upserts could never resolve conflicts.
-- Preflight (verification/008_preflight.sql) confirms no duplicate user_ids.
DO $$
BEGIN
  IF EXISTS (
    SELECT user_id FROM player_aliases GROUP BY user_id HAVING COUNT(*) > 1
  ) THEN
    RAISE EXCEPTION 'player_aliases has duplicate user_id rows — resolve before adding UNIQUE(user_id)';
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS player_aliases_user_id_key ON player_aliases(user_id);

DROP POLICY IF EXISTS "player_aliases_update_self" ON player_aliases;
DROP POLICY IF EXISTS "player_aliases_delete_self" ON player_aliases;

CREATE POLICY "player_aliases_update_self" ON player_aliases
  FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "player_aliases_delete_self" ON player_aliases
  FOR DELETE USING (auth.uid() = user_id);

COMMIT;

-- ─────────────────────────────────────────────────────────────────────────────
-- DONE. Run verification/008_postflight.sql to confirm.
-- ─────────────────────────────────────────────────────────────────────────────

-- ▼▼▼ 009_season_money_league.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Migration 009: League-scoped season money
--
-- WHAT THIS DOES:
--   season_money was a single global table keyed only by player_name — two
--   leagues with a member named "Max" would share one money row, and any
--   founding member could overwrite the founding league's totals from a
--   custom league. This migration:
--     1. Adds league_id (FK → leagues) and backfills every existing row to
--        the founding league (the only league that has ever written here).
--     2. Replaces UNIQUE(player_name) with UNIQUE(league_id, player_name).
--     3. Replaces the global-read / founding-member-write RLS with
--        league-scoped policies (read if member or league is public-view;
--        write only if member of that league).
--
-- DATA SAFETY:
--   * Begins with a full backup snapshot (backup_season_money_009).
--   * The only UPDATE is the additive league_id backfill. No row is deleted;
--     no total is changed. Preflight/postflight scripts snapshot every
--     player's total for comparison.
--   * Transactional and idempotent.
--
-- RUN INSTRUCTIONS:
--   1. Run verification/009_preflight.sql first and save the output.
--   2. Paste this file into the Supabase SQL editor and Run.
--   3. Run verification/009_postflight.sql — totals must match exactly.
-- ─────────────────────────────────────────────────────────────────────────────

BEGIN;

-- ── 0. Backup snapshot ───────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS backup_season_money_009 AS SELECT * FROM season_money;

-- ── 1. Add league_id and backfill to the founding league ─────────────────────
ALTER TABLE season_money
  ADD COLUMN IF NOT EXISTS league_id UUID REFERENCES leagues(id) ON DELETE CASCADE;

UPDATE season_money
   SET league_id = '00000000-0000-0000-0000-000000000001'
 WHERE league_id IS NULL;

ALTER TABLE season_money
  ALTER COLUMN league_id SET NOT NULL;

-- ── 2. Uniqueness: per league, not global ────────────────────────────────────
ALTER TABLE season_money
  DROP CONSTRAINT IF EXISTS season_money_player_name_key;

-- Named index so the app can upsert with onConflict: 'league_id,player_name'.
CREATE UNIQUE INDEX IF NOT EXISTS season_money_league_player_key
  ON season_money(league_id, player_name);

-- ── 3. League-scoped RLS ─────────────────────────────────────────────────────
DROP POLICY IF EXISTS "season_money_select_public"         ON season_money;
DROP POLICY IF EXISTS "season_money_write_founding_member" ON season_money;
DROP POLICY IF EXISTS "season_money_select_member_or_public" ON season_money;
DROP POLICY IF EXISTS "season_money_write_member"            ON season_money;

CREATE POLICY "season_money_select_member_or_public" ON season_money
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM leagues l
       WHERE l.id = season_money.league_id
         AND l.is_public_view = true
    )
    OR public.is_league_member(league_id, auth.uid())
  );

CREATE POLICY "season_money_write_member" ON season_money
  FOR ALL
  USING (
    auth.uid() IS NOT NULL
    AND public.is_league_member(league_id, auth.uid())
  )
  WITH CHECK (
    auth.uid() IS NOT NULL
    AND public.is_league_member(league_id, auth.uid())
  );

COMMIT;

-- ─────────────────────────────────────────────────────────────────────────────
-- DONE. Run verification/009_postflight.sql — every player total must match
-- the preflight snapshot exactly.
-- ─────────────────────────────────────────────────────────────────────────────

-- ▼▼▼ 010_rules_alignment.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Migration 010: Rules snapshot backfill
--
-- WHAT THIS DOES:
--   Backfills tournaments.rules_snapshot (frozen copy of the league rules at
--   activation time) for tournaments created before snapshots were written,
--   using their league's current rules. From here on, scoring reads the
--   snapshot — editing league rules can never retroactively change a
--   finalized week again.
--
-- NOTE on cut_handling: the founding league stores "average" while the code
--   has always doubled the 36-hole score. These are the same number —
--   R1+R2 + 2·avg(R1,R2) = 2·(R1+R2) — so no rules value needs changing;
--   the scoring engine accepts both spellings.
--
-- DATA SAFETY:
--   * Backup snapshot first; the only UPDATE fills NULL rules_snapshot.
--   * Transactional, idempotent.
-- ─────────────────────────────────────────────────────────────────────────────

BEGIN;

CREATE TABLE IF NOT EXISTS backup_tournaments_010 AS SELECT * FROM tournaments;

UPDATE tournaments t
   SET rules_snapshot = l.rules
  FROM leagues l
 WHERE l.id = t.league_id
   AND t.rules_snapshot IS NULL;

COMMIT;

-- ─────────────────────────────────────────────────────────────────────────────
-- VERIFICATION
-- ─────────────────────────────────────────────────────────────────────────────
SELECT 'no tournament missing rules_snapshot' AS check_name,
  NOT EXISTS (
    SELECT 1 FROM tournaments WHERE league_id IS NOT NULL AND rules_snapshot IS NULL
  ) AS passed
UNION ALL
SELECT 'no tournament row count change',
  (SELECT COUNT(*) FROM tournaments) = (SELECT COUNT(*) FROM backup_tournaments_010);

-- Money-derivation parity check (informational): per-player SUM(money_won)
-- from results vs the season_money running totals. Record any mismatch —
-- it is PRE-EXISTING drift, and the app now derives standings money from
-- results, so season_money is display-legacy only.
SELECT r.player_name,
       SUM(r.money_won)                                            AS derived_from_results,
       (SELECT total FROM season_money sm
         WHERE sm.player_name = r.player_name
           AND sm.league_id = t.league_id)                         AS season_money_total
FROM results r
JOIN tournaments t ON t.id = r.tournament_id
WHERE t.league_id = '00000000-0000-0000-0000-000000000001'
GROUP BY r.player_name, t.league_id
ORDER BY r.player_name;

-- ▼▼▼ 011_backup_table_rls.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Migration 011: Lock down backup tables
--
-- The backup snapshots created by 008–010 live in the public schema, which
-- PostgREST exposes — without RLS they were readable via the anon key
-- (backup_profiles_008 holds emails; backup_leagues_008 holds invite codes).
-- Enabling RLS with no policies denies all API access; the service role and
-- the SQL editor (for restores) still bypass RLS.
--
-- Transactional, idempotent. Applies to any backup_* table present.
-- ─────────────────────────────────────────────────────────────────────────────

BEGIN;

DO $$
DECLARE t record;
BEGIN
  FOR t IN
    SELECT tablename FROM pg_tables
    WHERE schemaname = 'public' AND tablename LIKE 'backup\_%' ESCAPE '\'
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t.tablename);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t.tablename);
  END LOOP;
END $$;

COMMIT;

-- Verification: expect zero rows.
SELECT tablename
FROM pg_tables pt
WHERE schemaname = 'public' AND tablename LIKE 'backup\_%' ESCAPE '\'
  AND NOT EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = pt.tablename AND c.relrowsecurity
  );

-- ▼▼▼ 012_historical_seasons.sql ▼▼▼

-- ─────────────────────────────────────────────────────────────────────────────
-- Fore Picks · Migration 012: Historical seasons
--
-- WHY:
--   Seasons 2020–2025 were kept in Google Sheets. Their aggregate finishes,
--   podiums, majors, tour winners and cuts are already baked into the hardcoded
--   ALL_STATS / MAJORS_HISTORY baselines in src/lib/constants.ts — but the
--   money is not recorded anywhere in the app, so there is no season-by-season
--   money view.
--
--   Importing those seasons as ordinary tournaments would double-count every
--   finish and cut, because the baseline already counts them.
--
-- WHAT THIS DOES:
--   Adds `is_historical` to tournaments. A historical tournament is a real row
--   in every respect — it appears in History and in money totals — but the
--   all-time counting stats deliberately skip it, because the hardcoded
--   baseline already includes those events.
--
--   Money has no baseline to conflict with (ALL_STATS records finishes and
--   cuts, never dollars), so imported money is added with no risk of doubling.
--
--   When every pre-app season has been imported in full, the baseline can be
--   retired and this flag stops mattering — nothing here blocks that.
--
-- RUN THIS in: Supabase Dashboard → SQL Editor → New Query → Run
-- Safe to run more than once (IF NOT EXISTS guard). No data is modified.
-- Rollback: supabase/rollback/012_rollback.sql
-- ─────────────────────────────────────────────────────────────────────────────

ALTER TABLE tournaments
  ADD COLUMN IF NOT EXISTS is_historical BOOLEAN NOT NULL DEFAULT false;

COMMENT ON COLUMN tournaments.is_historical IS
  'Imported from a pre-app season. Counts toward money and appears in History, '
  'but is skipped by all-time finish/cut/major tallies because the hardcoded '
  'ALL_STATS baseline already includes those events.';

-- Historical rows are read on every league-data call alongside live ones; the
-- partial index keeps the flag cheap to filter on without touching the common
-- non-historical path.
CREATE INDEX IF NOT EXISTS tournaments_historical_idx
  ON tournaments (league_id, date)
  WHERE is_historical;

-- No RLS change: historical tournaments are ordinary tournaments and are
-- already covered by the membership-scoped policies from 006.

-- ▼▼▼ realtime (fresh installs) ▼▼▼

DO $$
DECLARE
  t text;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH t IN ARRAY ARRAY['tournaments', 'picks'] LOOP
      IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables
         WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = t
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', t);
      END IF;
    END LOOP;
  END IF;
END $$;
