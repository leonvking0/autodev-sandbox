<!-- >>> autodev-harness (managed) >>> -->

## Autonomy & gates (autodev-harness)

This repo is driven by the autodev-harness (`.claude/`). These rules are documentation;
the real enforcement is the deny-list + hooks + GitHub ruleset + the four-identity split.

- **Branch, never main.** All work lands on `autodev/<issue#>-<slug>` — one PR per issue,
  append-only (never force-push, never rewrite history). `main` is protected client-side
  (deny-list + PreToolUse hook) and server-side (the ruleset).
- **The sandbox holds only the Author Bot identity.** It can push `autodev/*`, open/comment
  PRs, open issues, and emit `MERGE_READY` — and nothing else. It **cannot** write the
  `autodev/gate` check (that is the separate Gate Runner App) and **cannot merge** (that is
  the deterministic Merge Controller, outside the sandbox). Agents never run `gh pr merge`.
- **Merge policy is `risk_tiered` by default, but auto-merge of ANY class is HARD-GATED on
  the four-identity split (doc 09).** Until the Gate Runner App + Merge Controller + the
  app-bound `autodev/gate` required check all exist AND `verify-ruleset.sh` passes, the
  **EFFECTIVE merge_policy is `human`** regardless of `models.json`. A repo with no working
  baseline oracle (gate-doctor) also forces `human`.
- **Route by regime.** GREEN (new self-contained files, spec-complete) → local Qwen via
  vLLM. RED (diagnosis, integration, repair, security, ambiguous spec) → Opus, DIRECT
  surgical diffs. **Repair is always RED** — diagnosis is never delegated to the weak model.
- **The gate is the floor, not vibes.** Build/test/typecheck/lint + Opus-authored acceptance
  tests + a runtime launch + must-zero probes. The verdict is an exit code, never a model
  judgment. A `required:true` command that is missing FAILS (not skips).
- **State lives in `.autodev/` (git-ignored, regenerable).** Product/spec truth is tracked:
  `SPEC.md` / `ACCEPTANCE.md` / `ASSUMPTIONS.md` / `DECISIONS.md`. The kill-switch is
  `touch .autodev/HALT` (NEVER `rm -rf .autodev/`).
- **Prompt-cache contract:** stable prefix / variable tail. Do not reorder the system prompt.
<!-- <<< autodev-harness (managed) <<< -->
