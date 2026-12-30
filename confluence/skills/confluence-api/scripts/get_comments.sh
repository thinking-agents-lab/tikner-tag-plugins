#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# list comments on a confluence cloud page via the v2 rest api.
# fetches both footer and inline comments by default, or one type with --type.


set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  get_comments.sh [options] PAGE_ID

  PAGE_ID is the numeric page id.

options:
  --type TYPE      comment type to fetch: all (default), footer, or inline
  --json           emit jsonl instead of tsv
  --limit N        stop after N total results (default 50; 0 = fetch everything)
  --body-format F  body format to request: storage (default) or view
  --blogpost       PAGE_ID is a blog post id
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  tsv (id, type, authorId, created, bodyExcerpt) by default, or jsonl with --json.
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
BODY_FORMAT="storage"
COMMENT_TYPE="all"
PAGE_ID=""
KIND="pages"

while [ $# -gt 0 ]; do
  case "$1" in
    --type)
      COMMENT_TYPE="${2:-}"; shift 2
      case "$COMMENT_TYPE" in all|footer|inline) ;; *)
        err "--type must be all, footer, or inline"; exit 1 ;; esac ;;
    --json) AS_JSON=true; shift ;;
    --limit)
      case "${2:-}" in ''|*[!0-9]*) err "--limit needs a non-negative integer"; exit 1 ;; esac
      LIMIT="$2"; shift 2 ;;
    --body-format)
      BODY_FORMAT="${2:-}"; shift 2
      case "$BODY_FORMAT" in storage|view) ;; *)
        err "--body-format must be storage or view"; exit 1 ;; esac ;;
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

# TYPE is "footer" or "inline" sets the endpoint and tags each result.

fetch_comments() {
  local type="$1"
  local endpoint
  case "$type" in
    footer) endpoint="${BASE}/api/v2/${KIND}/${PAGE_ID}/footer-comments" ;;
    inline) endpoint="${BASE}/api/v2/${KIND}/${PAGE_ID}/inline-comments" ;;
  esac

  local cursor=""

  while :; do
    local url="${endpoint}?body-format=${BODY_FORMAT}&limit=25"
    if [ -n "$cursor" ]; then url="${url}&cursor=${cursor}"; fi

    local resp
    resp="$(cf_api "$url")"
    cf_check_error "$resp"

    local count
    count="$(jq -r '.results | length' <<<"$resp")"
    if [ "$count" -eq 0 ]; then break; fi

    local take="$count"
    if [ "$LIMIT" -gt 0 ]; then
      local remaining=$(( LIMIT - FETCHED ))
      if [ "$count" -gt "$remaining" ]; then take="$remaining"; fi
    fi

    if [ "$AS_JSON" = true ]; then
      jq -c --argjson take "$take" --arg fmt "$BODY_FORMAT" --arg ctype "$type" '
        .results[:$take][]?
        | {id, type: $ctype, authorId: (.version.authorId // ""), created: (.version.createdAt // ""),
           body: (.body[$fmt].value // "")}' <<<"$resp"
    else
      jq -r --argjson take "$take" --arg fmt "$BODY_FORMAT" --arg ctype "$type" '
        .results[:$take][]?
        | [(.id // ""), $ctype, (.version.authorId // ""), (.version.createdAt // ""),
           ((.body[$fmt].value // "") | gsub("<[^>]*>"; "") | .[:120])]
        | @tsv' <<<"$resp"
    fi

    FETCHED=$(( FETCHED + take ))

    if [ "$LIMIT" -gt 0 ] && [ "$FETCHED" -ge "$LIMIT" ]; then return; fi

    cursor="$(jq -r '._links.next // empty' <<<"$resp" | sed -n 's/.*cursor=\([^&]*\).*/\1/p')"
    if [ -z "$cursor" ]; then break; fi
  done
}

if [ "$AS_JSON" = false ]; then
  printf 'id\ttype\tauthorId\tcreated\tbodyExcerpt\n'
fi

FETCHED=0

case "$COMMENT_TYPE" in
  footer)
    fetch_comments footer ;;
  inline)
    fetch_comments inline ;;
  all)
    fetch_comments footer
    if [ "$LIMIT" -eq 0 ] || [ "$FETCHED" -lt "$LIMIT" ]; then
      fetch_comments inline
    fi ;;
esac

err "fetched ${FETCHED} comment(s)"