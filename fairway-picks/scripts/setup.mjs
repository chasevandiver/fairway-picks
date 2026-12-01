#!/usr/bin/env node
// One-command local setup: `npm run setup`
//
// Logs you into Supabase (browser), creates a free project, builds the
// database from supabase/schema.sql, writes .env.local, and starts the app.
// Safe to re-run: it reuses the project and skips steps already done.
//
// Options:  --region <aws-region>   (default us-east-1)
//           --name <project-name>   (default fore-picks-dev)
//           --no-seed               start with an empty database (no league history)
//           --no-dev                set up only, don't start the app
import { spawn, spawnSync } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { createInterface } from 'node:readline/promises'
import { fileURLToPath } from 'node:url'

const appDir = join(dirname(fileURLToPath(import.meta.url)), '..')
const envPath = join(appDir, '.env.local')
const isWin = process.platform === 'win32'
const CLI = ['-y', 'supabase@3']

const args = process.argv.slice(2)
const flag = (name, fallback) => {
  const i = args.indexOf(`--${name}`)
  return i >= 0 && args[i + 1] ? args[i + 1] : fallback
}
const region = flag('region', 'us-east-1')
const projectName = flag('name', 'fore-picks-dev')
const startDev = !args.includes('--no-dev')
const loadSeed = !args.includes('--no-seed')

const step = (msg) => console.log(`\n▸ ${msg}`)
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

class SetupError extends Error {}
const fail = (msg) => {
  throw new SetupError(msg)
}

/** Run the Supabase CLI and capture its output. */
function supabase(cliArgs) {
  const r = spawnSync('npx', [...CLI, ...cliArgs], {
    cwd: appDir,
    encoding: 'utf8',
    shell: isWin,
    stdio: ['ignore', 'pipe', 'pipe'],
  })
  return { ok: r.status === 0, stdout: r.stdout ?? '', stderr: r.stderr ?? '' }
}

/** Run a command attached to the terminal (for login, npm install, dev). */
function interactive(cmd, cmdArgs) {
  return new Promise((resolve) => {
    const child = spawn(cmd, cmdArgs, { cwd: appDir, stdio: 'inherit', shell: isWin })
    child.on('exit', (code) => resolve(code ?? 1))
    child.on('error', () => resolve(1))
  })
}

