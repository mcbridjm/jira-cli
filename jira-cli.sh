#!/usr/bin/env bash
#
# jira-cli.sh - project-agnostic Jira Server/Data Center command line helper.
#
# Reads and updates Jira issues through the REST API (v2) using a Personal
# Access Token (PAT). Everything specific to one Jira instance or project
# (base URL, custom field ids, status names, refinement standard, scorecard
# definitions, ...) lives in a profile file under ./profiles/, never in this
# script. See README.md for how to write a profile.
#
# Usage:
#   ./jira-cli.sh [-p|--profile <name>] <action> [arguments]
#   ./jira-cli.sh -h | --help
#
# Global options:
#   -p, --profile <name>   Load profiles/<name>.profile. Default: $JIRA_PROFILE
#                          from the environment or the .env file.
#   -h, --help             Print this help and exit (no Jira calls are made).
#
# Credentials (.env next to this script, or --env <file>, or the environment):
#   PAT=<your Jira personal access token>
#   JIRA_PROFILE=<profile name>        (optional)
#   JIRA_BASE_URL=<https://jira.example.com>   (optional; profile supplies it)
#   If PAT is not set anywhere, the script prompts for it silently.
#
# Write actions:
#   comment      <ISSUE-KEY> "<text>"                              [env-file]
#   description  <ISSUE-KEY> "<text>"                              [env-file]
#   summary      <ISSUE-KEY> "<text>"                              [env-file]
#   transition   <ISSUE-KEY> "<status or transition name>"         [env-file]
#   assign       <ISSUE-KEY> <assignee-username>                   [env-file]
#   link         <ISSUE-KEY> <TARGET-ISSUE-KEY> [--type <link-type>] [--env <env-file>]
#   removelabel  <ISSUE-KEY> <label>                               [env-file]
#   setcomponent <ISSUE-KEY> <component-name>                      [env-file]
#   setparent    <ISSUE-KEY> <PARENT-ISSUE-KEY>                    [env-file]
#   create       <PROJECT-KEY> "<summary>" "<description>" [--type <issuetype>]
#                [--assignee <username>] [--epic <EPIC-KEY>] [--sprint <sprint-id>]
#                [--labels <a,b>] [--component <name>] [--epicname <name>] [--env <env-file>]
#
# Read-only actions:
#   field        <search-term>                                     [env-file]
#   mysprint     [PROJECT-KEY]                                     [env-file]
#   search       <ISSUE-KEY | "text"> [--project <KEY>] [--sprint] [--env <env-file>]
#   dates        <ISSUE-KEY> [ISSUE-KEY...] [--env <env-file>]
#   recentactivity [--days <n>] [--project <KEY>] [--user <name>] [--env <env-file>]
#   futureactivity [--project <KEY>] [--user <name>] [--env <env-file>]
#   duesoon      <LABEL> [--project <KEY>] [--days <n>] [--env <env-file>]
#   refine       <ISSUE-KEY>                                       [env-file]
#   scorecard    [--month YYYY-MM] [--project <KEY>] [--csv <file>] [--env <env-file>]
#   sprintreview <SPRINT-ID> [--project <KEY>] [--since YYYY-MM-DD] [--csv <file>] [--env <env-file>]
#
# Actions that depend on instance-specific configuration need a profile:
#   create --epic/--sprint/--epicname, setparent, mysprint, futureactivity,
#   sprintreview (custom field ids) and refine, scorecard, sprintreview
#   (standards, status names, issue types). Other actions work with any
#   profile or with none, as long as JIRA_BASE_URL is set.
#
# Examples:
#   ./jira-cli.sh -p MYPROFILE search PROJ-123
#   ./jira-cli.sh -p MYPROFILE comment PROJ-123 "Applied the fix."
#   ./jira-cli.sh -p MYPROFILE create PROJ "Summary" "$(cat desc.txt)" --type Story --assignee user@example.com
#   ./jira-cli.sh -p MYPROFILE mysprint PROJ
#   ./jira-cli.sh -p MYPROFILE refine PROJ-123
#   ./jira-cli.sh -p MYPROFILE scorecard --month 2026-09 --csv scorecard.csv
#   ./jira-cli.sh -p MYPROFILE sprintreview 12345 --project PROJ
#
# Notes:
#   transition is single-hop only: if the target is not directly reachable
#   from the current status, the available transitions are printed and
#   nothing is changed.
#   Every value that reaches a JQL query or URL path is checked by the one
#   validate() helper below; invalid values abort before any request.
# ---END-HELP---

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACTIONS="comment|description|summary|transition|create|assign|link|mysprint|field|search|recentactivity|futureactivity|duesoon|setparent|removelabel|setcomponent|dates|refine|scorecard|sprintreview"

print_help() {
  sed -n '2,/^# ---END-HELP---/p' "${BASH_SOURCE[0]}" | sed '$d' | sed -e 's/^# \{0,1\}//'
}

# validate <kind> <value> <label>
# The single gate for every value that is interpolated into JQL or a URL
# path. Allowlist patterns only; anything else aborts before a request is made.
validate() {
  local kind="$1" value="$2" label="$3" re
  case "$kind" in
    project)  re='^[A-Z][A-Z0-9_]+$' ;;
    issuekey) re='^[A-Za-z][A-Za-z0-9_]*-[0-9]+$' ;;
    int)      re='^[0-9]{1,6}$' ;;
    idlist)   re='^[0-9]+(,[0-9]+)*$' ;;
    month)    re='^[0-9]{4}-(0[1-9]|1[0-2])$' ;;
    date)     re='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' ;;
    user)     re='^[A-Za-z0-9._@+-]{1,128}$' ;;
    label)    re='^[A-Za-z0-9_.:-]{1,255}$' ;;
    jqlwords) re='^[A-Za-z0-9 ,._-]{1,200}$' ;;
    text)     re='^[^"\\[:cntrl:]]{1,200}$' ;;
    *) echo "internal error: unknown validation kind '$kind'" >&2; exit 2 ;;
  esac
  if [[ ! "$value" =~ $re ]]; then
    printf 'ERROR: invalid %s %q (expected %s)\n' "$label" "$value" "$kind" >&2
    exit 1
  fi
}

# load_kv <file> <allowed-key-regex>
# Reads KEY=VALUE lines without executing anything (no source/eval). Values
# may be wrapped in single or double quotes; no expansion is performed.
# PAT, JIRA_PROFILE and JIRA_BASE_URL already set in the environment win.
load_kv() {
  local file="$1" allowed="$2" line key val
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "${line//[[:space:]]/}" || "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Z][A-Z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[2]}"; val="${BASH_REMATCH[3]}"
    else
      echo "WARNING: ignoring unparsable line in $file" >&2; continue
    fi
    if [[ ! "$key" =~ $allowed ]]; then
      echo "WARNING: ignoring unknown key '$key' in $file" >&2; continue
    fi
    case "$key" in PAT|JIRA_PROFILE|JIRA_BASE_URL) [[ -n "${!key:-}" ]] && continue ;; esac
    val="${val%"${val##*[![:space:]]}"}"
    if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
    printf -v "$key" '%s' "$val"
  done < "$file"
}

# need_cfg <VARNAME> <what-it-is>: fail clearly when a profile lacks a setting.
need_cfg() {
  if [[ -z "${!1:-}" ]]; then
    echo "ERROR: ${ACTION} needs ${1} (${2}) - set it in the profile${PROFILE_NAME:+ '$PROFILE_NAME'} (see README.md)." >&2
    exit 1
  fi
}

PROFILE_ARG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) print_help; exit 0 ;;
    -p|--profile)
      [[ $# -ge 2 ]] || { echo "ERROR: $1 needs a profile name" >&2; exit 1; }
      PROFILE_ARG="$2"; shift 2 ;;
    --) shift; break ;;
    *) break ;;
  esac
done

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 [-p <profile>] <${ACTIONS}> ..." >&2
  echo "Run with -h for full usage." >&2
  exit 1
fi

ACTION="$1"
shift


