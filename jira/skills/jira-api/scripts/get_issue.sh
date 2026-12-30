#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# read one jira cloud issue over the rest api v3: its main fields and its description as plain
# text, optionally its latest comments. the description's rich format (adf) is turned into text.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage:
  get_issue.sh [options] ISSUE_KEY

  ISSUE_KEY is the key shown in jira (PROJ-123), also the last part of .../browse/PROJ-123.

options:
  --comments N     also print the N latest comments (default 0)
  --fields LIST    extra comma-separated fields to request (custom fields, e.g. customfield_10016);
                   they are printed as json under "other fields"
  --json           emit one json object {key, summary, status, ..., description, comments}
  --raw            emit the api's issue object as is (all requested fields, adf included)
  -h, --help       show this help

environment:
  JIRA_BASE            site root, e.g. https://your-domain.atlassian.net (required)
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  a readable summary of the issue on stdout (or json with --json / --raw).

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

COMMENTS=0
EXTRA=""
MODE="text"
KEY=""

while [ $# -gt 0 ]; do
  case "$1" in
    --comments)
      case "${2:-}" in ''|*[!0-9]*) err "--comments needs a number"; exit 1 ;; esac
      COMMENTS="$2"; shift 2 ;;
    --fields)
      EXTRA="${2:-}"; shift 2
      [ -n "$EXTRA" ] || { err "--fields needs a comma-separated list"; exit 1; } ;;
    --json) MODE="json"; shift ;;
    --raw) MODE="raw"; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -n "$KEY" ]; then err "unexpected extra argument: $1"; exit 1; fi
      KEY="$1"; shift ;;
  esac
done

need_base
check_key "$KEY"

FIELDS="summary,status,issuetype,priority,assignee,reporter,labels,parent,description,created,updated,duedate,components,fixVersions"
if [ -n "$EXTRA" ]; then FIELDS="${FIELDS},${EXTRA}"; fi
jira_req GET "${BASE}/rest/api/3/issue/${KEY}?fields=$(jq -rn --arg f "$FIELDS" '$f|@uri')"
jira_check
ISSUE="$RESP_BODY"

if [ "$MODE" = "raw" ]; then jq -c . <<<"$ISSUE"; exit 0; fi

COMMENTS_JSON="[]"
if [ "$COMMENTS" -gt 0 ]; then
  jira_req GET "${BASE}/rest/api/3/issue/${KEY}/comment?orderBy=-created&maxResults=${COMMENTS}"
  jira_check
  COMMENTS_JSON="$(jq -c "$ADF_JQ"'
    [.comments[]? | {id, author: .author.displayName, created,
                     body: (.body | adf_text | rtrimstr("\n"))}] | reverse' <<<"$RESP_BODY")"
fi

SUMMARY_JSON="$(jq -c --arg base "$BASE" --arg extra "$EXTRA" --argjson comments "$COMMENTS_JSON" "$ADF_JQ"'
  .fields as $f
  | {key, summary: $f.summary, type: $f.issuetype.name, status: $f.status.name,
     priority: $f.priority.name, assignee: $f.assignee.displayName,
     reporter: $f.reporter.displayName, labels: ($f.labels // []),
     components: [($f.components // [])[].name], fixVersions: [($f.fixVersions // [])[].name],
     parent: $f.parent.key, created: $f.created, updated: $f.updated, due: $f.duedate,
     url: ($base + "/browse/" + .key),
     description: (($f.description // []) | adf_text | rtrimstr("\n")),
     other: ( $extra | split(",") | map(gsub("^ +| +$"; "")) | map(select(. != ""))
              | map({key: ., value: $f[.]}) | from_entries ),
     comments: $comments}' <<<"$ISSUE")"

if [ "$MODE" = "json" ]; then printf '%s\n' "$SUMMARY_JSON"; exit 0; fi

jq -r '
  def v: if . == null or . == "" or . == [] then "-" elif type == "array" then join(", ") else tostring end;
  "\(.key)  \(.summary)",
  "type: \(.type | v)   status: \(.status | v)   priority: \(.priority | v)",
  "assignee: \(.assignee | v)   reporter: \(.reporter | v)",
  "labels: \(.labels | v)   components: \(.components | v)   fix versions: \(.fixVersions | v)",
  "parent: \(.parent | v)   due: \(.due | v)",
  "created: \(.created | v)   updated: \(.updated | v)",
  "url: \(.url)",
  "",
  (if .description == "" then "(no description)" else .description end),
  (if (.other | length) > 0 then "", "other fields:", (.other | to_entries[] | "  \(.key): \(.value | tojson)") else empty end),
  (if (.comments | length) > 0 then "", "comments (oldest first):",
     (.comments[] | "--- \(.author // "?") at \(.created) (id \(.id))", .body) else empty end)
' <<<"$SUMMARY_JSON"
