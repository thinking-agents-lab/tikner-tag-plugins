#!/usr/bin/env bash
# Copyright 2026 Thinking Agents Lab, PCP
# SPDX-License-Identifier: Apache-2.0
# upload a file to a confluence cloud page or blog post as an attachment. a file with the same
# name already attached becomes a new version of that attachment. v2 has no upload endpoint, so
# this uses the v1 multipart endpoint. prints the attachment id on stdout.

set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  upload_attachment.sh [options] PAGE_ID FILE

  PAGE_ID is the numeric id of the page (or blog post) to attach to.
  FILE must live under $CONFLUENCE_UPLOAD_DIR (default: the current directory).

options:
  --name NAME      file name to show in confluence (default: the file's own name)
  --comment TEXT   comment recorded with this attachment version
  --minor          mark the upload as a minor edit (no notification to watchers)
  --json           emit {id, title, version, mediaType, fileSize, url} instead of just the id
  -h, --help       show this help

environment:
  CONFLUENCE_BASE        https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL        basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN    basic-auth token; injected by the runtime, placeholder default is fine
  CONFLUENCE_UPLOAD_DIR  directory FILE must live under; defaults to the current directory

output:
  the attachment id (e.g. att123456) on stdout, or one json object with --json.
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
PAGE_ID=""
FILE=""
NAME=""
COMMENT=""
MINOR=false
AS_JSON=false

while [ $# -gt 0 ]; do
  case "$1" in
    --name)
      NAME="${2:-}"; shift 2
      [ -n "$NAME" ] || { err "--name needs a value"; exit 1; } ;;
    --comment) COMMENT="${2:-}"; shift 2 ;;
    --minor) MINOR=true; shift ;;
    --json) AS_JSON=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) err "unknown option: $1 (see --help)"; exit 1 ;;
    *)
      if [ -z "$PAGE_ID" ]; then PAGE_ID="$1"; shift
      elif [ -z "$FILE" ]; then FILE="$1"; shift
      else err "unexpected extra argument: $1"; exit 1; fi ;;
  esac
done

[ -n "$BASE" ] || { err "set CONFLUENCE_BASE (https://YOURSITE.atlassian.net/wiki)"; exit 1; }
BASE="${BASE%/}"
case "$PAGE_ID" in
  '') err "no page id given (see --help)"; exit 1 ;;
  *[!0-9]*) err "page id must be numeric, got '${PAGE_ID}'"; exit 1 ;;
esac
[ -n "$FILE" ] || { err "no file given (see --help)"; exit 1; }
[ -f "$FILE" ] && [ -r "$FILE" ] || { err "'${FILE}' is not a readable file"; exit 1; }

REAL_PATH="$(realpath -- "$FILE" 2>/dev/null)" || { err "cannot resolve path '${FILE}'"; exit 1; }
ALLOWED_DIR="$(realpath -- "${CONFLUENCE_UPLOAD_DIR:-$PWD}" 2>/dev/null)" \
  || { err "CONFLUENCE_UPLOAD_DIR does not exist"; exit 1; }
case "$REAL_PATH" in
  "${ALLOWED_DIR%/}/"*) ;;
  *) err "the file must be within \$CONFLUENCE_UPLOAD_DIR (${ALLOWED_DIR})"; exit 1 ;;
esac

NAME="${NAME:-$(basename -- "$REAL_PATH")}"
# curl -F reads ; and " as field syntax, so a name holding them cannot be sent as is
case "$NAME" in
  *[\;\"]*|*$'\n'*) err "the file name '${NAME}' holds ; \" or a newline — pass --name with a plain name"; exit 1 ;;
esac
case "$REAL_PATH" in
  *[\;\"]*|*$'\n'*) err "the path '${REAL_PATH}' holds ; \" or a newline — copy the file to a plain path first"; exit 1 ;;
esac

ARGS=(-F "file=@${REAL_PATH};filename=${NAME}")
if [ -n "$COMMENT" ]; then ARGS+=(--form-string "comment=${COMMENT}"); fi
ARGS+=(--form-string "minorEdit=${MINOR}")

# PUT creates the attachment, or a new version when one with this name is already attached
OUT="$(curl -sS --max-time 300 -u "${EMAIL}:${TOKEN}" \
  -H "Accept: application/json" -H "X-Atlassian-Token: no-check" \
  -X PUT "${BASE}/rest/api/content/${PAGE_ID}/child/attachment" "${ARGS[@]}" \
  -w '\n%{http_code}')"
CODE="${OUT##*$'\n'}"
RESP="${OUT%$'\n'*}"

if [ "$CODE" -ge 300 ]; then
  if jq -e . >/dev/null 2>&1 <<<"$RESP"; then
    jq -r --arg c "$CODE" '"confluence \($c): "
      + (.data.errors[0].message.translation? // .errors[0].detail? // .message? // (. | tostring))' \
      <<<"$RESP" >&2
  else
    err "confluence ${CODE}:"
    printf '%s\n' "$RESP" | head -c 1000 >&2
  fi
  if [ "$CODE" = "413" ]; then err "the file is larger than this site allows for attachments"; fi
  exit 1
fi

ATT="$(jq -c --arg base "$BASE" '.results[0] // . | {id, title, version: .version.number,
  mediaType: .metadata.mediaType, fileSize: .extensions.fileSize,
  url: ((._links.base // $base) + (._links.download // ""))}' <<<"$RESP")"
err "attached '$(jq -r .title <<<"$ATT")' to page ${PAGE_ID} (version $(jq -r '.version // "?"' <<<"$ATT"))"

if [ "$AS_JSON" = true ]; then
  printf '%s\n' "$ATT"
else
  jq -r '.id' <<<"$ATT"
fi
