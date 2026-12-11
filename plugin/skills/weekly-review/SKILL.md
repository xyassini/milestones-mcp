---
name: weekly-review
description: Review the week in Milestones: what's overdue, what's due this week, which milestones have stalled, and what to move. Use when someone asks for a weekly review, a planning session, "what should I focus on this week", or how their projects are going.
---

# Weekly review in Milestones

Give the person a clear picture of their week and help them decide what to do about it. Read first; change nothing until they choose.

## 1. Gather

- `today_summary`: overdue tasks, tasks due today, and tasks finished today.
- `list_tasks` with `due_after` today and `due_before` a week later: what's coming this week. Leave out tasks already done, and the ones `today_summary` already listed.
- `list_projects`, then `list_milestones` for each active project: milestones with a due date that has passed, or comes up within two weeks, and how far along their tasks are.
- If they finished things this week, `list_tasks` with `status: "done"` shows them; mention a few as wins, briefly.

Send days as that day at midnight UTC; read a task's day from `dueDay`.

## 2. Report

Keep it short and in this order:

1. **Overdue**: each task with how late it is and its project. If there are many, group them by project.
2. **This week**: tasks by day.
3. **Milestones at risk**: due soon or past due with many tasks open, and active milestones with nothing done in a while.
4. **Done this week**: one line.

## 3. Suggest, then ask

Offer a few concrete moves, for example:

- Reschedule overdue tasks that can wait (`update_task` with a new `due_date`), or drop the date.
- Move a task to a later milestone (`move_task`).
- Push back a milestone's due date (`update_milestone`).
- Mark tasks that are actually done (`complete_task`).

Ask which ones to make. Make only those, then say what changed. Ask before archiving or deleting anything; deleting a task can't be undone.
