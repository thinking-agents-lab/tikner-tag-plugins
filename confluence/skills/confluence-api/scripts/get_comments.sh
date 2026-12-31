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
  --body-format F  body format to request: storage (default) or atlas_doc_format (the list
                   endpoints accept no view format)
  --blogpost       PAGE_ID is a blog post id
  -h, --help       show this help

environment:
  CONFLUENCE_BASE      https://YOURSITE.atlassian.net/wiki — required, must include /wiki
  ATLASSIAN_EMAIL      basic-auth user; injected by the runtime, placeholder default is fine
  ATLASSIAN_API_TOKEN  basic-auth token; injected by the runtime, placeholder default is fine

output:
  tsv (id, type, status, authorId, author, created, selection, bodyExcerpt) by default, or
  jsonl with --json. status is open, resolved or reopened; author is the author's display name
  (empty when confluence does not give it, as for a deleted account); selection is the words an
  inline comment is pinned to (empty for a footer comment); the excerpt is text, entities
  decoded, while --json keeps the body as confluence stores it.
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
      case "$BODY_FORMAT" in storage|atlas_doc_format) ;; *)
        err "--body-format must be storage or atlas_doc_format"; exit 1 ;; esac ;;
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

# the named html entities (html 4: the ones confluence writes in storage format, accents
# included: &eacute; &Agrave;), name to code point, for the readable excerpt below.
ENTITIES='{
  "quot":34, "amp":38, "lt":60, "gt":62, "nbsp":160, "iexcl":161, "cent":162, "pound":163,
  "curren":164, "yen":165, "brvbar":166, "sect":167, "uml":168, "copy":169, "ordf":170, "laquo":171,
  "not":172, "shy":173, "reg":174, "macr":175, "deg":176, "plusmn":177, "sup2":178, "sup3":179,
  "acute":180, "micro":181, "para":182, "middot":183, "cedil":184, "sup1":185, "ordm":186,
  "raquo":187, "frac14":188, "frac12":189, "frac34":190, "iquest":191, "Agrave":192, "Aacute":193,
  "Acirc":194, "Atilde":195, "Auml":196, "Aring":197, "AElig":198, "Ccedil":199, "Egrave":200,
  "Eacute":201, "Ecirc":202, "Euml":203, "Igrave":204, "Iacute":205, "Icirc":206, "Iuml":207,
  "ETH":208, "Ntilde":209, "Ograve":210, "Oacute":211, "Ocirc":212, "Otilde":213, "Ouml":214,
  "times":215, "Oslash":216, "Ugrave":217, "Uacute":218, "Ucirc":219, "Uuml":220, "Yacute":221,
  "THORN":222, "szlig":223, "agrave":224, "aacute":225, "acirc":226, "atilde":227, "auml":228,
  "aring":229, "aelig":230, "ccedil":231, "egrave":232, "eacute":233, "ecirc":234, "euml":235,
  "igrave":236, "iacute":237, "icirc":238, "iuml":239, "eth":240, "ntilde":241, "ograve":242,
  "oacute":243, "ocirc":244, "otilde":245, "ouml":246, "divide":247, "oslash":248, "ugrave":249,
  "uacute":250, "ucirc":251, "uuml":252, "yacute":253, "thorn":254, "yuml":255, "OElig":338,
  "oelig":339, "Scaron":352, "scaron":353, "Yuml":376, "fnof":402, "circ":710, "tilde":732,
  "Alpha":913, "Beta":914, "Gamma":915, "Delta":916, "Epsilon":917, "Zeta":918, "Eta":919,
  "Theta":920, "Iota":921, "Kappa":922, "Lambda":923, "Mu":924, "Nu":925, "Xi":926, "Omicron":927,
  "Pi":928, "Rho":929, "Sigma":931, "Tau":932, "Upsilon":933, "Phi":934, "Chi":935, "Psi":936,
  "Omega":937, "alpha":945, "beta":946, "gamma":947, "delta":948, "epsilon":949, "zeta":950,
  "eta":951, "theta":952, "iota":953, "kappa":954, "lambda":955, "mu":956, "nu":957, "xi":958,
  "omicron":959, "pi":960, "rho":961, "sigmaf":962, "sigma":963, "tau":964, "upsilon":965,
  "phi":966, "chi":967, "psi":968, "omega":969, "thetasym":977, "upsih":978, "piv":982, "ensp":8194,
  "emsp":8195, "thinsp":8201, "zwnj":8204, "zwj":8205, "lrm":8206, "rlm":8207, "ndash":8211,
  "mdash":8212, "lsquo":8216, "rsquo":8217, "sbquo":8218, "ldquo":8220, "rdquo":8221, "bdquo":8222,
  "dagger":8224, "Dagger":8225, "bull":8226, "hellip":8230, "permil":8240, "prime":8242,
  "Prime":8243, "lsaquo":8249, "rsaquo":8250, "oline":8254, "frasl":8260, "euro":8364, "image":8465,
  "weierp":8472, "real":8476, "trade":8482, "alefsym":8501, "larr":8592, "uarr":8593, "rarr":8594,
  "darr":8595, "harr":8596, "crarr":8629, "lArr":8656, "uArr":8657, "rArr":8658, "dArr":8659,
  "hArr":8660, "forall":8704, "part":8706, "exist":8707, "empty":8709, "nabla":8711, "isin":8712,
  "notin":8713, "ni":8715, "prod":8719, "sum":8721, "minus":8722, "lowast":8727, "radic":8730,
  "prop":8733, "infin":8734, "ang":8736, "and":8743, "or":8744, "cap":8745, "cup":8746, "int":8747,
  "there4":8756, "sim":8764, "cong":8773, "asymp":8776, "ne":8800, "equiv":8801, "le":8804,
  "ge":8805, "sub":8834, "sup":8835, "nsub":8836, "sube":8838, "supe":8839, "oplus":8853,
  "otimes":8855, "perp":8869, "sdot":8901, "lceil":8968, "rceil":8969, "lfloor":8970, "rfloor":8971,
  "lang":9001, "rang":9002, "loz":9674, "spades":9824, "clubs":9827, "hearts":9829, "diams":9830
}'

