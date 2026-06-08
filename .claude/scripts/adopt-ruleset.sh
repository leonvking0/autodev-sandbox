#!/usr/bin/env bash
# adopt-ruleset.sh — create/update the `main` branch ruleset (doc 07 §3.3, doc 09 §4).
#
# RUN BY THE HUMAN ADMIN, NOT a sandbox token. The Author Bot is DENIED this write
# (deny group D: `gh api * -X POST/PUT`), so if this is invoked from inside the
# agent sandbox it will be blocked — by design. The ruleset binds the required
# `autodev/gate` check to the Gate Runner App's integration_id (the expected-source
# guard that defeats a forged-green status from a leaked Author-Bot statuses:write),
# declares NO bypass actors, blocks force-push/deletion, and requires signed +
# linear history. Replaces classic branch protection.
#
# Config comes from .claude/identities.local.json (owner/repo/ruleset_name/
# gate_runner_app_id); merge_policy comes from .claude/models.json. Idempotent:
# updates the ruleset in place if one with the same name already exists.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="$(cd "$HERE/.." && pwd)"
ID_FILE="$CLAUDE_DIR/identities.local.json"
MODELS="$CLAUDE_DIR/models.json"

[[ -f "$ID_FILE" ]] || { echo "adopt-ruleset: missing $ID_FILE (copy identities.local.json.example and fill it in)." >&2; exit 1; }
OWNER="$(jq -r '.owner // empty' "$ID_FILE")"
REPO="$(jq -r '.repo // empty' "$ID_FILE")"
RULESET_NAME="$(jq -r '.ruleset_name // "autodev-main"' "$ID_FILE")"
APP_ID="$(jq -r '.gate_runner_app_id // 0' "$ID_FILE")"
MERGE_POLICY="$(jq -r '.policy.merge_policy // "risk_tiered"' "$MODELS" 2>/dev/null || echo risk_tiered)"

[[ -n "$OWNER" && -n "$REPO" && "$REPO" != REPLACE_* ]] || { echo "adopt-ruleset: set owner/repo in $ID_FILE." >&2; exit 1; }
[[ "$APP_ID" =~ ^[0-9]+$ && "$APP_ID" -gt 0 ]] || { echo "adopt-ruleset: gate_runner_app_id must be the NUMERIC App ID of the installed Gate Runner App (got '$APP_ID'). Create+install the App first, then set it in $ID_FILE." >&2; exit 1; }

# Under `human`, require a CODEOWNER approval; under auto/risk_tiered the green gate
# replaces approval for low-risk (risk-labelled issues are held by the Merge Controller).
if [[ "$MERGE_POLICY" == "human" ]]; then REVIEW=1; CODEOWNER=true; else REVIEW=0; CODEOWNER=false; fi

RULESET_JSON="$(jq -n \
  --arg name "$RULESET_NAME" \
  --argjson app "$APP_ID" \
  --argjson review "$REVIEW" \
  --argjson codeowner "$CODEOWNER" '
  {
    name: $name,
    target: "branch",
    enforcement: "active",
    conditions: { ref_name: { include: ["refs/heads/main"], exclude: [] } },
    bypass_actors: [],
    rules: ([
      { type: "deletion" },
      { type: "non_fast_forward" },
      { type: "required_linear_history" },
      { type: "required_signatures" },
      { type: "required_status_checks", parameters: {
          strict_required_status_checks_policy: true,
          required_status_checks: [ { context: "autodev/gate", integration_id: $app } ]
      } }
    ] + (if $review > 0 then [
      { type: "pull_request", parameters: {
          required_approving_review_count: $review,
          dismiss_stale_reviews_on_push: true,
          require_code_owner_review: $codeowner,
          require_last_push_approval: false,
          required_review_thread_resolution: false
      } }
    ] else [] end))
  }')"

echo "adopt-ruleset: repo=$OWNER/$REPO ruleset='$RULESET_NAME' app_id=$APP_ID merge_policy=$MERGE_POLICY review_count=$REVIEW"
EXISTING_ID="$(gh api "repos/$OWNER/$REPO/rulesets?includes_parents=true" 2>/dev/null \
  | jq -r --arg n "$RULESET_NAME" '.[] | select(.name==$n) | .id' | head -1)"
if [[ -n "$EXISTING_ID" ]]; then
  echo "adopt-ruleset: updating existing ruleset id=$EXISTING_ID (PUT)"
  echo "$RULESET_JSON" | gh api -X PUT "repos/$OWNER/$REPO/rulesets/$EXISTING_ID" --input - >/dev/null
else
  echo "adopt-ruleset: creating new ruleset (POST)"
  echo "$RULESET_JSON" | gh api -X POST "repos/$OWNER/$REPO/rulesets" --input - >/dev/null
fi
echo "adopt-ruleset: done. Verify with: .claude/scripts/verify-ruleset.sh"
