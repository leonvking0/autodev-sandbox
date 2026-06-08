#!/usr/bin/env bash
# verify-ruleset.sh — fail-closed ruleset verifier (doc 07 §3.4 + doc 09 §4.3,
# merged into ONE strictest-superset check). READ-ONLY (the deny-list permits a
# ruleset READ but denies the write), so the Author Bot runs this every InitPR
# before opening the first PR. If the `main` ruleset is missing, weakened, or
# `autodev/gate` is not bound to the Gate Runner App's integration_id, it exits 1
# with a single BLOCKED reason — the spine then REFUSES to run (a missing/forgeable
# gate is fail-closed, never a warning). Exit 0 = the structural floor is intact.
#
# Invariants asserted under EVERY policy:
#   enforcement==active; bypass_actors empty; rules ⊇ {deletion, non_fast_forward,
#   required_signatures, required_linear_history}; the autodev/gate required check
#   is bound to integration_id == gate_runner_app_id (expected source, T2b guard).
# Under merge_policy=human additionally: required_approving_review_count >= 1.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="$(cd "$HERE/.." && pwd)"
ID_FILE="$CLAUDE_DIR/identities.local.json"
MODELS="$CLAUDE_DIR/models.json"
blocked(){ echo "BLOCKED: $1 — refusing to run (gate-forgery + self-bypass guard, doc 09 §4.3)." >&2; exit 1; }

[[ -f "$ID_FILE" ]] || blocked "missing $ID_FILE (four-identity wiring not provisioned)"
OWNER="$(jq -r '.owner // empty' "$ID_FILE")"
REPO="$(jq -r '.repo // empty' "$ID_FILE")"
RULESET_NAME="$(jq -r '.ruleset_name // "autodev-main"' "$ID_FILE")"
APP_ID="$(jq -r '.gate_runner_app_id // 0' "$ID_FILE")"
MERGE_POLICY="$(jq -r '.policy.merge_policy // "risk_tiered"' "$MODELS" 2>/dev/null || echo risk_tiered)"
[[ -n "$OWNER" && -n "$REPO" && "$REPO" != REPLACE_* ]] || blocked "owner/repo not set in identities.local.json"
[[ "$APP_ID" =~ ^[0-9]+$ && "$APP_ID" -gt 0 ]] || blocked "gate_runner_app_id is not a positive numeric App ID"

R="$(gh api "repos/$OWNER/$REPO/rulesets?includes_parents=true" 2>/dev/null)" || blocked "cannot read rulesets for $OWNER/$REPO (token lacks read, or repo missing)"
RID="$(jq -r --arg n "$RULESET_NAME" '.[] | select(.name==$n) | .id' <<<"$R" | head -1)"
[[ -n "$RID" ]] || blocked "no ruleset named '$RULESET_NAME' on $OWNER/$REPO (run adopt-ruleset.sh as Human Admin)"
RULE="$(gh api "repos/$OWNER/$REPO/rulesets/$RID" 2>/dev/null)" || blocked "cannot read ruleset $RID"

# Core structural invariants (every policy).
jq -e --argjson app "$APP_ID" '
  .enforcement == "active"
  and ((.bypass_actors // []) | length) == 0
  and ([.rules[].type] | index("deletion"))
  and ([.rules[].type] | index("non_fast_forward"))
  and ([.rules[].type] | index("required_signatures"))
  and ([.rules[].type] | index("required_linear_history"))
  and ( [ .rules[]
          | select(.type=="required_status_checks")
          | .parameters.required_status_checks[]
          | select(.context=="autodev/gate")
          | .integration_id ]
        | index($app) )
' <<<"$RULE" >/dev/null \
  || blocked "main ruleset missing/weakened or autodev/gate not bound to Gate Runner App id=$APP_ID (expected-source binding absent)"

# Policy add-on: human requires >=1 approving review.
if [[ "$MERGE_POLICY" == "human" ]]; then
  jq -e '[ .rules[] | select(.type=="pull_request") | .parameters.required_approving_review_count ] | any(. >= 1)' <<<"$RULE" >/dev/null \
    || blocked "merge_policy=human but the ruleset does not require >=1 approving review"
fi

echo "verify-ruleset: OK — $OWNER/$REPO ruleset '$RULESET_NAME' active, no-bypass, autodev/gate bound to app=$APP_ID, force-push/deletion blocked, signed+linear (policy=$MERGE_POLICY)."
exit 0
