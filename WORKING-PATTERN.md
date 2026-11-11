# Working pattern: driving Jira from an assistant with `jira-cli.sh`

This describes the pattern for letting an assistant (or a teammate) read and
write Jira issues non-interactively with a Personal Access Token (PAT).
Setup, profiles and the full action list are in [README.md](README.md).

## Contents

- `jira-cli.sh` — the automation script.
- `profiles/<name>.profile` — per-instance / per-project configuration.
- `.env` — holds your PAT (`PAT=<token>`) and optionally `JIRA_PROFILE`.
  **Never commit this file.** Treat it like a password.

## The pattern

1. **You hold the PAT, not the assistant.** The token lives only in `.env`.
   The assistant never asks you to paste it into chat and never echoes it.
   The script reads it as data, sends it only as a Bearer header over HTTPS,
   and unsets the in-memory copy when done.

2. **One script, multiple actions**, invoked like a CLI subcommand:
   ```bash
   ./jira-cli.sh -p <profile> <action> ...
   ```
   New capabilities are added as new actions in the same script, not as
   one-off scripts. Anything that differs between Jira instances or projects
   goes in the profile.

3. **Assistant proposes, you approve, then it executes.** For anything that
   changes visible Jira content (descriptions, new issues, status
   transitions, comments), the assistant drafts the exact text and command
   and asks for explicit approval first. Read-only actions (`search`,
   `mysprint`, `refine`, `scorecard`, ...) need no approval because they
   cannot modify anything.

4. **Run real script files, not nested inline shell.** Passing `$VAR`
   expansions through several layers of quoting (for example PowerShell →
   `bash -c '...'`) can silently empty them and produce a false
   "401 Unauthorized". Invoke `./jira-cli.sh` directly from a bash shell.

5. **Keep LF line endings.** Files with CRLF endings break bash (stray `\r`
   in commands and file names). The repository's `.gitattributes` forces LF
   for `*.sh`, `*.profile` and `*.md`; if you edit on Windows, check your
   editor preserves it.

6. **Single-hop transitions, explicit chaining.** Workflows often need
   several hops (for example To Do → In Progress → Done). `transition`
   performs one hop per call and prints the available next hops if the target
   is not directly reachable. The assistant confirms each hop with you,
   because intermediate statuses can trigger notifications or other side
   effects.

7. **Closing an issue: write a resolution summary first.** If your team
   requires it, post a closing comment that synthesises the original goal,
   confirmation that each acceptance criterion was met, and the outcomes and
   links recorded in the issue, then transition. The assistant recommends
   the comment and the transition, and waits for approval before running
   either.

8. **Non-destructive create.** Jira validates issue creation atomically, so
   a `create` that is missing a required field fails cleanly and leaves no
   partial issue. The script posts the standard fields plus the custom
   fields mapped in the profile, and does not rely on `createmeta`.

## Quick reference

| Action | Example |
|--------|---------|
| `search` | `./jira-cli.sh -p MYPROFILE search PROJ-123` |
| `comment` | `./jira-cli.sh -p MYPROFILE comment PROJ-123 "Applied the fix."` |
| `description` | `./jira-cli.sh -p MYPROFILE description PROJ-123 "$(cat new-description.txt)"` |
| `transition` | `./jira-cli.sh -p MYPROFILE transition PROJ-123 "In Progress"` |
| `create` | `./jira-cli.sh -p MYPROFILE create PROJ "Summary" "Description" --type Story --assignee user@example.com` |
| `create` (epic + sprint) | `./jira-cli.sh -p MYPROFILE create PROJ "Summary" "Description" --epic PROJ-10 --sprint 12345` |
| `mysprint` | `./jira-cli.sh -p MYPROFILE mysprint PROJ` (shows sprint ids for `--sprint`) |
| `field` | `./jira-cli.sh -p MYPROFILE field sprint` (find custom field ids) |

`./jira-cli.sh -h` prints the built-in help, which is generated from the
script's own header and so always matches the script.

## Why this pattern

- **Auditable:** every Jira write is a single reviewable `curl` call inside a
  version-controlled script, not an ad hoc API call buried in chat history.
- **Safe by default:** ambiguous or destructive operations (multi-hop
  transitions, unvalidated input) fail loudly rather than guessing.
- **Reusable:** because the pattern is "script + profile + `.env`", a new
  session or teammate can pick it up without re-deriving the API quirks
  (Bearer auth, `/rest/api/2`, username-not-accountId for assignees).
