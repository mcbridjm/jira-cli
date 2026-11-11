# jira-cli

A single bash script, `jira-cli.sh`, for reading and updating Jira issues
through the REST API (v2) using a Personal Access Token (PAT). It targets
Jira Server / Data Center (Bearer-token auth), is not tied to any one
project, and never needs the PAT typed interactively.

Everything specific to one Jira instance or project — base URL, custom field
ids, status names, issue types, refinement standard, scorecard definitions —
lives in a **profile** under [`profiles/`](profiles/), not in the script.

## Quick start

```bash
cp .env.example .env            # then put your PAT in .env (git-ignored)
./jira-cli.sh -p MYPROFILE search PROJ-123
```

Requirements: `bash`, `curl`, `jq`, and network access to your Jira host over
HTTPS.

## Authentication

The PAT is read from, in order: the `PAT` environment variable, then the
`.env` file next to the script (or the file given as the action's
`--env`/`[env-file]` argument). If neither has it, the script prompts for it
silently (`read -s`).

- `.env` and profile files are parsed as `KEY=VALUE` **data**; nothing in them
  is ever executed or expanded.
- The PAT is sent only as an `Authorization: Bearer` header, over HTTPS only
  (TLS 1.2+, certificate validation on, connect/total timeouts set). A
  `JIRA_BASE_URL` that is not `https://` is rejected.
- The in-memory copy is unset as soon as it is no longer needed.
- Create a token in your Jira profile under *Personal Access Tokens*.
  Never commit `.env`.

## Profiles

Select a profile with `-p <name>` / `--profile <name>`, or set
`JIRA_PROFILE=<name>` in the environment or `.env`. A profile is the file
`profiles/<name>.profile`:

```
KEY=VALUE
# comments and blank lines are ignored
```

Included profiles:

| Profile | Instance | Notes |
|---------|----------|-------|
| `UME`   | `https://jsw.ibm.com` | IBM Jira |
| `EAWM`  | `https://jira.devops.va.gov` | Backup of the original VA configuration, including the EAWM refinement standard and scorecard definitions |

To add a project, copy `profiles/UME.profile` to `profiles/<NAME>.profile`
and edit it. Find custom field ids on your instance with
`./jira-cli.sh -p <name> field <name-fragment>`.

### Profile keys

| Key | Used by | Meaning |
|-----|---------|---------|
| `JIRA_BASE_URL` | all | `https://host`, no path (required, here or in `.env`) |
| `DEFAULT_PROJECT` | project-scoped actions | Used when `--project` is omitted |
| `F_EPIC_LINK`, `F_EPIC_NAME`, `F_SPRINT`, `F_PARENT_LINK` | `create`, `setparent`, `mysprint`, `futureactivity`, `search`, `sprintreview` | Custom field ids |
| `F_ACCEPTANCE`, `F_FEATURE_TYPE`, `F_REQUEST_TYPE`, `F_STORY_POINTS`, `F_TARGET_START`, `F_TARGET_END`, `F_STORY_STATE`, `F_RESOLUTION_DESC`, `F_DEV_INFO` | `search`, `refine` | Custom field ids; omitted fields are skipped |
| `F_RISK_RESIDUAL`, `F_RISK_INHERENT`, `IT_RISK` | `scorecard` | Red-zone risk count; reported as `N/A` when unset |
| `ST_DONE`, `ST_ACTIVE` | `scorecard` | Comma-separated "done" and "in progress" status names |
| `IT_STORY`, `IT_BUG` | `scorecard` | Issue type names |
| `SEV1_PRIORITIES` … `SEV4_PRIORITIES` | `scorecard` | Bug priorities counted as each severity |
| `SC_TITLE` | `scorecard` | Heading text |
| `LANE_TODO_REGEX`, `LANE_PLANNED_REGEX`, `LANE_ACTIVE_REGEX`, `ROLLOVER_REGEX` | `sprintreview` | Swimlane and rollover-comment matching |
| `REFINE_PRIORITIES`, `REFINE_FEATURE_TYPES`, `REFINE_REQUEST_TYPES`, `REFINE_USER_STORY`, `REFINE_EVALUATIONS`, `REFINE_DRAFT_STATE`, `REFINE_DOC` | `refine` | The refinement standard; an empty list skips that check |

If an action needs a key the profile does not define, it stops with a message
naming the key (for example `ERROR: setparent needs F_PARENT_LINK`).

## Usage

```
./jira-cli.sh [-p <profile>] <action> [arguments]
./jira-cli.sh -h
```

`-h` / `--help` prints the full usage and makes no Jira calls.

