#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# add a footer comment to a confluence cloud page via the v2 rest api. 

set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  add_comment.sh [options] PAGE_ID 'comment text'
  echo 'comment text' | add_comment.sh [options] PAGE_ID

  PAGE_ID is the numeric page id.

options:
  --storage        treat the comment body as storage-format xhtml (default: plain text
                   auto-wrapped in <p> tags)
  --parent ID      reply to an existing comment (creates a child comment)
  --json           emit the full api response as json on stdout instead of just the id
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user
  ATLASSIAN_API_TOKEN  basic-auth token

output:
  the new comment's numeric id on stdout (or full json with --json).
  a confirmation line goes to stderr.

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
AS_STORAGE=false
AS_JSON=false
PARENT_ID=""
PAGE_ID=""
BODY_TEXT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --storage) AS_STORAGE=true; shift ;;
    --parent)
      PARENT_ID="${2:-}"; shift 2
      case "$PARENT_ID" in
        ''|*[!0-9]*) err "--parent needs a numeric comment id"; exit 1 ;;
      esac ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -z "$PAGE_ID" ]; then
        PAGE_ID="$1"; shift
      elif [ -z "$BODY_TEXT" ]; then
        BODY_TEXT="$1"; shift
      else
        err "unexpected extra argument: $1"; exit 1
      fi ;;
  esac
done

[ -n "$BASE" ] || { err "set CONFLUENCE_BASE (https://YOURSITE.atlassian.net/wiki)"; exit 1; }
BASE="${BASE%/}"
case "$PAGE_ID" in
  '') err "no page id given (see --help)"; exit 1 ;;
  *[!0-9]*) err "page id must be numeric, got '${PAGE_ID}'"; exit 1 ;;
esac

if [ -z "$BODY_TEXT" ]; then
  if [ -t 0 ]; then err "no comment text (pass as argument or on stdin)"; exit 1; fi
  BODY_TEXT="$(cat)"
fi
if [ -z "${BODY_TEXT//[[:space:]]/}" ]; then err "comment text is empty"; exit 1; fi

# wrap plain text in <p> unless --storage was given
if [ "$AS_STORAGE" = false ]; then
  # escape html special chars in plain text
  BODY_TEXT="${BODY_TEXT//&/&amp;}"
  BODY_TEXT="${BODY_TEXT//</&lt;}"
  BODY_TEXT="${BODY_TEXT//>/&gt;}"
  BODY_TEXT="<p>${BODY_TEXT}</p>"
fi

cf_api() {
  curl -sS --max-time 60 -u "${EMAIL}:${TOKEN}" \
    -H "Accept: application/json" -H "Content-Type: application/json" "$@"
}

cf_check_error() {
  if ! jq -e . >/dev/null 2>&1 <<<"$1"; then
    err "non-json response from the api:"
    printf '%s\n' "$1" | head -c 2000 >&2
    exit 1
  fi
  if [ "$(jq -r 'type == "object" and has("errors")' <<<"$1")" = "true" ]; then
    jq -r '.errors[0] | "confluence \(.status // "") \(.code // ""): "
           + (.detail // .title // "unknown error")' <<<"$1" >&2
    exit 1
  fi
}

# build the json payload with jq 
PAYLOAD="$(jq -nc --arg pid "$PAGE_ID" --arg body "$BODY_TEXT" --arg parent "$PARENT_ID" '
  {
    pageId: $pid,
    body: {
      representation: "storage",
      value: $body
    }
  }
  + (if $parent != "" then {parentCommentId: $parent} else {} end)
')"

RESP="$(cf_api -X POST "${BASE}/api/v2/footer-comments" -d "$PAYLOAD")"
cf_check_error "$RESP"

COMMENT_ID="$(jq -r '.id // empty' <<<"$RESP")"
err "comment ${COMMENT_ID} created on page ${PAGE_ID}"

if [ "$AS_JSON" = true ]; then
  jq -c '.' <<<"$RESP"
else
  printf '%s\n' "$COMMENT_ID"
fi