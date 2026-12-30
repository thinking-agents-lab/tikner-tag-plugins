#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# list jira cloud projects, or show one project with the issue types and statuses it uses, over
# the rest api v3.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage:
  projects.sh [options]              # list the projects these credentials can see
  projects.sh [options] PROJECT_KEY  # one project: lead, issue types, and statuses per type

options:
  --query TEXT     list only projects whose key or name contains TEXT
  --json           emit json instead of tsv / readable text
  -h, --help       show this help

environment:
  JIRA_BASE            site root, e.g. https://your-domain.atlassian.net (required)
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  list: tsv (key, name, type, style). one project: readable text, or one json object.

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
AS_JSON=false
PROJECT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --query) QUERY="${2:-}"; shift 2 ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -n "$PROJECT" ]; then err "unexpected extra argument: $1"; exit 1; fi
      PROJECT="$1"; shift ;;
  esac
done

need_base

if [ -z "$PROJECT" ]; then
  [ "$AS_JSON" = true ] || printf 'key\tname\ttype\tstyle\n'
  START=0
  SEEN=0
  while :; do
    jira_req GET "${BASE}/rest/api/3/project/search?startAt=${START}&maxResults=50&query=$(jq -rn --arg q "$QUERY" '$q|@uri')"
    jira_check
    if [ "$AS_JSON" = true ]; then
      jq -c '.values[] | {key, name, type: .projectTypeKey, style}' <<<"$RESP_BODY"
    else
      jq -r '.values[] | [.key, .name, .projectTypeKey, (.style // "")] | @tsv' <<<"$RESP_BODY"
    fi
    N="$(jq '.values | length' <<<"$RESP_BODY")"
    SEEN=$(( SEEN + N ))
    if [ "$(jq -r '.isLast // true' <<<"$RESP_BODY")" = "true" ] || [ "$N" -eq 0 ]; then break; fi
    START="$SEEN"
  done
  err "${SEEN} project(s)"
  exit 0
fi

[[ "$PROJECT" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]] || { err "expected a project key like PROJ, got '${PROJECT}'"; exit 1; }
jira_req GET "${BASE}/rest/api/3/project/${PROJECT}"
jira_check
INFO="$RESP_BODY"
jira_req GET "${BASE}/rest/api/3/project/${PROJECT}/statuses"
jira_check
STATUSES="$RESP_BODY"

OUT="$(jq -c --argjson st "$STATUSES" '
  {key, name, type: .projectTypeKey, style, lead: .lead.displayName,
   issueTypes: [ $st[] | {name, subtask, statuses: [.statuses[].name]} ]}' <<<"$INFO")"

if [ "$AS_JSON" = true ]; then printf '%s\n' "$OUT"; exit 0; fi
jq -r '
  "\(.key)  \(.name)",
  "type: \(.type)   style: \(.style // "-")   lead: \(.lead // "-")",
  "",
  "issue types and their statuses:",
  (.issueTypes[] | "  \(.name)\(if .subtask then " (subtask)" else "" end): \(.statuses | join(", "))")
' <<<"$OUT"
