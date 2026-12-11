# Milestones plugin for Claude

Plan projects, review your week and sort your Inbox in [Milestones](https://getmilestones.app), the project planner for Mac, iPhone, iPad and Apple Watch. The plugin connects Claude Code and Cowork to the MCP server built into the Milestones Mac app and adds three skills that use it.

It needs Milestones 2.3 or later with Pro on a Mac, and the server turned on in Milestones > Settings > MCP Server.

## Install

In Claude Code:

```
/plugin install milestones --marketplace xyassini/milestones-mcp
```

or from a terminal:

```bash
claude plugin marketplace add xyassini/milestones-mcp
claude plugin install milestones@milestones
```

When the plugin is enabled, Claude asks for your Milestones token: in Milestones on your Mac, open Settings > MCP Server, turn the server on and copy the token. Claude Code keeps it in your Mac's Keychain. To change it later, open `/plugin`, choose Milestones under Installed, then Configure options.

## Skills

- **Plan a project** (`/milestones:plan-project`): turns a goal into a project with milestones and first tasks, and creates it once you approve the plan.
- **Weekly review** (`/milestones:weekly-review`): what's overdue, what's due this week, which milestones are at risk, and what to move.
- **Triage the Inbox** (`/milestones:triage-inbox`): suggests a project or milestone, a priority and a date for each Inbox task, and files the ones you accept.

Claude also uses them by itself when you ask for these things in your own words, and every Milestones tool is available in any conversation: list and find projects, milestones and tasks, create and update them, move tasks, add subtasks, archive.

## What it runs and sends

- The plugin runs no code of its own. It adds one MCP server entry: an HTTP connection to `http://127.0.0.1:7842/mcp` on your own Mac (the address is a setting, for when Milestones listens on another port), with your token in the `Authorization` header.
- Nothing goes to any other server. Milestones keeps your data on your Mac and in your iCloud; what Claude reads from it becomes part of your conversation with Claude.
- Claude asks before it uses a tool that changes your data, unless you allow it. The skills show their plan and ask before creating, moving or changing anything, and ask before archiving or deleting.

Privacy policy: https://getmilestones.app/privacy/

## Claude Desktop

For Claude Desktop's chat, use the Milestones extension instead: https://getmilestones.app/claude/

## Support

help@getmilestones.app

## License

Apache License 2.0, see [LICENSE](../LICENSE).
