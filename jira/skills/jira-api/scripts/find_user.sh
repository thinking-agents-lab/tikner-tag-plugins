#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# find jira cloud users by name or email over the rest api v3, to get the account id that
# assigning an issue or mentioning someone needs.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage:
  find_user.sh [options] 'name or email'
  find_user.sh --me

options:
  --me               print the account of the credentials in use
  --assignable KEY   only users who can be assigned issues in project KEY
  --limit N          at most N users (default 20)
  --json             emit jsonl {accountId, displayName, active} instead of tsv
  -h, --help         show this help

  email addresses are only matched when the user's profile lets others see them.

environment:
  JIRA_BASE            site root, e.g. https://your-domain.atlassian.net (required)
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  tsv (accountId, displayName, active), people only (no apps), on stdout.

exit codes:
  0 success    1 request failed, api error, or bad arguments
USAGE
}

err() { printf '%s\n' "$*" >&2; }

command -v curl >/dev/null || { err "curl is required"; exit 1; }
command -v jq >/dev/null || { err "jq is required"; exit 1; }

BASE="${JIRA_BASE:-}"
EMAIL="${ATLASSIAN_EMAIL:-placeholder}"
TOKEN="${ATLASSIAN_API_TOKEN:-placeholder}"

# jira_req METHOD URL [JSON_BODY] — sets RESP_BODY and RESP_CODE
jira_req() {
  local method="$1" url="$2" data="${3:-}" out
  if [ -n "$data" ]; then
    out="$(curl -sS --max-time 60 -u "${EMAIL}:${TOKEN}" \
      -H "Accept: application/json" -H "Content-Type: application/json" \
      -X "$method" "$url" --data-binary "$data" -w '\n%{http_code}')"
  else
    out="$(curl -sS --max-time 60 -u "${EMAIL}:${TOKEN}" -H "Accept: application/json" \
      -X "$method" "$url" -w '\n%{http_code}')"
  fi
  RESP_CODE="${out##*$'\n'}"
  RESP_BODY="${out%$'\n'*}"
}

# exit with the api's own message ({errorMessages, errors}) when the last request failed.
# jira answers 404 both for an issue that does not exist and for one these credentials cannot see.
jira_check() {
  if [ "$RESP_CODE" -lt 300 ]; then return 0; fi
  if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$RESP_BODY"; then
    jq -r --arg c "$RESP_CODE" '"jira \($c): " +
      ( ((.errorMessages // [])
         + ((.errors // {}) | to_entries | map("\(.key): \(.value)"))
         + (if .message then [.message] else [] end)
        ) | if length > 0 then join("; ") else "unknown error" end )' <<<"$RESP_BODY" >&2
  elif [ -n "${RESP_BODY//[[:space:]]/}" ]; then
    err "jira ${RESP_CODE}:"
    printf '%s\n' "$RESP_BODY" | head -c 1000 >&2
  else
    err "jira ${RESP_CODE} with an empty reply (check JIRA_BASE and the credentials)"
  fi
  exit 1
}

need_base() {
  [ -n "$BASE" ] || { err "set JIRA_BASE (e.g. https://your-domain.atlassian.net)"; exit 1; }
  BASE="${BASE%/}"
}

# an issue key (PROJ-123) or a numeric issue id
check_key() {
  if ! [[ "$1" =~ ^([A-Za-z][A-Za-z0-9_]*-[0-9]+|[0-9]+)$ ]]; then
    err "expected an issue key like PROJ-123, got '${1:-nothing}'"; exit 1
  fi
}

QUERY=""
ME=false
PROJECT=""
LIMIT=20
AS_JSON=false

while [ $# -gt 0 ]; do
  case "$1" in
    --me) ME=true; shift ;;
    --assignable)
      PROJECT="${2:-}"; shift 2
      [[ "$PROJECT" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]] || { err "--assignable needs a project key"; exit 1; } ;;
    --limit)
      case "${2:-}" in ''|*[!0-9]*|0) err "--limit needs a positive integer"; exit 1 ;; esac
      LIMIT="$2"; shift 2 ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -n "$QUERY" ]; then err "unexpected extra argument: $1 (quote the name)"; exit 1; fi
      QUERY="$1"; shift ;;
  esac
done

need_base
if [ "$ME" = true ]; then
  jira_req GET "${BASE}/rest/api/3/myself"
  jira_check
  USERS="$(jq -c '[.]' <<<"$RESP_BODY")"
else
  [ -n "${QUERY//[[:space:]]/}" ] || { err "give a name or email to look for (or --me)"; exit 1; }
  Q="$(jq -rn --arg q "$QUERY" '$q|@uri')"
  if [ -n "$PROJECT" ]; then
    jira_req GET "${BASE}/rest/api/3/user/assignable/search?project=${PROJECT}&query=${Q}&maxResults=${LIMIT}"
  else
    jira_req GET "${BASE}/rest/api/3/user/search?query=${Q}&maxResults=${LIMIT}"
  fi
  jira_check
  USERS="$(jq -c '[.[] | select(.accountType == "atlassian")]' <<<"$RESP_BODY")"
fi

if [ "$AS_JSON" = true ]; then
  jq -c '.[] | {accountId, displayName, active}' <<<"$USERS"
else
  printf 'accountId\tdisplayName\tactive\n'
  jq -r '.[] | [.accountId, (.displayName // ""), (.active // "" | tostring)] | @tsv' <<<"$USERS"
fi
err "$(jq 'length' <<<"$USERS") user(s)"