/** Parse JSON from CLI output, tolerating log lines around it. */
function parseJson(text) {
  try {
    return JSON.parse(text)
  } catch {}
  const start = text.search(/[\[{]/)
  const end = Math.max(text.lastIndexOf(']'), text.lastIndexOf('}'))
  if (start >= 0 && end > start) {
    try {
      return JSON.parse(text.slice(start, end + 1))
    } catch {}
  }
  return null
}

/** The CLI's JSON may be a bare array or an array nested inside an envelope. */
function asList(json, depth = 0) {
  if (Array.isArray(json)) return json
  if (json && typeof json === 'object' && depth < 4) {
    for (const value of Object.values(json)) {
      const found = asList(value, depth + 1)
      if (found.length) return found
    }
  }
  return []
}

const REF = /^[a-z]{20}$/
/** Find a project ref on an object, or nested inside an envelope. */
function refOf(p, depth = 0) {
  if (!p || typeof p !== 'object' || depth > 4) return null
  for (const key of ['ref', 'id', 'project_ref']) {
    if (typeof p[key] === 'string' && REF.test(p[key])) return p[key]
  }
  for (const value of Object.values(p)) {
    const found = refOf(value, depth + 1)
    if (found) return found
  }
  return null
}

function listProjects() {
  const r = supabase(['projects', 'list', '--output-format', 'json'])
  return r.ok ? asList(parseJson(r.stdout)) : null
}

function envIsConfigured() {
  if (!existsSync(envPath)) return false
  const text = readFileSync(envPath, 'utf8')
  const get = (k) => text.match(new RegExp(`^${k}=(.*)$`, 'm'))?.[1]?.trim() ?? ''
  const url = get('NEXT_PUBLIC_SUPABASE_URL')
  const anon = get('NEXT_PUBLIC_SUPABASE_ANON_KEY')
  const service = get('SUPABASE_SERVICE_ROLE_KEY')
  return Boolean(url && anon && service) && !/your-/.test(url + anon + service)
}

async function ensureLoggedIn() {
  step('Checking Supabase login')
  if (listProjects()) return
  console.log('  Opening your browser to sign in to Supabase (free account is fine)…')
  const code = await interactive('npx', [...CLI, 'login'])
  if (code !== 0 || !listProjects()) fail('Supabase login did not complete.')
}

async function chooseOrg() {
  const r = supabase(['orgs', 'list', '--output-format', 'json'])
  const orgs = r.ok ? asList(parseJson(r.stdout)) : []
  if (orgs.length === 0) {
    fail('No Supabase organization found. Create one at https://supabase.com/dashboard and re-run.')
  }
  if (orgs.length === 1) return orgs[0].id ?? orgs[0].slug
  console.log('  You belong to several organizations:')
  orgs.forEach((o, i) => console.log(`    ${i + 1}. ${o.name ?? o.id}`))
  const rl = createInterface({ input: process.stdin, output: process.stdout })
  const answer = await rl.question('  Which one should hold the project? [1] ')
  rl.close()
  const org = orgs[(parseInt(answer, 10) || 1) - 1] ?? orgs[0]
  return org.id ?? org.slug
}

async function ensureProject() {
  step(`Finding or creating the Supabase project "${projectName}"`)
  const existing = (listProjects() ?? []).find((p) => p.name === projectName)
  if (existing) {
    console.log(`  Reusing existing project ${refOf(existing)}.`)
    return { ref: refOf(existing), dbPassword: null }
  }

  const orgId = await chooseOrg()
  const dbPassword = randomBytes(18).toString('base64url')
  const r = supabase([
    'projects', 'create', projectName,
    '--org-id', orgId,
    '--db-password', dbPassword,
    '--region', region,
    '--output-format', 'json',
  ])
  if (!r.ok) {
    fail(
      `Could not create the project:\n${(r.stderr || r.stdout).trim()}\n` +
        '  (The free plan allows two active projects — pause or delete one if you are at the limit.)'
    )
  }
  // Prefer the ref from the create output; fall back to looking it up by name.
  let ref = refOf(parseJson(r.stdout))
  if (!ref) ref = refOf((listProjects() ?? []).find((p) => p.name === projectName))
  if (!ref) fail('The project was created but its ID could not be read. Re-run `npm run setup`.')
  console.log(`  Created project ${ref} in ${region}.`)
  return { ref, dbPassword }
}

async function waitForDatabase(ref) {
  step('Waiting for the database to come online (new projects take a minute or two)')
  for (let attempt = 1; attempt <= 40; attempt++) {
    const r = supabase(['db', 'query', `--remote=${ref}`, '--read-only', 'select 1'])
    if (r.ok) return
    process.stdout.write('.')
    await sleep(Number(process.env.SETUP_POLL_MS ?? 8000))
  }
  fail('The database did not come online in time. Wait a few minutes and re-run `npm run setup`.')
}

function applySchema(ref) {
  step('Building the database')
  const check = supabase([
    'db', 'query', `--remote=${ref}`, '--read-only',
    // The marker is split so it can only appear in the result, never in an echoed query.
    "select case when to_regclass('public.leagues') is null then 'SCHEMA_' || 'MISSING' else 'SCHEMA_' || 'PRESENT' end as state",
  ])
  if (check.ok && check.stdout.includes('SCHEMA_PRESENT')) {
    console.log('  Tables already exist — skipping.')
    return
  }
  const r = supabase(['db', 'query', `--remote=${ref}`, '--yes', '--file', 'supabase/schema.sql'])
  if (!r.ok) {
    fail(
      `Running supabase/schema.sql failed:\n${(r.stderr || r.stdout).trim()}\n` +
        `  Fallback: open https://supabase.com/dashboard/project/${ref}/sql/new, paste\n` +
        '  supabase/schema.sql, click Run, then re-run `npm run setup`.'
    )
  }
  console.log('  Done.')

  if (!loadSeed) return
  step('Loading the real league history (supabase/seed.sql)')
  const seed = supabase(['db', 'query', `--remote=${ref}`, '--yes', '--file', 'supabase/seed.sql'])
  if (seed.ok) {
    console.log('  Done — see it at http://localhost:3000/view/EAGLE1 once the app is running.')
  } else {
    // Not fatal: the app works without it.
    console.log(`  Skipped — it did not load:\n${(seed.stderr || seed.stdout).trim()}`)
    console.log(`  To add it later, paste supabase/seed.sql into https://supabase.com/dashboard/project/${ref}/sql/new`)
  }
}

function writeEnv(ref, dbPassword) {
  step('Writing .env.local')
  const r = supabase(['projects', 'api-keys', `--remote=${ref}`, '--reveal', '--output-format', 'json'])
  const keys = r.ok ? asList(parseJson(r.stdout)) : []
  const valueOf = (k) => k?.api_key ?? k?.key ?? k?.value ?? ''
  const find = (legacyName, type) =>
    valueOf(keys.find((k) => k.name === legacyName)) ||
    valueOf(keys.find((k) => k.type === type || String(valueOf(k)).startsWith(`sb_${type}_`)))
  const anon = find('anon', 'publishable')
  const service = find('service_role', 'secret')
  if (!anon || !service || /[·•*]{3}/.test(service)) {
    fail(
      'Could not read the API keys automatically.\n' +
        `  Copy them from https://supabase.com/dashboard/project/${ref}/settings/api-keys\n` +
        '  into .env.local (see .env.example), then run `npm run dev`.'
    )
  }
  const lines = [
    '# Written by `npm run setup`. Never commit this file.',
    `NEXT_PUBLIC_SUPABASE_URL=https://${ref}.supabase.co`,
    `NEXT_PUBLIC_SUPABASE_ANON_KEY=${anon}`,
    `SUPABASE_SERVICE_ROLE_KEY=${service}`,
  ]
  if (dbPassword) lines.push('', `# Database password, only needed for direct Postgres access: ${dbPassword}`)
  writeFileSync(envPath, lines.join('\n') + '\n')
  console.log('  Done.')
}

async function main() {
  console.log('⛳ Fore Picks setup')

  if (envIsConfigured()) {
    step('.env.local is already filled in — skipping Supabase setup')
  } else {
    await ensureLoggedIn()
    const { ref, dbPassword } = await ensureProject()
    await waitForDatabase(ref)
    applySchema(ref)
    writeEnv(ref, dbPassword)
  }

  if (!existsSync(join(appDir, 'node_modules'))) {
    step('Installing dependencies')
    if ((await interactive('npm', ['install'])) !== 0) fail('npm install failed.')
  }

  console.log('\n✅ Setup complete.')
  console.log('   Open http://localhost:3000 → Create a league → sign in with your email.')
  if (!startDev) {
    console.log('   Start the app with `npm run dev`.')
    return
  }
  step('Starting the app (Ctrl+C to stop)')
  process.exitCode = await interactive('npm', ['run', 'dev'])
}

main().catch((err) => {
  if (err instanceof SetupError) {
    console.error(`\n✖ ${err.message}`)
    console.error('\n  Stuck? The manual steps are in the README under "Setup".')
  } else {
    console.error(err)
  }
  process.exit(1)
})
