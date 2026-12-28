<!-- pyml disable-num-lines 3 md033,md041 -->
<p align="center">
  <img src="docs/assets/banner.png" alt="The Agent Guild (TAG) — Disciplined Software Delivery" width="100%" />
</p>

# The Agent Guild (TAG)

![Version](https://img.shields.io/badge/version-2.0.1-blue)
![License](https://img.shields.io/badge/license-MIT-green)
![Platform](https://img.shields.io/badge/platform-Windows-lightgrey)
[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/karim-bhalwani/the-agent-guild)

**Version:** 2.0.1 | **Updated:** 28-December-2026

**TAG turns GitHub Copilot into a disciplined software-delivery team.**

Copilot is fast. It can also build before it understands, say "done" without
running a test, print a password, or force-push over a colleague's work. Better
prompts help, but a prompt is only advice.

TAG gives Copilot a **process to follow**, **guards that stop costly mistakes**,
and **evidence you can check**. You stay in charge of every merge, deployment,
and destructive action.

[**Install TAG**](#install) · [**Take the 5-minute tour**](docs/tour/README.md) · [**See how it works**](docs/architecture.md)

## From idea to release

Specialized agents and skills take each task through the same six steps. Each
step leaves something you can review.

```mermaid
flowchart LR
    E["Explore<br/>agree on the idea"] --> S["Specify<br/>write what done means"]
    S --> P["Plan<br/>small ordered steps"]
    P --> B["Build<br/>failing test first"]
    B --> R["Review<br/>independent, read-only"]
    R --> L["Release<br/>you decide"]
    R -.->|"findings"| B
```

A small fix takes a shorter path. You do not write a full specification to
correct a typo.

## Why it is different

Most Copilot packs are a set of prompts. TAG adds the parts that make rules hold,
and the parts that show whether they work.

```mermaid
flowchart LR
    G["Guide<br/>agents, skills, instructions"] -->|"rules that must hold"| X["Guard<br/>hooks, data privacy<br/>MCP server, CI"]
    X -->|"results"| M["Measure<br/>dashboard, evaluations"]
    M -->|"what to improve"| G
```

| Without TAG | With TAG |
| --- | --- |
| One general assistant | 13 agents with clear roles, backed by 28 skills and 17 instruction files |
| "All tests pass", with no proof | A failing test first, then fresh tool output for every claim |
| `git push --force` runs if you click too fast | The command guard refuses it and shows you the command |
| A secret in `.env` ends up in the chat | The redactor masks the secrets it finds in your settings files before Copilot sees them |
| Copilot reads your customer table | An optional data privacy MCP server shows the structure, never the rows |
| Decisions are lost when the session ends | Context, specifications, and progress are kept in your repository |
| You hope that the rules help | You can [measure it](evals/README.md) |

**We test our own claims.** In one evaluation, better data-safety guidance cut
critical outcomes from 11 to 1 of 42 runs, and the database guard blocked a
requested bulk delete in 3 of 3. Other changes showed no effect, and
[we publish those results too](docs/architecture.md#143-what-evals-found).
They are small tests on synthetic projects, run in Copilot CLI, not a guarantee.
The command guard, redactor, and stop gate have passed offline tests and a manual
check in VS Code, but no evaluation has measured their effect yet.

## What you need

- Windows, and VS Code with GitHub Copilot
- [PowerShell 7.4](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows)
  or later
- [uv](https://docs.astral.sh/uv/), which runs the Python scripts that several
  agents and skills use. It gets Python by itself if needed. The installer and
  the hooks work without it
- Only for SQL Server with the optional [data privacy MCP server](#working-with-a-database):
  Microsoft ODBC Driver 17 or 18

If uv reports `invalid peer certificate: UnknownIssuer` on a company computer, set
the user environment variable `UV_SYSTEM_CERTS` to `1`. Before uv 0.11, its name was
`UV_NATIVE_TLS`.

## Install

```mermaid
flowchart LR
    D["1. Download<br/>and check"] --> W["2. Preview<br/>changes nothing"]
    W --> I["3. Install"]
    I --> C["4. Start a new<br/>Copilot chat"]
```

> **Your files stay.** The installer adds, updates, and removes only TAG's own
> files in the `agents`, `hooks`, `instructions`, `skills`, and `mcp` folders of
> your Copilot profile. If you edited a TAG file, or have a file with the same
> name as one, it copies yours to `tag\backups` first and tells you.

1. **Download the release, check it, and extract it.** Find the latest one on the
   [Releases page](https://github.com/karim-bhalwani/the-agent-guild/releases)
   and replace `<tag>` with its tag. This needs the
   [GitHub CLI](https://cli.github.com/), signed in.

   ```powershell
   $tag = '<tag>'
   $dest = Join-Path $env:TEMP "tag-$tag"
   gh release download $tag --repo karim-bhalwani/the-agent-guild --dir $dest
   $expected, $name = (Get-Content (Join-Path $dest 'SHA256SUMS')) -split '\s+', 2
   $zip = Join-Path $dest $name
   if ((Get-FileHash $zip).Hash -ne $expected) { throw 'The checksum does not match. Do not install this file.' }
   Expand-Archive $zip -DestinationPath $dest -Force
   Set-Location (Get-ChildItem $dest -Directory | Select-Object -First 1).FullName
   ```

   The checksum shows that the download is complete and unchanged. You can
   also check where the release was built:
   `gh attestation verify $zip --repo karim-bhalwani/the-agent-guild`.

   To follow a branch, or to install without the GitHub CLI, use Git instead, and
   open the new folder:

   ```powershell
   git clone --depth 1 --branch <tag or branch> https://github.com/karim-bhalwani/the-agent-guild.git
   Set-Location the-agent-guild
   ```

2. **Preview.** This changes nothing, and lists any files it would back up.

   ```powershell
   pwsh -NoProfile -File .\install.ps1 -WhatIf
   ```

3. **Install.** If something fails, the installer puts the old files back.

   ```powershell
   pwsh -NoProfile -File .\install.ps1
   ```

4. **Start a new Copilot chat session.** It should report
   "The Agent Guild diagnostic hook is active."

**Upgrade or go back:** install the newer or older release the same way.

**Uninstall:** `pwsh -NoProfile -File .\install.ps1 -Uninstall` removes TAG's
unchanged files after saving a copy in `tag\backups`, and turns privacy mode off.
Files you changed and your own files stay. Add `-WhatIf` to preview.

**Another profile:** TAG installs to `~/.copilot`. To use a different folder, set
`COPILOT_HOME` where Copilot runs, then run the installer.
`INSTALL_TARGET_ROOT` changes only where the files go, not where Copilot looks.

More detail, including upgrades from a very old TAG, is in the
[installation model](docs/architecture.md#7-installation-and-profile-model).

## Your first task

Pick an agent in Copilot Chat and ask for something real:

| You have | Start with | Try |
| --- | --- | --- |
| An idea, but no code | `greenfield-interview` | "I want to start a new booking app" |
| Existing code nobody documented | `brownfield-discovery` | "Map this codebase" |
| A feature to design | `architect` | "Design an API for customer orders" |
| A feature or a known bug | `senior-developer` | "Add CSV export to the orders page" |
| A bug you cannot explain | `debug-detective` | "Checkout returns error 500. Find out why" |
| A change to check | `guardian` | "Review my changes for security" |
| A question about data | `data-analyst` | "Write a query for the top 10 customers" |

There are also agents for data engineering, data science, AI features, prompts,
and releases. See the [full list](docs/architecture.md#92-agent-catalog).

## Safety you can see

| Protection | What it does | On by default |
| --- | --- | --- |
| **Command guard** | Refuses commands that cannot be undone, such as `git push --force`, deleting unsaved work, `terraform destroy`, or merging a pull request. You can run them yourself | Yes |
| **Database guard** | Refuses commands that delete or change data | Yes |
| **Secret redactor** | Replaces secrets it recognizes in your `.env`, `appsettings`, `web.config`, and `app.config` files with `[REDACTED-BY-TAG]` in what Copilot sees | Yes |
| **Stop gate** | Runs your own check, such as your tests, before Copilot may finish | No, [set it up](docs/architecture.md#stop-gate-optional) |
| **Privacy mode** | Stops Copilot from querying databases directly | Only with the data privacy MCP server |

**A repository can turn TAG's hooks off.** Copilot has a `disableAllHooks` setting,
and a repository can set it in `.github/copilot/settings.json`. In our tests in
VS Code and Copilot CLI, `git push --force` then ran without a check, and nothing
warned about it.
**Look for that setting before you trust a repository you did not write.**

**In Copilot CLI,** the command guard, redactor, and stop gate worked in live checks,
as they do in VS Code. `senior-developer` started its `guardian` review in our latest
four checks, but not in earlier ones. If no review appears, ask for one with `@guardian`.

These catch common mistakes. They are not a security boundary, and we list
[what they miss](docs/architecture.md#116-the-agent-guild-safety-commands-secrets-and-the-stop-gate).

**To turn a hook off,** add `.disabled` to the name of its `.json` file in the
`hooks` folder of your profile, and start a new session. Reinstalling turns it on
again.

| File | What it controls |
| --- | --- |
| `the-agent-guild-core.json` | Startup message and checks after a file edit |
| `the-agent-guild-guards.json` | Command guard and database guard for terminal commands and edits |
| `the-agent-guild-data.json` | Database guard, for commands and database tools, including privacy mode |
| `the-agent-guild-safety.json` | Secret redactor and stop gate, and it turns the command guard off too |
| `the-agent-guild-subagents.json` | Short rules given to each subagent |
| `the-agent-guild-observe.json` | Counting errors that Copilot reports |

## Working with a database

TAG includes an optional **data privacy MCP server**, `tag-data-privacy`. It is a small
program on your computer that gives Copilot safe database tools. Copilot can write and
check SQL from your table structure, **without seeing a single row**. It works with
SQL Server, Azure SQL, and SQLite.

```mermaid
flowchart LR
    C["Copilot"] <-->|"asks about structure"| S["tag-data-privacy<br/>MCP server"]
    S <-->|"names and types, no rows"| D[("Your database")]
    C -->|"checked SQL"| Y["You"]
    Y -->|"run it yourself"| D
```

Turn it on with `pwsh -NoProfile -File .\install.ps1 -RegisterMcp`, then follow
the [setup guide](mcp/README.md). It lowers the risk of exposing personal data; it
is not database security. Read its [limits](mcp/README.md#know-the-limits) first.

## Find your way around

**Start with the [architecture guide](docs/architecture.md).** It explains the
problem, the design, and every part of TAG, with diagrams.

| Guide | Read it to |
| --- | --- |
| [Visual tour](docs/tour/README.md) | See TAG in ten slides |
| [Design tour](docs/design-tour/README.md) | See how it works inside, and why, in thirteen slides |
| [Architecture](docs/architecture.md) | Understand how TAG works, and why |
| [Data privacy MCP server](mcp/README.md) | Use Copilot with a database, without showing it your data |
| [TAG Observe](observe/README.md) | See whether your hooks are healthy, on a local dashboard |
| [TAG Evolve](evolve/README.md) | Find problems that keep coming back. Off by default |
| [Evaluations](evals/README.md) | See how we measure what agents really do |
| [Contributing](CONTRIBUTING.md) | Change TAG, or make it your own |
| [Security policy](SECURITY.md) | Report a vulnerability |

Going deeper: the [Observe user guide](hooks/the-agent-guild-observe/README.md) and
[Evolve user guide](hooks/the-agent-guild-evolve/README.md) list every command. The
[hook](templates/hook/README.md), [skill](templates/skill/README.md), and
[evaluation](templates/eval/README.md) templates help you build your own.

Observe and Evolve keep their records on your computer. TAG uploads nothing.

## Not supported

- **Local sessions in VS Code.** Choose a Copilot session. TAG's guards and
  redactor **do not protect you** in the older Local session type, which VS Code
  plans to [remove in February 2027](https://code.visualstudio.com/docs/agents/reference/hooks-reference).
- **GitHub.com.** The Copilot cloud agent and Copilot code review do not read your
  local profile, so TAG does not reach them.
- **macOS and Linux.** TAG runs on Windows only.

## License

[MIT](LICENSE). TAG makes mistakes harder to make and easier to catch. It does not
guarantee the quality, correctness, or security of AI-generated code.
