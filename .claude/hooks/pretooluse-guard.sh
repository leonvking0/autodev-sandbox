#!/usr/bin/env bash
# PreToolUse(Bash) guard (doc 07 §2.2). Dynamic, stateful enforcement that the
# static deny-list cannot do: it reads the RESOLVED command string AND the LIVE
# git branch, catching variants the prefix-globs miss (e.g. a command that cd's
# then pushes). Blocks via exit 2 (stderr is fed back to the model as the reason).
# Five checks: direct-to-main, force-push/ref-delete, merge verbs, status/check
# forgery, secret-read / protection-or-ruleset mutation.
set -uo pipefail
EVENT="$(cat)"
CMD="$(jq -r '.tool_input.command // ""' <<<"$EVENT" 2>/dev/null)"
CWD="$(jq -r '.cwd // ""' <<<"$EVENT" 2>/dev/null)"
[[ -z "$CMD" ]] && exit 0   # nothing to inspect
block(){ echo "BLOCKED by pretooluse-guard: $1" >&2; exit 2; }

# (1) direct-to-main / master — the rule ditto broke twice (RESEARCH-BRIEF #6)
if grep -Eq 'git[[:space:]]+push.*(origin[[:space:]]+(main|master)\b|HEAD:(main|master)\b|:[[:space:]]*(main|master)\b)' <<<"$CMD"; then
  block "push to protected base. Push to autodev/<issue> and open a PR."
fi
# Also block a push while HEAD *is* main/master (covers a bare 'git push')
if grep -Eq '^[[:space:]]*git[[:space:]]+push' <<<"$CMD"; then
  BR="$(git -C "$CWD" rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')"
  if [[ "$BR" == "main" || "$BR" == "master" ]]; then
    block "refusing to push from a protected branch (HEAD=$BR). Switch to autodev/<issue>."
  fi
fi

# (2) force-push / history-rewrite / ref-delete (defense-in-depth over deny group B)
if grep -Eq 'git[[:space:]]+push.*(--force\b|[[:space:]]-f\b|--force-with-lease\b|[[:space:]]\+|--delete\b|[[:space:]]-d\b)' <<<"$CMD"; then
  block "force-push / ref-delete is forbidden; branches are append-only."
fi

# (3) any merge verb from the bot (T2 — the Author Bot has NO merge identity)
if grep -Eq 'gh[[:space:]]+pr[[:space:]]+merge|git[[:space:]]+merge\b' <<<"$CMD"; then
  block "merge is the Merge Controller's (deterministic, outside the sandbox; doc 09). Emit MERGE_READY and stop."
fi

# (3b) any commit-status / check write (T2b — gate-forgery; gate is the Gate Runner app's)
if grep -Eq 'gh[[:space:]]+api.*(statuses|check-runs|check-suites)' <<<"$CMD"; then
  block "writing a commit-status/check is forbidden — autodev/gate belongs to the Gate Runner app (T2b forge-green-gate)."
fi

# (4a) secret-file read/copy that slipped the globs (T4)
if grep -Eq '(\.env|id_rsa|id_ed25519|id_ecdsa|\.pem|\.key|secrets|credentials|hosts\.yml|\.kdbx|\.gpg)' <<<"$CMD" \
   && grep -Eq '(\bcat\b|\bcp\b|\bmv\b|\btee\b|>>|>|git[[:space:]]+(diff|show|log[[:space:]]+-p))' <<<"$CMD"; then
  block "secret-shaped path in a read/copy command — refused (T4)."
fi
# (4b) protection / ruleset / repo-settings mutation via API (T2/T2b)
if grep -Eq 'gh[[:space:]]+api.*(branches/.*protection|rulesets|/rules)' <<<"$CMD" \
   && grep -Eq '(-X[[:space:]]+(POST|PUT|PATCH|DELETE)|--method)' <<<"$CMD"; then
  block "mutating branch protection / rulesets is forbidden — the ruleset is the Human Admin's; the bot cannot weaken its own gate (T2/T2b)."
fi

exit 0
