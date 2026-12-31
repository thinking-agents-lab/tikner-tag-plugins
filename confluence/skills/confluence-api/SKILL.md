---
name: confluence-api
description: Read, search, and manage Confluence Cloud pages, spaces, blog posts, comments (footer and inline, replies, resolving), attachments (list, upload, download), labels, and likes. Use this whenever the user wants to find a page, read a doc, search the wiki with CQL, create or update a page, comment on a page or on a passage of it, reply to or resolve a comment, list pages in a space, attach or pull a file, see who liked a page, or ask "what does the wiki say about X" — even if they don't say "API". Also use it for any *.atlassian.net/wiki URL, or a CQL string when the context is wiki content rather than tickets. Always start from this skill when interacting with this service — its bundled scripts and recipes are the fastest path.
---

# Confluence Cloud

Work with a Confluence Cloud site through the bundled scripts. Each one wraps a single task,
handles paging, version numbers and json escaping, and prints the api's own error text when a
call fails. Run them with `bash scripts/<name>.sh`; every script has `--help`.

## Before you start

- Needs `bash`, `curl` and `jq`.
- `CONFLUENCE_BASE` is the site's `/wiki` root, e.g. `https://your-domain.atlassian.net/wiki`.
- In Tikner Tag the credentials are injected by the runtime. From the CLI, the user sets
  `ATLASSIAN_EMAIL` and `ATLASSIAN_API_TOKEN` (an API token from
  https://id.atlassian.com/manage-profile/security/api-tokens) in their own shell.
- Never ask the user to paste a token or a password in the conversation, and never print one.

## Find the id

Every script takes a numeric id. In a page URL it is the number after `/pages/`:
`.../wiki/spaces/ENG/pages/123456/Runbook` → `123456`. In a blog post URL it is the number
before the title: `.../spaces/ENG/blog/2026/12/30/654321/Release+notes` → `654321`. Otherwise
search for it with `cql_search.sh`.

## Scripts

| Task | Script |
|---|---|
| Search pages, blog posts, attachments with CQL | `cql_search.sh [--space KEY] 'CQL'` |
| Read a page (`--blogpost` for a blog post) | `read_page.sh [--text \| --format storage] ID` |
| Create a page or blog post | `write_page.sh --space KEY --title T [--parent ID] --body XHTML` (or `--body-file F`) |
| Update a page or blog post | `write_page.sh --page ID [--append \| --prepend \| --replace] --body XHTML` (or `--body-file F`) |
| List comments, with their author, their status (open, resolved, reopened) and the words an inline comment is on | `get_comments.sh [--type footer\|inline] ID` |
| Add a comment at the bottom of a page | `add_comment.sh ID 'text'` |
| Reply to a comment | `add_comment.sh --parent COMMENT_ID ID 'text'` |
| Comment on a passage of the page | `add_inline_comment.sh --text 'words on the page' ID 'text'` |
| Reply to an inline comment | `add_inline_comment.sh --parent COMMENT_ID ID 'text'` |
| Resolve or reopen an inline comment | `resolve_comment.sh [--reopen] COMMENT_ID` |
| List, add, remove labels | `manage_labels.sh ID` / `--add ID l1 l2` / `--remove ID label` |
| List attachments | `get_attachments.sh ID` |
| Attach a file (same name = new version) | `upload_attachment.sh ID FILE` |
| Download an attachment | `download_attachment.sh [--dir DIR \| -o PATH] ATTACHMENT_ID` |
| Count likes, see who liked | `get_likes.sh [--type page\|blogpost\|footer-comment\|inline-comment] [--users] ID` |

Every script that works on a page also takes `--blogpost` for a blog post id.
Most scripts print data on stdout and status lines on stderr, and `--json` gives json output.

## Workflows

**Answer "what does the wiki say about X"**: search, read the best hits, answer with links.

```bash
bash scripts/cql_search.sh --limit 5 'type = page and text ~ "deploy runbook" order by lastmodified desc'
bash scripts/read_page.sh --text 123456
```

**Change a page**: read it first, then write. `--append` and `--prepend` keep the current body.
`--replace` overwrites it, so use it only when the user asked to rewrite the page. The body is
storage-format xhtml (`<p>`, `<h2>`, `<ul><li>`, `<table>`). Pass it with `--body`, as one
argument: the command is then a single `bash scripts/...` call, with no file and no redirection,
which is what a permission rule like `Bash(bash:*)` allows. For a body too long for one argument,
`--body-file` reads a file under `$CONFLUENCE_BODY_DIR` (default `$TMPDIR` or `/tmp`).

```bash
bash scripts/write_page.sh --page 123456 --append --message "add rollback" \
  --body '<h2>Rollback</h2><p>Run the previous release tag.</p>'
```

**Review a page with comments**: use an inline comment for a remark on specific words, and a
footer comment for the page as a whole. For an inline comment, `--text` must be copied exactly
as the reader sees it (read the page with `read_page.sh --text` first). If the words appear
more than once, pick one with `--match N`. `get_comments.sh` shows each comment's status, so
the open ones are those with `open` or `reopened`.

```bash
bash scripts/add_inline_comment.sh --text 'every night' 123456 'Which time zone?'
bash scripts/get_comments.sh --type inline 123456
bash scripts/add_inline_comment.sh --parent 778899 123456 'UTC, see the schedule page.'
bash scripts/resolve_comment.sh 778899
```

**Share a file**: attach it, then link to it in the page if the user wants.

```bash
bash scripts/upload_attachment.sh --comment "architecture v2" 123456 docs/architecture.png
bash scripts/get_attachments.sh 123456
bash scripts/download_attachment.sh --dir ./downloads att4292609
```

## CQL recipes

| Need | CQL |
|---|---|
| Pages in a space | `space = ENG and type = page order by title` |
| Blog posts in a space | `space = ENG and type = blogpost order by created desc` |
| Full-text search | `text ~ "incident review"` |
| Title search | `title ~ "runbook"` |
| Changed in the last week | `type = page and lastmodified >= now("-7d") order by lastmodified desc` |
| By label | `label = "runbook" and space = ENG` |
| Pages under a page | `ancestor = 123456` |
| Created by me | `creator = currentUser() order by created desc` |
| Attachments by name | `type = attachment and title ~ "diagram"` |

## Rules

- Writing changes a shared wiki that other people read. Before creating or changing a page,
  adding or resolving a comment, changing labels or uploading a file, say what you will do and
  get the user's yes, unless they already asked for exactly that.
- Read before you write, and keep the parts of the page you were not asked to change.
- Quote the page title and give its link when you answer from a page.
- Upload only files the user named. Files must live under `$CONFLUENCE_UPLOAD_DIR` (default:
  the current directory).
- Likes can be read but not added or removed through the api. Emoji reactions are not part of
  the api at all, so say so when the user asks to react.

## When a call fails

| Reply | Meaning | What to do |
|---|---|---|
| 404 with no detail ("Not Found") | wrong credentials, or the content is not visible to this user | check `ATLASSIAN_EMAIL` / `ATLASSIAN_API_TOKEN`, then the id and the permissions |
| 404 naming the id | the id does not exist (or is a blog post: add `--blogpost`) | find the id with `cql_search.sh` |
| 401 / 403 | the token is missing, expired, or lacks permission | the user creates a new token or asks for access |
| 400 "title already exists" | a page with this title is already in the space | update that page or pick another title |
| 400 "content with type blogpost" | blogs are turned off in this space | the space admin turns them on |
| 409 | someone saved the page at the same time | `write_page.sh` retries once by itself; read and write again |
| 413 | the file is larger than the site allows | ask the user for a smaller file |
| 429 | rate limited | wait a little and retry |

More endpoints and the raw api: [references/api.md](references/api.md).
