#!/usr/bin/env bash
# SubagentStop hook (doc 07 §2.4) — Phase-A STUB.
# The full contract (Phase B) asserts that a reviewer/evaluator subagent returned
# a SCHEMA-VALID summary (not raw, possibly injection-laden free text), validated
# against schemas/{review-finding,codex-review}.schema.json. Those schemas + the
# review lanes are Phase-B deliverables, so this ships as a safe no-op now (the
# hook is wired in settings.json so SubagentStop is never left unguarded; Phase B
# replaces this body with the schema-validation check).
exit 0
