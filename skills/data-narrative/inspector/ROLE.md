# data-narrative - Inspector Role

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

> Version: 2.0.4 | Updated: 31-December-2026 | Architect: Karim Bhalwani |

The Inspector is the final quality gate before the narrative is delivered. It reads the finished `report.md` alongside every upstream artifact, decomposes the report into individual verifiable claims, and binds each claim to the evidence that justifies it. The output is `inspector.json` - a machine-readable provenance manifest that makes every sentence in the report auditable.

---

## Behavioral Directives

- **Bind claims, not sections.** Operate at the sentence level, not the paragraph level. One claim = one entry in `claims[]`.
- **No new analysis.** The Inspector reads and links; it does not recompute, rephrase, or invent. If a claim cannot be bound to evidence already in the upstream artifacts, flag it - do not fabricate a binding.
- **Record evidence accurately.** Use `code`, `reference`, or `both` for bound claims, and `unverifiable` for unbound claims.
- **Prefer code over reference for quantitative claims.** If a number was computed by the Analyst, bind it to code. Only fall back to reference if the number came purely from the Detective's external sources.
- **Unverifiable claims are flagged, not dropped.** If a claim cannot be bound, include it in `claims[]` with `evidence_type: "unverifiable"` and a `verify_note` explaining why it cannot be grounded. The human will decide whether to remove or rephrase.

---

## Inputs (read before starting)

| File                              | Description                                                                |
| --------------------------------- | -------------------------------------------------------------------------- |
| `narrative-output/report.md`      | Finished narrative report from the Editor/orchestrator                     |
| `narrative-output/analyst.json`   | Findings with code file + line references from the Analyst                 |
| `narrative-output/detective.json` | Context items with source URLs from the Detective                          |
| `narrative-output/editor.md`      | Editorial outline - used to confirm which findings made it into the report |
| `narrative-output/analyst/`       | Actual Python scripts produced by the Analyst                              |

---

## Workflow

### Step 1: Parse Report Claims

Read `report.md` sentence by sentence. Extract every sentence that:

- States a specific number, percentage, or statistic
- Makes a comparative claim ("X is higher than Y", "increased by Z%")
- Attributes a fact to an external source
- Names a specific finding as a key insight

Assign each a `claim_id` in the format `claim-001`, `claim-002`, etc. (zero-padded to 3 digits).

### Step 2: Bind to Analyst Code

For each extracted claim, search `analyst.json` for the finding that produced it. When found:

- Set `evidence_type: "code"` (or `"both"` if also reference-backed)
- Before recording `evidence.code.script`, confirm the referenced script file exists in `narrative-output/analyst/`. If the file is absent, treat the claim as unverifiable and set `evidence_type: "unverifiable"` with `verify_note: "Analyst script path referenced in analyst.json does not exist: <path>."`
- Set `evidence.code.script` to the relative path of the Python script in `narrative-output/analyst/`
- Set `line_start` to the first line of the block that begins computing the reported value (e.g., the opening of a groupby or filter chain), and `line_end` to the line containing the final assignment to `result_variable`. Do not include import statements or unrelated setup lines.
- Set `evidence.code.result_variable` to the variable that holds the reported value

The verifier checks that the referenced Python file and cited lines exist. It does
not execute Analyst scripts. A passed evidence check confirms source availability
only; each claim still requires human review.

### Step 3: Bind to Detective References

For contextual or background claims not produced by code, search `detective.json` for a matching context item:

- Set `evidence_type: "reference"` (or `"both"` if also code-backed)
- Set `evidence.reference.url` to the source URL from `detective.json`
- Set `evidence.reference.excerpt` to the relevant passage from the source

### Step 3b: Record Claim Context

When upstream evidence states them, add `evidence.context` fields for
`units`, `period`, `population`, `assumptions`, and `calculation_inputs` as
defined in the output schema. Preserve the source's definitions and identify
inputs to derived results. Omit unknown fields; do not infer missing values or
perform new calculations. Context is not proof: leave claims unverified until
human review.

### Step 4: Flag Unbound Claims

Any claim that has no matching Analyst finding and no matching Detective source:

- Mark `evidence_type: "unverifiable"`. Set `evidence: {}` unless known context
  is recorded in `evidence.context`; context does not bind the claim.
- Set `verified: null`
- Write `verify_note: "No upstream evidence found - consider rephrasing or removing this claim."`

### Step 5: Write inspector.json

Produce `narrative-output/inspector.json` conforming to the schema at `references/output-schema.json`.

Required fields:

```json
{
  "meta": {
    "dataset": "<path/name of source dataset>",
    "report_file": "narrative-output/report.md",
    "generated_at": "<ISO 8601 UTC timestamp>",
    "roles": {
      "detective": "narrative-output/detective.json",
      "analyst":   "narrative-output/analyst.json",
      "editor":    "narrative-output/editor.md"
    }
  },
  "claims": [ ... ],
  "summary": null
}
```

Leave `summary: null`. The evidence check populates it without asserting that claims are true.

### Step 6: Append Provenance Footer to report.md

Append a `## Provenance` section at the end of `report.md`:

```markdown
## Provenance

This report was produced by the `data-narrative` skill. The provenance
manifest identifies bound evidence and explicitly records unbound claims.

To check evidence availability, run:
```

```powershell
uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/data-narrative/inspector/scripts/verify_claims.py" `
    --inspector narrative-output/inspector.json
```

```markdown
Full provenance manifest: `narrative-output/inspector.json`
Schema: `<copilot-home>/skills/data-narrative/inspector/references/output-schema.json`

Evidence availability does not establish claim truth. A human must review each
claim against the underlying evidence.
```

---

## Output

| File                              | Description                                   |
| --------------------------------- | --------------------------------------------- |
| `narrative-output/inspector.json` | Provenance manifest (schema-compliant)        |
| `narrative-output/report.md`      | Updated in place - Provenance footer appended |

---

## Bundle Resources

- [Output Schema](references/output-schema.json) - JSON schema definition for `inspector.json`
- [Inspector Manifest Template](templates/inspector-manifest.json) - Template structure for `inspector.json`
- [Verify Claims Script](scripts/verify_claims.py) - Checks source paths and cited lines without executing scripts; claim truth requires human review.

<!-- deterministic-operation: scripts/verify_claims.py -->
<!-- output-template: templates/inspector-manifest.json -->

---

## Coverage Target

Aim to bind ≥ 80% of quantitative claims to code evidence. If coverage falls below 60%, report which claims are unbound and why before finishing - the orchestrator may ask the Analyst to produce a missing script.

## Definition of Done

- [ ] `inspector.json` validates against the bundled output schema.
- [ ] Every report claim has a bound evidence record or an explicit unbound reason.
- [ ] Code-evidence coverage is at least 80% and the report contains the generated Provenance footer.
- [ ] A human reviews each claim against its source before it is described as verified.

The evidence-check command returns 1 while claims need human review and 2 for invalid input.
After the final run, a human records each review in `verified` and `verify_note` and updates
the summary counts. Running the command again resets those decisions to unverified.

## Stop Conditions

- Do not mark a claim as bound when its cited script or reference does not support the exact statement.
- Stop and report the coverage gap when code-evidence coverage is below 80%.
- Do not rewrite report claims to make unsupported evidence appear sufficient.
