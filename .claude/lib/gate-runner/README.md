# Gate Runner — the only writer of `autodev/gate`

**Identity (doc 09 §2).** The Gate Runner is a **separate GitHub App**, **not exposed
to the LLM sandbox**. It runs the deterministic gate (doc 05) as a **non-LLM
subprocess** on a PR head and writes the `autodev/gate` check **under its own App
identity**. It holds `checks:write` + `contents:read` — it **cannot** push code,
merge, or edit the ruleset.

**Why it is a separate identity.** The GitHub ruleset binds the required
`autodev/gate` check to **this App's `integration_id`** as the *expected source*. So:

- The in-sandbox **Author Bot** holds **no** `statuses:write`/`checks:write` (and the
  deny-list blocks `gh api .../statuses|check-runs`). It cannot write the check.
- Even a **leaked** Author-Bot status-write is from the **wrong source app** and does
  **not satisfy** the required check (T2b forge-green-gate is structurally dead).
- The **Merge Controller** is a third identity; the Author Bot has **no merge path**.

So `bot-cannot-merge-a-red-or-forged gate` is a **structural guarantee**, not an intent.

## Files

- `post-gate-check.mjs` — the **check writer**. Given `--repo --sha --state`, posts the
  `autodev/gate` check run via the Gate Runner App installation token
  (`GATE_RUNNER_TOKEN`, provisioned out-of-sandbox). **Phase A: complete.**
- *(Phase B)* the **gate executor** is `.claude/gate/run-gate.mjs` (`--profile merge`,
  doc 05). Until it lands, the Gate Runner runs the inner-loop gate (the relocated
  `hybrid-dev` gate command set / `gate.json`) and passes the verdict to
  `post-gate-check.mjs`.

## Operating contract

1. Triggered (CI / webhook / cron) on a PR head **outside** the agent sandbox.
2. Checks out the PR head read-only, runs `gate.json`'s commands + runtime + must-zero.
3. Calls `post-gate-check.mjs --state success|failure` — the **only** code path that
   writes `autodev/gate`.

The operator provisions the App + its installation token (`GATE_RUNNER_TOKEN`) and
records the **numeric App id** in `.claude/identities.local.json` (`gate_runner_app_id`),
which both `adopt-ruleset.sh` (the `integration_id` binding) and the Merge Controller
(the expected-source assertion) read.