# NAMES maps an author's account id to the display name: each id is asked once, a hundred per
# request. a failed lookup leaves the names empty and the list goes on: names are a help, the
# ids are the comments' own.
NAMES='{}'

learn_names() {
  local ids query resp
  ids="$(jq -r --argjson names "$NAMES" '[.results[]?.version.authorId // empty] | unique
                                          | map(select($names[.] == null)) | .[]' <<<"$1")"
  [ -n "$ids" ] || return 0
  while IFS= read -r chunk; do
    query="$(jq -rn --argjson ids "$chunk" '$ids | map("accountId=" + @uri) | join("&")')"
    resp="$(cf_api "${BASE}/rest/api/user/bulk?${query}&limit=100" 2>/dev/null || true)"
    if jq -e '.results | type == "array"' >/dev/null 2>&1 <<<"$resp"; then
      NAMES="$(jq -c --argjson names "$NAMES" --argjson ids "$chunk" \
        '$names + ($ids | map({(.): ""}) | add) + ([.results[] | {(.accountId): (.displayName // "")}] | add // {})' <<<"$resp")"
    else
      NAMES="$(jq -cn --argjson names "$NAMES" --argjson ids "$chunk" '$names + ($ids | map({(.): ""}) | add)')"
    fi
  done < <(jq -Rn -c '[inputs] | . as $all | range(0; length; 100) | $all[.:. + 100]' <<<"$ids")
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

    learn_names "$resp"

    if [ "$AS_JSON" = true ]; then
      jq -c --argjson take "$take" --arg fmt "$BODY_FORMAT" --arg ctype "$type" --argjson names "$NAMES" '
        .results[:$take][]?
        | {id, type: $ctype, status: (.resolutionStatus // ""), authorId: (.version.authorId // ""),
           author: ($names[.version.authorId // ""] // ""),
           created: (.version.createdAt // ""),
           selection: (.properties.inlineOriginalSelection // .properties["inline-original-selection"] // ""),
           body: (.body[$fmt].value // "")}' <<<"$resp"
    else
      # the excerpt is text: tags stripped, entities decoded (&eacute; &#233; &#xE9; -> é) in one
      # pass, so &amp;lt; stays the text &lt;. an unknown name is left as it is.
      jq -r --argjson take "$take" --arg fmt "$BODY_FORMAT" --arg ctype "$type" --argjson ent "$ENTITIES" \
        --argjson names "$NAMES" '
        def code: if startswith("#x") or startswith("#X")
                  then .[2:] | ascii_downcase | explode
                       | reduce .[] as $d (0; . * 16 + (if $d >= 97 then $d - 87 else $d - 48 end))
                  elif startswith("#") then .[1:] | tonumber
                  else $ent[.] // 0 end;
        def decoded: gsub("&(?<n>#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z][A-Za-z0-9]{1,31});";
                          (.n | code) as $c
                          | if $c > 0 and $c <= 1114111 and ($c < 55296 or $c > 57343)
                            then [$c] | implode else "&" + .n + ";" end);
        .results[:$take][]?
        | [(.id // ""), $ctype, (.resolutionStatus // ""), (.version.authorId // ""),
           ($names[.version.authorId // ""] // ""), (.version.createdAt // ""),
           (.properties.inlineOriginalSelection // .properties["inline-original-selection"] // ""),
           ((.body[$fmt].value // "") | gsub("<[^>]*>"; "") | decoded | .[:120])]
        | @tsv' <<<"$resp"
    fi

    FETCHED=$(( FETCHED + take ))

    if [ "$LIMIT" -gt 0 ] && [ "$FETCHED" -ge "$LIMIT" ]; then return; fi

    cursor="$(jq -r '._links.next // empty' <<<"$resp" | sed -n 's/.*cursor=\([^&]*\).*/\1/p')"
    if [ -z "$cursor" ]; then break; fi
  done
}

if [ "$AS_JSON" = false ]; then
  printf 'id\ttype\tstatus\tauthorId\tauthor\tcreated\tselection\tbodyExcerpt\n'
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