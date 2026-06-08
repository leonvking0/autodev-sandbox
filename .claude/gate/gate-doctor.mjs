#!/usr/bin/env node
// gate-doctor.mjs — install-time gate doctor (doc 05 §1.5, review P0-5). NON-LLM.
//
// A green gate is only meaningful if the repo has something the gate can actually
// run. This detects the target repo's toolchain (manifest signals only, doc 05
// §1.2), generates a git-tracked gate.json at the repo root, then EXECUTES each
// detected build/test/typecheck/runtime ONCE on the clean tree and records which
// exited 0. has_baseline_oracle = (>=1 of build/test/typecheck/runtime is detected
// AND exits 0). If false, the doctor REFUSES to enable auto-merge: the effective
// merge_policy for this repo is forced to `human`.
//
// In Phase A this is a standalone script; Phase B's run-gate.mjs subsumes it as
// `--profile doctor`. Outputs:
//   <repo>/gate.json                  (git-tracked gate spec; --write-gate-json, default on)
//   <repo>/.autodev/gate-doctor.json  (the doctor report: has_baseline_oracle + per-cmd)
// Exit: 0 = >=1 working oracle; 4 = no working oracle (advisory — install.sh forces human).
import { execSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'

// ---- args ----
const argv = process.argv.slice(2)
const getOpt = (name, def) => { const i = argv.indexOf(name); return i >= 0 ? argv[i + 1] : def }
const has = (name) => argv.includes(name)
const REPO = path.resolve(getOpt('--repo', process.cwd()))
const REPORT = path.resolve(getOpt('--report', path.join(REPO, '.autodev/gate-doctor.json')))
const WRITE_GATE = !has('--no-write-gate-json')
const PRINT_JSON = has('--json')
const CMD_TIMEOUT_MS = parseInt(getOpt('--timeout-ms', '180000'), 10)

if (!fs.existsSync(REPO) || !fs.statSync(REPO).isDirectory()) {
  console.error(`gate-doctor: --repo not a directory: ${REPO}`); process.exit(2)
}
const exists = (f) => fs.existsSync(path.join(REPO, f))
const read = (f) => { try { return fs.readFileSync(path.join(REPO, f), 'utf8') } catch { return '' } }
const onPath = (bin) => { try { execSync(`command -v ${bin}`, { stdio: 'ignore', shell: '/bin/bash' }); return true } catch { return false } }

// ---- detect stack + commands (doc 05 §1.2; manifest signals only) ----
function detect() {
  const cmds = { build: '', typecheck: '', lint: '', test: '' }
  let stack = 'unknown', pm = '', runtime = { kind: 'none', launch: '', ready: '', probe: '' }

  if (exists('package.json')) {
    let pkg = {}; try { pkg = JSON.parse(read('package.json')) } catch {}
    const s = pkg.scripts || {}
    pm = exists('pnpm-lock.yaml') ? 'pnpm' : exists('yarn.lock') ? 'yarn' : 'npm'
    stack = exists('pnpm-lock.yaml') ? 'node-pnpm' : exists('yarn.lock') ? 'node-yarn'
          : exists('package-lock.json') ? 'node-npm' : 'node'
    const runScript = (k) => pm === 'npm' ? `npm run ${k}` : `${pm} ${k}`
    if (s.build) cmds.build = runScript('build')
    if (s.typecheck) cmds.typecheck = runScript('typecheck')
    else if (exists('tsconfig.json')) cmds.typecheck = 'npx --no-install tsc --noEmit'
    if (s.lint) cmds.lint = runScript('lint')
    if (s.test) cmds.test = pm === 'npm' ? 'npm test' : `${pm} test`
    if (exists('vite.config.ts') || exists('vite.config.js') || exists('next.config.js') || exists('next.config.mjs'))
      runtime = { kind: 'web', launch: `${pm} run dev`, ready: '', probe: '' }
  } else if (exists('pyproject.toml') || exists('requirements.txt') || exists('setup.py')) {
    const py = read('pyproject.toml')
    let prefix = ''
    if (exists('uv.lock')) { stack = 'python-uv'; prefix = 'uv run ' }
    else if (/\[tool\.poetry\]/.test(py)) { stack = 'python-poetry'; prefix = 'poetry run ' }
    else if (exists('pyproject.toml')) { stack = 'python' }
    else { stack = 'python-pip' }
    // test: pytest is the primary python oracle
    if (onPath('pytest') || /pytest/.test(py)) cmds.test = `${prefix}pytest -q`
    // typecheck: only if mypy is available/configured (else leave '')
    if (/\[tool\.mypy\]|mypy/.test(py) || onPath('mypy')) cmds.typecheck = `${prefix}mypy .`
    // lint: ruff or flake8 if available/configured
    if (/\[tool\.ruff\]|ruff/.test(py) || onPath('ruff')) cmds.lint = `${prefix}ruff check .`
    else if (onPath('flake8')) cmds.lint = `${prefix}flake8`
  } else if (exists('Cargo.toml')) {
    stack = 'rust-cargo'; pm = 'cargo'
    cmds.build = 'cargo build'; cmds.typecheck = 'cargo check'
    cmds.lint = onPath('cargo-clippy') ? 'cargo clippy -- -D warnings' : ''; cmds.test = 'cargo test'
  } else if (exists('go.mod')) {
    stack = 'go'; pm = 'go'
    cmds.build = 'go build ./...'; cmds.typecheck = 'go vet ./...'
    cmds.lint = onPath('golangci-lint') ? 'golangci-lint run' : ''; cmds.test = 'go test ./...'
  } else if (exists('pom.xml')) {
    stack = 'jvm'; pm = 'maven'; cmds.build = 'mvn -q compile'; cmds.test = 'mvn -q test'
  } else if (exists('build.gradle') || exists('build.gradle.kts')) {
    stack = 'jvm'; pm = 'gradle'; cmds.build = 'gradle build'; cmds.test = 'gradle test'
  }
  return { stack, pm, cmds, runtime }
}

// ---- execute one command on the clean tree ----
function runCmd(kind, cmd) {
  if (!cmd) return { kind, cmd: '', detected: false, ok: false, exit: null, tail: '(not detected)' }
  try {
    const out = execSync(cmd, { cwd: REPO, timeout: CMD_TIMEOUT_MS, stdio: ['ignore', 'pipe', 'pipe'], shell: '/bin/bash', encoding: 'utf8' })
    return { kind, cmd, detected: true, ok: true, exit: 0, tail: tail(out) }
  } catch (e) {
    const exit = typeof e.status === 'number' ? e.status : (e.signal ? `signal:${e.signal}` : 1)
    const tx = `${e.stdout || ''}${e.stderr || ''}` || String(e.message || '')
    return { kind, cmd, detected: true, ok: false, exit, tail: tail(tx) }
  }
}
const tail = (s) => (s || '').trim().split('\n').slice(-15).join('\n')

// ---- main ----
const det = detect()
// Oracles that can prove the repo is gateable (lint is NOT an oracle — it doesn't verify behavior).
const ORACLES = ['typecheck', 'test', 'build']
const results = {}
for (const k of ['build', 'typecheck', 'lint', 'test']) results[k] = runCmd(k, det.cmds[k])

const hasBaselineOracle = ORACLES.some((k) => results[k].detected && results[k].ok)

// Build the git-tracked gate.json. Detected commands are required:true (they exist
// and must pass); undetected commands are required:false (legitimately absent -> skip,
// not fail; doc 05 §1.2). acceptance is omitted (filled per-issue by the inner loop).
const cmdObj = (k) => ({ run: det.cmds[k], required: !!det.cmds[k] })
const gate = {
  version: 1,
  stack: det.stack,
  root: '.',
  package_manager: det.pm || undefined,
  detected_by: 'auto',
  commands: { build: cmdObj('build'), typecheck: cmdObj('typecheck'), lint: cmdObj('lint'), test: cmdObj('test') },
  runtime: det.runtime,
  must_zero: ['secret-leak'],
  has_baseline_oracle: hasBaselineOracle,
}

const report = {
  repo: REPO,
  generated_at_note: 'gate-doctor (doc 05 §1.5); timestamp added by caller',
  stack: det.stack,
  has_baseline_oracle: hasBaselineOracle,
  effective_merge_policy_floor: hasBaselineOracle ? 'configured (still gated by the doc-09 identity split)' : 'human (FORCED — no working baseline oracle)',
  oracle_set: ORACLES.filter((k) => results[k].detected).map((k) => ({ kind: k, ok: results[k].ok, exit: results[k].exit })),
  commands: results,
  guidance: hasBaselineOracle
    ? 'A working baseline oracle exists; auto-merge MAY be enabled (still requires the four-identity split + ruleset, ROADMAP Phase A).'
    : 'No detectable build/test/typecheck/runtime exits 0 on the clean tree. Auto-merge is REFUSED for this repo — add a test/build/typecheck command, then re-run the doctor.',
}

fs.mkdirSync(path.dirname(REPORT), { recursive: true })
fs.writeFileSync(REPORT, JSON.stringify(report, null, 2) + '\n')
if (WRITE_GATE) fs.writeFileSync(path.join(REPO, 'gate.json'), JSON.stringify(gate, null, 2) + '\n')

const line = (r) => `  ${r.detected ? (r.ok ? '✓' : '✗') : '·'} ${r.kind.padEnd(9)} ${r.detected ? (r.cmd + (r.ok ? '' : `  [exit ${r.exit}]`)) : '(not detected)'}`
console.error(`gate-doctor: stack=${det.stack}  repo=${REPO}`)
for (const k of ['build', 'typecheck', 'lint', 'test']) console.error(line(results[k]))
console.error(`gate-doctor: has_baseline_oracle=${hasBaselineOracle}` + (hasBaselineOracle ? '' : '  => auto-merge REFUSED (effective merge_policy forced to human)'))
console.error(`gate-doctor: wrote ${WRITE_GATE ? path.join(REPO, 'gate.json') + ' + ' : ''}${REPORT}`)
if (PRINT_JSON) process.stdout.write(JSON.stringify({ has_baseline_oracle: hasBaselineOracle, stack: det.stack, gate, report }, null, 2) + '\n')
process.exit(hasBaselineOracle ? 0 : 4)
