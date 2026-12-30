---
name: jira-api
description: Read and manage Jira Cloud issues, projects, boards, sprints, comments, transitions, and assignees. Use this whenever the user wants to search issues with JQL, read a ticket, create or update a ticket, transition an issue (move to In Progress / Done), assign it, add or read comments, check a sprint or board, look up a project, or ask "what's in my Jira queue" — even if they don't say "API". Also use it for any *.atlassian.net URL, an issue key like "PROJ-123", or a JQL string. Always start from this skill when interacting with this service — its bundled scripts and recipes are the fastest path.
---

# Jira Cloud

Work with a Jira Cloud site through the bundled scripts. Each one wraps a single task. They
turn plain text into Jira's rich text format and back, follow the paging, and print the api's
own error text when a call fails. Run them with `bash scripts/<name>.sh`; every script has
`--help`.

## Before you start

- Needs `bash`, `curl` and `jq`.
- `JIRA_BASE` is the site root, e.g. `https://your-domain.atlassian.net` (no `/wiki`).
- In Tikner Tag the credentials are injected by the runtime. From the CLI, the user sets
  `ATLASSIAN_EMAIL` and `ATLASSIAN_API_TOKEN` (an API token from
  https://id.atlassian.com/manage-profile/security/api-tokens) in their own shell.
- Never ask the user to paste a token or a password in the conversation, and never print one.

## Scripts

| Task | Script |
|---|---|
| Search issues with JQL | `jql_search.sh [--fields LIST] [--limit N] 'JQL'` |
| Read an issue (fields, description, comments) | `get_issue.sh [--comments N] KEY` |
| Create an issue | `create_issue.sh --project KEY --summary 'title' [--type Bug] [--description T] [--assignee me] [--labels a,b] [--parent KEY]` |
| Change fields | `update_issue.sh KEY [--summary T] [--append T \| --description T] [--priority P] [--add-label L] [--remove-label L] [--assignee WHO]` |
| Move to another status | `transition_issue.sh KEY 'In Progress' [--comment T]` / `transition_issue.sh KEY --list` |
| Add a comment | `add_comment.sh KEY 'text'` |
| Read the comments | `get_comments.sh [--limit N] KEY` |
| Find a user's account id | `find_user.sh 'name or email'` / `find_user.sh --me` |
| Projects, issue types, statuses | `projects.sh` / `projects.sh KEY` |
| Boards, sprints, sprint issues | `sprints.sh boards` / `sprints.sh sprints BOARD_ID` / `sprints.sh issues --sprint ID` |

Most scripts print data on stdout and status lines on stderr, and `--json` gives json output.
Text arguments are plain text: a blank line starts a new paragraph, a single newline is a line
break, and a block of lines that all start with `- ` becomes a bullet list.

## Workflows

**"What's in my queue"**:

```bash
bash scripts/jql_search.sh 'assignee = currentUser() and statusCategory != Done order by priority desc, updated desc'
```

**Read a ticket before acting on it**:

```bash
bash scripts/get_issue.sh --comments 5 PROJ-123
```

**Open a ticket**: check the project's issue types first if unsure, then create.

```bash
bash scripts/projects.sh PROJ
bash scripts/create_issue.sh --project PROJ --type Bug --summary 'Login fails after timeout' \
  --priority High --labels auth --description $'Steps:\n\n- sign in\n- wait 30 minutes\n- reload'
```

**Work on a ticket**: assign, move, comment.

```bash
bash scripts/update_issue.sh PROJ-123 --assignee me
bash scripts/transition_issue.sh PROJ-123 'In Progress' --comment 'Starting on it.'
bash scripts/update_issue.sh PROJ-123 --append 'Fixed in the merge request on the main repo.'
bash scripts/transition_issue.sh PROJ-123 Done
```

The allowed status moves depend on the project's workflow: `transition_issue.sh KEY --list`
shows them. To assign someone else, find their account id with `find_user.sh`, or pass a name
that matches exactly one user.

**The current sprint**:

```bash
bash scripts/sprints.sh boards --project PROJ
bash scripts/sprints.sh sprints 12 --state active
bash scripts/sprints.sh issues --sprint 345
```

A kanban board has no sprints ("The board does not support sprints"). List its issues with
`sprints.sh issues --board ID`, or use JQL.

## JQL recipes

| Need | JQL |
|---|---|
| My open issues | `assignee = currentUser() and statusCategory != Done` |
| A project's open bugs | `project = PROJ and type = Bug and statusCategory != Done order by priority desc` |
| Current sprint | `project = PROJ and sprint in openSprints()` |
| Changed this week | `project = PROJ and updated >= -7d order by updated desc` |
| Created by me recently | `reporter = currentUser() and created >= -30d` |
| Unassigned | `project = PROJ and assignee is EMPTY and statusCategory != Done` |
| By label | `labels = auth` |
| Text search | `text ~ "timeout"` |
| Children of an epic | `parent = PROJ-10` |
| Overdue | `duedate < now() and statusCategory != Done` |

A JQL query needs at least one filter clause; a bare `order by` is refused.
`statusCategory` (To Do, In Progress, Done) works across workflows; `status` names differ per
project.

## Rules

- Jira is shared by the whole team. Before creating an issue, changing fields, assigning,
  moving it, or commenting, say what you will do and get the user's yes, unless they already
  asked for exactly that.
- Read the issue before changing it. Prefer `--append` to `--description`, which replaces the
  whole description.
- Give the issue key and its link (`JIRA_BASE/browse/KEY`) when you answer about an issue.
- Jira comments have no threads: to answer someone, say in the comment what you answer.

## When a call fails

| Reply | Meaning | What to do |
|---|---|---|
| 404 "Issue does not exist or you do not have permission to see it" | wrong key, no permission, or wrong credentials | check the key, then `find_user.sh --me` to test the credentials |
| 401 | credentials missing or invalid | the user sets `ATLASSIAN_EMAIL` / `ATLASSIAN_API_TOKEN` |
| 400 "Specify a valid issue type" | the type does not exist in this project | `projects.sh KEY` lists the types |
| 400 "Field 'x' cannot be set" | the field is not on this project's screen | leave it out, or ask a project admin |
| 400 on JQL | a field or value in the query is wrong | the message names it; fix the query |
| no transition to 'X' | the workflow does not allow that move now | `transition_issue.sh KEY --list` |
| 429 | rate limited | wait a little and retry |

More endpoints and the raw api: [references/api.md](references/api.md).
