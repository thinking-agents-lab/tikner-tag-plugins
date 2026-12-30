#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# read the likes on a confluence cloud page, blog post, or comment via the v2 rest api: the count,
# and optionally who liked it. the public api can read likes but cannot add or remove them, and
# it does not expose emoji reactions.

set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  get_likes.sh [options] ID

  ID is the numeric id of the page, blog post, or comment.

options:
  --type TYPE      what ID is: page (default), blogpost, footer-comment, or inline-comment
  --users          also list who liked it (account id and display name)
  --limit N        stop after N users (default 50; 0 = fetch everything)
  --json           emit json: {count} or {count, users: [{accountId, displayName}]}
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  the like count on stdout; with --users, a tsv (accountId, displayName) after it.

exit codes:
  0 success    1 request failed, api error, or bad arguments
EOF
}

err() { printf '%s\n' "$*" >&2; }

command -v curl >/dev/null || { err "curl is required"; exit 1; }
command -v jq >/dev/null || { err "jq is required"; exit 1; }

BASE="${CONFLUENCE_BASE:-}"
EMAIL="${ATLASSIAN_EMAIL:-placeholder}"
TOKEN="${ATLASSIAN_API_TOKEN:-placeholder}"
TYPE="page"
USERS=false
LIMIT=50
AS_JSON=false
ID=""

while [ $# -gt 0 ]; do
  case "$1" in
    --type)
      TYPE="${2:-}"; shift 2
      case "$TYPE" in page|blogpost|footer-comment|inline-comment) ;; *)
        err "--type must be page, blogpost, footer-comment, or inline-comment"; exit 1 ;; esac ;;
    --users) USERS=true; shift ;;
    --limit)
      case "${2:-}" in ''|*[!0-9]*) err "--limit needs a non-negative integer"; exit 1 ;; esac
      LIMIT="$2"; shift 2 ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -n "$ID" ]; then err "unexpected extra argument: $1"; exit 1; fi
      ID="$1"; shift ;;
  esac
done

[ -n "$BASE" ] || { err "set CONFLUENCE_BASE (https://YOURSITE.atlassian.net/wiki)"; exit 1; }
BASE="${BASE%/}"
case "$ID" in
  '') err "no id given (see --help)"; exit 1 ;;
  *[!0-9]*) err "id must be numeric, got '${ID}'"; exit 1 ;;
esac

case "$TYPE" in
  page) PATH_PART="pages" ;;
  blogpost) PATH_PART="blogposts" ;;
  footer-comment) PATH_PART="footer-comments" ;;
  inline-comment) PATH_PART="inline-comments" ;;
esac

cf_api() {
  curl -sS --max-time 60 -u "${EMAIL}:${TOKEN}" -H "Accept: application/json" "$@"
}

# exit with the api's own message on an error reply: the v2 "errors" list, the v1 "statusCode"
# envelope, an empty reply, or non-json. confluence answers 404 (not 401/403) both for content
# the user cannot see and for wrong credentials.
cf_check_error() {
  if [ -z "${1//[[:space:]]/}" ]; then
    err "empty response from the api (check CONFLUENCE_BASE and the credentials)"
    exit 1
  fi
  if ! jq -e . >/dev/null 2>&1 <<<"$1"; then
    err "non-json response from the api:"
    printf '%s\n' "$1" | head -c 2000 >&2
    exit 1
  fi
  if [ "$(jq -r 'type == "object" and (has("errors") or has("statusCode"))' <<<"$1")" = "true" ]; then
    jq -r 'if has("errors") then
             (.errors[0] | "confluence \(.status // "") \(.code // ""): "
                           + (.detail // .title // "unknown error"))
           else
             "confluence \(.statusCode): "
             + (.data.errors[0].message.translation? // .message // "unknown error")
           end' <<<"$1" >&2
    exit 1
  fi
}

RESP="$(cf_api "${BASE}/api/v2/${PATH_PART}/${ID}/likes/count")"
cf_check_error "$RESP"
COUNT="$(jq -r '.count // 0' <<<"$RESP")"
err "${TYPE} ${ID}: ${COUNT} like(s)"

if [ "$USERS" = false ]; then
  if [ "$AS_JSON" = true ]; then jq -cn --argjson c "$COUNT" '{count: $c}'; else printf '%s\n' "$COUNT"; fi
  exit 0
fi

# collect the account ids, following the v2 cursor
IDS=()
CURSOR=""
while :; do
  URL="${BASE}/api/v2/${PATH_PART}/${ID}/likes/users?limit=25"
  if [ -n "$CURSOR" ]; then URL="${URL}&cursor=${CURSOR}"; fi
  RESP="$(cf_api "$URL")"
  cf_check_error "$RESP"
  while IFS= read -r acc; do
    [ -n "$acc" ] && IDS+=("$acc")
  done < <(jq -r '.results[]?.accountId // empty' <<<"$RESP")
  if [ "$LIMIT" -gt 0 ] && [ "${#IDS[@]}" -ge "$LIMIT" ]; then IDS=("${IDS[@]:0:$LIMIT}"); break; fi
  CURSOR="$(jq -r '._links.next // empty' <<<"$RESP" | sed -n 's/.*cursor=\([^&]*\).*/\1/p')"
  if [ -z "$CURSOR" ]; then break; fi
done

# resolve each account id to a display name; an account the caller cannot see keeps an empty name
ROWS=""
for acc in "${IDS[@]+"${IDS[@]}"}"; do
  U="$(cf_api -G "${BASE}/rest/api/user" --data-urlencode "accountId=${acc}" || true)"
  NAME="$(jq -r '.displayName // .publicName // empty' <<<"$U" 2>/dev/null || true)"
  ROWS+="$(jq -cn --arg a "$acc" --arg n "$NAME" '{accountId: $a, displayName: $n}')"$'\n'
done

if [ "$AS_JSON" = true ]; then
  jq -sc --argjson c "$COUNT" '{count: $c, users: .}' <<<"$ROWS"
else
  printf '%s\n' "$COUNT"
  printf 'accountId\tdisplayName\n'
  if [ -n "$ROWS" ]; then jq -r '[.accountId, .displayName] | @tsv' <<<"$ROWS"; fi
fi
