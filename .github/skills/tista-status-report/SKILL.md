---
name: tista-status-report
description: "Draft a monthly Tista status report from Jira, using a project profile for sections, queries and themes."
disable-model-invocation: true
argument-hint: "Reporting month, e.g. 2026-12 (default: the most recent full calendar month)"
---
# TISTA status report

Read-only. Draft the report from Jira and make no Jira edits. Mark anything Jira cannot confirm as **[CONFIRM]**.

## Project profile (required)
All project-specific content comes from a profile file named `tista-status-report.profile.md` in the project repo root. For EAWM that is `eawm/tista-status-report.profile.md`; if the user names another project, use that project's profile. Read it first. If it is missing, stop and tell the user. The profile supplies: Jira project and base URL, cadence, output location, required section wording and order, fiscal calendar, JQL, themes for section 1, and style additions. Where the profile and this skill conflict, the profile wins.

## Period
- Use the fiscal calendar in the profile. State the "data as of" date and the sprint position (e.g. Sprint 5 of 6). If the period is not over, say what is forecast.

## Data (Jira MCP; the `.env` file is excluded by policy, never read it)
- Run the profile's JQL for resolved work, period epics, open work, problems and next period. Page 50 at a time (the parent field is verbose; large results are saved to a file that PowerShell `ConvertFrom-Json` can parse).

## Section guidance
1. **Work performed:** group by the profile's themes, not by issue. Roll up repetitive items into counts. Name closed epics and notable deliverables. Give the total resolved and epic counts (closed / in work / not started).
2. **Progress vs schedule:** table Area | Status (On schedule / At risk / Complete) | Notes, based on epic status and due dates. Include sprint position and open item count.
3. **Problems:** table Problem | Impact | Recommended action. Pull from overdue items, not-started work close to its due date, Risk issues, access/dependency requests. Do not invent causes; use **[CONFIRM]**.
4. **Next period:** list next-quarter epics already in Jira plus carry-over from this period, flagging carry-over as subject to rebaseline.

## Style
- Written for the customer: professional, no internal chatter, no individuals named for problems or blame.
- Always reference an issue as a link plus the full summary: `[KEY-123 Full summary](<base url>/browse/KEY-123)`. Fetch summaries untruncated.
- Apply the profile's style additions.

## Output
The report is a Word file generated from [template.docx](template.docx) (Heading 1 title, Heading 2 header lines, Heading 3 sections, Heading 4 sub-headings, bullet list, grid tables with grey header row). Only the body is regenerated; styles and page setup come from the template. Do not edit `template.docx` except when the user supplies a new format.

1. Write `tista-status-report-<period>.json` in the output location named by the profile (overwrite if present). Schema (see an existing `tista-status-report-*.json` in that location for a full example):
   - `title`, `header` (array of lines), `notice` (draft banner, plain text)
   - `work`: `intro`, `groups[]` of `{heading, bullets[]}`
   - `progress` and `problems`: `columns[]`, `widths[]` (twips, total 9360), `rows[][]`, `notes[]`
   - `next`: `intro`, `bullets[]`, `notes[]`
   - A bullet is a string or `{text, sub[]}` for a nested bullet. Optional `titles` overrides the section headings.
   - Inline text supports `[text](url)` hyperlinks and `**bold**` only. Keep **[CONFIRM]** as plain bracketed text.
2. Build the document: `.github\skills\tista-status-report\build-report.ps1 -Content tista-status-report-<period>.json -Output tista-status-report-<period>-DRAFT.docx` (PowerShell only, no Word or Python needed).
3. Verify it opens (script reports the hyperlink count; optionally open via Word COM read-only and check table and hyperlink counts).

Tell the user where the `.docx` is, and list open **[CONFIRM]** items and assumptions in chat.
