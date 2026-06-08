#!/usr/bin/env node
// post-gate-check.mjs — the Gate Runner App's check writer (doc 09 §2/§4).
//
// IDENTITY: the Gate Runner is a SEPARATE GitHub App, NOT exposed to the LLM
// sandbox. It is the ONLY writer of the `autodev/gate` check. The GitHub ruleset
// binds the required `autodev/gate` to this App's integration_id as the EXPECTED
// SOURCE — so a forged-green status from a leaked Author-Bot statuses:write is the
// wrong source and does NOT satisfy the required check (T2b). This script runs
// OUTSIDE the sandbox (the Author Bot has no statuses:write/checks:write and the
// deny-list blocks `gh api .../statuses|check-runs`).
//
// Phase A: this is the check-WRITER half. The gate-EXECUTION half (run-gate.mjs,
// doc 05) is Phase B; until then the Gate Runner runs the inner gate (the
// relocated hybrid-dev gate / gate-doctor command set) and passes its verdict here.
//
// Auth: GATE_RUNNER_TOKEN env = an installation access token for the Gate Runner
// App (the operator provisions it out-of-sandbox; it is never an agent tool).
//
// Usage:
//   GATE_RUNNER_TOKEN=ghs_… node post-gate-check.mjs \
//     --repo owner/name --sha <head_sha> --state success|failure \
//     --summary "…" [--details-url <url>]
import process from 'node:process'

const argv = process.argv.slice(2)
const opt = (n, d) => { const i = argv.indexOf(n); return i >= 0 ? argv[i + 1] : d }
const REPO = opt('--repo')
const SHA = opt('--sha')
const STATE = opt('--state')           // success | failure
const SUMMARY = opt('--summary', '')
const DETAILS = opt('--details-url', '')
const TOKEN = process.env.GATE_RUNNER_TOKEN

function die(msg) { console.error(`post-gate-check: ${msg}`); process.exit(2) }
if (!REPO || !REPO.includes('/')) die('--repo owner/name required')
if (!SHA) die('--sha <head_sha> required')
if (STATE !== 'success' && STATE !== 'failure') die('--state must be success|failure')
if (!TOKEN) die('GATE_RUNNER_TOKEN env (Gate Runner App installation token) required — this identity is NOT the Author Bot and runs OUTSIDE the sandbox')

const body = {
  name: 'autodev/gate',
  head_sha: SHA,
  status: 'completed',
  conclusion: STATE === 'success' ? 'success' : 'failure',
  output: {
    title: STATE === 'success' ? 'autodev/gate — green' : 'autodev/gate — BLOCKED',
    summary: SUMMARY || (STATE === 'success' ? 'Deterministic gate passed.' : 'Deterministic gate failed — merge blocked.'),
  },
  ...(DETAILS ? { details_url: DETAILS } : {}),
}

const res = await fetch(`https://api.github.com/repos/${REPO}/check-runs`, {
  method: 'POST',
  headers: {
    'Authorization': `Bearer ${TOKEN}`,
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'Content-Type': 'application/json',
  },
  body: JSON.stringify(body),
})
const txt = await res.text()
if (!res.ok) die(`check-run POST failed (${res.status}): ${txt.slice(0, 400)}`)
let id = ''
try { id = JSON.parse(txt).id } catch {}
console.error(`post-gate-check: wrote autodev/gate=${body.conclusion} on ${REPO}@${SHA.slice(0, 8)} (check-run ${id})`)
process.exit(0)
