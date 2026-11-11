---
description: "Prepare the EAWM daily stand-up: sprint day, lane counts, and a per-person table to start the call with and add notes to."
argument-hint: "Optional: sprint name/id or date override"
---
# EAWM daily stand-up report

Read-only. Produce the OneNote stand-up page filled with today's data. Make no Jira edits.

## Data (one-off bash script sourcing `.env`, delete after; see repo notes)
- JQL: `project = EAWM AND sprint in openSprints()`; fields: summary, status, assignee, issuetype, priority, issuelinks, comment, duedate; `expand=changelog`.
- "Yesterday" = last working day (Monday -> Friday). "Today" = issues In Work / Peer Review / In Test / To Do, plus anything moved today.

## Header
- **Days Left in Sprint:** `Day N out of 10` (10 working days; day 1 = the day AFTER sprint planning; the sprint ends after sprint review/demos/retro). Also state days remaining and end date.
- Lane counts for the open sprint: Planned / Not Started = Not Started; TO-DO = Reopen + To Do; In Progress = In Work + In Progress; Requires Peer Review = Peer Review; Ready for testing = In Test; Ready for Sprint Review = Resolved + Closed. List unmapped statuses (e.g. Test Plan `New`) and unassigned Not Started issues separately.
- Include the sprint name/number (e.g. SP2) and the reminder: "Demonstrations and Retrospective on last day of Sprint".

## Table: Name | Last Meeting | Yesterday | Today | Impediments | Priority?
Roster (keep order; `*` = leads): *Adam Schaefer, *Bill (William) Lawrence, *Penny Swigart, *John Coleman, *Justin Nichols, Beverly (Bev) Baccala, Bob (Robert) Januzik, Ivan Zheng, Kayla Paterini, Kyra Hull, Macklin McBride, Matt Fernicola, Mercy Weru, Rick (Richard) Elder, Lavonnia Newman. Then OIT/SPT: Angela Blackshaw, Carol Hickman, JD Cox, Todd Corey (blank unless data exists).
- **Last Meeting:** only meetings the person references (comments in last day; transcript when provided). Otherwise blank.
- **Yesterday:** status transitions and comments from the last working day, with issue keys.
- **Today:** their open sprint issues by status, plus items moved today. Prefix keys with the sprint number.
- **Impediments:** open "is blocked by" links (blocker key + status), overdue due dates, unassigned/unrefined items affecting them.
- **Priority?:** their open (not Closed) stories in the current sprint with priority High, Critical or Blocker.
- Say "No recorded activity" (not "no work") when Jira shows nothing.

## Notes section
Leave an empty `Notes:` block for live call notes. After the table, list unassigned Not Started issues and anything overdue.

## After the call
When the user pastes the transcript/notes, update the table (Last Meeting, Yesterday, Today, Impediments) and propose Jira updates (status, comments, blockers, due dates). Make no Jira edits until the user approves.