case "$ACTION" in
  comment|description|transition|summary)
    if [[ $# -lt 2 ]]; then
      echo "Usage: $0 $ACTION <ISSUE-KEY> \"<text>\" [env-file]" >&2
      exit 1
    fi
    ISSUE_KEY="$1"
    TEXT="$2"
    ENV_FILE="${3:-${SCRIPT_DIR}/.env}"
    ;;
  create)
    if [[ $# -lt 3 ]]; then
      echo "Usage: $0 create <PROJECT-KEY> \"<summary>\" \"<description>\" [--type <issuetype>] [--assignee <username>] [--epic <EPIC-KEY>] [--sprint <sprint-id>] [--labels <label1,label2>] [--component <name>] [--epicname <name>] [--env <env-file>]" >&2
      exit 1
    fi
    PROJECT_KEY="$1"
    SUMMARY="$2"
    DESCRIPTION="$3"
    shift 3
    ISSUETYPE="Story"
    ASSIGNEE=""
    EPIC_LINK=""
    SPRINT_ID=""
    LABELS=""
    COMPONENT=""
    EPIC_NAME=""
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --type)      ISSUETYPE="$2"; shift 2 ;;
        --assignee)  ASSIGNEE="$2"; shift 2 ;;
        --epic)      EPIC_LINK="$2"; shift 2 ;;
        --sprint)    SPRINT_ID="$2"; shift 2 ;;
        --labels)    LABELS="$2"; shift 2 ;;
        --component) COMPONENT="$2"; shift 2 ;;
        --epicname)  EPIC_NAME="$2"; shift 2 ;;
        --env)       ENV_FILE="$2"; shift 2 ;;
        *)
          echo "ERROR: unrecognized create option '$1'" >&2
          echo "Usage: $0 create <PROJECT-KEY> \"<summary>\" \"<description>\" [--type <issuetype>] [--assignee <username>] [--epic <EPIC-KEY>] [--sprint <sprint-id>] [--labels <label1,label2>] [--component <name>] [--epicname <name>] [--env <env-file>]" >&2
          exit 1
          ;;
      esac
    done
    ;;
  assign)
    if [[ $# -lt 2 ]]; then
      echo "Usage: $0 assign <ISSUE-KEY> <assignee-username> [env-file]" >&2
      exit 1
    fi
    ISSUE_KEY="$1"
    ASSIGNEE="$2"
    ENV_FILE="${3:-${SCRIPT_DIR}/.env}"
    ;;
  link)
    if [[ $# -lt 2 ]]; then
      echo "Usage: $0 link <ISSUE-KEY> <TARGET-ISSUE-KEY> [--type <link-type>] [--env <env-file>]" >&2
      exit 1
    fi
    ISSUE_KEY="$1"
    TARGET_KEY="$2"
    shift 2
    LINK_TYPE="Relates"
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --type) LINK_TYPE="$2"; shift 2 ;;
        --env)  ENV_FILE="$2"; shift 2 ;;
        *)
          echo "ERROR: unrecognized link option '$1'" >&2
          echo "Usage: $0 link <ISSUE-KEY> <TARGET-ISSUE-KEY> [--type <link-type>] [--env <env-file>]" >&2
          exit 1
          ;;
      esac
    done
    ;;
  mysprint)
    # Both args are optional: a bare project key (no '/', no '.env' suffix)
    # is treated as PROJECT_KEY, otherwise as ENV_FILE.
    MYSPRINT_PROJECT=""
    ENV_FILE="${SCRIPT_DIR}/.env"
    for arg in "$@"; do
      if [[ "$arg" == *.env || "$arg" == */* ]]; then
        ENV_FILE="$arg"
      else
        MYSPRINT_PROJECT="$arg"
      fi
    done
    ;;
  field)
    if [[ $# -lt 1 ]]; then
      echo "Usage: $0 field <search-term> [env-file]" >&2
      exit 1
    fi
    FIELD_SEARCH="$1"
    ENV_FILE="${2:-${SCRIPT_DIR}/.env}"
    ;;
  search)
    if [[ $# -lt 1 ]]; then
      echo "Usage: $0 search <ISSUE-KEY | \"text to search\"> [--project <PROJECT-KEY>] [--sprint] [--env <env-file>]" >&2
      exit 1
    fi
    SEARCH_QUERY="$1"
    shift
    SEARCH_PROJECT=""
    SEARCH_SPRINT_ONLY=0
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --project) SEARCH_PROJECT="$2"; shift 2 ;;
        --sprint)  SEARCH_SPRINT_ONLY=1; shift ;;
        --env)     ENV_FILE="$2"; shift 2 ;;
        *)
          echo "ERROR: unrecognized search option '$1'" >&2
          echo "Usage: $0 search <ISSUE-KEY | \"text to search\"> [--project <PROJECT-KEY>] [--sprint] [--env <env-file>]" >&2
          exit 1
          ;;
      esac
    done
    ;;
  recentactivity)
    RECENT_DAYS=7
    RECENT_PROJECT=""
    RECENT_USER=""
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --days)    RECENT_DAYS="$2"; shift 2 ;;
        --project) RECENT_PROJECT="$2"; shift 2 ;;
        --user)    RECENT_USER="$2"; shift 2 ;;
        --env)     ENV_FILE="$2"; shift 2 ;;
        *)
          echo "ERROR: unrecognized recentactivity option '$1'" >&2
          echo "Usage: $0 recentactivity [--days <n>] [--project <PROJECT-KEY>] [--user <jira-username>] [--env <env-file>]" >&2
          exit 1
          ;;
      esac
    done
    ;;
  futureactivity)
    FUTURE_PROJECT=""
    FUTURE_USER=""
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --project) FUTURE_PROJECT="$2"; shift 2 ;;
        --user)    FUTURE_USER="$2"; shift 2 ;;
        --env)     ENV_FILE="$2"; shift 2 ;;
        *)
          echo "ERROR: unrecognized futureactivity option '$1'" >&2
          echo "Usage: $0 futureactivity [--project <PROJECT-KEY>] [--user <jira-username>] [--env <env-file>]" >&2
          exit 1
          ;;
      esac
    done
    ;;
  duesoon)
    if [[ $# -lt 1 ]]; then
      echo "Usage: $0 duesoon <LABEL> [--project <PROJECT-KEY>] [--days <n>] [--env <env-file>]" >&2
      exit 1
    fi
    DUESOON_LABEL="$1"
    shift
    DUESOON_PROJECT=""
    DUESOON_DAYS=30
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --project) DUESOON_PROJECT="$2"; shift 2 ;;
        --days)    DUESOON_DAYS="$2"; shift 2 ;;
        --env)     ENV_FILE="$2"; shift 2 ;;
        *)
          echo "ERROR: unrecognized duesoon option '$1'" >&2
          echo "Usage: $0 duesoon <LABEL> [--project <PROJECT-KEY>] [--days <n>] [--env <env-file>]" >&2
          exit 1
          ;;
      esac
    done
    ;;
  setparent)
    if [[ $# -lt 2 ]]; then
      echo "Usage: $0 setparent <ISSUE-KEY> <PARENT-ISSUE-KEY> [env-file]" >&2
      exit 1
    fi
    ISSUE_KEY="$1"
    PARENT_KEY="$2"
    ENV_FILE="${3:-${SCRIPT_DIR}/.env}"
    ;;
  removelabel)
    if [[ $# -lt 2 ]]; then
      echo "Usage: $0 removelabel <ISSUE-KEY> <label> [env-file]" >&2
      exit 1
    fi
    ISSUE_KEY="$1"
    REMOVE_LABEL="$2"
    ENV_FILE="${3:-${SCRIPT_DIR}/.env}"
    ;;
  refine)
    if [[ $# -lt 1 ]]; then
      echo "Usage: $0 refine <ISSUE-KEY> [env-file]" >&2
      exit 1
    fi
    ISSUE_KEY="$1"
    ENV_FILE="${2:-${SCRIPT_DIR}/.env}"
    ;;
  scorecard)
    SC_MONTH="$(date -d "$(date +%Y-%m-01) -1 month" +%Y-%m)"
    SC_PROJECT=""
    SC_CSV=""
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --month)   SC_MONTH="$2"; shift 2 ;;
        --project) SC_PROJECT="$2"; shift 2 ;;
        --csv)     SC_CSV="$2"; shift 2 ;;
        --env)     ENV_FILE="$2"; shift 2 ;;
        *)
          echo "ERROR: unrecognized scorecard option '$1'" >&2
          echo "Usage: $0 scorecard [--month YYYY-MM] [--project <PROJECT-KEY>] [--csv <file>] [--env <env-file>]" >&2
          exit 1
          ;;
      esac
    done
    ;;
  sprintreview)
    SR_USAGE="Usage: $0 sprintreview <SPRINT-ID> [--project <PROJECT-KEY>] [--since YYYY-MM-DD] [--csv <file>] [--env <env-file>]"
    if [[ $# -lt 1 ]]; then
      echo "$SR_USAGE" >&2
      exit 1
    fi
    SR_SPRINT="$1"
    shift
    SR_PROJECT=""
    SR_SINCE=""
    SR_CSV=""
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --project) SR_PROJECT="$2"; shift 2 ;;
        --since)   SR_SINCE="$2"; shift 2 ;;
        --csv)     SR_CSV="$2"; shift 2 ;;
        --env)     ENV_FILE="$2"; shift 2 ;;
        *)
          echo "ERROR: unrecognized sprintreview option '$1'" >&2
          echo "$SR_USAGE" >&2
          exit 1
          ;;
      esac
    done
    ;;
  setcomponent)
    if [[ $# -lt 2 ]]; then
      echo "Usage: $0 setcomponent <ISSUE-KEY> <component-name> [env-file]" >&2
      exit 1
    fi
    ISSUE_KEY="$1"
    SET_COMPONENT="$2"
    ENV_FILE="${3:-${SCRIPT_DIR}/.env}"
    ;;
  dates)
    if [[ $# -lt 1 ]]; then
      echo "Usage: $0 dates <ISSUE-KEY> [ISSUE-KEY...] [--env <env-file>]" >&2
      exit 1
    fi
    DATES_KEYS=()
    ENV_FILE="${SCRIPT_DIR}/.env"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --env) ENV_FILE="$2"; shift 2 ;;
        *) DATES_KEYS+=("$1"); shift ;;
      esac
    done
    ;;
  *)
    echo "ERROR: action must be one of ${ACTIONS//|/, } (got '$ACTION')" >&2
    exit 1
    ;;
esac

command -v curl >/dev/null 2>&1 || { echo "ERROR: curl not found" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq not found" >&2; exit 1; }

# Every HTTP call in this script goes through this wrapper: HTTPS only,
# TLS 1.2 or newer, certificate validation left on, bounded timeouts.
curl() { command curl --proto '=https' --tlsv1.2 --connect-timeout 10 --max-time 120 "$@"; }

# Credentials: PAT, and optionally JIRA_PROFILE / JIRA_BASE_URL, from the
# environment or the env file. The file is parsed as data, never sourced.
if [[ -f "$ENV_FILE" ]]; then
  load_kv "$ENV_FILE" '^(PAT|JIRA_PROFILE|JIRA_BASE_URL)$'
fi

# Profile: all instance/project specific configuration.
PROFILE_NAME="${PROFILE_ARG:-${JIRA_PROFILE:-}}"
if [[ -n "$PROFILE_NAME" ]]; then
  if [[ ! "$PROFILE_NAME" =~ ^[A-Za-z0-9_-]+$ ]]; then
    echo "ERROR: invalid profile name '$PROFILE_NAME' (letters, digits, - and _ only)" >&2
    exit 1
  fi
  PROFILE_FILE="$SCRIPT_DIR/profiles/${PROFILE_NAME}.profile"
  if [[ ! -f "$PROFILE_FILE" ]]; then
    echo "ERROR: profile file not found: $PROFILE_FILE" >&2
    echo "Available profiles: $(cd "$SCRIPT_DIR/profiles" 2>/dev/null && ls ./*.profile 2>/dev/null | sed 's#^\./##; s#\.profile$##' | tr '\n' ' ')" >&2
    exit 1
  fi
  load_kv "$PROFILE_FILE" '^(JIRA_BASE_URL|DEFAULT_PROJECT|F_[A-Z0-9_]+|ST_[A-Z0-9_]+|IT_[A-Z0-9_]+|LIST_[A-Z0-9_]+|SEV[1-4]_PRIORITIES|LANE_[A-Z0-9_]+|ROLLOVER_REGEX|REFINE_[A-Z0-9_]+|SC_TITLE)$'
fi

need_cfg JIRA_BASE_URL "Jira base URL, e.g. https://jira.example.com"
JIRA_BASE_URL="${JIRA_BASE_URL%/}"
if [[ ! "$JIRA_BASE_URL" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?$ ]]; then
  echo "ERROR: JIRA_BASE_URL must be an https:// URL with no path (got '$JIRA_BASE_URL')" >&2
  exit 1
fi

# Per-action project default from the profile (explicit --project wins).
DEFAULT_PROJECT="${DEFAULT_PROJECT:-}"
[[ -z "$DEFAULT_PROJECT" ]] || validate project "$DEFAULT_PROJECT" "DEFAULT_PROJECT"

# "a, b,c" -> JQL list body: "a","b","c"   (profile values are validated too)
jql_list() {
  validate jqlwords "$1" "profile list"
  jq -rn --arg s "$1" '$s | split(",") | map(sub("^\\s+";"") | sub("\\s+$";"")) | map("\"" + . + "\"") | join(",")'
}
# "a, b,c" -> JSON array ["a","b","c"]
json_list() {
  jq -cn --arg s "$1" '$s | split(",") | map(sub("^\\s+";"") | sub("\\s+$";"")) | map(select(length > 0))'
}

# Fields fetched by 'search' (and 'refine'); only profile-configured custom
# fields are requested.
DETAIL_FIELDS="summary,status,issuetype,priority,assignee,description,comment,labels,components,fixVersions,duedate,issuelinks,resolution"
for _v in F_SPRINT F_EPIC_LINK F_EPIC_NAME F_ACCEPTANCE F_FEATURE_TYPE F_REQUEST_TYPE F_STORY_POINTS \
          F_TARGET_START F_TARGET_END F_STORY_STATE F_RESOLUTION_DESC; do
  [[ -n "${!_v:-}" ]] && DETAIL_FIELDS+=",${!_v}"
done
unset _v

# Profile-supplied custom field ids, handed to jq as $fSprint, $fEpic, ...
# An unset field is "" and reads back as null, so output degrades gracefully.
JQF=(
  --arg fSprint "${F_SPRINT:-}" --arg fEpic "${F_EPIC_LINK:-}" --arg fEpicName "${F_EPIC_NAME:-}"
  --arg fAccept "${F_ACCEPTANCE:-}" --arg fFeature "${F_FEATURE_TYPE:-}" --arg fRequest "${F_REQUEST_TYPE:-}"
  --arg fPoints "${F_STORY_POINTS:-}" --arg fStart "${F_TARGET_START:-}" --arg fEnd "${F_TARGET_END:-}"
  --arg fState "${F_STORY_STATE:-}" --arg fResDesc "${F_RESOLUTION_DESC:-}" --arg fDev "${F_DEV_INFO:-}"
)
# Status names / issue types used by scorecard and sprintreview (profile).
ST_DONE_LIST="${ST_DONE:-Resolved,Closed,Done}"
ST_ACTIVE_LIST="${ST_ACTIVE:-In Progress}"
IT_STORY="${IT_STORY:-Story}"; IT_BUG="${IT_BUG:-Bug}"; IT_RISK="${IT_RISK:-}"

# ---- Input validation: every value that reaches JQL or a URL path ----------
# Optional --project falls back to the profile's DEFAULT_PROJECT.
case "$ACTION" in
  mysprint)       MYSPRINT_PROJECT="${MYSPRINT_PROJECT:-$DEFAULT_PROJECT}" ;;
  search)         SEARCH_PROJECT="${SEARCH_PROJECT:-$DEFAULT_PROJECT}" ;;
  recentactivity) RECENT_PROJECT="${RECENT_PROJECT:-$DEFAULT_PROJECT}" ;;
  futureactivity) FUTURE_PROJECT="${FUTURE_PROJECT:-$DEFAULT_PROJECT}" ;;
  duesoon)        DUESOON_PROJECT="${DUESOON_PROJECT:-$DEFAULT_PROJECT}" ;;
  scorecard)      SC_PROJECT="${SC_PROJECT:-$DEFAULT_PROJECT}" ;;
  sprintreview)   SR_PROJECT="${SR_PROJECT:-$DEFAULT_PROJECT}" ;;
esac

case "$ACTION" in
  comment|description|summary|transition|removelabel|setcomponent|refine)
    validate issuekey "$ISSUE_KEY" "issue key" ;;
  assign)
    validate issuekey "$ISSUE_KEY" "issue key"
    validate user "$ASSIGNEE" "assignee" ;;
  setparent)
    validate issuekey "$ISSUE_KEY" "issue key"
    validate issuekey "$PARENT_KEY" "parent issue key" ;;
  link)
    validate issuekey "$ISSUE_KEY" "issue key"
    validate issuekey "$TARGET_KEY" "target issue key"
    validate text "$LINK_TYPE" "link type" ;;
  dates)
    for _k in "${DATES_KEYS[@]}"; do validate issuekey "$_k" "issue key"; done ;;
  create)
    validate project "$PROJECT_KEY" "project key"
    [[ -z "$ASSIGNEE"  ]] || validate user "$ASSIGNEE" "--assignee"
    [[ -z "$EPIC_LINK" ]] || validate issuekey "$EPIC_LINK" "--epic"
    [[ -z "$SPRINT_ID" ]] || validate int "$SPRINT_ID" "--sprint"
    validate text "$ISSUETYPE" "--type" ;;
  mysprint)
    [[ -z "$MYSPRINT_PROJECT" ]] || validate project "$MYSPRINT_PROJECT" "project key" ;;
  search)
    if [[ ! "$SEARCH_QUERY" =~ ^[A-Za-z][A-Za-z0-9_]*-[0-9]+$ ]]; then
      validate text "$SEARCH_QUERY" "search text"
    fi
    [[ -z "$SEARCH_PROJECT" ]] || validate project "$SEARCH_PROJECT" "--project" ;;
  recentactivity)
    validate int "$RECENT_DAYS" "--days"
    [[ -z "$RECENT_USER"    ]] || validate user "$RECENT_USER" "--user"
    [[ -z "$RECENT_PROJECT" ]] || validate project "$RECENT_PROJECT" "--project" ;;
  futureactivity)
    [[ -z "$FUTURE_USER"    ]] || validate user "$FUTURE_USER" "--user"
    [[ -z "$FUTURE_PROJECT" ]] || validate project "$FUTURE_PROJECT" "--project" ;;
  duesoon)
    validate label "$DUESOON_LABEL" "label"
    validate int "$DUESOON_DAYS" "--days"
    [[ -z "$DUESOON_PROJECT" ]] || validate project "$DUESOON_PROJECT" "--project" ;;
  scorecard)
    validate month "$SC_MONTH" "--month"
    [[ -n "$SC_PROJECT" ]] || { echo "ERROR: scorecard needs --project (or DEFAULT_PROJECT in the profile)" >&2; exit 1; }
    validate project "$SC_PROJECT" "--project" ;;
  sprintreview)
    validate int "$SR_SPRINT" "<SPRINT-ID>"
    [[ -n "$SR_PROJECT" ]] || { echo "ERROR: sprintreview needs --project (or DEFAULT_PROJECT in the profile)" >&2; exit 1; }
    validate project "$SR_PROJECT" "--project"
    [[ -z "$SR_SINCE" ]] || validate date "$SR_SINCE" "--since" ;;
esac

if [[ -n "${PAT:-}" ]]; then
  JIRA_PAT="$PAT"
else
  # Fallback: read silently (-s suppresses echo) so the token is never
  # printed, stored in a file, or left in shell history.
  read -rsp "Enter your Jira PAT: " JIRA_PAT
  echo
fi

# Clear PAT (the env-file copy) from memory once JIRA_PAT is set.
unset PAT


# 'mysprint' and 'field' are read-only reports with their own
# request/output shapes, so they are handled separately from the generic
# write-action flow below.
if [[ "$ACTION" == "mysprint" ]]; then
  JQL="assignee = currentUser() AND sprint in openSprints()"
  if [[ -n "$MYSPRINT_PROJECT" ]]; then
    JQL="project = ${MYSPRINT_PROJECT} AND ${JQL}"
  fi

  ENCODED_JQL=$(jq -rn --arg jql "$JQL" '$jql|@uri')

  RESPONSE=$(curl -s -w '\n%{http_code}' \
    -H "Authorization: Bearer ${JIRA_PAT}" \
    "${JIRA_BASE_URL}/rest/api/2/search?jql=${ENCODED_JQL}&fields=summary,status,issuetype,description${F_SPRINT:+,$F_SPRINT}")

  HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
  RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")
  unset JIRA_PAT

  if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
    echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
    echo "$RESPONSE_BODY" >&2
    exit 1
  fi

  COUNT=$(jq -r '.total' <<<"$RESPONSE_BODY")
  if [[ "$COUNT" == "0" ]]; then
    echo "No issues assigned to you in an open sprint${MYSPRINT_PROJECT:+ for project $MYSPRINT_PROJECT}."
    exit 0
  fi

  # The Sprint field (profile F_SPRINT) values come back as greenhopper Sprint
  # object toString()s, e.g. "...,id=123,...,name=Team Sprint 4,...,
  # state=ACTIVE,...]" - pull out id/name/state with a small regex rather
  # than parsing it as JSON.
  jq -r --arg base "$JIRA_BASE_URL" "${JQF[@]}" '
    .issues[] |
    "Key:         \(.key)\n" +
    "URL:         \($base)/browse/\(.key)\n" +
    "Type:        \(.fields.issuetype.name)\n" +
    "Status:      \(.fields.status.name)\n" +
    "Sprint:      \((.fields[$fSprint] // ["(none)"])[-1])\n" +
    "Summary:     \(.fields.summary)\n" +
    "Description: \((.fields.description // "(none)") | if length > 300 then .[0:300] + "..." else . end)\n" +
    "----------------------------------------"
  ' <<<"$RESPONSE_BODY" | sed -E -e 's/^Sprint:.*id=([0-9]+),.*name=([^,]+),.*state=([A-Z]+).*$/Sprint:      id=\1 name=\2 state=\3/' \
    -e 's/^Sprint:.*id=([0-9]+),.*state=([A-Z]+),.*name=([^,]+),.*$/Sprint:      id=\1 name=\3 state=\2/'
  exit 0
fi

if [[ "$ACTION" == "field" ]]; then
  RESPONSE=$(curl -s -w '\n%{http_code}' \
    -H "Authorization: Bearer ${JIRA_PAT}" \
    "${JIRA_BASE_URL}/rest/api/2/field")

  HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
  RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")
  unset JIRA_PAT

  if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
    echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
    echo "$RESPONSE_BODY" >&2
    exit 1
  fi

  MATCHES=$(jq -r --arg term "$FIELD_SEARCH" \
    '.[] | select(.name | test($term; "i")) | "\(.id)\t\(.name)"' <<<"$RESPONSE_BODY")

  if [[ -z "$MATCHES" ]]; then
    echo "No fields found matching '${FIELD_SEARCH}'."
    exit 0
  fi

  echo "$MATCHES" | sort -t$'\t' -k2
  exit 0
fi

# Prints a JSON map {"EPIC-KEY": "Epic Name"} for the Epic Links in the given
# issues array. Needs F_EPIC_LINK (and optionally F_EPIC_NAME); otherwise {}.
fetch_epic_names() {
  local map='{}' k name
  [[ -n "${F_EPIC_LINK:-}" ]] || { echo "$map"; return 0; }
  for k in $(jq -r --arg f "$F_EPIC_LINK" '[.[].fields[$f] | select(. != null)] | unique | .[]' <<<"$1"); do
    [[ "$k" =~ ^[A-Za-z][A-Za-z0-9_]*-[0-9]+$ ]] || continue
    name=$(curl -s -H "Authorization: Bearer $JIRA_PAT" \
      "${JIRA_BASE_URL}/rest/api/2/issue/${k}?fields=summary${F_EPIC_NAME:+,$F_EPIC_NAME}" \
      | jq -r --arg f "${F_EPIC_NAME:-}" '.fields[$f] // .fields.summary // "?"' 2>/dev/null)
    map=$(jq -c --arg k "$k" --arg n "${name:-?}" '. + {($k): $n}' <<<"$map")
  done
  echo "$map"
}

if [[ "$ACTION" == "search" ]]; then
  # A bare issue key (e.g. PROJ-123) is fetched directly; anything else is
  # treated as free text for a JQL full-text search.
  if [[ "$SEARCH_QUERY" =~ ^[A-Za-z][A-Za-z0-9_]*-[0-9]+$ ]]; then
    RESPONSE=$(curl -s -w '\n%{http_code}' \
      -H "Authorization: Bearer $JIRA_PAT" \
      "${JIRA_BASE_URL}/rest/api/2/issue/${SEARCH_QUERY}?fields=${DETAIL_FIELDS}")

    HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
    RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")

    if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
      echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
      echo "$RESPONSE_BODY" >&2
      exit 1
    fi

    ISSUES_JSON=$(jq -c '[.]' <<<"$RESPONSE_BODY")
  else
    JQL="text ~ \"${SEARCH_QUERY}\""
    if [[ -n "$SEARCH_PROJECT" ]]; then
      JQL="project = ${SEARCH_PROJECT} AND ${JQL}"
    fi
    if [[ "$SEARCH_SPRINT_ONLY" -eq 1 ]]; then
      JQL="${JQL} AND sprint in openSprints()"
    fi

    ENCODED_JQL=$(jq -rn --arg jql "$JQL" '$jql|@uri')

    RESPONSE=$(curl -s -w '\n%{http_code}' \
      -H "Authorization: Bearer $JIRA_PAT" \
      "${JIRA_BASE_URL}/rest/api/2/search?jql=${ENCODED_JQL}&fields=${DETAIL_FIELDS}&maxResults=50")

    HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
    RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")

    if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
      echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
      echo "$RESPONSE_BODY" >&2
      exit 1
    fi

    COUNT=$(jq -r '.total' <<<"$RESPONSE_BODY")
    if [[ "$COUNT" == "0" ]]; then
      echo "No issues found matching '${SEARCH_QUERY}'${SEARCH_PROJECT:+ in project $SEARCH_PROJECT}${SEARCH_SPRINT_ONLY:+ in an open sprint}."
      exit 0
    fi

    ISSUES_JSON=$(jq -c '.issues' <<<"$RESPONSE_BODY")
  fi

  EPICS_JSON=$(fetch_epic_names "$ISSUES_JSON")
  unset JIRA_PAT

  # The Sprint field (profile F_SPRINT) comes back as a greenhopper Sprint
  # object toString(), same as 'mysprint' - pull id/name/state out with a
  # regex rather than parsing it as JSON.
  jq -r --arg base "$JIRA_BASE_URL" --argjson epics "$EPICS_JSON" "${JQF[@]}" '
    def v: if . == null or . == [] or . == "" then "(none)"
      elif type == "array" then map(if type == "object" then (.value // .name) else tostring end) | join(", ")
      elif type == "object" then (.value // .name // tostring)
      else tostring end;
    def link: if .outwardIssue then "  \(.type.outward) \(.outwardIssue.key) [\(.outwardIssue.fields.status.name)] \(.outwardIssue.fields.summary)"
      else "  \(.type.inward) \(.inwardIssue.key) [\(.inwardIssue.fields.status.name)] \(.inwardIssue.fields.summary)" end;
    .[] | .fields as $f |
    "Key:           \(.key)\n" +
    "URL:           \($base)/browse/\(.key)\n" +
    "Type:          \($f.issuetype.name)\n" +
    "Feature Type:  \($f[$fFeature] | v)\n" +
    "Request Type:  \($f[$fRequest] | v)\n" +
    "Status:        \($f.status.name)\n" +
    "Resolution:    \($f.resolution.name // "Unresolved")\n" +
    "Story State:   \($f[$fState] | v)\n" +
    "Priority:      \($f.priority.name // "(none)")\n" +
    "Assignee:      \($f.assignee.displayName // "Unassigned")\n" +
    "Sprint:        \(($f[$fSprint] // ["(none)"])[-1])\n" +
    "Epic:          \(if $f[$fEpic] then "\($f[$fEpic]) - \($epics[$f[$fEpic]] // "?")" else "(none)" end)\n" +
    "Labels:        \($f.labels | v)\n" +
    "Components:    \($f.components | v)\n" +
    "Fix Version:   \($f.fixVersions | v)\n" +
    "Story Points:  \($f[$fPoints] | v)\n" +
    "Due Date:      \($f.duedate | v)\n" +
    "Target Start:  \($f[$fStart] | v)\n" +
    "Target End:    \($f[$fEnd] | v)\n" +
    "Summary:       \($f.summary)\n" +
    "Description:\n\($f.description // "(none)")\n" +
    "Acceptance Criteria:\n\($f[$fAccept] // "(none)")\n" +
    (if ($f[$fResDesc] | v) != "(none)" then "Resolution Description: \($f[$fResDesc])\n" else "" end) +
    "Links:\n" + (if ($f.issuelinks | length) > 0 then ($f.issuelinks | map(link) | join("\n")) else "  (none)" end) + "\n" +
    (if ($f.comment.comments | length) > 0 then
      "Comments:\n" + ($f.comment.comments | map("  [\(.author.displayName // .author.name)] \(.body)") | join("\n")) + "\n"
    else "" end) +
    "----------------------------------------"
  ' <<<"$ISSUES_JSON" | sed -E -e 's/^Sprint:.*id=([0-9]+),.*name=([^,]+),.*state=([A-Z]+).*$/Sprint:        id=\1 name=\2 state=\3/' \
    -e 's/^Sprint:.*id=([0-9]+),.*state=([A-Z]+),.*name=([^,]+),.*$/Sprint:        id=\1 name=\3 state=\2/'
  exit 0
fi

if [[ "$ACTION" == "refine" ]]; then
  RESPONSE=$(curl -s -w '\n%{http_code}' \
    -H "Authorization: Bearer $JIRA_PAT" \
    "${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}?fields=${DETAIL_FIELDS}${F_DEV_INFO:+,$F_DEV_INFO}")

  HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
  RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")

  if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
    unset JIRA_PAT
    echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
    echo "$RESPONSE_BODY" >&2
    exit 1
  fi

  ISSUES_JSON=$(jq -c '[.]' <<<"$RESPONSE_BODY")
  EPICS_JSON=$(fetch_epic_names "$ISSUES_JSON")
  unset JIRA_PAT

  jq -r --arg base "$JIRA_BASE_URL" --argjson epics "$EPICS_JSON" "${JQF[@]}" \
    --argjson pri "$(json_list "${REFINE_PRIORITIES:-}")" \
    --argjson fts "$(json_list "${REFINE_FEATURE_TYPES:-}")" \
    --argjson rts "$(json_list "${REFINE_REQUEST_TYPES:-}")" \
    --argjson evals "$(json_list "${REFINE_EVALUATIONS:-}")" \
    --argjson userstory "$([[ "${REFINE_USER_STORY:-}" == "yes" ]] && echo true || echo false)" \
    --arg draft "${REFINE_DRAFT_STATE:-Draft}" \
    --arg doc "${REFINE_DOC:-}" '
    def blank: . == null or . == [] or ((type == "string") and (gsub("\\s"; "") == ""));
    def val: if type == "object" then .value else . end;
    def cap: ascii_downcase | (.[0:1] | ascii_upcase) + .[1:];
    def rating($text; $re): [$text | scan("(?i)" + $re + "[^\\n]*?\\b(low|medium|high)\\b")]
      | if length > 0 then (.[0][0] | cap) else null end;
    def row: "  " + (("[" + .s + "]" + "          ")[0:10]) + ((.n + ":" + "                    ")[0:19]) + .x;

    .[0] as $i | $i.fields as $f |
    # Strip wiki markup so "{*}I want{*}: to" reads as "I want to".
    (($f.description // "") | gsub("[*{}_]"; "") | gsub(":"; " ") | gsub("[ \\t]+"; " ")) as $d |
    ($d | ascii_downcase) as $dl |
    ($f.status.statusCategory.key == "done" or $f.resolution != null) as $done |
    ([($f[$fDev] // "") | tostring | capture("pullrequest=.*?stateCount=(?<n>[0-9]+)") | .n] | .[0] // "?") as $prs |

    [
      {s: (if $f.summary | blank then "MISSING" else "OK" end), n: "Title", x: ($f.summary // "add a summary title")},

      ($f.priority.name as $p |
        if ($pri | length) == 0 then empty
        elif $p == null then {s: "MISSING", n: "Priority", x: "set one of \($pri | join("/"))"}
        elif ($pri | index($p)) then {s: "OK", n: "Priority", x: $p}
        else {s: "GAP", n: "Priority", x: "\($p) is not one of \($pri | join("/"))"} end),

      (if $userstory | not then empty else
       ([ (if ($dl | test("\\bas an?\\b")) then empty else "As a" end),
         (if ($dl | test("\\bi want to\\b")) then empty else "I want to" end),
         (if ($dl | test("\\bso that\\b")) then empty else "So that" end) ] as $m |
        {s: (if ($m | length) == 0 then "OK" elif ($m | length) == 3 then "MISSING" else "GAP" end),
         n: "User story",
         x: (if ($m | length) == 0 then "As a / I want to / So that present" else "missing: " + ($m | join(", ")) end)}) end),

      (if ($evals | length) == 0 then empty else
       ([$evals[] as $e | [$e, rating($d; "\\b" + ($e | ascii_downcase) + "\\b")]] as $r |
        [$r[] | select(.[1] == null) | .[0]] as $m |
        (($dl | index("so that")) as $st | ($dl | index($evals[0] | ascii_downcase)) as $cx | ($st != null and $cx != null and $cx < $st)) as $early |
        {s: (if ($m | length) == ($evals | length) then "MISSING" elif ($m | length) > 0 or $early then "GAP" else "OK" end),
         n: "Evaluation",
         x: (($r | map("\(.[0])=\(.[1] // "none")") | join(", "))
             + (if ($m | length) > 0 then " - needs Low/Medium/High for: " + ($m | join(", ")) else "" end)
             + (if $early then " - move after the user story" else "" end))}) end),

      (($f[$fAccept] // "") as $ac |
        if $fAccept == "" then empty
        elif ($ac | blank) then {s: "MISSING", n: "Acceptance crit.", x: "add GIVEN/WHEN/THEN (or checklist) criteria"}
        elif ($ac | test("(?i)\\bgiven\\b") and test("(?i)\\bwhen\\b") and test("(?i)\\bthen\\b")) then {s: "OK", n: "Acceptance crit.", x: "GIVEN/WHEN/THEN"}
        else {s: "OK", n: "Acceptance crit.", x: "checklist - use GIVEN/WHEN/THEN where possible"} end),

      (($f[$fFeature] | val) as $ft |
        if $fFeature == "" or ($fts | length) == 0 then empty
        elif $ft == null then {s: "MISSING", n: "Feature type", x: "set one of \($fts | join("/"))"}
        elif ($fts | index($ft)) then {s: "OK", n: "Feature type", x: $ft}
        else {s: "GAP", n: "Feature type", x: "\($ft) is not one of \($fts | join("/"))"} end),

      (($f[$fRequest] | val) as $rt |
        if $fRequest == "" or ($rts | length) == 0 then empty
        elif $rt == null then {s: "MISSING", n: "Request type", x: "set one of \($rts | join("/"))"}
        elif ($rts | index($rt)) then {s: "OK", n: "Request type", x: $rt}
        else {s: "GAP", n: "Request type", x: "\($rt) is not one of \($rts | join("/"))"} end)
    ] as $std |

    [
      (if $done and $prs == "0" then {s: "WARN", n: "Pull request", x: "issue is resolved but no pull request is linked"} else empty end),
      (if $fResDesc != "" and $done and ($f[$fResDesc] | blank | not) then {s: "WARN", n: "Resolution desc.", x: "\"\($f[$fResDesc])\" (Resolution: \($f.resolution.name // "none")) - confirm it supports closing"} else empty end),
      (if $fState != "" and $done and (($f[$fState] | val) == $draft) then {s: "WARN", n: "Story state", x: "\($draft) on a resolved issue"} else empty end),
      (if $fEpic != "" and $f[$fEpic] == null then {s: "WARN", n: "Epic", x: "no Epic Link"} else empty end),
      (if $fSprint != "" and ($f[$fSprint] | blank) then {s: "WARN", n: "Sprint", x: "not in a sprint"} else empty end),
      (if $f.assignee == null then {s: "WARN", n: "Assignee", x: "unassigned"} else empty end),
      (if $f.duedate == null then {s: "WARN", n: "Due date", x: "not set"} else empty end),
      (if $f.fixVersions | blank then {s: "WARN", n: "Fix version", x: "not set"} else empty end)
    ] as $con |

    ([$std[], $con[]] | map(.s)) as $all |
    "Refinement check: \($i.key) - \($f.summary)\n" +
    "\($base)/browse/\($i.key)\n" +
    "Status: \($f.status.name) | Resolution: \($f.resolution.name // "Unresolved") | Epic: \(if $f[$fEpic] then "\($f[$fEpic]) - \($epics[$f[$fEpic]] // "?")" else "(none)" end)\n\n" +
    "Standard\(if $doc != "" then " (" + $doc + ")" else "" end):\n" + ($std | map(row) | join("\n")) + "\n\n" +
    "Consistency:\n" + (if ($con | length) == 0 then "  (no issues found)" else ($con | map(row) | join("\n")) end) + "\n\n" +
    "Totals: \([$all[] | select(. == "OK")] | length) OK, \([$all[] | select(. == "GAP")] | length) GAP, \([$all[] | select(. == "MISSING")] | length) MISSING, \([$all[] | select(. == "WARN")] | length) WARN"
  ' <<<"$ISSUES_JSON"
  exit 0
fi

if [[ "$ACTION" == "recentactivity" ]]; then
  if [[ -n "$RECENT_USER" ]]; then
    # A specific username was requested; use it directly for both the JQL
    # and changelog-author filter (no need to resolve the PAT owner).
    MY_NAME="$RECENT_USER"
    JQL_USER="\"${RECENT_USER}\""
  else
    # Default to the PAT owner: identify them via /myself so status
    # changes made by other people on the same issue can be filtered out
    # below.
    ME_RESPONSE=$(curl -s -w '\n%{http_code}' \
      -H "Authorization: Bearer ${JIRA_PAT}" \
      "${JIRA_BASE_URL}/rest/api/2/myself")

    ME_HTTP_CODE=$(tail -n1 <<<"$ME_RESPONSE")
    ME_BODY=$(sed '$d' <<<"$ME_RESPONSE")

    if [[ ! "$ME_HTTP_CODE" =~ ^2 ]]; then
      unset JIRA_PAT
      echo "ERROR: Jira API returned HTTP $ME_HTTP_CODE (fetching current user)" >&2
      echo "$ME_BODY" >&2
      exit 1
    fi

    MY_NAME=$(jq -r '.name' <<<"$ME_BODY")
    JQL_USER="currentUser()"
  fi

  # Restrict to issues currently owned (assigned) by the same person who
  # made the status change - excludes stories worked/transitioned on
  # someone else's behalf.
  JQL="assignee = ${JQL_USER} AND status changed by ${JQL_USER} after -${RECENT_DAYS}d"
  if [[ -n "$RECENT_PROJECT" ]]; then
    JQL="project = ${RECENT_PROJECT} AND ${JQL}"
  fi

  ENCODED_JQL=$(jq -rn --arg jql "$JQL" '$jql|@uri')

  RESPONSE=$(curl -s -w '\n%{http_code}' \
    -H "Authorization: Bearer ${JIRA_PAT}" \
    "${JIRA_BASE_URL}/rest/api/2/search?jql=${ENCODED_JQL}&fields=summary,status,description&expand=changelog&maxResults=100")

  HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
  RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")
  unset JIRA_PAT

  if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
    echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
    echo "$RESPONSE_BODY" >&2
    exit 1
  fi

  COUNT=$(jq -r '.total' <<<"$RESPONSE_BODY")
  if [[ "$COUNT" == "0" ]]; then
    echo "No issues owned by and status-changed by ${RECENT_USER:-you} in the last ${RECENT_DAYS} day(s)${RECENT_PROJECT:+ for project $RECENT_PROJECT}."
    exit 0
  fi

  # For each issue, scan changelog histories for 'status' field changes
  # authored by the target user within the requested window, and keep
  # only the most recent one (an issue may have several matching hops).
  jq -r --arg base "$JIRA_BASE_URL" --arg me "$MY_NAME" --argjson days "$RECENT_DAYS" '
    (now - ($days * 86400)) as $cutoff |
    .issues[] |
    (.changelog.histories // []) as $histories |
    ([
      $histories[] |
      select((.author.name | ascii_downcase) == ($me | ascii_downcase)) |
      . as $h |
      ($h.created | sub("\\.[0-9]+"; "") | strptime("%Y-%m-%dT%H:%M:%S%z") | mktime) as $ts |
      select($ts >= $cutoff) |
      ($h.items[] | select(.field == "status")) as $item |
      {created: $h.created, ts: $ts, from: $item.fromString, to: $item.toString}
    ] | sort_by(.ts) | last) as $lastChange |
    select($lastChange != null) |
    "Key:         \(.key)\n" +
    "URL:         \($base)/browse/\(.key)\n" +
    "Status:      \(.fields.status.name)\n" +
    "Changed:     \($lastChange.from) -> \($lastChange.to) on \($lastChange.created[0:10])\n" +
    "Summary:     \(.fields.summary)\n" +
    "Description:\n\(.fields.description // "(none)")\n" +
    "----------------------------------------"
  ' <<<"$RESPONSE_BODY"
  exit 0
fi

if [[ "$ACTION" == "futureactivity" ]]; then
  # Same ownership criteria as 'recentactivity' (assignee = the target
  # user), but looking forward: any issue in an open sprint that user
  # owns and hasn't yet finished, rather than issues already changed in
  # the past N days.
  if [[ -n "$FUTURE_USER" ]]; then
    JQL_ASSIGNEE="\"${FUTURE_USER}\""
  else
    JQL_ASSIGNEE="currentUser()"
  fi

  JQL="assignee = ${JQL_ASSIGNEE} AND sprint in openSprints() AND statusCategory != Done"
  if [[ -n "$FUTURE_PROJECT" ]]; then
    JQL="project = ${FUTURE_PROJECT} AND ${JQL}"
  fi

  ENCODED_JQL=$(jq -rn --arg jql "$JQL" '$jql|@uri')

  RESPONSE=$(curl -s -w '\n%{http_code}' \
    -H "Authorization: Bearer ${JIRA_PAT}" \
    "${JIRA_BASE_URL}/rest/api/2/search?jql=${ENCODED_JQL}&fields=summary,status,issuetype,description${F_SPRINT:+,$F_SPRINT}&maxResults=100")

  HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
  RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")
  unset JIRA_PAT

  if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
    echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
    echo "$RESPONSE_BODY" >&2
    exit 1
  fi

  COUNT=$(jq -r '.total' <<<"$RESPONSE_BODY")
  if [[ "$COUNT" == "0" ]]; then
    echo "No unfinished issues owned by ${FUTURE_USER:-you} in an open sprint${FUTURE_PROJECT:+ for project $FUTURE_PROJECT}."
    exit 0
  fi

  # The Sprint field (profile F_SPRINT) values come back as greenhopper Sprint
  # object toString()s, same as 'mysprint' - pull out id/name/state with
  # a small regex rather than parsing it as JSON.
  jq -r --arg base "$JIRA_BASE_URL" "${JQF[@]}" '
    .issues[] |
    "Key:         \(.key)\n" +
    "URL:         \($base)/browse/\(.key)\n" +
    "Type:        \(.fields.issuetype.name)\n" +
    "Status:      \(.fields.status.name)\n" +
    "Sprint:      \((.fields[$fSprint] // ["(none)"])[-1])\n" +
    "Summary:     \(.fields.summary)\n" +
    "Description:\n\(.fields.description // "(none)")\n" +
    "----------------------------------------"
  ' <<<"$RESPONSE_BODY" | sed -E -e 's/^Sprint:.*id=([0-9]+),.*name=([^,]+),.*state=([A-Z]+).*$/Sprint:      id=\1 name=\2 state=\3/' \
    -e 's/^Sprint:.*id=([0-9]+),.*state=([A-Z]+),.*name=([^,]+),.*$/Sprint:      id=\1 name=\3 state=\2/'
  exit 0
fi

if [[ "$ACTION" == "duesoon" ]]; then
  # Anything with the given label whose due date falls between today and
  # N days out (default 30) - a simple forward-looking planning report,
  # independent of assignee/sprint.
  JQL="labels = ${DUESOON_LABEL} AND duedate >= 0d AND duedate <= ${DUESOON_DAYS}d"
  if [[ -n "$DUESOON_PROJECT" ]]; then
    JQL="project = ${DUESOON_PROJECT} AND ${JQL}"
  fi
  JQL="${JQL} ORDER BY duedate ASC"

  ENCODED_JQL=$(jq -rn --arg jql "$JQL" '$jql|@uri')

  RESPONSE=$(curl -s -w '\n%{http_code}' \
    -H "Authorization: Bearer ${JIRA_PAT}" \
    "${JIRA_BASE_URL}/rest/api/2/search?jql=${ENCODED_JQL}&fields=summary,status,issuetype,description,duedate,assignee,labels&maxResults=100")

  HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
  RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")
  unset JIRA_PAT

  if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
    echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
    echo "$RESPONSE_BODY" >&2
    exit 1
  fi

  COUNT=$(jq -r '.total' <<<"$RESPONSE_BODY")
  if [[ "$COUNT" == "0" ]]; then
    echo "No issues labeled '${DUESOON_LABEL}' due in the next ${DUESOON_DAYS} day(s)${DUESOON_PROJECT:+ for project $DUESOON_PROJECT}."
    exit 0
  fi

  jq -r --arg base "$JIRA_BASE_URL" '
    .issues[] |
    "Key:         \(.key)\n" +
    "URL:         \($base)/browse/\(.key)\n" +
    "Type:        \(.fields.issuetype.name)\n" +
    "Status:      \(.fields.status.name)\n" +
    "Due:         \(.fields.duedate // "(none)")\n" +
    "Assignee:    \(.fields.assignee.displayName // "Unassigned")\n" +
    "Summary:     \(.fields.summary)\n" +
    "Description:\n\(.fields.description // "(none)")\n" +
    "----------------------------------------"
  ' <<<"$RESPONSE_BODY"
  exit 0
fi

if [[ "$ACTION" == "removelabel" ]]; then
  # Two-step operation: fetch the issue's current labels, then PUT back
  # the list with the target label removed (all other labels preserved).
  GET_RESPONSE=$(curl -s -w '\n%{http_code}' \
    -H "Authorization: Bearer ${JIRA_PAT}" \
    "${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}?fields=labels")

  GET_HTTP_CODE=$(tail -n1 <<<"$GET_RESPONSE")
  GET_BODY=$(sed '$d' <<<"$GET_RESPONSE")

  if [[ ! "$GET_HTTP_CODE" =~ ^2 ]]; then
    unset JIRA_PAT
    echo "ERROR: Jira API returned HTTP $GET_HTTP_CODE (fetching $ISSUE_KEY)" >&2
    echo "$GET_BODY" >&2
    exit 1
  fi

  HAS_LABEL=$(jq -r --arg target "$REMOVE_LABEL" '(.fields.labels // []) | any(. == $target)' <<<"$GET_BODY")
  if [[ "$HAS_LABEL" != "true" ]]; then
    unset JIRA_PAT
    echo "Label '${REMOVE_LABEL}' is not present on ${ISSUE_KEY}; nothing to do."
    exit 0
  fi

  NEW_LABELS_JSON=$(jq -c --arg target "$REMOVE_LABEL" '(.fields.labels // []) | map(select(. != $target))' <<<"$GET_BODY")
  BODY_JSON=$(jq -n --argjson labels "$NEW_LABELS_JSON" '{fields: {labels: $labels}}')

  RESPONSE=$(curl -s -w '\n%{http_code}' \
    -X PUT \
    -H "Authorization: Bearer ${JIRA_PAT}" \
    -H "Content-Type: application/json" \
    -d "$BODY_JSON" \
    "${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}")

  HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
  RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")
  unset JIRA_PAT

  if [[ "$HTTP_CODE" =~ ^2 ]]; then
    echo "Removed label '${REMOVE_LABEL}' from ${ISSUE_KEY} successfully (HTTP $HTTP_CODE)."
    exit 0
  else
    echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
    echo "$RESPONSE_BODY" >&2
    exit 1
  fi
fi

if [[ "$ACTION" == "scorecard" ]]; then
  validate text "$IT_STORY" "IT_STORY"; validate text "$IT_BUG" "IT_BUG"
  SC_DONE_JQL="$(jql_list "$ST_DONE_LIST")"
  M_START="${SC_MONTH}-01"
  M_END=$(date -d "${M_START} +1 month" +%Y-%m-%d)
  P="$SC_PROJECT"
  SC_TMP=$(mktemp -d)
  trap 'rm -rf "$SC_TMP"' EXIT
  SC_QUERIES=()

  sc_count() {
    local enc body
    enc=$(jq -rn --arg j "$1" '$j|@uri')
    body=$(curl -s -f -H "Authorization: Bearer ${JIRA_PAT}" \
      "${JIRA_BASE_URL}/rest/api/2/search?jql=${enc}&maxResults=0") \
      || { echo "ERROR: Jira search failed for JQL: $1" >&2; return 1; }
    jq -r '.total' <<<"$body"
  }

  # Writes issues as NDJSON to a file; large JSON must not go through argv on Windows.
  sc_fetch() {
    local enc start=0 total=1 got
    enc=$(jq -rn --arg j "$1" '$j|@uri')
    : > "$4"
    while (( start < total )); do
      curl -s -f -H "Authorization: Bearer ${JIRA_PAT}" \
        "${JIRA_BASE_URL}/rest/api/2/search?jql=${enc}&fields=$2&maxResults=100&startAt=${start}${3:+&expand=$3}" \
        > "$4.page" || { echo "ERROR: Jira search failed for JQL: $1" >&2; return 1; }
      total=$(jq -r '.total' "$4.page")
      got=$(jq -r '.issues | length' "$4.page")
      jq -c '.issues[]' "$4.page" >> "$4"
      (( got == 0 )) && break
      start=$((start + got))
    done
  }

  # Lead / cycle time
  LC_JQL="project = ${P} AND issuetype in (\"${IT_STORY}\", \"${IT_BUG}\") AND statusCategory = Done AND ((resolved >= \"${M_START}\" AND resolved < \"${M_END}\") OR status changed to (${SC_DONE_JQL}) during (\"${M_START}\", \"${M_END}\"))"
  sc_fetch "$LC_JQL" "issuetype,created,resolutiondate" changelog "$SC_TMP/lc.ndjson" || exit 1
  SC_QUERIES+=("Lead/Cycle candidates|$LC_JQL")
  LC=$(jq -s --arg m "$SC_MONTH" --arg story "$IT_STORY" --arg bug "$IT_BUG" --argjson done "$(json_list "$ST_DONE_LIST")" --argjson active "$(json_list "$ST_ACTIVE_LIST")" '
    def ts: (.[0:19] + "Z" | fromdateiso8601) as $t
      | .[-5:] as $o
      | (($o[1:3] | tonumber) * 3600 + ($o[3:5] | tonumber) * 60) as $off
      | if $o[0:1] == "-" then $t + $off else $t - $off end;
    def avg: if length == 0 then null else (add / length * 10 | round / 10) end;
    [ .[]
      | [ (.changelog.histories // [])[] | .created as $c | .items[]
          | select(.field == "status") | {c: $c, to: .toString} ] as $moves
      | ([ $moves[] | select(.to | IN($done[])) | .c ]
          + [ .fields.resolutiondate // empty ]
          | map({c: ., t: ts}) | min_by(.t)) as $end
      | select($end != null and $end.c[0:7] == $m)
      | ([ $moves[] | select(.to | IN($active[])) | .c | ts ] | min) as $start
      | { type: .fields.issuetype.name,
          lead: (($end.t - (.fields.created | ts)) / 86400),
          cycle: (if $start != null and $start <= $end.t then ($end.t - $start) / 86400 else null end) }
    ] as $rows
    | { story_lead:  ([ $rows[] | select(.type == $story) | .lead ] | avg),
        bug_lead:    ([ $rows[] | select(.type == $bug) | .lead ] | avg),
        all_lead:    ([ $rows[].lead ] | avg),
        story_cycle: ([ $rows[] | select(.type == $story and .cycle != null) | .cycle ] | avg),
        bug_cycle:   ([ $rows[] | select(.type == $bug and .cycle != null) | .cycle ] | avg),
        all_cycle:   ([ $rows[] | select(.cycle != null) | .cycle ] | avg),
        n_story:     ([ $rows[] | select(.type == $story) ] | length),
        n_bug:       ([ $rows[] | select(.type == $bug) ] | length),
        no_cycle:    ([ $rows[] | select(.cycle == null) ] | length) }
  ' "$SC_TMP/lc.ndjson")

  # Releases
  curl -s -f -H "Authorization: Bearer ${JIRA_PAT}" \
    "${JIRA_BASE_URL}/rest/api/2/project/${P}/versions" > "$SC_TMP/versions.json" \
    || { echo "ERROR: could not fetch versions for ${P}" >&2; exit 1; }
  REL=$(jq --arg m "$SC_MONTH" '
    def day: . + "T00:00:00Z" | fromdateiso8601;
    [ .[] | select(.released == true and .releaseDate != null) ] | sort_by(.releaseDate) as $all
    | [ range(0; $all | length) as $i | $all[$i] | select(.releaseDate[0:7] == $m)
        | { id, name,
            gap: (if $i > 0 then ((.releaseDate | day) - ($all[$i - 1].releaseDate | day)) / 86400 else null end) } ] as $in
    | { count: ($in | length),
        cadence: ([ $in[].gap | select(. != null) ] | if length == 0 then null else (add / length * 10 | round / 10) end),
        ids: ([ $in[].id ] | join(",")),
        names: ([ $in[].name ] | join(", ")) }
  ' "$SC_TMP/versions.json")
  REL_IDS=$(jq -r '.ids' <<<"$REL")
  [[ -z "$REL_IDS" ]] || validate idlist "$REL_IDS" "release ids"

  # Defect severity (by Priority)
  BUG_CREATED="project = ${P} AND issuetype = \"${IT_BUG}\" AND created >= \"${M_START}\" AND created < \"${M_END}\""
  declare -A SEV_PRI=([1]="$(jql_list "${SEV1_PRIORITIES:-Blocker,Critical}")" [2]="$(jql_list "${SEV2_PRIORITIES:-High}")" [3]="$(jql_list "${SEV3_PRIORITIES:-Medium}")" [4]="$(jql_list "${SEV4_PRIORITIES:-Low}")")
  declare -A SEV
  for s in 1 2 3 4; do
    q="${BUG_CREATED} AND priority in (${SEV_PRI[$s]})"
    SEV[$s]=$(sc_count "$q") || exit 1
    SC_QUERIES+=("Sev $s|$q")
  done
  BUG_TOTAL=$(sc_count "$BUG_CREATED") || exit 1
  SEV_UNMAPPED=$(( BUG_TOTAL - SEV[1] - SEV[2] - SEV[3] - SEV[4] ))

  # Red zone risks
  # Only when the profile defines the Risk issue type and its exposure fields.
  RED="N/A"
  if [[ -n "$IT_RISK" && ( -n "${F_RISK_RESIDUAL:-}" || -n "${F_RISK_INHERENT:-}" ) ]]; then
    validate text "$IT_RISK" "IT_RISK"
    RISK_JQL="project = ${P} AND issuetype = \"${IT_RISK}\" AND statusCategory != Done"
    sc_fetch "$RISK_JQL" "${F_RISK_RESIDUAL:-},${F_RISK_INHERENT:-}" "" "$SC_TMP/risk.ndjson" || exit 1
    SC_QUERIES+=("Open risks (filtered to High client-side)|$RISK_JQL")
    # Exposure fields can come back as a Java toString, e.g. "Exposure{id=84, name='High', ...}".
    RED=$(jq -s --arg res "${F_RISK_RESIDUAL:-}" --arg inh "${F_RISK_INHERENT:-}" '
      def exposure: if . == null then null elif type == "object" then .name
        else ([ tostring | capture("name=.(?<n>[A-Za-z ]+)") ][0].n) end;
      [ .[] | ((.fields[$res] | exposure) // (.fields[$inh] | exposure))
        | select(. != null and test("High$")) ] | length
    ' "$SC_TMP/risk.ndjson")
  fi

  # Throughput
  q="project = ${P} AND issuetype = \"${IT_STORY}\" AND created >= \"${M_START}\" AND created < \"${M_END}\""
  STORIES_ADDED=$(sc_count "$q") || exit 1
  SC_QUERIES+=("Stories added|$q")
  STORIES_REL=0
  BUGS_REL=0
  if [[ -n "$REL_IDS" ]]; then
    q="project = ${P} AND issuetype = \"${IT_STORY}\" AND statusCategory = Done AND fixVersion in (${REL_IDS})"
    STORIES_REL=$(sc_count "$q") || exit 1
    SC_QUERIES+=("Stories released|$q")
    q="project = ${P} AND issuetype = \"${IT_BUG}\" AND statusCategory = Done AND fixVersion in (${REL_IDS})"
    BUGS_REL=$(sc_count "$q") || exit 1
    SC_QUERIES+=("Defect fixes released|$q")
  fi
  unset JIRA_PAT

  na() { if [[ -z "$1" || "$1" == "null" ]]; then echo "N/A"; else echo "$1"; fi; }
  HEADERS=(
    "Story Lead Time (Average) (Days)"
    "Defect Lead Time (Average) (Days)"
    "Lead Time (Overall Average) (Days)"
    "Story Cycle Time (Average) (Days)"
    "Defect Cycle Time (Average) (Days)"
    "Cycle Time (Overall Average) (Days)"
    "Releases (Count)"
    "Release Cadence (Average) (Days)"
    "Failed Releases (Count)"
    "Sev 1 Prod/Non-Prod Defects (Count)"
    "Sev 2 Prod/Non-Prod Defects (Count)"
    "Sev 3 Prod/Non-Prod Defects (Count)"
    "Sev 4 Prod/Non-Prod Defects (Count)"
    "Red Zone Risks (# Open)"
    "Stories Added to Backlog (Count)"
    "Stories Released to Production (Count)"
    "Defect Fixes Released to Production (Count)"
  )
  VALUES=(
    "$(na "$(jq -r '.story_lead' <<<"$LC")")"
    "$(na "$(jq -r '.bug_lead' <<<"$LC")")"
    "$(na "$(jq -r '.all_lead' <<<"$LC")")"
    "$(na "$(jq -r '.story_cycle' <<<"$LC")")"
    "$(na "$(jq -r '.bug_cycle' <<<"$LC")")"
    "$(na "$(jq -r '.all_cycle' <<<"$LC")")"
    "$(jq -r '.count' <<<"$REL")"
    "$(na "$(jq -r '.cadence' <<<"$REL")")"
    "N/A"
    "${SEV[1]}" "${SEV[2]}" "${SEV[3]}" "${SEV[4]}"
    "$RED"
    "$STORIES_ADDED"
    "$STORIES_REL"
    "$BUGS_REL"
  )

  echo "${P} ${SC_TITLE:-Product Scorecard} - ${SC_MONTH}"
  echo "========================================================================"
  for i in "${!HEADERS[@]}"; do
    printf '  %-46s %s\n' "${HEADERS[$i]}" "${VALUES[$i]}"
  done
  echo
  echo "Notes:"
  echo "  Lead/cycle sample: $(jq -r '.n_story' <<<"$LC") stories, $(jq -r '.n_bug' <<<"$LC") defects first resolved/closed in ${SC_MONTH};"
  echo "    $(jq -r '.no_cycle' <<<"$LC") never entered an active status (excluded from cycle time)."
  echo "  Releases in month: $(na "$(jq -r '.names' <<<"$REL")")"
  echo "  Failed Releases: not tracked in Jira - enter manually."
  echo "  Sev = Bug priority mapped by the profile (SEV1..SEV4_PRIORITIES); ${SEV_UNMAPPED} bug(s) created in month had another priority."
  if [[ "$RED" == "N/A" ]]; then echo "  Red Zone: not configured in this profile (IT_RISK / F_RISK_RESIDUAL / F_RISK_INHERENT)."
  else echo "  Red Zone = open Risks with Residual (else Inherent) risk High, as of $(date +%Y-%m-%d)."; fi
  echo
  echo "JQL used:"
  for entry in "${SC_QUERIES[@]}"; do
    printf '  %s:\n    %s\n' "${entry%%|*}" "${entry#*|}"
  done

  if [[ -n "$SC_CSV" ]]; then
    if [[ ! -s "$SC_CSV" ]]; then
      jq -rn '$ARGS.positional | @csv' --args "Month" "${HEADERS[@]}" > "$SC_CSV"
    fi
    jq -rn '$ARGS.positional | @csv' --args "$SC_MONTH" "${VALUES[@]}" >> "$SC_CSV"
    echo
    echo "Appended ${SC_MONTH} row to ${SC_CSV}"
  fi
  exit 0
fi

if [[ "$ACTION" == "sprintreview" ]]; then
  need_cfg F_SPRINT "Sprint custom field id"
  SR_TMP=$(mktemp -d)
  trap 'rm -rf "$SR_TMP"' EXIT
  SR_JQL="project = ${SR_PROJECT} AND sprint = ${SR_SPRINT} AND statusCategory != Done AND issuetype not in subTaskIssueTypes()"
  SR_ENC=$(jq -rn --arg j "$SR_JQL" '$j|@uri')
  : > "$SR_TMP/issues.ndjson"
  start=0
  total=1
  while (( start < total )); do
    curl -s -f -H "Authorization: Bearer ${JIRA_PAT}" \
      "${JIRA_BASE_URL}/rest/api/2/search?jql=${SR_ENC}&fields=summary,status,issuetype,assignee,components,${F_SPRINT},issuelinks,comment,created&expand=changelog&maxResults=50&startAt=${start}" \
      > "$SR_TMP/page.json" || { echo "ERROR: Jira search failed for JQL: $SR_JQL" >&2; exit 1; }
    total=$(jq -r '.total' "$SR_TMP/page.json")
    got=$(jq -r '.issues | length' "$SR_TMP/page.json")
    jq -c '.issues[]' "$SR_TMP/page.json" >> "$SR_TMP/issues.ndjson"
    (( got == 0 )) && break
    start=$((start + got))
  done
  unset JIRA_PAT

  jq -s \
    --arg sid "$SR_SPRINT" \
    --arg since "$SR_SINCE" \
    --arg base "$JIRA_BASE_URL" \
    --arg re "${ROLLOVER_REGEX:-roll.?over|carr(y|ied).?over|next sprint|move[ds]? to|push(ed)? to}" \
    --arg fSprint "$F_SPRINT" \
    --arg laneTodo "${LANE_TODO_REGEX:-to.?do}" \
    --arg lanePlanned "${LANE_PLANNED_REGEX:-planned|not started|backlog|open}" \
    --arg laneActive "${LANE_ACTIVE_REGEX:-in work|in progress|peer review|in test|in review}" '
    def d: .[0:19] + "Z" | fromdateiso8601;
    def lane: ascii_downcase as $s |
      if $s | test($laneTodo) then "2 Sprint TO-DO"
      elif $s | test($lanePlanned) then "1 Planned / Not Started"
      elif $s | test($laneActive) then "3 In Progress"
      else "4 Other (not Done)" end;
    def snip: gsub("\\s+"; " ") | .[0:200];
    map(
      .fields as $f |
      ($f[$fSprint] // []) as $sp |
      (($sp | map(select(test("id=" + $sid + "[,\\]]"))) | .[0]) // "") as $cur |
      (if $since != "" then $since
       else ((try ($cur | capture("startDate=(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2})").d) catch null) // "") end) as $from |
      ($f.assignee.name // "") as $who |
      ($f.comment.comments // []) as $cs |
      (([.changelog.histories[]? | select(any(.items[]; .field == "status")) | .created] | last) // $f.created) as $statusAt |
      {
        key,
        url: ($base + "/browse/" + .key),
        type: $f.issuetype.name,
        status: $f.status.name,
        lane: ($f.status.name | lane),
        assignee: ($f.assignee.displayName // "(unassigned)"),
        assigneeName: $who,
        summary: $f.summary,
        daysInStatus: ((now - ($statusAt | d)) / 86400 | floor),
        otherSprints: [$sp[] | select(. != $cur) | (try capture("name=(?<n>[^,\\]]*)").n catch .)],
        components: [$f.components[]?.name],
        blockers: [$f.issuelinks[]?
          | select(.type.inward == "is blocked by" and .inwardIssue != null
                   and .inwardIssue.fields.status.statusCategory.key != "done")
          | .inwardIssue.key + " (" + .inwardIssue.fields.status.name + ")"],
        lastComment: ($cs | last | if . then {author: .author.displayName, date: .created[0:10], text: (.body | snip)} else null end),
        rollover: ([$cs[] | select($who != "" and .author.name == $who and .created[0:10] >= $from and (.body | test($re; "i")))]
          | last | if . then {date: .created[0:10], text: (.body | snip)} else null end),
        from: $from
      }
    ) | sort_by(.lane, .assignee, .key)
  ' "$SR_TMP/issues.ndjson" > "$SR_TMP/rows.json"

  echo "Sprint review - sprint ${SR_SPRINT} (${SR_PROJECT}) - $(date +%Y-%m-%d)"
  echo "JQL: ${SR_JQL}"
  jq -r '
    def list: if length > 0 then join(", ") else "none" end;
    group_by(.lane)[] |
    "\n=== " + (.[0].lane | .[2:]) + " (" + (length | tostring) + ") ===",
    (.[] |
      "\n" + .key + "  [" + .status + "]  " + .type + " - " + .summary,
      "  URL:            " + .url,
      "  Assignee:       " + .assignee,
      "  Days in status: " + (.daysInStatus | tostring),
      "  Other sprints:  " + (.otherSprints | list),
      "  Components:     " + (.components | list),
      "  Blocked by:     " + (.blockers | list),
      "  Last comment:   " + (if .lastComment then .lastComment.date + " " + .lastComment.author + ": " + .lastComment.text else "(none)" end),
      "  Rollover note:  " + (if .rollover then "YES " + .rollover.date + ": " + .rollover.text else "NO (assignee comment since " + (if .from == "" then "?" else .from end) + " not found)" end))
  ' "$SR_TMP/rows.json"

  echo
  echo "=== Summary ==="
  jq -r '
    "  Total not Done: " + (length | tostring),
    (group_by(.lane)[] | "  " + (.[0].lane | .[2:]) + ": " + (length | tostring)),
    "",
    "NEEDS COMMENT (not Done and no assignee rollover note):",
    ([.[] | select((.lane | startswith("4")) | not) | select(.rollover == null)]
      | if length == 0 then "  none" else .[] | "  " + .key + "  " + .assignee + " <" + .assigneeName + ">  [" + .status + "]" end)
  ' "$SR_TMP/rows.json"

  if [[ -n "$SR_CSV" ]]; then
    jq -r '
      ["Key","Lane","Status","Type","Summary","Assignee","AssigneeUser","DaysInStatus","OtherSprints","Components","BlockedBy","LastCommentDate","LastCommentAuthor","RolloverNote","RolloverDate","URL"],
      (.[] | [.key, (.lane | .[2:]), .status, .type, .summary, .assignee, .assigneeName, .daysInStatus,
              (.otherSprints | join("; ")), (.components | join("; ")), (.blockers | join("; ")),
              (.lastComment.date // ""), (.lastComment.author // ""),
              (if .rollover then "YES" else "NO" end), (.rollover.date // ""), .url])
      | @csv
    ' "$SR_TMP/rows.json" > "$SR_CSV"
    echo
    echo "Wrote ${SR_CSV}"
  fi

  exit 0
fi

if [[ "$ACTION" == "setcomponent" ]]; then
  # Sets the issue's components field to a single named component,
  # replacing any existing components (mirrors 'removelabel' style: a
  # GET to resolve the component name to an id, then a PUT to apply it).
  COMPONENTS_RESPONSE=$(curl -s -w '\n%{http_code}' \
    -H "Authorization: Bearer $JIRA_PAT" \
    "${JIRA_BASE_URL}/rest/api/2/project/${ISSUE_KEY%%-*}/components")

  COMPONENTS_HTTP_CODE=$(tail -n1 <<<"$COMPONENTS_RESPONSE")
  COMPONENTS_BODY=$(sed '$d' <<<"$COMPONENTS_RESPONSE")

  if [[ ! "$COMPONENTS_HTTP_CODE" =~ ^2 ]]; then
    unset JIRA_PAT
    echo "ERROR: Jira API returned HTTP $COMPONENTS_HTTP_CODE (fetching components)" >&2
    echo "$COMPONENTS_BODY" >&2
    exit 1
  fi

  COMPONENT_ID=$(jq -r --arg name "$SET_COMPONENT" '.[] | select(.name == $name) | .id' <<<"$COMPONENTS_BODY" | head -n1)
  if [[ -z "$COMPONENT_ID" ]]; then
    unset JIRA_PAT
    echo "ERROR: no component named '${SET_COMPONENT}' found in this project" >&2
    exit 1
  fi

  BODY_JSON=$(jq -n --arg id "$COMPONENT_ID" '{fields: {components: [{id: $id}]}}')

  RESPONSE=$(curl -s -w '\n%{http_code}' \
    -X PUT \
    -H "Authorization: Bearer $JIRA_PAT" \
    -H "Content-Type: application/json" \
    -d "$BODY_JSON" \
    "${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}")

  HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
  RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")
  unset JIRA_PAT

  if [[ "$HTTP_CODE" =~ ^2 ]]; then
    echo "Set component '${SET_COMPONENT}' on ${ISSUE_KEY} successfully (HTTP $HTTP_CODE)."
    exit 0
  else
    echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
    echo "$RESPONSE_BODY" >&2
    exit 1
  fi
fi

if [[ "$ACTION" == "dates" ]]; then
  for KEY in "${DATES_KEYS[@]}"; do
    RESPONSE=$(curl -s -w '\n%{http_code}' \
      -H "Authorization: Bearer $JIRA_PAT" \
      "${JIRA_BASE_URL}/rest/api/2/issue/${KEY}?fields=comment,status,resolutiondate")
    HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
    RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")

    echo "=== $KEY ==="
    if [[ "$HTTP_CODE" =~ ^2 ]]; then
      jq -r '.fields.status.name as $s | .fields.resolutiondate as $r |
        "Status: \($s)  Resolved: \($r)\n" +
        ((.fields.comment.comments // []) | map("  [\(.author.displayName)] \(.created)\n  \(.body[0:200])") | join("\n---\n"))' \
        <<<"$RESPONSE_BODY"
    else
      echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
      echo "$RESPONSE_BODY" >&2
    fi
    echo
  done
  unset JIRA_PAT
  exit 0
fi

case "$ACTION" in
  comment)
    BODY_JSON=$(jq -n --arg body "$TEXT" '{body: $body}')
    URL="${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}/comment"
    METHOD="POST"
    ;;
  description)
    BODY_JSON=$(jq -n --arg desc "$TEXT" '{fields: {description: $desc}}')
    URL="${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}"
    METHOD="PUT"
    ;;
  summary)
    BODY_JSON=$(jq -n --arg s "$TEXT" '{fields: {summary: $s}}')
    URL="${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}"
    METHOD="PUT"
    ;;
  transition)
    TRANSITIONS_JSON=$(curl -s -H "Authorization: Bearer ${JIRA_PAT}" \
      "${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}/transitions")

    TRANSITION_ID=$(jq -r --arg target "$TEXT" '
      .transitions[]
      | select((.name | ascii_downcase) == ($target | ascii_downcase)
               or (.to.name | ascii_downcase) == ($target | ascii_downcase))
      | .id' <<<"$TRANSITIONS_JSON" | head -n1)

    if [[ -z "$TRANSITION_ID" ]]; then
      echo "ERROR: no direct transition to '$TEXT' is available from the current status of $ISSUE_KEY." >&2
      echo "Available transitions from the current status:" >&2
      jq -r '.transitions[] | "  - \"" + .name + "\" -> " + .to.name' <<<"$TRANSITIONS_JSON" >&2
      unset JIRA_PAT
      exit 1
    fi

    BODY_JSON=$(jq -n --arg id "$TRANSITION_ID" '{transition: {id: $id}}')
    URL="${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}/transitions"
    METHOD="POST"
    ;;
  create)
    # Instance-specific field ids come from the profile; fail clearly if an
    # option needs one the profile does not define.
    [[ -z "$EPIC_LINK" ]] || need_cfg F_EPIC_LINK "Epic Link field id (for --epic)"
    [[ -z "$SPRINT_ID" ]] || need_cfg F_SPRINT "Sprint field id (for --sprint)"
    [[ -z "$EPIC_NAME" ]] || need_cfg F_EPIC_NAME "Epic Name field id (for --epicname)"
    EPIC_FIELD="${F_EPIC_LINK:-}"
    SPRINT_FIELD="${F_SPRINT:-}"
    EPIC_NAME_FIELD="${F_EPIC_NAME:-}"
    BODY_JSON=$(jq -n \
      --arg project "$PROJECT_KEY" \
      --arg issuetype "$ISSUETYPE" \
      --arg summary "$SUMMARY" \
      --arg description "$DESCRIPTION" \
      --arg assignee "$ASSIGNEE" \
      --arg epic "$EPIC_LINK" \
      --arg epic_field "$EPIC_FIELD" \
      --arg sprint "$SPRINT_ID" \
      --arg sprint_field "$SPRINT_FIELD" \
      --arg labels "$LABELS" \
      --arg component "$COMPONENT" \
      --arg epicname "$EPIC_NAME" \
      --arg epicname_field "$EPIC_NAME_FIELD" \
      '{fields: ({project: {key: $project}, issuetype: {name: $issuetype}, summary: $summary, description: $description}
        + (if $assignee != "" then {assignee: {name: $assignee}} else {} end)
        + (if $epic != "" then {($epic_field): $epic} else {} end)
        + (if $sprint != "" then {($sprint_field): ($sprint | tonumber)} else {} end)
        + (if $labels != "" then {labels: ($labels | split(",") | map(select(length > 0)))} else {} end)
        + (if $component != "" then {components: [{name: $component}]} else {} end)
        + (if $epicname != "" then {($epicname_field): $epicname} else {} end))}')
    URL="${JIRA_BASE_URL}/rest/api/2/issue"
    METHOD="POST"
    ;;
  assign)
    BODY_JSON=$(jq -n --arg name "$ASSIGNEE" '{name: $name}')
    URL="${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}/assignee"
    METHOD="PUT"
    ;;
  link)
    BODY_JSON=$(jq -n \
      --arg type "$LINK_TYPE" \
      --arg inward "$ISSUE_KEY" \
      --arg outward "$TARGET_KEY" \
      '{type: {name: $type}, inwardIssue: {key: $inward}, outwardIssue: {key: $outward}}')
    URL="${JIRA_BASE_URL}/rest/api/2/issueLink"
    METHOD="POST"
    ;;
  setparent)
    need_cfg F_PARENT_LINK "Parent Link field id (Advanced Roadmaps)"
    PARENT_FIELD="$F_PARENT_LINK"
    BODY_JSON=$(jq -n --arg parent "$PARENT_KEY" --arg field "$PARENT_FIELD" '{fields: {($field): $parent}}')
    URL="${JIRA_BASE_URL}/rest/api/2/issue/${ISSUE_KEY}"
    METHOD="PUT"
    ;;
esac

RESPONSE=$(curl -s -w '\n%{http_code}' \
  -X "$METHOD" \
  -H "Authorization: Bearer ${JIRA_PAT}" \
  -H "Content-Type: application/json" \
  -d "$BODY_JSON" \
  "$URL")

HTTP_CODE=$(tail -n1 <<<"$RESPONSE")
RESPONSE_BODY=$(sed '$d' <<<"$RESPONSE")

# Clear the token from memory as soon as we're done with it.
unset JIRA_PAT

if [[ "$HTTP_CODE" =~ ^2 ]]; then
  case "$ACTION" in
    create)
      NEW_KEY=$(jq -r '.key // empty' <<<"$RESPONSE_BODY")
      if [[ -n "$ASSIGNEE" ]]; then
        echo "Issue created successfully: ${NEW_KEY}, assigned to ${ASSIGNEE} (HTTP $HTTP_CODE)"
      else
        echo "Issue created successfully: ${NEW_KEY} (HTTP $HTTP_CODE)"
      fi
      ;;
    transition)
      echo "Transitioned $ISSUE_KEY to '$TEXT' successfully (HTTP $HTTP_CODE)."
      ;;
    assign)
      echo "Assigned $ISSUE_KEY to '$ASSIGNEE' successfully (HTTP $HTTP_CODE)."
      ;;
    link)
      echo "Linked $ISSUE_KEY to $TARGET_KEY with type '$LINK_TYPE' successfully (HTTP $HTTP_CODE)."
      ;;
    setparent)
      echo "Set Parent Link on $ISSUE_KEY to $PARENT_KEY successfully (HTTP $HTTP_CODE)."
      ;;
    *)
      echo "${ACTION^} updated successfully on $ISSUE_KEY (HTTP $HTTP_CODE)."
      ;;
  esac
else
  echo "ERROR: Jira API returned HTTP $HTTP_CODE" >&2
  echo "$RESPONSE_BODY" >&2
  exit 1
fi
