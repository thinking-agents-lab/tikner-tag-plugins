#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# move a jira cloud issue to another status over the rest api v3 (In Progress, Done, ...). the
# allowed moves depend on the project's workflow, so this lists them and picks the one whose
# name or target status matches, case ignored.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage:
  transition_issue.sh ISSUE_KEY --list               # the moves allowed now
  transition_issue.sh ISSUE_KEY 'In Progress' [options]

  the second argument is a transition name or a target status name, case ignored.

options:
  --list               list the allowed transitions (id, name, target status) and exit
  --comment TEXT       add a comment with the move
  --resolution NAME    set the resolution (Done, Won't Do, ...) when the workflow asks for one
  -h, --help           show this help

environment:
  JIRA_BASE            site root, e.g. https://your-domain.atlassian.net (required)
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  --list: tsv (id, name, to). otherwise the new status on stdout, the move on stderr.

exit codes:
  0 success    1 no matching transition, request failed, api error, or bad arguments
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

KEY=""
TARGET=""
LIST=false
COMMENT=""
RESOLUTION=""

while [ $# -gt 0 ]; do
  case "$1" in
    --list) LIST=true; shift ;;
    --comment) COMMENT="${2:-}"; shift 2 ;;
    --resolution) RESOLUTION="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -z "$KEY" ]; then KEY="$1"; shift
      elif [ -z "$TARGET" ]; then TARGET="$1"; shift
      else err "unexpected extra argument: $1"; exit 1; fi ;;
  esac
done

need_base
check_key "$KEY"

jira_req GET "${BASE}/rest/api/3/issue/${KEY}/transitions"
jira_check
TRANSITIONS="$RESP_BODY"

if [ "$LIST" = true ]; then
  printf 'id\tname\tto\n'
  jq -r '.transitions[] | [.id, .name, .to.name] | @tsv' <<<"$TRANSITIONS"
  exit 0
fi
[ -n "$TARGET" ] || { err "say where to move the issue, or pass --list (see --help)"; exit 1; }

MATCH="$(jq -c --arg t "$TARGET" '
  ($t | ascii_downcase) as $want
  | [.transitions[] | select((.name | ascii_downcase) == $want)] as $by_name
  | if ($by_name | length) > 0 then $by_name[0]
    else ([.transitions[] | select((.to.name | ascii_downcase) == $want)] | .[0]) end
  // empty' <<<"$TRANSITIONS")"
if [ -z "$MATCH" ]; then
  err "no transition to '${TARGET}' from the current status; allowed now: $(jq -r '[.transitions[] | "\(.name) (-> \(.to.name))"] | join(", ")' <<<"$TRANSITIONS")"
  exit 1
fi

BODY="$(jq -cn --argjson m "$MATCH" --arg resolution "$RESOLUTION" '
  {transition: {id: $m.id}}
  + (if $resolution != "" then {fields: {resolution: {name: $resolution}}} else {} end)')"

jira_req POST "${BASE}/rest/api/3/issue/${KEY}/transitions" "$BODY"
jira_check

TO="$(jq -r '.to.name' <<<"$MATCH")"
err "${KEY}: moved with '$(jq -r '.name' <<<"$MATCH")' to ${TO}"

# a comment sent inside the transition is dropped when the transition has no screen, so add it apart
if [ -n "${COMMENT//[[:space:]]/}" ]; then
  jira_req POST "${BASE}/rest/api/3/issue/${KEY}/comment" \
    "$(jq -cn --arg t "$COMMENT" "$ADF_JQ"'{body: ($t | to_adf)}')"
  jira_check
  err "${KEY}: comment $(jq -r '.id' <<<"$RESP_BODY") added"
fi
printf '%s\n' "$TO"
