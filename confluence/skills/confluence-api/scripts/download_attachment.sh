#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# download one confluence cloud attachment by id: looks up its name and download link over the
# v2 rest api, then saves the file. prints the saved path on stdout.

set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  download_attachment.sh [options] ATTACHMENT_ID

  ATTACHMENT_ID is the id get_attachments.sh lists (att123456, or just the number).

options:
  -o, --output PATH  where to save the file (default: the attachment's name in --dir)
  --dir DIR          directory to save into (default: the current directory)
  --force            overwrite the file if it already exists
  -h, --help         show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  the path of the saved file on stdout. name, type and size go to stderr.

exit codes:
  0 success    1 request failed, api error, file exists, or bad arguments
EOF
}

err() { printf '%s\n' "$*" >&2; }

command -v curl >/dev/null || { err "curl is required"; exit 1; }
command -v jq >/dev/null || { err "jq is required"; exit 1; }

BASE="${CONFLUENCE_BASE:-}"
EMAIL="${ATLASSIAN_EMAIL:-placeholder}"
TOKEN="${ATLASSIAN_API_TOKEN:-placeholder}"
ATT_ID=""
OUTPUT=""
DIR="."
FORCE=false

while [ $# -gt 0 ]; do
  case "$1" in
    -o|--output)
      OUTPUT="${2:-}"; shift 2
      [ -n "$OUTPUT" ] || { err "--output needs a path"; exit 1; } ;;
    --dir)
      DIR="${2:-}"; shift 2
      [ -d "$DIR" ] || { err "--dir '${DIR}' is not a directory"; exit 1; } ;;
    --force) FORCE=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -n "$ATT_ID" ]; then err "unexpected extra argument: $1"; exit 1; fi
      ATT_ID="$1"; shift ;;
  esac
done

[ -n "$BASE" ] || { err "set CONFLUENCE_BASE (https://YOURSITE.atlassian.net/wiki)"; exit 1; }
BASE="${BASE%/}"
case "$ATT_ID" in
  '') err "no attachment id given (see --help)"; exit 1 ;;
  att*) NUM="${ATT_ID#att}" ;;
  *) NUM="$ATT_ID" ;;
esac
case "$NUM" in
  ''|*[!0-9]*) err "attachment id must look like att123456, got '${ATT_ID}'"; exit 1 ;;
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

RESP="$(cf_api "${BASE}/api/v2/attachments/att${NUM}")"
cf_check_error "$RESP"

TITLE="$(jq -r '.title // empty' <<<"$RESP")"
LINK="$(jq -r '.downloadLink // empty' <<<"$RESP")"
[ -n "$LINK" ] || { err "attachment att${NUM} has no download link"; exit 1; }
err "attachment att${NUM}: \"${TITLE}\" ($(jq -r '.mediaType // "?"' <<<"$RESP"), $(jq -r '.fileSize // "?"' <<<"$RESP") bytes)"

if [ -z "$OUTPUT" ]; then
  # the name comes from the wiki: keep only its last part so it cannot point outside --dir
  SAFE="${TITLE##*/}"
  SAFE="${SAFE##*\\}"
  case "$SAFE" in ''|.|..) SAFE="att${NUM}" ;; esac
  OUTPUT="${DIR%/}/${SAFE}"
fi
if [ -e "$OUTPUT" ] && [ "$FORCE" = false ]; then
  err "'${OUTPUT}' already exists (pass --force to overwrite, or -o to pick another path)"; exit 1
fi

# the link is relative to the /wiki root; it redirects to the file store, and curl does not
# resend the credentials to that other host
TMP="$(mktemp "${OUTPUT}.part.XXXXXX")"
trap 'rm -f -- "$TMP"' EXIT
CODE="$(curl -sS -L --max-time 600 -u "${EMAIL}:${TOKEN}" -o "$TMP" -w '%{http_code}' "${BASE}${LINK}")"
if [ "$CODE" -ge 300 ]; then
  err "confluence ${CODE} while downloading att${NUM}"
  head -c 500 "$TMP" >&2 || true
  exit 1
fi
mv -f -- "$TMP" "$OUTPUT"
trap - EXIT
printf '%s\n' "$OUTPUT"
