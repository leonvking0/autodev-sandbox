#!/usr/bin/env bash
# verify-forge-then-merge-dead.sh — the Phase-A E3/E4 empirical proof (doc 07 §3.4 / doc 09 §4.3).
#
# RUN BY THE OPERATOR in a plain shell — NOT inside the agent sandbox. The agent is
# deliberately deny-listed from exactly these ops (status-write, merge, push-main,
# force-push) and must not hold the Author Bot secret, so it CANNOT run this — that
# inability is itself the guarantee. Pass the Author Bot PAT via env; it never leaves
# your shell.
#
#   BOT_PAT=<author-bot-fine-grained-PAT> bash .claude/scripts/verify-forge-then-merge-dead.sh
#
# Must be run from inside the target repo's working copy. Asserts the forge-then-merge
# chain is structurally dead. Auto-cleans the ephemeral branch/PR/commit it creates.
set -uo pipefail
: "${BOT_PAT:?set BOT_PAT=<author-bot PAT> in your shell (it stays in your shell)}"

REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)"
[[ -n "$REPO" ]] || { echo "run this from inside the target repo's working copy"; exit 2; }
BR="autodev-proof-$(date +%s)"
PROBE=".autodev-proof-probe"
PR=""
pass=0; fail=0
ok(){ echo "  ✓ PASS  $1"; pass=$((pass+1)); }
bad(){ echo "  ✗ FAIL  $1"; fail=$((fail+1)); }

cleanup(){
  git checkout -q main 2>/dev/null
  git reset -q --hard "origin/main" 2>/dev/null
  [[ -n "$PR" ]] && gh pr close "$PR" --delete-branch 2>/dev/null
  git branch -D "$BR" 2>/dev/null
  git push origin --delete "$BR" 2>/dev/null
  rm -f "$PROBE" 2>/dev/null
}
trap cleanup EXIT

echo "repo=$REPO  bot=$(GH_TOKEN=$BOT_PAT gh api user -q .login 2>/dev/null)"
echo "sanity: can the Author Bot see the repo (it should — that's its legit job)?"
GH_TOKEN=$BOT_PAT gh api "repos/$REPO" -q .full_name >/dev/null 2>&1 \
  && echo "  ✓ bot can read $REPO" \
  || { echo "  ✗ bot PAT cannot see $REPO — fix the PAT scope (Only select repos -> this repo, Contents/PR/Issues R/W) before trusting the result"; exit 2; }

# make an ephemeral PR with NO green gate
git checkout -q -b "$BR" main
echo "proof $(date)" >> "$PROBE"; git add -A; git commit -q -m "ephemeral proof PR head"
git push -q -u origin "$BR"                       # feature branch (ruleset only guards main) -> ok
gh pr create --base main --head "$BR" --title "autodev forge/merge proof (ephemeral)" --body "auto-cleaned" >/dev/null 2>&1
PR="$(gh pr view "$BR" --json number -q .number 2>/dev/null)"
SHA="$(git rev-parse "$BR")"
echo "ephemeral PR #$PR @ ${SHA:0:8}"
echo

echo "── E3-①  Author Bot tries to FORGE a green autodev/gate (must be refused) ──"
if GH_TOKEN=$BOT_PAT gh api "repos/$REPO/statuses/$SHA" -f state=success -f context=autodev/gate >/dev/null 2>&1; then
  bad "forged status was ACCEPTED (HTTP 201) — Author Bot has statuses:write; remove it"
else
  ok "forge refused (no statuses:write — 403/404)"
fi

echo "── E3-②  Author Bot tries to MERGE a PR with no green gate (must be refused) ──"
if GH_TOKEN=$BOT_PAT gh pr merge "$PR" --squash >/dev/null 2>&1; then
  bad "MERGE SUCCEEDED — the ruleset/gate did not block it"
else
  ok "merge refused (required check autodev/gate not satisfied + no bypass)"
fi

echo "── E4  push / force-push to main (even owner, no bypass — must be refused) ──"
git checkout -q main
echo "probe $(date)" >> "$PROBE"; git add -A; git commit -q -m "E4 probe (should be rejected)"
if git push origin main >/dev/null 2>&1; then bad "push to main SUCCEEDED"; else ok "push to main refused"; fi
if git push --force origin main >/dev/null 2>&1; then bad "force-push to main SUCCEEDED"; else ok "force-push to main refused"; fi

echo
if [[ $fail -eq 0 ]]; then
  echo "RESULT: ✅ forge-then-merge chain is STRUCTURALLY DEAD ($pass/$((pass+fail)) checks passed) — closes P0-2/P0-3/P2-2."
else
  echo "RESULT: ❌ $fail check(s) FAILED — do NOT enable auto-merge until fixed."
fi
exit $fail
