---
name: plan-project
description: Turn a goal into a Milestones project with milestones and first tasks, after the person approves the plan. Use when someone wants to plan a project, break a goal into steps, or set up a new project in Milestones.
---

# Plan a project in Milestones

Turn the person's goal into a project in Milestones: a few milestones in order, each with its first tasks. Nothing is created until they approve the plan.

## 1. Understand the goal

Work from what they already said. Ask at most two short questions, and only for what changes the plan:

- When should it be done? A deadline gives the milestones due dates.
- What's already done, or out of scope?

If they want you to just go ahead, skip the questions.

## 2. Look at what's there

- `list_projects`: if a project for this goal already exists, offer to add milestones to it instead of making a second one.
- `list_workspaces`: if they have more than the default workspace, ask which one, or use the one that clearly fits.

## 3. Draft the plan and show it

- 3 to 6 milestones, in the order they happen. Name each by what's true when it's done ("Beta in testers' hands", not "Phase 2").
- 2 to 5 first tasks per milestone, each a concrete action that starts with a verb. Put more detail in the first milestone and less in the later ones; they'll fill in as the project goes.
- With a deadline, give each milestone a due date, spaced so the last one lands on the deadline.
- A goal that is only a checklist, with no stages, is better as a list (`kind: "list"`) with tasks and no milestones.

Show the plan as a short outline (milestones with dates, their tasks underneath), then ask whether to create it or change something. Don't create anything until they say yes.

## 4. Create it

1. `create_project` with the name, and the workspace if they chose one.
2. `create_milestone` for each milestone, in order, with `project_id`, and `due_date` when there is one. Mark the first one active (`is_active: true`), unless the project's active milestone mode is "none".
3. `create_task` for each task, with `milestone_id`. Pass a task's steps as `subtasks` rather than as separate tasks.

Dates are days: send a day as that day at midnight UTC (`2026-10-23T00:00:00Z` means October 23).

If a call fails partway, say what was created and what wasn't. Don't start over: that would make duplicates.

## 5. Wrap up

Say in a sentence or two what's now in Milestones: the project, how many milestones and tasks, and which milestone is active. Then suggest the first task to start with.
