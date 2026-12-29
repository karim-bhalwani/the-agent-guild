<!-- pyml disable-num-lines 3 md033,md041 -->
<p align="center">
  <img src="docs/assets/banner.png" alt="The Agent Guild (TAG) — Disciplined Software Delivery" width="100%" />
</p>

# The Agent Guild (TAG)

![Version](https://img.shields.io/badge/version-2.0.2-blue)
![License](https://img.shields.io/badge/license-MIT-green)
![Platform](https://img.shields.io/badge/platform-Windows-lightgrey)
[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/karim-bhalwani/the-agent-guild)

**Version:** 2.0.2 | **Updated:** 28-December-2026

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
| One general assistant | 13 agents with clear roles, backed by 29 skills and 17 instruction files |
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

## Install

**You need** Windows, VS Code with GitHub Copilot, and
[PowerShell 7.4 or later](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows).
Some agents and skills also use [uv](https://docs.astral.sh/uv/) to run Python scripts.

1. **Download** `the-agent-guild-<version>.zip` from the
   [Releases page](https://github.com/karim-bhalwani/the-agent-guild/releases/latest),
   and extract it.
2. **Open PowerShell 7** in the extracted folder, the one that contains `install.ps1`.
3. **Install:**

   ```powershell
   Get-ChildItem -Recurse | Unblock-File
   pwsh -NoProfile -File .\install.ps1
   ```

   The first line tells Windows that you trust the files you downloaded.

4. **Start a new Copilot chat.** It should report
   "The Agent Guild diagnostic hook is active."

That's it. Pick an agent in Copilot Chat and ask for something real. Start with
`senior-developer` for a feature or a bug, or see [all 13 agents](docs/architecture.md#92-agent-catalog).

**Your own files stay.** If you edited a TAG file, the installer first saves your
version in `tag\backups` in your Copilot profile.

<!-- pyml disable-next-line md033 -->
<details>
<summary><b>Upgrade, uninstall, or preview</b></summary>

- **Upgrade or go back:** install the newer or older release the same way.
- **Preview:** add `-WhatIf` to the install command. It changes nothing.
- **Uninstall:** add `-Uninstall`. Files you changed, and your own files, stay.

</details>

<!-- pyml disable-next-line md033 -->
<details>
<summary><b>Check the download</b></summary>

Download `SHA256SUMS` from the same release. In the folder with both files, run this
before you extract the zip:

```powershell
(Get-FileHash .\the-agent-guild-*.zip).Hash
Get-Content .\SHA256SUMS
```

The two long codes must match. Capital letters do not matter. The
[GitHub CLI](https://cli.github.com/) can also show where the release was built:
`gh attestation verify <zip file> --repo karim-bhalwani/the-agent-guild`.

</details>

<!-- pyml disable-next-line md033 -->
<details>
<summary><b>Use Git, another profile folder, or a company computer</b></summary>

- **Git:** clone the repository instead of downloading the zip, then follow steps 2 to 4.
- **Another profile folder:** TAG installs to `~/.copilot`. To use a different folder, set
  `COPILOT_HOME` where Copilot runs, then run the installer.
- **uv reports `invalid peer certificate: UnknownIssuer`:** set the user environment
  variable `UV_SYSTEM_CERTS` to `1`. Before uv 0.11, its name was `UV_NATIVE_TLS`.

The [installation model](docs/architecture.md#7-installation-and-profile-model) has every
detail, including upgrades from a very old TAG.

</details>

## Turn on the extras

All three are optional, and their records stay on your computer. If you set
`COPILOT_HOME`, use that folder in place of `$HOME\.copilot`.

### Observe: are the hooks healthy?

Observe is **already on**. Open its dashboard:

```powershell
pwsh -NoProfile -File "$HOME\.copilot\hooks\the-agent-guild-observe\tag-observe.ps1" dashboard
```

To also count which agents and skills are used, run it with `enable-usage` in place of
`dashboard`. [Observe guide](hooks/the-agent-guild-observe/README.md)

### Evolve: which problems keep coming back?

Evolve is **off** until you turn it on and name a project:

```powershell
$evolve = "$HOME\.copilot\hooks\the-agent-guild-evolve\tag-evolve.ps1"
pwsh -NoProfile -File $evolve enable
pwsh -NoProfile -File $evolve project add -Name web-app -Root C:\work\web-app
```

Start a new Copilot chat and work for a few days. Then run it with `list` to see what
came back. [Evolve guide](hooks/the-agent-guild-evolve/README.md)

### Data privacy MCP server: use a database without showing your rows

This server lets Copilot write and check SQL from your table structure, **without seeing
a single row**. It works with SQL Server, Azure SQL, and SQLite.

It is **not part of the normal install**. Add it now or later, from the same extracted
folder:

```powershell
pwsh -NoProfile -File .\install.ps1 -RegisterMcp
```

Then [connect your database](mcp/README.md#2-save-your-connection-string). You need uv, and
for SQL Server also Microsoft ODBC Driver 17 or 18. The server lowers the risk of exposing
personal data, but it is not database security. Read its
[limits](mcp/README.md#know-the-limits) first.

## Safety

These are on as soon as you install TAG:

- **Command guard:** refuses commands that cannot be undone, such as `git push --force`.
  You can still run them yourself.
- **Database guard:** refuses commands that delete or change data.
- **Secret redactor:** hides the secrets it recognizes in your settings files from Copilot.

You can also add a [stop gate](docs/architecture.md#stop-gate-optional), which runs your
tests before Copilot may finish.

> **A repository can turn these off.** Before you trust a repository you did not write, look
> for `disableAllHooks` in its `.github/copilot/settings.json`. Nothing warns you about it.

They catch common mistakes. They are not a security boundary. See
[what they miss](docs/architecture.md#116-the-agent-guild-safety-commands-secrets-and-the-stop-gate).

<!-- pyml disable-next-line md033 -->
<details>
<summary><b>Turn a hook off</b></summary>

Add `.disabled` to the name of its `.json` file in the `hooks` folder of your profile, and
start a new chat. Reinstalling turns it on again. The architecture guide lists
[what each file controls](docs/architecture.md#112-categories-and-registrations).

</details>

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

To build your own, use the [hook](templates/hook/README.md),
[skill](templates/skill/README.md), and [evaluation](templates/eval/README.md) templates.

TAG uploads nothing.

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
