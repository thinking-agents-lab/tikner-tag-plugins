#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# resolve, or reopen, an inline comment on a confluence cloud page via the v2 rest api. only
# inline comments have a resolved state; footer comments do not.

set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  resolve_comment.sh [options] COMMENT_ID

  COMMENT_ID is the numeric id of a top-level inline comment (get_comments.sh --type inline
  lists them).

options:
  --reopen         reopen a resolved comment instead of resolving it
  --json           emit {id, resolutionStatus} on stdout instead of just the status
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  the new status (resolved or reopened) on stdout. a confirmation line goes to stderr.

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
RESOLVED=true
AS_JSON=false
COMMENT_ID=""

while [ $# -gt 0 ]; do
  case "$1" in
    --reopen) RESOLVED=false; shift ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -n "$COMMENT_ID" ]; then err "unexpected extra argument: $1"; exit 1; fi
      COMMENT_ID="$1"; shift ;;
  esac
done

[ -n "$BASE" ] || { err "set CONFLUENCE_BASE (https://YOURSITE.atlassian.net/wiki)"; exit 1; }
BASE="${BASE%/}"
case "$COMMENT_ID" in
  '') err "no comment id given (see --help)"; exit 1 ;;
  *[!0-9]*) err "comment id must be numeric, got '${COMMENT_ID}'"; exit 1 ;;
esac

cf_api() {
  curl -sS --max-time 60 -u "${EMAIL}:${TOKEN}" \
    -H "Accept: application/json" -H "Content-Type: application/json" "$@"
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

# the update must carry the next version number and the body, so read the comment first
CUR="$(cf_api "${BASE}/api/v2/inline-comments/${COMMENT_ID}?body-format=storage")"
if jq -e '.errors[0].status == 404' >/dev/null 2>&1 <<<"$CUR"; then
  err "inline comment ${COMMENT_ID} not found — footer comments cannot be resolved, and a wrong id or wrong credentials also give 404"
  exit 1
fi
cf_check_error "$CUR"

if [ "$RESOLVED" = true ] && [ "$(jq -r '.resolutionStatus // ""' <<<"$CUR")" = "resolved" ]; then
  err "inline comment ${COMMENT_ID} is already resolved"
fi

PAYLOAD="$(jq -c --argjson resolved "$RESOLVED" '
  {version: {number: ((.version.number // 1) + 1)},
   body: {representation: "storage", value: (.body.storage.value // "")},
   resolved: $resolved}' <<<"$CUR")"

RESP="$(cf_api -X PUT "${BASE}/api/v2/inline-comments/${COMMENT_ID}" -d "$PAYLOAD")"
cf_check_error "$RESP"

STATUS="$(jq -r '.resolutionStatus // "?"' <<<"$RESP")"
err "inline comment ${COMMENT_ID} is now ${STATUS}"

if [ "$AS_JSON" = true ]; then
  jq -c '{id, resolutionStatus}' <<<"$RESP"
else
  printf '%s\n' "$STATUS"
fi
