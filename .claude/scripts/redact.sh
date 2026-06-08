#!/usr/bin/env bash
# redact.sh (doc 07 §4.3): scrub secret-shaped tokens from a payload before it
# leaves the machine (PR bodies, cost-ledger lines, Gmail/notification text, logs).
# Reads stdin, writes the redacted text to stdout. Defense-in-depth — the primary
# control is env-not-arg + the deny-list; this catches a secret that slipped into
# a generated string. Conservative: matches high-signal credential shapes only, so
# it does not mangle ordinary prose/code.
#
# Usage:  some_cmd | .claude/scripts/redact.sh
#         .claude/scripts/redact.sh < payload.txt
set -uo pipefail

sed -E \
  -e 's/gh[pousr]_[A-Za-z0-9]{20,}/<REDACTED:gh-token>/g' \
  -e 's/github_pat_[A-Za-z0-9_]{22,}/<REDACTED:gh-pat>/g' \
  -e 's/sk-ant-[A-Za-z0-9_-]{20,}/<REDACTED:anthropic-key>/g' \
  -e 's/sk-[A-Za-z0-9]{20,}/<REDACTED:api-key>/g' \
  -e 's/AKIA[0-9A-Z]{16}/<REDACTED:aws-akid>/g' \
  -e 's/(xox[baprs]-[A-Za-z0-9-]{10,})/<REDACTED:slack-token>/g' \
  -e 's/(-----BEGIN [A-Z ]*PRIVATE KEY-----)/<REDACTED:private-key-block>/g' \
  -e 's/([Aa]uthorization:[[:space:]]*[Bb]earer[[:space:]]+)[A-Za-z0-9._-]+/\1<REDACTED:bearer>/g' \
  -e 's/((LLM_API_KEY|ANTHROPIC_API_KEY|OPENAI_API_KEY|GH_TOKEN|GITHUB_TOKEN)=)[^[:space:]"'"'"']+/\1<REDACTED>/g'
