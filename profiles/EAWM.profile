# EAWM profile - VA configuration.
#
# Instance: VA Jira (jira.devops.va.gov).
# ./jira-cli.sh -p EAWM <action> ...
#
# Format: KEY=VALUE, one per line. Parsed as data (never executed).
# The PAT does NOT go here - it lives in .env (git-ignored).
#
# Field ids below are the VA-side values
# Confirm any id on the live instance with:  ./jira-cli.sh -p EAWM field <name>

# --- Instance ---------------------------------------------------------------
JIRA_BASE_URL=https://jira.devops.va.gov
DEFAULT_PROJECT=EAWM

# --- Custom field ids -------------------------------------------------------
F_EPIC_LINK=customfield_10001
F_SPRINT=customfield_10000
F_EPIC_NAME=customfield_10003
F_PARENT_LINK=customfield_11703
F_ACCEPTANCE=customfield_10500
F_FEATURE_TYPE=customfield_23300
F_REQUEST_TYPE=customfield_16455
F_STORY_POINTS=customfield_10100
F_TARGET_START=customfield_11704
F_TARGET_END=customfield_11705
F_STORY_STATE=customfield_11700
F_RESOLUTION_DESC=customfield_13214
F_DEV_INFO=customfield_10006
F_RISK_RESIDUAL=customfield_16486
F_RISK_INHERENT=customfield_16485

# --- Statuses and issue types (scorecard / sprintreview) -------------------
ST_DONE=Resolved,Closed
ST_ACTIVE=In Work,In Progress,Peer Review,In Test
IT_STORY=Story
IT_BUG=Bug
IT_RISK=Risk

# Defect severity by Bug priority (scorecard)
SEV1_PRIORITIES=Blocker,Critical
SEV2_PRIORITIES=High
SEV3_PRIORITIES=Medium
SEV4_PRIORITIES=Low
SC_TITLE=Product Scorecard

# --- sprintreview swimlanes and rollover detection --------------------------
LANE_TODO_REGEX=to.?do
LANE_PLANNED_REGEX=planned|not started|backlog|open
LANE_ACTIVE_REGEX=in work|in progress|peer review|in test|in review
ROLLOVER_REGEX=roll.?over|carr(y|ied).?over|next sprint|FY27Q1|SP-?1\b|move[ds]? to|push(ed)? to

# --- refine standard --------------------------------------------------------
REFINE_DOC=.github/prompts/refine-eawm.prompt.md
REFINE_PRIORITIES=Blocker,Critical,High,Medium,Low
REFINE_FEATURE_TYPES=Feature,Enabler,Spike,None
REFINE_REQUEST_TYPES=Development,Enhancement,Modernization,Research,Sustainment,Technical Debt,Other
REFINE_USER_STORY=yes
REFINE_EVALUATIONS=Complexity,Volume,Risk
REFINE_DRAFT_STATE=Draft
