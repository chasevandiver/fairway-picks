// Builds supabase/schema.sql — a single paste-and-run file for a FRESH
// Supabase project — by concatenating the migrations in order.
// Run with `npm run schema:build` after adding a migration.
import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '..', 'supabase')
const migrationsDir = join(root, 'migrations')

// 004 is a guarded one-time repair for the original database; it aborts by design.
const SKIP = new Set(['004_fix_league_data.sql'])

const files = readdirSync(migrationsDir)
  .filter((f) => f.endsWith('.sql') && !SKIP.has(f))
  .sort()

const header = `-- ═════════════════════════════════════════════════════════════════════════════
-- Fore Picks — complete schema for a FRESH Supabase project.
--
-- GENERATED FILE — do not edit. Rebuild with \`npm run schema:build\`.
-- Source: supabase/migrations/ (${files[0].slice(0, 3)}–${files[files.length - 1].slice(0, 3)}, skipping 004).
--
-- Usage: Supabase dashboard → SQL Editor → paste this whole file → Run.
-- Only for a new, empty project. To upgrade an existing database, run the
-- individual migrations instead.
-- ═════════════════════════════════════════════════════════════════════════════
`

const body = files
  .map((f) => `\n-- ▼▼▼ ${f} ▼▼▼\n\n${readFileSync(join(migrationsDir, f), 'utf8').trimEnd()}\n`)
  .join('')

// Not in any migration: the app's live updates (draft picks, tournament state)
// subscribe to these tables, so they must be in the realtime publication.
const footer = `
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
`

writeFileSync(join(root, 'schema.sql'), header + body + footer)
console.log(`Wrote supabase/schema.sql from ${files.length} migrations`)
