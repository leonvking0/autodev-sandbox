#!/usr/bin/env bash
# Stop hook (doc 07 §2.4): a session must NOT stop with unpushed commits on an
# autodev/* branch and no control signal — that is a silent abandonment, and the
# resume logic would re-do the issue and risk a DUPLICATE PR (the idempotency
# hazard doc 01 owns). On that condition: push the work, append BLOCKED to the
# run's control.log (so resume is idempotent), and exit 2 to block the stop so the
# orchestrator handles BLOCKED deterministically. No-op (exit 0) on any other
# branch — safe for harness self-development on phase-a/* or main.
EVENT="$(cat)"
CWD="$(jq -r '.cwd // ""' <<<"$EVENT" 2>/dev/null)"
[[ -n "$CWD" && -d "$CWD" ]] || exit 0
cd "$CWD" || exit 0
BR="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')"
[[ "$BR" == autodev/* ]] || exit 0                  # only guards autodev/* work branches
CUR="$(cat .autodev/run/CURRENT 2>/dev/null || echo '')"
RUN=".autodev/run/$CUR"
UNPUSHED="$(git log --oneline '@{u}..HEAD' 2>/dev/null || git log --oneline -n 1 2>/dev/null)"
if [[ -n "$UNPUSHED" ]] \
   && ! grep -q 'ISSUE_READY\|MERGE_READY\|BLOCKED' "$RUN/control.log" 2>/dev/null; then
  git push origin "$BR" 2>/dev/null || true        # flush so resume is idempotent
  mkdir -p "$RUN" 2>/dev/null || true
  echo "BLOCKED: $(basename "$BR") session stopped with unflushed work" >> "$RUN/control.log" 2>/dev/null || true
  echo "Stopping with unpushed work on $BR and no control signal — flushed + marked BLOCKED for idempotent resume." >&2
  exit 2
fi
exit 0
