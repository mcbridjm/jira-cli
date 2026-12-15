---
name: tista-status-report
description: "Draft the monthly EAWM status report Lavonnia Newman submits to Tista, built from EAWM Jira."
disable-model-invocation: true
argument-hint: "Reporting month, e.g. 2026-12 (default: the most recent full calendar month)"
---
# TISTA status report

Read-only. Draft the report from EAWM Jira and make no Jira edits. Mark anything Jira cannot confirm as **[CONFIRM]**.

## Required sections (contract wording, keep this order)
1. Summary of the work performed during the reporting period.
2. Summary of progress achieved in the completion of work in relation to the planned schedule.
3. Brief discussion of any potential problems, their anticipated impact on performance, and recommended problem solutions, including planned or corrective action to be taken.
4. Statement of work planned activities to be performed during the next reporting period.

## Period
- Federal fiscal year: Q1 = Oct 1 to Dec 31, Q2 = Jan 1 to Mar 31, Q3 = Apr 1 to Jun 30, Q4 = Jul 1 to Sep 30 (FY27Q1 starts 2026-10-01).
- State the "data as of" date and the sprint (e.g. Sprint 5 of 6). If the period is not over, say what is forecast.

## Data (Jira MCP; the `.env` file is excluded by policy, never read it)
- Resolved in period: `project = EAWM AND resolved >= <start> AND resolved <= <end>`; fields `summary,parent,issuetype,resolutiondate`. Page 50 at a time (the parent field is verbose; large results are saved to a file that PowerShell `ConvertFrom-Json` can parse).
- Period epics: `project = EAWM AND issuetype = Epic AND summary ~ "FY27Q1"` with `status,duedate`. Report on these epics as the unit of planned work.
- Open work: `statusCategory != Done AND (sprint in openSprints() OR duedate <= <end>)`.
- Problems: overdue (`duedate < today`), `status = Blocked`, `issuetype in (Risk, Impediment)`, open "is blocked by" links.
- Next period: epics with summary `FY<next>` plus unfinished items due after the period end.

## Section guidance
1. **Work performed:** group by theme, not by issue: Release and Configuration Management; LSS L3 User App; SMI/MBU on Python; Operations and Sustainment (account re-use, dormant accounts, helpdesk, incidents, FMS/iFAMS, 508); Training, Communications and Transition. Roll up repetitive items (account re-use INCs, sprint placeholders, monthly stories) into counts. Name closed epics and notable deliverables. Give the total resolved and epic counts (closed / in work / not started).
2. **Progress vs schedule:** table Area | Status (On schedule / At risk / Complete) | Notes, based on epic status and due dates. Include sprint position and open item count.
3. **Problems:** table Problem | Impact | Recommended action. Pull from overdue items, not-started work close to its due date, Risk issues, access/dependency requests. Do not invent causes; use **[CONFIRM]**.
4. **Next period:** list next-quarter epics already in Jira plus carry-over from this period, flagging carry-over as subject to rebaseline.

## Style
- Written for the customer (Tista and VA): professional, no internal chatter, no individuals named for problems or blame.
- Always reference an issue as a link plus the full summary: `[EAWM-9172 Full summary](https://jira.devops.va.gov/browse/EAWM-9172)`. Fetch summaries untruncated.
- Do not list individual user account names from account re-use incidents; use counts.

## Output
The report is a Word file generated from [template.docx](template.docx) (the user's formatted version: Heading 1 title, Heading 2 header lines, Heading 3 sections, Heading 4 sub-headings, bullet list, grid tables with grey header row). Only the body is regenerated; styles and page setup come from the template. Do not edit `template.docx` except when the user supplies a new format.

1. Write `tista-status-report-<period>.json` in the eawm-jira repo root (`eawm/` inside jira-copilot; overwrite if present). Schema (see `tista-status-report-FY27Q1.json` for a full example):
   - `title`, `header` (array of lines), `notice` (draft banner, plain text)
   - `work`: `intro`, `groups[]` of `{heading, bullets[]}`
   - `progress` and `problems`: `columns[]`, `widths[]` (twips, total 9360), `rows[][]`, `notes[]`
   - `next`: `intro`, `bullets[]`, `notes[]`
   - A bullet is a string or `{text, sub[]}` for a nested bullet. Optional `titles` overrides the section headings.
   - Inline text supports `[text](url)` hyperlinks and `**bold**` only. Keep **[CONFIRM]** as plain bracketed text.
2. Build the document: `.github\skills\tista-status-report\build-report.ps1 -Content tista-status-report-<period>.json -Output tista-status-report-<period>-DRAFT.docx` (PowerShell only, no Word or Python needed).
3. Verify it opens (script reports the hyperlink count; optionally open via Word COM read-only and check table and hyperlink counts).

Tell the user where the `.docx` is, and list open **[CONFIRM]** items and assumptions in chat.

## Open questions to refine with the user
- Cadence is monthly, covering the whole EAWM team, due on about the 5th of the following month (e.g. 2027-01-05 for December). Lavonnia Newman reviews content and formatting. The period is a calendar month; show the fiscal quarter and month in the header. Next period = the following month.
- Is there a Tista template or deliverable ID to match?
- Scope: whole EAWM team or only Tista-owned work?
- Should the report include hours/EVM or only narrative?
- Who reviews and approves before submission, and what is the monthly due date?
