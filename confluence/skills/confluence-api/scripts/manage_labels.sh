#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# list, add, or remove labels on a confluence cloud page via the v2 rest api.

set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  manage_labels.sh [options] PAGE_ID                      # list labels (default)
  manage_labels.sh [options] --add PAGE_ID label1 label2  # add one or more labels
  manage_labels.sh [options] --remove PAGE_ID label1      # remove a label

  PAGE_ID is the numeric page id.

options:
  --add            add the labels given as trailing arguments
  --remove         remove the label given as trailing argument (one at a time)
  --json           emit jsonl instead of tsv (list mode) or full api response (add/remove)
  --blogpost       PAGE_ID is a blog post id
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  list: tsv (id, prefix, name) or jsonl on stdout, count on stderr.
  add:  confirmation on stderr, new label id(s) on stdout.
  remove: confirmation on stderr.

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
ACTION="list"
AS_JSON=false
PAGE_ID=""
KIND="pages"
LABELS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --add) ACTION="add"; shift ;;
    --remove) ACTION="remove"; shift ;;
    --json) AS_JSON=true; shift ;;
    --blogpost) KIND="blogposts"; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -z "$PAGE_ID" ]; then
        PAGE_ID="$1"; shift
      else
        LABELS+=("$1"); shift
      fi ;;
  esac
done

[ -n "$BASE" ] || { err "set CONFLUENCE_BASE (https://YOURSITE.atlassian.net/wiki)"; exit 1; }
BASE="${BASE%/}"
case "$PAGE_ID" in
  '') err "no page id given (see --help)"; exit 1 ;;
  *[!0-9]*) err "page id must be numeric, got '${PAGE_ID}'"; exit 1 ;;
esac

cf_api() {
  curl -sS --max-time 60 -u "${EMAIL}:${TOKEN}" \
    -H "Accept: application/json" "$@"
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

# --- LIST ---
if [ "$ACTION" = "list" ]; then
  RESP="$(cf_api "${BASE}/api/v2/${KIND}/${PAGE_ID}/labels")"
  cf_check_error "$RESP"

  COUNT="$(jq -r '.results | length' <<<"$RESP")"
  err "${COUNT} label(s) on page ${PAGE_ID}"

  if [ "$AS_JSON" = true ]; then
    jq -c '.results[]? | {id, prefix, name}' <<<"$RESP"
  else
    printf 'id\tprefix\tname\n'
    jq -r '.results[]? | [(.id // ""), (.prefix // ""), (.name // "")] | @tsv' <<<"$RESP"
  fi
  exit 0
fi

# --- ADD ---
if [ "$ACTION" = "add" ]; then
  if [ ${#LABELS[@]} -eq 0 ]; then err "no labels to add (pass them after PAGE_ID)"; exit 1; fi

  # v1 endpoint still works for adding labels (v2 has no dedicated add-label endpoint)
  PAYLOAD="$(printf '%s\n' "${LABELS[@]}" | jq -Rsc '
    split("\n") | map(select(. != "")) | map({prefix: "global", name: .})
  ')"

  RESP="$(cf_api -X POST "${BASE}/rest/api/content/${PAGE_ID}/label" \
    -H "Content-Type: application/json" -d "$PAYLOAD")"
  cf_check_error "$RESP"

  err "added ${#LABELS[@]} label(s) to page ${PAGE_ID}"

  if [ "$AS_JSON" = true ]; then
    jq -c '.results[]? | {id, prefix, name}' <<<"$RESP"
  else
    jq -r '.results[]? | .name // empty' <<<"$RESP"
  fi
  exit 0
fi

# --- REMOVE ---
if [ "$ACTION" = "remove" ]; then
  if [ ${#LABELS[@]} -eq 0 ]; then err "no label to remove (pass it after PAGE_ID)"; exit 1; fi
  if [ ${#LABELS[@]} -gt 1 ]; then err "remove one label at a time"; exit 1; fi

  LABEL="${LABELS[0]}"
  # v1 endpoint for label removal
  HTTP_CODE="$(curl -sS --max-time 60 -o /dev/null -w '%{http_code}' \
    -u "${EMAIL}:${TOKEN}" \
    -X DELETE "${BASE}/rest/api/content/${PAGE_ID}/label/$(jq -rn --arg l "$LABEL" '$l|@uri')")"

  case "$HTTP_CODE" in
    204) err "removed label '${LABEL}' from page ${PAGE_ID}" ;;
    404) err "label '${LABEL}' not found on page ${PAGE_ID} (or the page is not visible with these credentials)"; exit 1 ;;
    *)   err "unexpected http ${HTTP_CODE} removing label '${LABEL}'"; exit 1 ;;
  esac
fi