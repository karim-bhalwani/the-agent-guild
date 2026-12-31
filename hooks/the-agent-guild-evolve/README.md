# TAG Evolve user guide

**Version:** 2.0.4 | **Updated:** 31-December-2026

Evolve shows problems that keep coming back while you work with Copilot. It is off until
you turn it on, and nothing is uploaded.

```mermaid
flowchart LR
    E["enable"] --> W["Work for<br/>a few days"]
    W --> L["list"]
    L --> Q{"Worth fixing?"}
    Q -->|"no"| D["dismiss"]
    Q -->|"yes"| C["Change one thing"]
    C --> A["accept"]
    A --> R["list shows<br/>if it helped"]
```

## Start

```powershell
$evolve = "$($env:COPILOT_HOME ?? "$HOME/.copilot")/hooks/the-agent-guild-evolve/tag-evolve.ps1"
pwsh -NoProfile -File $evolve enable
pwsh -NoProfile -File $evolve project add -Name web-app -Root C:\work\web-app
```

Recording starts with your next Copilot session.

## Commands

| Command | What it does |
| --- | --- |
| `status` | Show whether Evolve is on, off, or paused |
| `list [-Json]` | Show all cards and results |
| `accept <code> [-Name <project>] [-Scope <scope>]` | Save today as the day of your change, and start comparing |
| `dismiss <code> [-Name <project>]` | Hide a ready card for 90 days |
| `forget <code> [-Name <project>]` | Remove your decision |
| `enable`, `disable` | Turn recording on or off. Records and names stay |
| `project` | List your project names |
| `project add -Name <name> [-Root <folder>]` | Name a folder. Without `-Root`, the current one. Several folders can share a name |
| `project remove -Name <name> [-Root <folder>]` | Remove a name. Old records keep it |
| `report -ForMaintainer` | Write a file you can read, and then send if you want to |
| `clear` | Delete all records, after a question |

Commands that change something accept `-WhatIf`. Copilot may run only `status`, `list`,
`report`, and `project list`. TAG's command guard refuses the others.

**Choosing a project name:** use 1 to 32 lower-case letters (a-z), digits, or hyphens, and
nothing private. TAG never uses the folder name, because it could identify a customer.

## Read a card

| On the card | Meaning |
| --- | --- |
| Ready | Seen on at least 3 different days in the last 30 |
| Watching | Seen on 1 or 2 days |
| Days and records | One day can have many records. The days count |
| Suggested scope | Where a fix probably belongs: one project, all projects, or Python files. It says "scope unknown" while no project has a name |
| Days 1-30, 31-60, 61-90 | Days with this problem in each block, in UTC |

Seen often does not mean important. Copilot often recovers by itself.

## Decide

```powershell
pwsh -NoProfile -File $evolve accept view/file-missing
pwsh -NoProfile -File $evolve accept gate/check-failed -Name web-app
```

`accept` changes no instruction, skill, or check. **You make the change on the same
day:** by hand, or with `/evolve <code>` in Copilot, which shows one small change and
writes it only after you say yes. If you make the change later, run `accept` again on that
day.

- `-Scope` replaces the suggested scope: `all`, `python`, or a project name. For one
  project, only its own days are compared.
- `gate/check-failed` always needs `-Name`, because each project has its own check.
- `/evolve` needs a normal Copilot chat. It does not work with `copilot -p`.

## Read a result

Evolve compares the 30 days up to your decision with the days after it. Only **active
days** count: days on which Evolve recorded anything.

| Result | Meaning | What to do |
| --- | --- | --- |
| cannot tell yet | Too few active days. It says how many are missing | Keep working |
| better | Seen on half as many days as before, or fewer | Keep the change |
| no change | Seen more often than that | Improve it and run `accept` again. Or type `/evolve undo <code>`, then run `forget` |

A result is a hint, not proof. Other work, another model, or a check that stopped running
can also look like "better".

## Codes

| Code | Meaning |
| --- | --- |
| `view/parent-missing`, `edit/parent-missing`, `create/parent-missing` | The folder did not exist |
| `view/file-missing`, `edit/file-missing` | The folder existed, the file did not |
| `view/range-on-existing-file` | Opening a range of lines failed, and the file existed |
| `view/file-present`, `edit/file-present`, `create/file-present` | The call failed, and the file existed |
| `view/other`, `edit/other`, `create/other` | Anything else, such as a relative or network path |
| `apply_patch/failed`, `powershell/failed`, `skill/failed` | That tool failed |
| `mcp/failed` | A call to the TAG data privacy MCP server failed or was refused |
| `other/failed` | Another tool failed. Its name is not recorded |
| `check/syntax`, `check/secret`, `check/local-links`, `check/skill-contract` | A TAG file check found this after an edit |
| `ruff/<rule>`, `ruff/invalid-syntax` | Ruff found this after an edit |
| `gate/check-failed` | The check that you registered with `tag-gate.ps1` failed |

`session/start` counts the days you worked with Copilot. It is not a problem and has no
card.

## Where the data lives

In `%USERPROFILE%\.copilot\tag\evolve\`, or `COPILOT_HOME\tag\evolve\` when `COPILOT_HOME`
is set. It survives a reinstall.

| File | Content |
| --- | --- |
| `enabled` | The start time. Evolve is on while this file exists |
| `projects.json` | Your folders and their names. The only file with paths |
| `evolve-YYYYMMDD.jsonl` | The records of one UTC day |
| `decisions.json` | Your decisions, with the counts of that day |
| `reports\` | Files from `report -ForMaintainer`, without project names or paths |

Records older than 90 days, and the oldest ones above 10 MB, are deleted when `list`, or
Observe's `report` or `dashboard`, runs.

**To delete everything,** run `disable` and remove the `tag\evolve` folder. Turning Observe
off with `tag-observe.ps1 disable` or `TAG_OBSERVE=off` pauses Evolve too.

## Limits

- A terminal command that ends with an error is not a failed tool call, so it is not
  recorded. A call that a guard refused is not recorded either.
- The file is checked just after the failure. If it was created or deleted in between, the
  code can be wrong.
- `clear` deletes records, not decisions, so a result can go back to "cannot tell yet".
- Older records cannot be named later. They stay `unnamed`.
