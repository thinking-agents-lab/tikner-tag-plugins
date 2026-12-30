#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# add an inline comment to a confluence cloud page or blog post: the comment is pinned to a piece
# of text on the page, the way a reader highlights text and comments on it. also replies to an
# existing inline comment. v2 rest api. prints the new comment id on stdout.

set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  add_inline_comment.sh [options] --text 'text on the page' PAGE_ID 'comment text'
  add_inline_comment.sh [options] --parent COMMENT_ID PAGE_ID 'reply text'
  echo 'comment text' | add_inline_comment.sh [options] --text 'text on the page' PAGE_ID

  PAGE_ID is the numeric page id. the text given with --text must appear on the page exactly as
  a reader sees it (same words, same case); the comment is pinned to it.

options:
  --text TEXT      the text on the page to pin the comment to (new comment only)
  --match N        which occurrence of TEXT to use when it appears more than once (1 = first,
                   the default)
  --parent ID      reply to an existing inline comment on PAGE_ID instead (no --text)
  --blogpost       PAGE_ID is a blog post id
  --storage        treat the comment body as storage-format xhtml (default: plain text
                   auto-wrapped in <p> tags)
  --json           emit the full api response as json on stdout instead of just the id
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  the new comment's numeric id on stdout (or full json with --json).
  a confirmation line goes to stderr.

exit codes:
  0 success    1 request failed, api error, text not found, or bad arguments
EOF
}

err() { printf '%s\n' "$*" >&2; }

command -v curl >/dev/null || { err "curl is required"; exit 1; }
command -v jq >/dev/null || { err "jq is required"; exit 1; }

BASE="${CONFLUENCE_BASE:-}"
EMAIL="${ATLASSIAN_EMAIL:-placeholder}"
TOKEN="${ATLASSIAN_API_TOKEN:-placeholder}"
KIND="pages"
SELECTION=""
MATCH=1
PARENT_ID=""
AS_STORAGE=false
AS_JSON=false
PAGE_ID=""
BODY_TEXT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --text)
      SELECTION="${2:-}"; shift 2
      [ -n "${SELECTION//[[:space:]]/}" ] || { err "--text needs the text to pin the comment to"; exit 1; } ;;
    --match)
      case "${2:-}" in ''|*[!0-9]*|0) err "--match needs a number from 1"; exit 1 ;; esac
      MATCH="$2"; shift 2 ;;
    --parent)
      PARENT_ID="${2:-}"; shift 2
      case "$PARENT_ID" in ''|*[!0-9]*) err "--parent needs a numeric comment id"; exit 1 ;; esac ;;
    --blogpost) KIND="blogposts"; shift ;;
    --storage) AS_STORAGE=true; shift ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -z "$PAGE_ID" ]; then PAGE_ID="$1"; shift
      elif [ -z "$BODY_TEXT" ]; then BODY_TEXT="$1"; shift
      else err "unexpected extra argument: $1"; exit 1; fi ;;
  esac
done

[ -n "$BASE" ] || { err "set CONFLUENCE_BASE (https://YOURSITE.atlassian.net/wiki)"; exit 1; }
BASE="${BASE%/}"
case "$PAGE_ID" in
  '') err "no page id given (see --help)"; exit 1 ;;
  *[!0-9]*) err "page id must be numeric, got '${PAGE_ID}'"; exit 1 ;;
esac
if [ -n "$PARENT_ID" ] && [ -n "$SELECTION" ]; then
  err "a reply (--parent) is attached to its parent comment, so --text does not apply"; exit 1
fi
if [ -z "$PARENT_ID" ] && [ -z "$SELECTION" ]; then
  err "--text is required: the text on the page to pin the comment to"; exit 1
fi

if [ -z "$BODY_TEXT" ]; then
  if [ -t 0 ]; then err "no comment text (pass as argument or on stdin)"; exit 1; fi
  BODY_TEXT="$(cat)"
fi
if [ -z "${BODY_TEXT//[[:space:]]/}" ]; then err "comment text is empty"; exit 1; fi
if [ "$AS_STORAGE" = false ]; then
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

if [ -n "$PARENT_ID" ]; then
  PAYLOAD="$(jq -nc --arg body "$BODY_TEXT" --arg parent "$PARENT_ID" \
    '{parentCommentId: $parent, body: {representation: "storage", value: $body}}')"
else
  # the api needs how many times the text appears on the page, so count it in the rendered text
  PAGE="$(cf_api "${BASE}/api/v2/${KIND}/${PAGE_ID}?body-format=view")"
  cf_check_error "$PAGE"
  COUNT="$(jq -r --arg s "$SELECTION" '
    (.body.view.value // "")
    | gsub("<[^>]*>"; "")
    | gsub("&nbsp;"; " ") | gsub("&quot;"; "\"") | gsub("&#39;"; "'"'"'")
    | gsub("&lt;"; "<") | gsub("&gt;"; ">") | gsub("&amp;"; "&")
    | [indices($s)[]] | length' <<<"$PAGE")"
  if [ "$COUNT" -eq 0 ]; then
    err "the text '${SELECTION}' is not on page ${PAGE_ID} as a reader sees it"
    err "(read it with read_page.sh --text and copy the words exactly; text split by formatting may not match)"
    exit 1
  fi
  if [ "$MATCH" -gt "$COUNT" ]; then
    err "the text appears ${COUNT} time(s) on the page; --match ${MATCH} is out of range"; exit 1
  fi
  if [ "$COUNT" -gt 1 ]; then err "the text appears ${COUNT} times; pinning to occurrence ${MATCH}"; fi

  KEY="$([ "$KIND" = "blogposts" ] && echo blogPostId || echo pageId)"
  PAYLOAD="$(jq -nc --arg key "$KEY" --arg pid "$PAGE_ID" --arg body "$BODY_TEXT" \
    --arg sel "$SELECTION" --argjson count "$COUNT" --argjson index "$(( MATCH - 1 ))" '
    {($key): $pid,
     body: {representation: "storage", value: $body},
     inlineCommentProperties: {textSelection: $sel, textSelectionMatchCount: $count,
                               textSelectionMatchIndex: $index}}')"
fi

RESP="$(cf_api -X POST "${BASE}/api/v2/inline-comments" -d "$PAYLOAD")"
cf_check_error "$RESP"

COMMENT_ID="$(jq -r '.id // empty' <<<"$RESP")"
if [ -n "$PARENT_ID" ]; then
  err "reply ${COMMENT_ID} added to inline comment ${PARENT_ID} on page ${PAGE_ID}"
else
  err "inline comment ${COMMENT_ID} pinned to '${SELECTION}' on page ${PAGE_ID}"
fi

if [ "$AS_JSON" = true ]; then
  jq -c '.' <<<"$RESP"
else
  printf '%s\n' "$COMMENT_ID"
fi
