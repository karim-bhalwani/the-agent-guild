# Project Recipe Template

Load when the user agrees to save how to run and check their app. Copy the block to
`.github/skills/verify-<app>/SKILL.md` in the user's repository, and set `name` to the folder
name. Fill in only steps that you ran, and delete lines that do not apply. Commands go in
as they were typed. Settings go in by name, never with a secret value.

```markdown
---
name: verify-[app]
description: "Start [app] locally and check that it works. Use after a change to [app], or when asked whether it runs."
---

# Verify [App]

> Last run: [date], on [operating system]

## Before You Start

- **Needs:** [tools, services, and the names of required settings]
- **Safe settings:** [file or variable that points to local, made-up data]
- **Never start with:** [settings or names that mean production or a shared system]

## Start

1. [command]
2. **Ready when:** [log line, port, or address that answers], usually within [time]

## Check

| Behavior | Do this | Expected result |
| --- | --- | --- |
| [main task of a user] | [request, command, or clicks] | [exact value or visible effect] |

## Read the Log

- [where it is, and which messages are normal]

## Stop and Clean Up

1. [command]
2. [test data or files to remove]

## Known Problems

- [what went wrong before, and what solved it]
```
