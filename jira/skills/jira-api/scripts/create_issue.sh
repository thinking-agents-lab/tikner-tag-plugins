#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# create a jira cloud issue over the rest api v3. the description is plain text turned into the
# rich format (adf) jira needs. prints the new issue key.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage:
  create_issue.sh --project KEY --summary 'title' [options]
  echo 'description' | create_issue.sh --project KEY --summary 'title' [options]

options:
  --project KEY        project key (PROJ) — required
  --summary TEXT       issue title — required
  --type NAME          issue type name (default Task; projects.sh KEY lists them, e.g. Bug, Story,
                       Epic, Subtask)
  --description TEXT   description as plain text (or pipe it on stdin)
  --priority NAME      priority name (Highest, High, Medium, Low, Lowest on most sites)
  --labels a,b         comma-separated labels (no spaces inside a label)
  --assignee WHO       me, an account id, or a name/email matching one user
  --parent KEY         parent issue (an epic, or the issue a subtask belongs to)
  --fields-json JSON   extra fields merged as is, e.g. '{"duedate":"2027-01-15"}' or custom fields
  --json               emit {id, key, url} instead of just the key
  -h, --help           show this help

environment:
  JIRA_BASE            site root, e.g. https://your-domain.atlassian.net (required)
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  the new issue key on stdout (or json with --json). a confirmation line goes to stderr.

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
# resolve_account VALUE — sets ACCOUNT to an account id, or to "" for "none".
# VALUE is "me", "none", an account id, or a name/email that must match exactly one user.
resolve_account() {
  case "$1" in
    none) ACCOUNT=""; return 0 ;;
    me)
      jira_req GET "${BASE}/rest/api/3/myself"; jira_check
      ACCOUNT="$(jq -r '.accountId' <<<"$RESP_BODY")"; return 0 ;;
  esac
  if [[ "$1" =~ ^[0-9a-f]{24}$ || "$1" =~ ^[0-9]+:[0-9a-f-]+$ ]]; then ACCOUNT="$1"; return 0; fi
  jira_req GET "${BASE}/rest/api/3/user/search?query=$(jq -rn --arg q "$1" '$q|@uri')&maxResults=10"
  jira_check
  local found
  found="$(jq -c '[.[] | select(.accountType == "atlassian" and (.active // true))]' <<<"$RESP_BODY")"
  case "$(jq 'length' <<<"$found")" in
    1) ACCOUNT="$(jq -r '.[0].accountId' <<<"$found")"
       err "user '$1' -> $(jq -r '.[0].displayName' <<<"$found")" ;;
    0) err "no user matches '$1' (try find_user.sh)"; exit 1 ;;
    *) err "several users match '$1': $(jq -r 'map(.displayName) | join(", ")' <<<"$found") — pass the account id (find_user.sh)"; exit 1 ;;
  esac
}

PROJECT=""
SUMMARY=""
TYPE="Task"
DESCRIPTION=""
PRIORITY=""
LABELS=""
ASSIGNEE=""
PARENT=""
EXTRA="{}"
AS_JSON=false

while [ $# -gt 0 ]; do
  case "$1" in
    --project) PROJECT="${2:-}"; shift 2 ;;
    --summary) SUMMARY="${2:-}"; shift 2 ;;
    --type) TYPE="${2:-}"; shift 2 ;;
    --description) DESCRIPTION="${2:-}"; shift 2 ;;
    --priority) PRIORITY="${2:-}"; shift 2 ;;
    --labels) LABELS="${2:-}"; shift 2 ;;
    --assignee) ASSIGNEE="${2:-}"; shift 2 ;;
    --parent) PARENT="${2:-}"; shift 2; check_key "$PARENT" ;;
    --fields-json)
      EXTRA="${2:-}"; shift 2
      jq -e 'type == "object"' >/dev/null 2>&1 <<<"$EXTRA" \
        || { err "--fields-json needs a json object"; exit 1; } ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) err "unknown argument: $1 (see --help)"; exit 1 ;;
  esac
done

need_base
[[ "$PROJECT" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]] || { err "--project needs a project key like PROJ"; exit 1; }
[ -n "${SUMMARY//[[:space:]]/}" ] || { err "--summary is required"; exit 1; }
[ -n "$TYPE" ] || { err "--type needs a name"; exit 1; }
if [ -z "$DESCRIPTION" ] && [ ! -t 0 ]; then DESCRIPTION="$(cat)"; fi

ACCOUNT=""
if [ -n "$ASSIGNEE" ]; then resolve_account "$ASSIGNEE"; fi

FIELDS="$(jq -cn --arg project "$PROJECT" --arg summary "$SUMMARY" --arg type "$TYPE" \
  --arg desc "$DESCRIPTION" --arg priority "$PRIORITY" --arg labels "$LABELS" \
  --arg account "$ACCOUNT" --arg parent "$PARENT" --argjson extra "$EXTRA" "$ADF_JQ"'
  {project: {key: ($project | ascii_upcase)}, summary: $summary, issuetype: {name: $type}}
  + (if ($desc | gsub("\\s"; "")) != "" then {description: ($desc | to_adf)} else {} end)
  + (if $priority != "" then {priority: {name: $priority}} else {} end)
  + (if $labels != "" then {labels: ($labels | split(",") | map(gsub("^ +| +$"; "")) | map(select(. != "")))} else {} end)
  + (if $account != "" then {assignee: {accountId: $account}} else {} end)
  + (if $parent != "" then {parent: {key: ($parent | ascii_upcase)}} else {} end)
  + $extra')"

jira_req POST "${BASE}/rest/api/3/issue" "$(jq -cn --argjson f "$FIELDS" '{fields: $f}')"
jira_check

NEW_KEY="$(jq -r '.key' <<<"$RESP_BODY")"
err "created ${NEW_KEY}: ${SUMMARY}"
if [ "$AS_JSON" = true ]; then
  jq -c --arg base "$BASE" '{id, key, url: ($base + "/browse/" + .key)}' <<<"$RESP_BODY"
else
  printf '%s\n' "$NEW_KEY"
fi
