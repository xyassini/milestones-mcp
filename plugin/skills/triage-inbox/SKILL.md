---
name: triage-inbox
description: Sort the tasks in the Milestones Inbox: suggest a project or milestone, a priority and a date for each, then file them once the person agrees. Use when someone wants to clear, sort, triage or process their Inbox in Milestones.
---

# Triage the Milestones Inbox

The Inbox holds tasks that belong to no project or milestone. Suggest where each one goes, then file the ones the person agrees to.

## 1. Gather

- `list_tasks` with no `project_id` or `milestone_id` returns every task; the Inbox tasks are the ones whose `projectId` and `milestoneId` are both empty. Leave out tasks that are done.
- `list_projects`, and `list_milestones` for the projects that could fit, to know where tasks can go. Prefer a project's active milestone.
- `list_tags` if tags would help.

If the Inbox is empty, say so and stop.

## 2. Suggest

For each task, suggest:

- **Where**: a milestone (best when it's clearly part of a stage), a project's backlog (part of the project, not of a stage yet), a list, or leave it in the Inbox when nothing fits.
- **Priority**, only when the task says or implies it (a deadline, "urgent", a blocker).
- **Due date**, only when the task names one ("by Friday") or its milestone's date makes one obvious.

Show the suggestions as one compact table or list, numbered, with a short reason where it isn't obvious. Then ask which to apply: all, some by number, or with changes. Don't move anything before they answer.

## 3. File

For each task they accept:

- `move_task` with `milestone_id`, or `project_id` for a backlog or a list.
- `update_task` for priority and due date. Send a day as that day at midnight UTC.

Then say how many tasks were filed, where, and what's left in the Inbox.
