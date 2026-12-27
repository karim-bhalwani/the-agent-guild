# TAG Evolve

**Which problems keep coming back?** Copilot opens a file that does not exist, on
Monday, on Wednesday, and again on Friday. Each time you move on. Evolve notices the
pattern and shows it to you as a card.

It is **off by default**, stays on your computer, and only suggests. It never changes an
instruction, a skill, or a hook by itself.

![Sample dashboard with Evolve cards](../observe/sample-dashboard.png)

The picture uses made-up data.

## How it works

```mermaid
flowchart LR
    F["A tool call or<br/>a check fails"] --> R[("Local record<br/>a fixed code")]
    R --> Q{"Seen on 3 different<br/>days in 30?"}
    Q -->|"not yet"| W["Watching"]
    Q -->|"yes"| C["Card:<br/>you decide"]
```

Evolve counts **days, not failures**. Forty failures in one afternoon are one bad
afternoon. One failure on each of three days is a pattern.

## Turn it on

```powershell
$evolve = "$($env:COPILOT_HOME ?? "$HOME/.copilot")/hooks/the-agent-guild-evolve/tag-evolve.ps1"
pwsh -NoProfile -File $evolve enable
pwsh -NoProfile -File $evolve project add -Name web-app -Root C:\work\web-app
```

Recording starts with your next Copilot session. After a few days, look at the cards
here or on the [TAG Dashboard](../observe/README.md):

```powershell
pwsh -NoProfile -File $evolve list
```

Run the commands that change something yourself. TAG's command guard stops the agent from
turning Evolve on or off, or changing its records.

## From a card to a result

```mermaid
flowchart LR
    C["Card"] --> Q{"Worth fixing?"}
    Q -->|"no"| X["Run dismiss<br/>hidden for 90 days"]
    Q -->|"yes"| M["Make one change<br/>by hand or with /evolve"]
    M --> A["Run accept<br/>the same day"]
    A --> K["Keep working"]
    K --> R{"Fewer days with<br/>the problem?"}
    R -->|"yes"| G["Keep the change"]
    R -->|"no"| I["Improve it,<br/>or undo it"]
```

1. **Make one change.** Type `/evolve view/file-missing` in Copilot. It looks for the
   cause and shows you one small rule, for example "Search for a file before you open it".
   It writes that rule only after you say yes. You can also edit your own instruction file
   by hand.
2. **Tell Evolve on the same day:**

   ```powershell
   pwsh -NoProfile -File $evolve accept view/file-missing
   ```

   `accept` changes nothing in Copilot. It saves the date and the counts, to compare
   later.
3. **Work as usual.** After at least 5 active days, `list` says *better* or *no change*.
   Until then it says *cannot tell yet*.

**Where does the rule go?**

| The problem is in | Put the rule in |
| --- | --- |
| All projects | Your own file in your Copilot profile, such as `instructions\my-habits.instructions.md` with `applyTo: "**"` |
| Python files | The same, with `applyTo: "**/*.py"` |
| One project | `.github\copilot-instructions.md` in that repository |

Do not edit TAG's own files. The next install replaces them.

To take a rule back, type `/evolve undo view/file-missing`, and then run the `forget`
command that it gives you.

## Your privacy

A record holds six fields: the format version, the time, the TAG version, the source, a
fixed code such as `view/file-missing`, and the project name **you** chose.

It **never** holds prompts, replies, commands, file names, paths, or error text. One
file, `projects.json`, holds the folders that you named yourself.

A code is a fact that TAG checked, such as "the file did not exist". It does not guess
why.

## Learn more

- [User guide](../hooks/the-agent-guild-evolve/README.md): every command and code
- [Architecture](../docs/architecture.md#13-tag-evolve): how it is built
