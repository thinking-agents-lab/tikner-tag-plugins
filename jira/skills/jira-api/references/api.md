# Jira Cloud REST API — Endpoint Reference

All requests go to `${JIRA_BASE}` (your site, e.g. `https://your-domain.atlassian.net`) with:

```
Authorization: Basic <base64(email:api_token)>      # curl -u handles this for you
Accept: application/json
Content-Type: application/json                      # on any request with a body
```

Platform API is under `/rest/api/3/`; Agile API is under `/rest/agile/1.0/`. Official docs:
`https://developer.atlassian.com/cloud/jira/platform/rest/v3/` and
`https://developer.atlassian.com/cloud/jira/software/rest/`.

## Issues

| Method | Path | Notes |
|---|---|---|
| GET | `/rest/api/3/issue/{key}?fields=summary,status,description` | `fields=*all` for everything; `expand=renderedFields` gives html |
| POST | `/rest/api/3/issue` | `{fields: {project:{key}, issuetype:{name}, summary, description: ADF, priority:{name}, labels:[], assignee:{accountId}, parent:{key}}}` → `{id, key}` |
| PUT | `/rest/api/3/issue/{key}` | `{fields: {...}}` sets fields, `{update: {labels: [{add:"x"},{remove:"y"}]}}` edits lists; `204` |
| PUT | `/rest/api/3/issue/{key}/assignee` | `{accountId}`, or `{accountId: null}` to unassign; `204` |
| DELETE | `/rest/api/3/issue/{key}` | `?deleteSubtasks=true` when it has subtasks |
| GET | `/rest/api/3/issue/createmeta/{project}/issuetypes` | issue types a project accepts |
| GET | `/rest/api/3/issue/createmeta/{project}/issuetypes/{typeId}` | the fields of that type, required ones included |
| GET | `/rest/api/3/issue/{key}/editmeta` | the fields that can be changed now |

Custom fields are named `customfield_NNNNN`; `GET /rest/api/3/field` lists every field with its
id and name (story points, sprint, team...).

## Transitions

| Method | Path | Notes |
|---|---|---|
| GET | `/rest/api/3/issue/{key}/transitions` | allowed moves now: `{id, name, to: {name, statusCategory}}` |
| POST | `/rest/api/3/issue/{key}/transitions` | `{transition: {id}, fields?: {resolution: {name}}}`; `204` |

A comment sent in the transition's `update` is dropped when the transition has no screen; add
it with the comment endpoint instead.

## Comments

| Method | Path | Notes |
|---|---|---|
| GET | `/rest/api/3/issue/{key}/comment?orderBy=-created&startAt=0&maxResults=50` | `comments[]`, `total` |
| POST | `/rest/api/3/issue/{key}/comment` | `{body: ADF}` → `{id}` |
| PUT | `/rest/api/3/issue/{key}/comment/{id}` | `{body: ADF}` |
| DELETE | `/rest/api/3/issue/{key}/comment/{id}` | |

## Search

`POST /rest/api/3/search/jql` with `{jql, fields: [...], maxResults, nextPageToken?}`. The old
`/rest/api/3/search` answers `410`. Without `fields` only ids come back. Follow `nextPageToken`
until `isLast` is true. There is no total count; `POST /rest/api/3/search/approximate-count`
with `{jql}` gives an estimate.

## Users

| Method | Path | Notes |
|---|---|---|
| GET | `/rest/api/3/myself` | the caller; a quick way to test the credentials (`401` if wrong) |
| GET | `/rest/api/3/user/search?query=...` | by name or visible email; keep `accountType == "atlassian"` (people, not apps) |
| GET | `/rest/api/3/user/assignable/search?project=KEY&query=...` | users who can be assigned in a project |

Jira Cloud identifies people by `accountId` only; names and emails are not accepted in fields.

## Projects

| Method | Path | Notes |
|---|---|---|
| GET | `/rest/api/3/project/search?query=...&startAt=0&maxResults=50` | `values[]`, `isLast` |
| GET | `/rest/api/3/project/{key}` | lead, issue types, `style` (`classic` = company-managed, `next-gen` = team-managed) |
| GET | `/rest/api/3/project/{key}/statuses` | statuses per issue type |
| GET | `/rest/api/3/project/{key}/components` | components |
| GET | `/rest/api/3/project/{key}/versions` | fix versions |

## Boards and sprints (agile)

| Method | Path | Notes |
|---|---|---|
| GET | `/rest/agile/1.0/board?projectKeyOrId=KEY` | `type` is `scrum`, `kanban` or `simple` |
| GET | `/rest/agile/1.0/board/{id}/sprint?state=active,future` | `400` "The board does not support sprints" on kanban boards |
| GET | `/rest/agile/1.0/sprint/{id}/issue?fields=summary,status&jql=...` | issues of a sprint |
| GET | `/rest/agile/1.0/board/{id}/issue?fields=...&jql=...` | issues of a board |
| POST | `/rest/agile/1.0/sprint/{id}/issue` | `{issues: ["PROJ-1"]}` moves issues into a sprint |

Agile lists page with `startAt`, `maxResults`, `isLast` (or `total`).

## Atlassian Document Format (ADF)

Descriptions and comment bodies in v3 are ADF json, not text:

```json
{"type": "doc", "version": 1, "content": [
  {"type": "paragraph", "content": [{"type": "text", "text": "Hello"}]},
  {"type": "bulletList", "content": [
    {"type": "listItem", "content": [
      {"type": "paragraph", "content": [{"type": "text", "text": "item"}]}]}]},
  {"type": "codeBlock", "attrs": {"language": "bash"},
   "content": [{"type": "text", "text": "terraform plan"}]}
]}
```

Other nodes: `heading` (`attrs.level`), `orderedList`, `blockquote`, `rule`, `table` /
`tableRow` / `tableCell`, `hardBreak`, `mention` (`attrs.id` = accountId), and marks on text
(`strong`, `em`, `code`, `link` with `attrs.href`). An empty document is refused.

## Errors

Error bodies are `{"errorMessages": ["..."], "errors": {"field": "message"}}`; some `401`
replies are plain text.

| Status | Meaning |
|---|---|
| 400 | bad body or JQL; `errors` names the field |
| 401 | no or wrong credentials |
| 403 | the user lacks the project permission |
| 404 | issue or project not found — also what reading an issue with wrong credentials gets |
| 409 | conflict, e.g. an issue moved meanwhile |
| 410 | removed endpoint (`/search`): use `/search/jql` |
| 429 | rate limited: honour `Retry-After` |
