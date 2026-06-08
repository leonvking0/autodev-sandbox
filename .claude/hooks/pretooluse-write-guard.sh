#!/usr/bin/env bash
# PreToolUse(Write|Edit|MultiEdit) guard (doc 07 §2.2): (a) never write a
# secret-shaped path (T4); (b) the GREEN-diff invariant — an EXISTING file in the
# GREEN set must be edited via SEARCH/REPLACE (Edit), never whole-file Write (the
# measured "markdown-fiasco" anti-pattern, CONTEXT.md / doc 06). The active regime
# + GREEN file set are published by the inner loop to
# .autodev/run/<run-id>/regime.json. FAIL-OPEN when that file is absent (Phase A:
# the inner loop does not publish it yet, so the GREEN check is a no-op; the
# secret-path check always fires). Blocks via exit 2.
set -uo pipefail
EVENT="$(cat)"
TOOL="$(jq -r '.tool_name // ""' <<<"$EVENT" 2>/dev/null)"
FILE="$(jq -r '.tool_input.file_path // ""' <<<"$EVENT" 2>/dev/null)"
CWD="$(jq -r '.cwd // ""' <<<"$EVENT" 2>/dev/null)"
block(){ echo "BLOCKED by write-guard: $1" >&2; exit 2; }
[[ -z "$FILE" ]] && exit 0

# (a) never write a secret-shaped path, regardless of tool (T4)
case "$FILE" in
  *.env|*.env.*|*.key|*.pem|*id_rsa*|*id_ed25519*|*id_ecdsa*|*secrets*|*credentials*|*.kdbx|*.gpg)
    block "refusing to write a secret-shaped path: $FILE" ;;
esac

# (b) GREEN regime: existing file must be SEARCH/REPLACE-edited, not whole-file written.
[[ -z "$CWD" ]] && exit 0
CUR="$(cat "$CWD/.autodev/run/CURRENT" 2>/dev/null || echo '')"
[[ -z "$CUR" ]] && exit 0                       # no active run-state -> fail-open
RG="$CWD/.autodev/run/$CUR/regime.json"
[[ -f "$RG" ]] || exit 0                          # no regime published -> fail-open
[[ "$(jq -r '.regime // ""' "$RG" 2>/dev/null)" == "GREEN" ]] || exit 0
REL="${FILE#"$CWD"/}"
if [[ -f "$FILE" && "$TOOL" == "Write" ]] \
   && jq -e --arg f "$REL" '.green_existing[]? | select(.==$f)' "$RG" >/dev/null 2>&1; then
  block "GREEN edit to an EXISTING file '$REL' must use SEARCH/REPLACE (Edit), not whole-file Write (measured anti-pattern, doc 06)."
fi
exit 0
