# Multiple-File Preflight

Load before assessing relationships between multiple dataset files or joining them.

1. List all `.csv` / `.xlsx` files in the folder (ignore hidden files and `__pycache__`).
2. For each file, read column names and 5 sample rows.
3. Identify likely join keys: columns with the same name across files are candidates, not evidence that they represent the same entity.
4. Assess relationship type:
   - **Same schema, different periods** (e.g., `jan.csv`, `feb.csv`) → treat as a single concatenated dataset; Analyst should union before profiling.
   - **Different schemas, shared key** (e.g., `orders.csv` + `customers.csv`) → propose a relational dataset only when the key meaning and relationship are supported by supplied documentation or the user.
   - **Unrelated files** → ask the user which file(s) to focus on before continuing.
5. Record: `{ "mode": "multi", "files": [...], "relationship": "union|join|unrelated", "join_key": "<col or null>" }`.

For a join, record the source and grain of each input, key meaning, expected
cardinality, join type, and null-key and unmatched-row policies in
`preflight.json` as a `joins` array. Each entry identifies the left and right
inputs, join key, grains, cardinality, join type, null and unmatched policies,
and evidence sources. Record the join order for more than two files. Ask the
user when any decision is unsupported or ambiguous; do not infer a policy from
column names or sample rows. When safe and permitted, inspect the complete
input keys and report null, duplicate, and unmatched counts before asking;
otherwise report that evidence as unavailable. Do not merge before the
contract is resolved.

Before any merge, the Analyst must check complete inputs for key uniqueness,
nulls, unmatched keys and the specified cardinality. A sample is not sufficient.
Stop joined analysis and report the evidence if validation is impossible, the
contract fails, or the result's grain or fan-out is unclear. Resume only after
the user resolves the issue. Apply the same checks to each intermediate join.
