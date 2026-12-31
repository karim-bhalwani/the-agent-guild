# TAG Observe user guide

**Version:** 2.0.4 | **Updated:** 31-December-2026

Observe records whether TAG's hooks run and stay healthy. Everything stays on your
computer.

```mermaid
flowchart LR
    H["TAG hooks"] --> E[("events<br/>hook health")]
    M["Data privacy<br/>MCP server"] --> P[("mcp<br/>allowed or refused")]
    U["Usage recording<br/>off by default"] --> S[("usage<br/>what you use")]
    E --> T["tag-observe.ps1"]
    P --> T
    S --> T
    T --> D["Dashboard or report"]
```

## Open the dashboard

```powershell
$observe = "$($env:COPILOT_HOME ?? "$HOME/.copilot")/hooks/the-agent-guild-observe/tag-observe.ps1"
pwsh -NoProfile -File $observe dashboard
```

It shows the last 7 days. Run it again to refresh. Add `-Days 30` for a longer window,
or `-NoOpen` to write the page without opening it. The page is saved as
`tag\observe\reports\dashboard.html`.

## Commands

| Command | What it does |
| --- | --- |
| `dashboard [-Days 7] [-NoOpen]` | Write and open the dashboard |
| `report [-Days 7] [-OutFile <path>]` | The same facts as text |
| `doctor` | Check the installed files, test every guard and the secret redactor, and look for days when a guard was silent. Exits with 2 if something failed or is missing |
| `status` | Show whether recording is on, and how much is stored |
| `enable`, `disable` | Turn all recording on or off. Your records stay |
| `enable-usage`, `disable-usage` | Turn usage recording on or off |
| `prune [-Days 90] [-MaxMB 50] [-WhatIf]` | Delete old records. `-WhatIf` only shows what would go |

## Read the dashboard

### Hook health

| Status | Meaning | What to do |
| --- | --- | --- |
| `healthy` | No problem found | Nothing |
| `warning` | More than 1% errors in at least 100 events, or the slowest 5% take over 1 second in at least 30 timings | Watch it. If it stays, run `doctor` |
| `critical` | A file or setting of the hook is broken | Run `doctor`, then reinstall TAG |
| `unknown` | Fewer than 30 events, or recording is off | Keep working, or widen the window |
| `off` | The optional stop gate has no check | Nothing, unless you want one |

No events means `unknown`, not healthy. `host-error` is the exception: no events there
means that Copilot reported no errors. The time rule does not apply to `stop-gate`,
because it runs your own checks.

### History

Three blocks side by side: days 1-30, 31-60, and 61-90, counted back from today in UTC.
*No data* means that nothing was recorded, or that it was already deleted. It does not
mean zero.

### Components

This compares TAG's installed files with the list that the installer saved.

| Status | Meaning |
| --- | --- |
| `ok` | Every file matches |
| `changed` | A file differs, usually because you edited it. The next install replaces it and keeps your copy in `tag\backups` |
| `missing` | A file is gone. Reinstall TAG |
| `unknown` | A file could not be read, or there is no list |

Files that are not from TAG are counted, never named. The check stores nothing, and
works while recording is off.

### Problems that come back

See the [Evolve guide](../the-agent-guild-evolve/README.md).

## Usage recording (off by default)

Which of TAG's agents, skills, and MCP tools do you really use?

```powershell
pwsh -NoProfile -File $observe enable-usage
```

It starts with your next session, and your choice survives a reinstall.

| It counts | It cannot see |
| --- | --- |
| Agents that another agent starts | Agents you pick yourself, in the picker or with `@name` |
| Skills that are called, and `SKILL.md` files that are opened | Instructions that Copilot applies |
| Calls to the `tag-data-privacy` tools | Anything that did not come with TAG |

- **Do not add up** calls and file reads. One use can cause several reads. "Calls"
  includes failed calls.
- **"Not seen" does not mean "not needed".** The list appears only when recording was on
  for the whole window, and it cannot know about agents you picked yourself.

## What is recorded

| File | One line for | Fields |
| --- | --- | --- |
| `events-YYYYMMDD.jsonl` | Each hook run | `v`, `ts`, `tag`, `hook`, `event`, `outcome`, `decision`, `category`, `ms` |
| `mcp-YYYYMMDD.jsonl` | Each call to the data privacy MCP server | `v`, `ts`, `tool`, `decision`, `reason` |
| `usage-YYYYMMDD.jsonl` | Each use, if usage recording is on | `v`, `ts`, `tag`, `kind`, `name`, `action`, `outcome` |

Observe never records prompts, SQL, arguments, file names, paths, session IDs, or the
name of your database. Nothing is uploaded.

## Where the data lives

The records are in `%USERPROFILE%\.copilot\tag\observe\`, or `COPILOT_HOME\tag\observe\`
when `COPILOT_HOME` is set. They survive a reinstall. Records older than 90 days, and the
oldest ones above 50 MB, are deleted when `report`, `doctor`, or `dashboard` runs.

**To stop recording,** run `disable` or set `TAG_OBSERVE=off`. This also pauses usage
recording and Evolve. **To delete everything,** delete the `tag\observe` folder.

## Limits

- A hook that is stopped by its time limit leaves no record.
- `doctor` cannot check whether Copilot respected a refusal.
- This is a health check, not an audit log.
