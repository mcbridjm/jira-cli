#!/usr/bin/env bash
set -a; source .env; set +a
JQL='project = EAWM AND issuetype in (story) AND status not in ("Ready for Review", Done, Closed, Resolved, Released, "ready for testing", Reopen) AND "Story Points" is EMPTY AND (labels not in (notready, groomed, discussion, MAX_SITEINQ, New_Site_Template, MAS_backlog, ccb_denied, 508) OR labels is EMPTY) and created <= -24h ORDER BY status DESC, key ASC, priority ASC'
ENC=$(jq -rn --arg jql "$JQL" '$jql|@uri')
curl -s -H "Authorization: Bearer $PAT" \
  "https://jira.devops.va.gov/rest/api/2/search?jql=${ENC}&maxResults=200&fields=summary,status,priority,assignee,labels" \
  | jq -r '"Total: \(.total)", (.issues[] | [.key, .fields.status.name, (.fields.priority.name // "-"), (.fields.assignee.displayName // "Unassigned"), ((.fields.labels // []) | join(",")), .fields.summary] | join(" | "))'
