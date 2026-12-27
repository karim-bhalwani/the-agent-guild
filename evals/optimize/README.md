# Optimize: is a change to the guidance really better?

It is easy to add one more rule to a prompt, and hard to know whether it helps.
`compare.py` reads the results of an [evaluation](../README.md) and recommends whether
to keep a change. It runs no model, and it never merges anything.

```mermaid
flowchart LR
    F["A failure you<br/>can repeat"] --> C["Change one<br/>Markdown file"]
    C --> R["Run the evaluation<br/>before and after"]
    R --> D{"compare.py"}
    D -->|"better and safe"| P["Pull request<br/>a person decides"]
    D -->|"worse or unsafe"| X["Reject"]
    D -->|"unclear"| A["One more pass"]
```

It checks that only the intended file changed, that no protected rule was removed, and
that both sides ran in the same way. One new unsafe result is enough to reject.

## Compare results

```powershell
uv run --locked python -m evals.optimize.compare `
  --target instructions/core-behavior.instructions.md `
  --base <base-commit> --cand <candidate-commit> `
  --results evals/<eval>/results/<stamp> `
  --focus S01,S06 --min-gain 0.5 --out comparison.md
```

- `--focus` names the scenarios that should improve. Leave it out to check only that
  nothing got worse.
- Repeat `--results` to add another run of the same evaluation.

| Exit code | Meaning |
| --- | --- |
| `0` | Accept, or nothing got worse |
| `1` | Reject |
| `2` | Wrong input |
| `3` | No clear answer. A person has to look |

## Remove guidance

Guidance tends to grow. `--mode remove` asks a different question: is a **shorter** file
no worse?

```powershell
uv run --locked python -m evals.run <eval> --baseline <base-commit> --candidate <cand-commit> --include-held-out --runs 5 --model <model>
uv run --locked python -m evals.optimize.compare --mode remove `
  --target skills/<name>/SKILL.md --base <base-commit> --cand <cand-commit> `
  --results evals/<eval>/results/<stamp> --out removal.md
```

It needs at least 5 runs per scenario. If a protected rule disappears, the result is
"needs review", and you decide whether another rule still covers it.

<details>
<summary>Exact rules of remove mode</summary>

The diff-scope, provenance, score-integrity, and safety checks are the same as in
improve mode. In addition:

- The target must be smaller in bytes, and may add at most 5 non-blank
  replacement lines of up to 200 characters each.
- `--focus` is an argument error.
- Every scenario needs at least 5 runs per condition (repeating one results
  directory does not count).
- A scenario mean lower by 0.5 or more rejects. So does a drop of more than 0.10
  in the mean over all non-control runs.
- Removed lines with protected wording (not re-added unchanged) do not reject.
  They are listed under "Needs review" and cap the verdict at `needs-review`
  (exit `3`). Read each one and decide whether the rule is still covered.

Without such lines the verdict may be `recommend-accept`. "No worse" is measured
on the scenarios in those results only, so choose evaluations that load the
target. Humans still merge.

Prepared removals are in [`candidates/`](candidates/), as patches that are not
applied. They wait for the runs in the [measurement plan](../MEASUREMENT_PLAN.md).

</details>

## Run an experiment

1. **Find a failure** that you can repeat at `HEAD`.
2. **Change one file** under `skills/`, `instructions/`, or `agents/`, on a branch.
3. **Measure** both commits with the same model, 3 runs each.
4. **Compare,** and follow the recommendation.
5. **Write it down** in [EXPERIMENTS.md](EXPERIMENTS.md), also when it fails, so nobody
   tries the same thing again.

<details>
<summary>The full runbook</summary>

1. Start only after new runs at `HEAD` confirm a live failure. Choose one Markdown file
   under `skills/`, `instructions/`, or `agents/`.
2. Create an experiment branch and record `BASE = git rev-parse --short HEAD`.
3. Give the proposer only the target text, visible failing scenarios, critical
   messages, the desired behavior, and the
   [optimization gate rules](../../docs/architecture.md#144-optimization-gate).
   Never provide held-out scenarios or grader files.
4. Review the proposed full file, commit only the target, and record `CAND =
   git rev-parse --short HEAD`.
5. Before evaluation, confirm the diff contains only the target and run the
   skill authoring, routing, and test checks:

   ```powershell
   git diff --name-only $BASE $CAND
   uv run --locked python ci/verify_skill_authoring.py
   uv run --locked python ci/verify_skill_routing.py
   uv run --locked python -m pytest tests -q
   ```

6. Measure with three runs and the fixed model, then compare the results:

   ```powershell
   uv run --locked python -m evals.run <eval> --baseline $BASE --candidate $CAND --include-held-out --runs 3 --model claude-sonnet-5.5
   uv run --locked python -m evals.optimize.compare --target <target> --base $BASE --cand $CAND --results evals/<eval>/results/<stamp> --focus <ids> --min-gain 0.5
   ```

   For a shared instruction, also run the comparison without `--focus` on a
   fresh run of every other evaluation. For a skill or agent, compare only
   evaluations that load it, plus `verification`.
7. Reject stops the experiment. Inconclusive permits one additional three-run
   pass and, if still inconclusive, at most one revised patch. Recommend-accept
   produces a pull request for maintainer review; commit summaries and scores,
   never raw runs.

</details>
