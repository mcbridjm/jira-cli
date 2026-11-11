# UME profile - project UME on IBM Jira (https://jsw.ibm.com).
#
# Use:  ./jira-cli.sh -p UME <action> ...
#
# Format: KEY=VALUE, one per line. Parsed as data (never executed).
#
# Field ids below are the IBM-side values
# Confirm each one with:  ./jira-cli.sh -p UME field <name>
# Keys left out are not configured for UME; the actions that need them print
# a clear "set X in the profile" error, and output fields that depend on
# them are simply omitted.

# --- Instance ---------------------------------------------------------------
JIRA_BASE_URL=https://jsw.ibm.com
DEFAULT_PROJECT=UME

# --- Custom field ids -------------------------------------------------------
F_EPIC_LINK=customfield_10100
F_SPRINT=customfield_10104
F_EPIC_NAME=customfield_10102
F_PARENT_LINK=customfield_11601
F_ACCEPTANCE=customfield_10200
F_FEATURE_TYPE=customfield_32301
F_REQUEST_TYPE=customfield_18400
F_STORY_POINTS=customfield_10106
F_TARGET_START=customfield_11602
F_TARGET_END=customfield_11603
# Not known for jsw.ibm.com - add if/when discovered with the 'field' action:
#F_STORY_STATE=
#F_RESOLUTION_DESC=
#F_DEV_INFO=
#F_RISK_RESIDUAL=
#F_RISK_INHERENT=

# --- Statuses and issue types (scorecard / sprintreview) -------------------
# Verify against the UME workflow (transition shows reachable statuses).
ST_DONE=Resolved,Closed,Done
ST_ACTIVE=In Progress,In Review
IT_STORY=Story
IT_BUG=Bug
# IT_RISK is intentionally unset: no Risk issue type / exposure fields are
# configured, so the scorecard reports Red Zone Risks as N/A.

# Defect severity by Bug priority (scorecard)
SEV1_PRIORITIES=Blocker,Critical
SEV2_PRIORITIES=High
SEV3_PRIORITIES=Medium
SEV4_PRIORITIES=Low
SC_TITLE=Scorecard

# --- sprintreview swimlanes and rollover detection --------------------------
LANE_TODO_REGEX=to.?do
LANE_PLANNED_REGEX=planned|not started|backlog|open
LANE_ACTIVE_REGEX=in progress|in review|in test
ROLLOVER_REGEX=roll.?over|carr(y|ied).?over|next sprint|move[ds]? to|push(ed)? to

# --- refine standard --------------------------------------------------------
# Generic agile story check (As a / I want to / So that, rated evaluations,
# acceptance criteria). Feature/Request type value lists are left empty, so
# those two checks are skipped for UME.
REFINE_PRIORITIES=Blocker,Critical,High,Medium,Low
REFINE_USER_STORY=yes
REFINE_EVALUATIONS=Complexity,Volume,Risk
