# TAG Observe

**Are TAG's hooks running, and are they healthy?** A guard that stops working without
telling you is worse than no guard. Observe keeps a small local record, and shows it on
the TAG Dashboard.

It is on by default. Nothing is uploaded.

![Sample TAG Dashboard](sample-dashboard.png)

The picture and [sample-dashboard.html](sample-dashboard.html) use made-up data.

## How it works

```mermaid
flowchart LR
    H["A TAG hook runs"] -->|"one line: name, result, time"| J[("Local file")]
    J --> C["tag-observe.ps1"]
    C --> D["Dashboard"]
    C --> R["Report"]
    C --> K["Doctor<br/>checks the installation"]
```

A hook always finishes its own work first. Observe cannot change what a hook decides.

## Open your dashboard

```powershell
$observe = "$($env:COPILOT_HOME ?? "$HOME/.copilot")/hooks/the-agent-guild-observe/tag-observe.ps1"
pwsh -NoProfile -File $observe dashboard
```

Run it again to refresh. If something looks wrong, run `doctor`:

```powershell
pwsh -NoProfile -File $observe doctor
```

The [user guide](../hooks/the-agent-guild-observe/README.md) has every command, and
explains each table.

## What the dashboard tells you

| Section | The question it answers |
| --- | --- |
| Needs attention | What should I look at first? |
| Evolve | Which problems keep coming back? See [TAG Evolve](../evolve/README.md) |
| History | How do the last 30 days compare with the 60 before them? |
| Components | Are TAG's installed files still complete and unchanged? |
| Usage | Which agents, skills, and MCP tools do I use? Off by default |
| Hook health | Does each hook run without errors, and how fast? |
| Guard decisions | What did the guards refuse or mask? |
| Data privacy server | Which calls to the data privacy MCP server were allowed or refused? |
| Daily trend, Latest events | What happened, and when? |

| Status | Meaning |
| --- | --- |
| `healthy` | No problem found |
| `warning` | Too many errors, or too slow |
| `critical` | A hook file or its settings are broken |
| `unknown` | Not enough records yet, or recording is off |
| `off` | The optional stop gate has no check |

## The hooks it follows

| Hook | When it runs | What it does |
| --- | --- | --- |
| `session-start` | A Copilot session starts | Adds a few facts about the workspace |
| `file-advisors` | After a file edit | Checks the changed file |
| `db-call-guard` | Before a terminal or database call | Refuses destructive database calls |
| `command-guard` | Before a terminal call or file edit | Refuses commands that cannot be undone |
| `secret-redactor` | After a file view, search, or terminal call | Masks secret values |
| `stop-gate` | The agent wants to stop | Runs your own check, if you set one |
| `host-error` | Copilot reports an error | Counts it |

## Your privacy

A record holds nine fields: the format version, the time, the TAG version, the hook, the
event, the result, the decision, its category, and how long it took.

It **never** holds prompts, SQL, commands, file names, paths, session IDs, or your name.
Records are deleted after 90 days, or sooner above 50 MB.

## Limits

- A hook that is stopped by its time limit leaves no record. `doctor` looks for days
  when a guard was silent.
- Observe cannot see whether VS Code respected a refusal.
- It is a health check, not an audit log.

## For maintainers

This folder is not installed. After you change the dashboard, make a new sample and
commit it. A test fails when the sample is out of date.

```powershell
pwsh -NoProfile -File observe\New-ObserveSample.ps1
```

Take a new `sample-dashboard.png` when the layout changes. How it is built:
[architecture guide](../docs/architecture.md#12-tag-observe).
