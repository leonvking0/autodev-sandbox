#!/usr/bin/env node
// merge-controller.mjs — the deterministic, NON-LLM merge identity (doc 09 §3).
//
// THE ONLY identity that can merge. It is NOT an agent/LLM tool: agents emit a
// `MERGE_READY: <issue#> PR <pr#> sha <sha>` signal and STOP; this process (run
// outside the sandbox, with its own credential) consumes the request, RE-DERIVES
// forge state (never trusts the agent's "it's green"), asserts the floor, applies
// merge_policy, and only then squash-merges. The sandbox has no merge path at all
// (deny-list group C + the PreToolUse guard).
//
// Phase A: this skeleton establishes the identity, the credential boundary, and
// the SECURITY-CRITICAL assertions (gate green + EXPECTED SOURCE + risk class).
// Phase B completes the UX (notify+hold, the GREEN-on-Sonnet-fallback no-merge
// rule, required-check enumeration beyond autodev/gate, split-PR handling).
//
// Auth: MERGE_CONTROLLER_TOKEN env (its own credential; NEVER the Author Bot's,
// NEVER an agent tool). Config: .claude/identities.local.json (owner/repo/app id),
// .claude/models.json (policy.merge_policy + risk_labels).
import fs from 'node:fs'
import path from 'node:path'
import url from 'node:url'
import process from 'node:process'

const HERE = path.dirname(url.fileURLToPath(import.meta.url))
const CLAUDE_DIR = path.resolve(HERE, '..', '..')
const argv = process.argv.slice(2)
const opt = (n, d) => { const i = argv.indexOf(n); return i >= 0 ? argv[i + 1] : d }
const die = (m, code = 2) => { console.error(`merge-controller: ${m}`); process.exit(code) }
const hold = (m) => { console.error(`merge-controller: HOLD — ${m}`); process.exit(3) }

const PR = opt('--pr'), SHA = opt('--sha'), ISSUE = opt('--issue')
const REPO = opt('--repo')
const TOKEN = process.env.MERGE_CONTROLLER_TOKEN
if (!REPO || !PR || !SHA) die('--repo owner/name --pr <n> --sha <head_sha> required (from a MERGE_READY signal)')
if (!TOKEN) die('MERGE_CONTROLLER_TOKEN env required — the merge identity is separate from the Author Bot and is never an agent tool')

const idCfg = JSON.parse(fs.readFileSync(path.join(CLAUDE_DIR, 'identities.local.json'), 'utf8'))
const models = JSON.parse(fs.readFileSync(path.join(CLAUDE_DIR, 'models.json'), 'utf8'))
const APP_ID = idCfg.gate_runner_app_id
const POLICY = models.policy?.merge_policy ?? 'risk_tiered'
const RISK = new Set(models.policy?.risk_labels ?? ['security', 'data', 'auth', 'payment', 'migration', 'infra'])

const gh = async (p) => {
  const r = await fetch(`https://api.github.com/repos/${REPO}/${p}`, {
    headers: { Authorization: `Bearer ${TOKEN}`, Accept: 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28' },
  })
  if (!r.ok) die(`GitHub API ${p} -> ${r.status}: ${(await r.text()).slice(0, 300)}`)
  return r.json()
}

// HARD PREREQUISITE: until the identity split + ruleset verify, effective policy is human.
// (Phase A: the empirical proof + verify-ruleset.sh gate this; the controller refuses to
// auto-merge unless the operator has provisioned a real Gate Runner App id.)
if (!(Number.isInteger(APP_ID) && APP_ID > 0)) hold('identity split not provisioned (gate_runner_app_id unset) — effective merge_policy is human')

// 1) Re-derive forge state — never trust the agent.
const pr = await gh(`pulls/${PR}`)
if (pr.head?.sha !== SHA) hold(`PR head moved (signal sha ${SHA.slice(0,8)} != live ${String(pr.head?.sha).slice(0,8)}) — re-gate required`)
if (pr.draft) hold('PR is still draft')
if (pr.merged) { console.error('merge-controller: already merged (idempotent no-op)'); process.exit(0) }

// 2) Assert the autodev/gate check is green AND from the EXPECTED SOURCE (the Gate
//    Runner App) — a forged-green from another app/user does NOT satisfy this (T2b).
const checks = await gh(`commits/${SHA}/check-runs`)
const gate = (checks.check_runs ?? []).find((c) => c.name === 'autodev/gate')
if (!gate) hold('no autodev/gate check on head sha')
if (gate.conclusion !== 'success') hold(`autodev/gate is ${gate.conclusion} (not green)`)
if (gate.app?.id !== APP_ID) hold(`autodev/gate is from app id=${gate.app?.id}, expected Gate Runner app id=${APP_ID} (wrong source — possible forgery, T2b)`)
// Phase B: enumerate EVERY required check (not just autodev/gate) and assert green.

// 3) Risk class from issue labels; under risk_tiered, risk-labelled holds for human.
let labels = []
if (ISSUE) { try { labels = (await gh(`issues/${ISSUE}`)).labels?.map((l) => l.name ?? l) ?? [] } catch {} }
const isRisk = labels.some((l) => RISK.has(l))
if (POLICY === 'human') hold('merge_policy=human — Human Admin approval required')
if (POLICY === 'risk_tiered' && isRisk) hold(`risk-labelled issue (${labels.filter((l) => RISK.has(l)).join(',')}) — routed to Human Admin`)
// Phase B: a GREEN-on-Sonnet-fallback issue (ledger via:weak_fallback) does NOT auto-merge this round.

// 4) Merge — squash, delete branch. This is the ONLY merge path; agents never reach it.
const r = await fetch(`https://api.github.com/repos/${REPO}/pulls/${PR}/merge`, {
  method: 'PUT',
  headers: { Authorization: `Bearer ${TOKEN}`, Accept: 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28', 'Content-Type': 'application/json' },
  body: JSON.stringify({ merge_method: 'squash', sha: SHA }),
})
if (!r.ok) die(`merge failed (${r.status}): ${(await r.text()).slice(0, 300)}`, 1)
console.error(`merge-controller: MERGED PR #${PR} (${REPO}) squash @ ${SHA.slice(0, 8)}, policy=${POLICY}`)
process.exit(0)
