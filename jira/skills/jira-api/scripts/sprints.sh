#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# jira software boards and sprints over the agile rest api: list boards, list a board's sprints,
# and list the issues of a sprint or of a board.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage:
  sprints.sh boards [--project KEY]                  # boards (id, name, type)
  sprints.sh sprints BOARD_ID [--state STATES]       # a scrum board's sprints
  sprints.sh issues --sprint SPRINT_ID               # issues in a sprint
  sprints.sh issues --board BOARD_ID                 # issues on a board (kanban included)

options:
  --project KEY    boards of one project only
  --state STATES   comma-separated sprint states: active, future, closed (default active,future)
  --jql JQL        filter the issues further, e.g. 'assignee = currentUser()'
  --limit N        stop after N results (default 100; 0 = everything)
  --json           emit jsonl instead of tsv
  -h, --help       show this help

  "the current sprint" is: sprints.sh sprints BOARD_ID --state active, then issues --sprint ID.
  a kanban board has no sprints: list its issues with --board.

environment:
  JIRA_BASE            site root, e.g. https://your-domain.atlassian.net (required)
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  tsv with a header, or jsonl with --json. the count goes to stderr.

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

ACTION="${1:-}"
[ $# -gt 0 ] && shift
case "$ACTION" in
  boards|sprints|issues) ;;
  -h|--help) usage; exit 0 ;;
  '') err "say boards, sprints or issues (see --help)"; exit 1 ;;
  *) err "unknown action: ${ACTION} (boards, sprints or issues)"; exit 1 ;;
esac

PROJECT=""
STATE="active,future"
JQL=""
LIMIT=100
AS_JSON=false
BOARD=""
SPRINT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --project) PROJECT="${2:-}"; shift 2 ;;
    --state)
      STATE="${2:-}"; shift 2
      [[ "$STATE" =~ ^(active|future|closed)(,(active|future|closed))*$ ]] \
        || { err "--state takes active, future, closed, comma-separated"; exit 1; } ;;
    --jql) JQL="${2:-}"; shift 2 ;;
    --limit)
      case "${2:-}" in ''|*[!0-9]*) err "--limit needs a non-negative integer"; exit 1 ;; esac
      LIMIT="$2"; shift 2 ;;
    --board) BOARD="${2:-}"; shift 2 ;;
    --sprint) SPRINT="${2:-}"; shift 2 ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ "$ACTION" = "sprints" ] && [ -z "$BOARD" ]; then BOARD="$1"; shift
      else err "unexpected argument: $1"; exit 1; fi ;;
  esac
done

need_base
for n in "$BOARD" "$SPRINT"; do
  case "$n" in *[!0-9]*) err "board and sprint ids are numbers, got '${n}'"; exit 1 ;; esac
done

# page URL JQ_ROWS HEADER — follow startAt/isLast, print rows, stop at LIMIT
page() {
  local url="$1" rows="$2" header="$3" start=0 got=0 n take sep="?"
  case "$url" in *\?*) sep="&" ;; esac
  while :; do
    jira_req GET "${url}${sep}startAt=${start}&maxResults=50"
    jira_check
    if [ "$AS_JSON" = false ] && [ "$start" -eq 0 ]; then printf '%s\n' "$header"; fi
    n="$(jq "(.values // .issues) | length" <<<"$RESP_BODY")"
    take="$n"
    if [ "$LIMIT" -gt 0 ] && [ $(( got + n )) -gt "$LIMIT" ]; then take=$(( LIMIT - got )); fi
    if [ "$AS_JSON" = true ]; then
      jq -c --argjson t "$take" "(.values // .issues)[:\$t][] | ${rows}" <<<"$RESP_BODY"
    else
      jq -r --argjson t "$take" "(.values // .issues)[:\$t][] | ${rows} | [.[]] | map(. // \"\" | tostring) | @tsv" <<<"$RESP_BODY"
    fi
    got=$(( got + take ))
    if [ "$LIMIT" -gt 0 ] && [ "$got" -ge "$LIMIT" ]; then break; fi
    if [ "$n" -eq 0 ]; then break; fi
    if [ "$(jq -r 'if has("isLast") then .isLast else ((.startAt + (.issues | length)) >= .total) end' <<<"$RESP_BODY")" = "true" ]; then break; fi
    start=$(( start + n ))
  done
  err "${got} result(s)"
}

ISSUE_ROWS='{key, summary: .fields.summary, status: .fields.status.name, assignee: .fields.assignee.displayName, type: .fields.issuetype.name}'
JQL_PARAM=""
if [ -n "$JQL" ]; then JQL_PARAM="&jql=$(jq -rn --arg q "$JQL" '$q|@uri')"; fi
FIELDS_PARAM="fields=summary,status,assignee,issuetype"

case "$ACTION" in
  boards)
    URL="${BASE}/rest/agile/1.0/board"
    if [ -n "$PROJECT" ]; then URL="${URL}?projectKeyOrId=$(jq -rn --arg p "$PROJECT" '$p|@uri')"; fi
    page "$URL" '{id, name, type, project: .location.projectKey}' $'id\tname\ttype\tproject' ;;
  sprints)
    [ -n "$BOARD" ] || { err "sprints needs a BOARD_ID (sprints.sh boards lists them)"; exit 1; }
    page "${BASE}/rest/agile/1.0/board/${BOARD}/sprint?state=${STATE}" \
      '{id, name, state, startDate, endDate, goal}' $'id\tname\tstate\tstartDate\tendDate\tgoal' ;;
  issues)
    if [ -n "$SPRINT" ] && [ -z "$BOARD" ]; then
      URL="${BASE}/rest/agile/1.0/sprint/${SPRINT}/issue?${FIELDS_PARAM}${JQL_PARAM}"
    elif [ -n "$BOARD" ] && [ -z "$SPRINT" ]; then
      URL="${BASE}/rest/agile/1.0/board/${BOARD}/issue?${FIELDS_PARAM}${JQL_PARAM}"
    else
      err "issues needs --sprint ID or --board ID"; exit 1
    fi
    page "$URL" "$ISSUE_ROWS" $'key\tsummary\tstatus\tassignee\ttype' ;;
esac
