#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# list attachments on a confluence cloud page via the v2 rest api.

set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  get_attachments.sh [options] PAGE_ID

  PAGE_ID is the numeric page id.

options:
  --json           emit jsonl instead of tsv
  --limit N        stop after N results (default 50; 0 = fetch everything)
  --blogpost       PAGE_ID is a blog post id
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  tsv (id, title, mediaType, fileSize) by default, or jsonl with --json.
  count goes to stderr.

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
AS_JSON=false
LIMIT=50
PAGE_ID=""
KIND="pages"

while [ $# -gt 0 ]; do
  case "$1" in
    --json) AS_JSON=true; shift ;;
    --limit)
      case "${2:-}" in ''|*[!0-9]*) err "--limit needs a non-negative integer"; exit 1 ;; esac
      LIMIT="$2"; shift 2 ;;
    --blogpost) KIND="blogposts"; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -z "$PAGE_ID" ]; then PAGE_ID="$1"; shift
      else err "unexpected extra argument: $1"; exit 1; fi ;;
  esac
done

[ -n "$BASE" ] || { err "set CONFLUENCE_BASE (https://YOURSITE.atlassian.net/wiki)"; exit 1; }
BASE="${BASE%/}"
case "$PAGE_ID" in
  '') err "no page id given (see --help)"; exit 1 ;;
  *[!0-9]*) err "page id must be numeric, got '${PAGE_ID}'"; exit 1 ;;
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

if [ "$AS_JSON" = false ]; then
  printf 'id\ttitle\tmediaType\tfileSize\n'
fi

CURSOR=""
FETCHED=0

while :; do
  URL="${BASE}/api/v2/${KIND}/${PAGE_ID}/attachments?limit=25"
  if [ -n "$CURSOR" ]; then URL="${URL}&cursor=${CURSOR}"; fi

  RESP="$(cf_api "$URL")"
  cf_check_error "$RESP"

  COUNT="$(jq -r '.results | length' <<<"$RESP")"
  if [ "$COUNT" -eq 0 ]; then break; fi

  TAKE="$COUNT"
  if [ "$LIMIT" -gt 0 ]; then
    REMAINING=$(( LIMIT - FETCHED ))
    if [ "$COUNT" -gt "$REMAINING" ]; then TAKE="$REMAINING"; fi
  fi

  if [ "$AS_JSON" = true ]; then
    jq -c --argjson take "$TAKE" '
      .results[:$take][]? | {id, title, mediaType, fileSize}' <<<"$RESP"
  else
    jq -r --argjson take "$TAKE" '
      .results[:$take][]?
      | [(.id // ""), (.title // ""), (.mediaType // ""), (.fileSize // "")] | @tsv' <<<"$RESP"
  fi

  FETCHED=$(( FETCHED + TAKE ))

  if [ "$LIMIT" -gt 0 ] && [ "$FETCHED" -ge "$LIMIT" ]; then break; fi

  # v2 pagination uses cursor
  CURSOR="$(jq -r '._links.next // empty' <<<"$RESP" | sed -n 's/.*cursor=\([^&]*\).*/\1/p')"
  if [ -z "$CURSOR" ]; then break; fi
done

err "fetched ${FETCHED} attachment(s)"