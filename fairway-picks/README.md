# ⛳ Fore Picks (Fairway Picks)

A full-stack golf pick'em league tracker — live PGA Tour scores, snake drafts,
automatic money tracking, and shareable leagues. Built with Next.js 14
(App Router) + Supabase, deployed on Vercel.

## MAX READ HERE FOR THE README

Want to run your own copy to poke at? One command (needs
[Node.js](https://nodejs.org) 18 or newer):

```bash
cd fairway-picks
npm run setup
```

It opens your browser to sign in to Supabase (a free account is fine), then
creates a project, builds the database, writes `.env.local`, and starts the
app. When it finishes, open <http://localhost:3000>, click **Create a
league**, and sign in with your email — Supabase emails you the code. (Its
built-in mailer only allows a few emails per hour, which is plenty for one
person.)

It also loads the league's real 2026 history from
[`supabase/seed.sql`](supabase/seed.sql) — 11 tournaments with every pick,
result, and the season money (player names only, no accounts or emails). See
it at <http://localhost:3000/view/EAGLE1>, or join that league at
`/join/EAGLE1`. Add `-- --no-seed` to the command to start empty instead.

It is safe to re-run if anything goes wrong partway. After the first time,
start the app with `npm run dev`.

**If the script fails,** do it by hand instead:

1. Create a free project at [supabase.com](https://supabase.com).
2. SQL Editor → paste [`supabase/schema.sql`](supabase/schema.sql) → **Run**.
3. Optional, for the real league history: paste
   [`supabase/seed.sql`](supabase/seed.sql) the same way and **Run**.
4. `cp .env.example .env.local` and fill in the three values from
   **Settings → API** in your project.
5. `npm install && npm run dev`.

## Features

- **Multi-league**: create a league, share an invite link (`/join/CODE`), and
  members join with one tap. Each league has its own rules, roster, history,
  and money.
- **Email code sign-in** (6-digit OTP, no passwords) with sessions that
  persist between visits — sign in once per device.
- **Live leaderboard** pulling ESPN scores every ~2 minutes, with cut/WD
  handling, score-change flashes, and a public read-only view at
  `/view/CODE` for leagues with public view enabled.
- **Snake draft** with realtime updates across devices.
- **Configurable rules**: picks per player, payout amounts, cut/WD penalties,
  majors multiplier, tiebreakers. Active tournaments freeze a rules snapshot
  so mid-season edits never rewrite history.
- **Money tracking** derived from finalized results (single source of truth),
  plus season stats, head-to-head records, and a season recap.
- **Live tournament companion**: head-to-head margins against every opponent,
  a sweat meter for the golfer swinging the most money, a projected cut line
  with per-golfer cushion, and holes remaining per roster.
- **Deep stats** — weekend vs. weekday scoring, Sunday charge, draft-slot
  value, nemesis golfers, a record book, and a glossary explaining every term.
- **Past-season import**: paste the money ledger from an old spreadsheet to
  get season-by-season money. Imported seasons are money-only so they can't
  double-count the all-time finish and cut totals.

## Setup

### 1. Supabase

1. Create a project at [supabase.com](https://supabase.com) (free tier works).
2. In the **SQL Editor**, paste the whole of
   [`supabase/schema.sql`](supabase/schema.sql) and click **Run**. That one
   file builds every table, policy, and function for a fresh project.
   (Upgrading an existing database instead? See
   [Upgrading an existing database](#upgrading-an-existing-database).)
3. In **Auth → Providers → Email**, enable email OTP sign-in.
4. Recommended (so infrequent players stay signed in between tournaments):
   in **Auth → Sessions**, leave "Inactivity timeout" disabled and keep
   refresh-token rotation on its defaults.

### 2. Environment variables

Copy `.env.example` to `.env.local` and fill in all three values:

| Variable | Where to find it | Used by |
|---|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | Settings → API | browser + server |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Settings → API | browser + server |
| `SUPABASE_SERVICE_ROLE_KEY` | Settings → API (**secret**) | server API routes only |

All three are **required** — the app's read API (`/api/league-data`,
`/api/init-user`) and the invite-link page use the service-role key
server-side (it is never sent to the browser).

### 3. Deploy (Vercel)

1. Import the repo in Vercel; set the project **Root Directory** to
   `fairway-picks/`.
2. Add the three environment variables above.
3. Deploy. Push-to-main auto-deploys from there.

### 4. First-time league setup

Open the site → **Create a league** → sign in with your email → share the
invite link with your group. The creator is the league's commissioner and
gets the Admin tab (activate tournaments, finalize results, edit rules and
the invite code).

## Upgrading an existing database

`schema.sql` is only for new, empty projects. For a database that already has
data, run the new files in `supabase/migrations/` in order instead. `004` is a
guarded one-time repair — skip it; it aborts if run. For `006`, `008`, and
`009`, run the matching scripts in `supabase/verification/` before and after
and compare the output.

After adding a migration, run `npm run schema:build` to regenerate
`schema.sql`.

## Development

```bash
cd fairway-picks
npm install
npm run dev        # local dev server
npm run typecheck  # tsc --noEmit
npm run lint       # eslint (next/core-web-vitals)
npm test           # vitest — scoring + ESPN parser tests
npm run build      # production build
```

CI (GitHub Actions) runs typecheck, lint, tests, and a production build on
every push and pull request.

## Project layout

```
fairway-picks/
├── src/
│   ├── app/
│   │   ├── page.tsx              # App shell: auth bootstrap, state, handlers
│   │   ├── auth/                 # Email OTP sign-in
│   │   ├── create/               # League creation wizard
│   │   ├── dashboard/            # Your leagues
│   │   ├── join/[code]/          # Invite links (join via RPC)
│   │   ├── league/[id]/          # Bookmarkable league URL
│   │   ├── view/[code]/          # Public read-only league view
│   │   └── api/
│   │       ├── league-data/      # Authorized league reads (service role)
│   │       ├── init-user/        # Profile + membership for the caller
│   │       └── scores/           # ESPN proxy with 120s revalidate
│   ├── components/
│   │   ├── app/                  # Sidebar, PlayerCard, modals, Toast…
│   │   └── tabs/                 # Leaderboard, Picks, Money, Draft, Admin…
│   └── lib/
│       ├── scoring.ts            # Standings + money engine (rules-aware)
│       ├── espn.ts               # ESPN scoreboard parser
│       ├── rules.ts              # LeagueRules types + defaults
│       ├── roster.ts             # League roster derivation
│       ├── founding.ts           # Founding-league constants
│       └── apiAuth.ts            # Bearer-token auth for API routes
├── supabase/
│   ├── schema.sql                # One-paste setup for a fresh project (generated)
│   ├── seed.sql                  # Real 2026 league history (optional, run after schema.sql)
│   ├── migrations/               # 001–012, for upgrading an existing database
│   ├── verification/             # Pre/postflight checks for risky migrations
│   └── rollback/                 # Rollbacks (run in reverse order)
└── .github/workflows/ci.yml     # typecheck + lint + test + build
```

## Scoring rules (defaults)

- **Weekly winner** — lowest combined (adjusted) score collects $10 from each
  other player; exact ties split the pot.
- **Outright winner** — picking the tournament winner collects $10 from each
  other player.
- **Top 3 bonus** — each golfer finishing 2nd–3rd collects $5 from each other
  player.
- **Cut/WD** — a cut golfer's missed weekend counts as a repeat of R1+R2
  (equivalently: doubled 36-hole score). Configurable per league, as are all
  dollar amounts, the majors multiplier, and the tiebreaker.
