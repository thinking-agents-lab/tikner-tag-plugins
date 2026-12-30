#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# list the comments of a jira cloud issue over the rest api v3, oldest first, bodies as text.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage:
  get_comments.sh [options] ISSUE_KEY

options:
  --limit N        only the N latest comments (default 50; 0 = all)
  --json           emit jsonl {id, author, created, updated, body} instead of readable text
  -h, --help       show this help

environment:
  JIRA_BASE            site root, e.g. https://your-domain.atlassian.net (required)
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  each comment with its author, date and id, oldest first. the count goes to stderr.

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
# atlassian document format <-> plain text, in jq.
# to_adf: blank lines split paragraphs, single newlines become hard breaks, and a block whose
# lines all start with "- " or "* " becomes a bullet list.
read -r -d '' ADF_JQ <<'JQ' || true
def to_adf:
  { type: "doc", version: 1,
    content: ( split("\n\n") | map(select(gsub("\\s"; "") != ""))
      | map( split("\n") | map(select(. != "")) as $lines
             | if ($lines | all(test("^[-*] "))) then
                 { type: "bulletList",
                   content: [ $lines[] | { type: "listItem", content: [ { type: "paragraph",
                              content: [ {type: "text", text: (.[2:])} ] } ] } ] }
               else
                 { type: "paragraph",
                   content: ( $lines | map({type: "text", text: .})
                              | [ .[] | ., {type: "hardBreak"} ] | .[:-1] ) }
               end ) ) };
def adf_text:
  if type == "array" then map(adf_text) | join("")
  elif type != "object" then ""
  elif .type == "text" then .text
  elif .type == "hardBreak" then "\n"
  elif .type == "mention" then (.attrs.text // "@someone")
  elif .type == "emoji" then (.attrs.text // .attrs.shortName // "")
  elif .type == "inlineCard" or .type == "blockCard" then (.attrs.url // "")
  elif .type == "listItem" then "- " + ((.content // []) | adf_text)
  elif .type == "tableRow" then ((.content // []) | map(adf_text | rtrimstr("\n")) | join(" | ")) + "\n"
  elif .type == "rule" then "---\n"
  elif (.type == "paragraph" or .type == "heading" or .type == "codeBlock"
        or .type == "blockquote") then ((.content // []) | adf_text) + "\n"
  else ((.content // []) | adf_text)
  end;
JQ

LIMIT=50
AS_JSON=false
KEY=""

while [ $# -gt 0 ]; do
  case "$1" in
    --limit)
      case "${2:-}" in ''|*[!0-9]*) err "--limit needs a non-negative integer"; exit 1 ;; esac
      LIMIT="$2"; shift 2 ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -n "$KEY" ]; then err "unexpected extra argument: $1"; exit 1; fi
      KEY="$1"; shift ;;
  esac
done

need_base
check_key "$KEY"

# newest first, so a limit keeps the latest ones; printed oldest first
ALL="[]"
START=0
while :; do
  jira_req GET "${BASE}/rest/api/3/issue/${KEY}/comment?orderBy=-created&startAt=${START}&maxResults=50"
  jira_check
  ALL="$(jq -c --argjson all "$ALL" '$all + (.comments // [])' <<<"$RESP_BODY")"
  N="$(jq 'length' <<<"$ALL")"
  TOTAL="$(jq -r '.total // 0' <<<"$RESP_BODY")"
  PAGE="$(jq -r '.comments | length' <<<"$RESP_BODY")"
  if [ "$LIMIT" -gt 0 ] && [ "$N" -ge "$LIMIT" ]; then break; fi
  if [ "$PAGE" -eq 0 ] || [ "$N" -ge "$TOTAL" ]; then break; fi
  START="$N"
done

ROWS="$(jq -c --argjson limit "$LIMIT" "$ADF_JQ"'
  (if $limit > 0 then .[:$limit] else . end) | reverse | .[]
  | {id, author: .author.displayName, created, updated,
     body: (.body | adf_text | rtrimstr("\n"))}' <<<"$ALL")"

if [ "$AS_JSON" = true ]; then
  [ -z "$ROWS" ] || printf '%s\n' "$ROWS"
else
  [ -z "$ROWS" ] || jq -r '"--- \(.author // "?") at \(.created) (id \(.id))", .body' <<<"$ROWS"
fi
err "$( [ -z "$ROWS" ] && echo 0 || grep -c . <<<"$ROWS") of ${TOTAL} comment(s) on ${KEY}"
