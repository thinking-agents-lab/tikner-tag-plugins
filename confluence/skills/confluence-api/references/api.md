# Confluence Cloud REST API — Endpoint Reference

All requests go to `${CONFLUENCE_BASE}` (your site's `/wiki` root, e.g.
`https://your-domain.atlassian.net/wiki`) with:

```
Authorization: Basic <base64(email:api_token)>      # curl -u handles this
Accept: application/json
Content-Type: application/json                      # on any request with a body
```

v2 API is under `/api/v2/`; v1 (legacy + CQL search) is under `/rest/api/`. Official docs:
`https://developer.atlassian.com/cloud/confluence/rest/v2/` and
`https://developer.atlassian.com/cloud/confluence/rest/v1/`.

Prefer v2. Use v1 only where v2 has no endpoint (CQL search, adding and removing labels,
uploading attachments, users). Many v1 content endpoints are removed and answer `410 Gone`.

## Pages and blog posts (v2)

Blog posts use the same shapes under `/blogposts` (and `blogPostId` where pages use `pageId`).

| Method | Path | Notes |
|---|---|---|
| GET | `/api/v2/pages/{id}?body-format=storage\|view\|export_view` | `version.number`, `title`, `spaceId`, `parentId` |
| GET | `/api/v2/spaces/{spaceId}/pages?limit=25` | pages of a space |
| GET | `/api/v2/pages/{id}/children` | direct child pages |
| POST | `/api/v2/pages` | `{spaceId, status:"current", title, parentId?, body:{representation:"storage", value}}` |
| PUT | `/api/v2/pages/{id}` | `{id, status, title, version:{number: current+1, message?}, body}` — the whole body, not a diff |
| DELETE | `/api/v2/pages/{id}` | moves the page to the trash |
| GET | `/api/v2/spaces?keys=ENG` | space key → numeric `spaceId` |

Ids are strings in v2 json (`"spaceId": "262148"`). An update with a stale version number
answers `409`: read the page again and retry.

## Comments (v2)

| Method | Path | Notes |
|---|---|---|
| GET | `/api/v2/pages/{id}/footer-comments?body-format=storage` | comments at the bottom of the page (`storage` or `atlas_doc_format`; `view` is refused with 400) |
| GET | `/api/v2/pages/{id}/inline-comments?body-format=storage` | comments pinned to text; `resolutionStatus` is `open`, `resolved` or `reopened` |
| GET | `/api/v2/footer-comments/{id}/children` | replies (same for inline-comments) |
| POST | `/api/v2/footer-comments` | `{pageId \| blogPostId \| parentCommentId, body:{representation:"storage", value}}` |
| POST | `/api/v2/inline-comments` | new: `{pageId, body, inlineCommentProperties:{textSelection, textSelectionMatchCount, textSelectionMatchIndex}}`; reply: `{parentCommentId, body}` |
| PUT | `/api/v2/inline-comments/{id}` | `{version:{number: current+1}, body, resolved: true\|false}` resolves or reopens |
| PUT | `/api/v2/footer-comments/{id}` | `{version:{number: current+1}, body}` edits the text |
| DELETE | `/api/v2/footer-comments/{id}` | same for inline-comments |

`textSelectionMatchCount` is how many times the selected text appears in the rendered page, and
`textSelectionMatchIndex` is which one (0-based). Footer comments have no resolved state.

## Likes (v2, read only)

| Method | Path |
|---|---|
| GET | `/api/v2/pages/{id}/likes/count` → `{count}` |
| GET | `/api/v2/pages/{id}/likes/users` → `results[].accountId` |

The same two paths exist under `/blogposts/{id}`, `/footer-comments/{id}` and
`/inline-comments/{id}`. There is no endpoint to add or remove a like, and emoji reactions are
not in the public api.

## Labels

| Method | Path | Notes |
|---|---|---|
| GET | `/api/v2/pages/{id}/labels` | v2 |
| POST | `/rest/api/content/{id}/label` | v1, body `[{"prefix":"global","name":"runbook"}]` |
| DELETE | `/rest/api/content/{id}/label/{name}` | v1, `204` on success |

Label names are lowercase and have no spaces.

## Attachments

| Method | Path | Notes |
|---|---|---|
| GET | `/api/v2/pages/{id}/attachments` | ids look like `att123456` |
| GET | `/api/v2/attachments/{id}` | `title`, `mediaType`, `fileSize`, `downloadLink` (relative to `/wiki`) |
| GET | `${CONFLUENCE_BASE}{downloadLink}` | the file; redirects to the file store (`curl -L`) |
| PUT | `/rest/api/content/{id}/child/attachment` | v1 multipart upload: field `file`, optional `comment`, `minorEdit`; header `X-Atlassian-Token: no-check`. Creates the attachment, or a new version if the name exists |

## Search (v1)

`GET /rest/api/content/search?cql=...&limit=50&expand=space,version` — page with
`_links.next`. CQL fields: `type` (page, blogpost, attachment, comment), `space`, `title`,
`text`, `label`, `ancestor`, `parent`, `creator`, `contributor`, `created`, `lastmodified`
(`now("-7d")`), and `order by`. Quote values that have spaces: `title ~ "release notes"`.

## Users (v1)

`GET /rest/api/user?accountId=...` → `displayName`. `GET /rest/api/user/current` → the caller.

## Paging

v2 lists return `results` and `_links.next` with a `cursor` parameter: pass `cursor=` on the
next call until `_links.next` is missing. Page size is `limit` (max 250 on most lists).
v1 search uses `_links.next` the same way, with `start` and `limit`.

## Storage format

Bodies are xhtml: `<p>`, `<h1>`–`<h6>`, `<ul>/<ol><li>`, `<table><tbody><tr><th>/<td>`,
`<strong>`, `<em>`, `<code>`, `<a href="...">`. Macros are `<ac:structured-macro>` elements,
e.g. a code block:

```xml
<ac:structured-macro ac:name="code">
  <ac:parameter ac:name="language">bash</ac:parameter>
  <ac:plain-text-body><![CDATA[terraform plan]]></ac:plain-text-body>
</ac:structured-macro>
```

Link to an attachment of the same page with
`<ac:image><ri:attachment ri:filename="diagram.png"/></ac:image>` (image) or
`<ac:link><ri:attachment ri:filename="report.pdf"/></ac:link>` (file).
Escape `&`, `<` and `>` in text (`jq -r '@html'` does it).

## Errors

| Shape | Example |
|---|---|
| v2 | `{"errors":[{"status":404,"code":"NOT_FOUND","title":"Not Found","detail":null}]}` |
| v1 | `{"statusCode":404,"message":"...NotFoundException: ...","data":{"errors":[{"message":{"translation":"No content found with id : 1"}}]}}` |

| Status | Meaning |
|---|---|
| 400 | bad body: missing field, duplicate title, blogs turned off in the space |
| 401 | no or malformed credentials |
| 403 | the user lacks the space or page permission |
| 404 | not found — also what a wrong token gets, and content the user cannot see |
| 409 | version conflict on update |
| 410 | removed v1 endpoint: use the v2 one |
| 413 | attachment over the site's size limit |
| 429 | rate limited: honour `Retry-After` |