### Write actions

| Action | Arguments |
|--------|-----------|
| `comment` | `<ISSUE-KEY> "<text>"` |
| `description` | `<ISSUE-KEY> "<text>"` |
| `summary` | `<ISSUE-KEY> "<text>"` |
| `transition` | `<ISSUE-KEY> "<status or transition name>"` (single hop) |
| `assign` | `<ISSUE-KEY> <username>` |
| `link` | `<ISSUE-KEY> <TARGET-KEY> [--type <link-type>]` (default `Relates`) |
| `removelabel` | `<ISSUE-KEY> <label>` |
| `setcomponent` | `<ISSUE-KEY> <component-name>` (replaces existing components) |
| `setparent` | `<ISSUE-KEY> <PARENT-KEY>` (needs `F_PARENT_LINK`) |
| `create` | `<PROJECT> "<summary>" "<description>" [--type] [--assignee] [--epic] [--sprint] [--labels a,b] [--component] [--epicname]` |

### Read-only actions

| Action | Arguments |
|--------|-----------|
| `field` | `<search-term>` — find custom field ids |
| `mysprint` | `[PROJECT]` — your issues in open sprints, with sprint ids |
| `search` | `<ISSUE-KEY \| "text"> [--project] [--sprint]` — full issue content |
| `dates` | `<ISSUE-KEY>...` — status, resolution date, comment timestamps |
| `recentactivity` | `[--days n] [--project] [--user]` — status changes you made |
| `futureactivity` | `[--project] [--user]` — unfinished work in open sprints |
| `duesoon` | `<LABEL> [--project] [--days n]` — labelled issues due soon |
| `refine` | `<ISSUE-KEY>` — scorecard against the profile's refinement standard |
| `scorecard` | `[--month YYYY-MM] [--project] [--csv file]` — monthly metrics |
| `sprintreview` | `<SPRINT-ID> [--project] [--since YYYY-MM-DD] [--csv file]` — end-of-sprint carryover |

Every action also accepts `--env <file>` (or a trailing `[env-file]` where
shown in `-h`) to use a different `.env`.

### Examples

```bash
./jira-cli.sh -p MYPROFILE search PROJ-123
./jira-cli.sh -p MYPROFILE search "login timeout" --project PROJ --sprint
./jira-cli.sh -p MYPROFILE comment PROJ-123 "Applied the fix."
./jira-cli.sh -p MYPROFILE transition PROJ-123 "In Progress"
./jira-cli.sh -p MYPROFILE create PROJ "Add retry" "$(cat desc.txt)" --type Story --assignee user@example.com
./jira-cli.sh -p MYPROFILE mysprint PROJ
./jira-cli.sh -p MYPROFILE refine PROJ-123
./jira-cli.sh -p MYPROFILE scorecard --month 2026-09 --csv scorecard.csv
./jira-cli.sh -p MYPROFILE sprintreview 12345 --project PROJ --csv review.csv
```

## Behaviour notes

- **Input validation.** One helper, `validate()`, checks every value that
  reaches JQL or a URL path (project keys, issue keys, numbers, usernames,
  labels, dates, free text) against an allowlist and aborts before any
  request is made. Profile-supplied lists are validated the same way.
- **`transition` is single-hop.** Workflows often need several hops; the
  script performs only a hop that is directly available and otherwise prints
  the available transitions and exits non-zero, rather than chaining.
- **`create`** posts the standard fields plus any profile-mapped custom
  fields. Jira validates the payload atomically, so a rejected create leaves
  nothing behind. It does not use `createmeta`.
- **`assign` / `--assignee` / `--user`** take the Jira *username* (`name`),
  not a Cloud `accountId`. Look one up with
  `GET /rest/api/2/user/search?username=<text>`.
- **`scorecard`** definitions: lead time = created → first done status;
  cycle time = first active status → same end date (issues that skipped
  active statuses are excluded and counted); releases = project versions
  released in the month; release cadence = average days between consecutive
  releases; severity = Bug priority mapped by `SEV*_PRIORITIES`; stories/bugs
  released = Done issues whose fix version is one of the month's releases.
  Failed releases are not tracked in Jira and are always `N/A`. The JQL
  behind each count is printed so it can be checked in Jira.
- **`sprintreview`** lists every not-Done issue in the sprint, grouped by
  swimlane, with days in status, other sprints, open blockers, last comment,
  and a rollover note (`YES` only if the assignee commented on or after
  `--since`, default the sprint start, matching `ROLLOVER_REGEX`).
- **`refine`** heuristics read the description text; review the output rather
  than treating it as final.
