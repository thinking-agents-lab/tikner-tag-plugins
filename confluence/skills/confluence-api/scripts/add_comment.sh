#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# add a footer comment to a confluence cloud page via the v2 rest api. supports plain text
# (auto-wrapped in <p>) or raw storage-format xhtml. prints the new comment id on stdout.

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
  --parent ID      reply to an existing comment (creates a nested/child comment)
  --json           emit the full api response as json on stdout instead of just the id
  --blogpost       PAGE_ID is a blog post id
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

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
KIND="pages"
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
    --blogpost) KIND="blogposts"; shift ;;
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
  # escape html special chars with jq: in bash 5.2+, & in a ${var//x/y} replacement is the matched text
  BODY_TEXT="<p>$(jq -rn --arg text "$BODY_TEXT" '$text | @html')</p>"
fi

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

# build the json payload with jq so the body is properly escaped
PAYLOAD="$(jq -nc --arg pid "$PAGE_ID" --arg body "$BODY_TEXT" --arg parent "$PARENT_ID" \
  --arg key "$([ "$KIND" = "blogposts" ] && echo blogPostId || echo pageId)" '
  {
    body: {
      representation: "storage",
      value: $body
    }
  }
  # the api takes one or the other, never both
  + (if $parent != "" then {parentCommentId: $parent} else {($key): $pid} end)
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