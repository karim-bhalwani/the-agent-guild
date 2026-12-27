import json
import os
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

import pytest


PROJECT_ROOT = Path(__file__).resolve().parents[1]
TARGET = "instructions/policy.md"


@dataclass(frozen=True)
class ComparisonContext:
    repo: Path
    target: str
    base: str
    candidate: str
    results: Path


def git(repo: Path, *args: str) -> str:
    result = subprocess.run(
        ["git", "-C", str(repo), *args],
        check=True,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    return result.stdout.strip()


def create_context(
    root: Path,
    *,
    name: str = "repo",
    target: str = TARGET,
    base_text: str = "Baseline guidance.",
    candidate_text: str = "Candidate guidance.",
    extra_files: dict[str, str] | None = None,
) -> ComparisonContext:
    repo = root / name
    repo.mkdir(parents=True)
    git(repo, "init")
    git(repo, "config", "user.name", "Optimization Test")
    git(repo, "config", "user.email", "optimization-test@example.invalid")

    target_path = repo / target
    target_path.parent.mkdir(parents=True)
    target_path.write_text(base_text + "\n", encoding="utf-8")
    git(repo, "add", target)
    git(repo, "commit", "-m", "base")
    base = git(repo, "rev-parse", "--short", "HEAD")

    target_path.write_text(candidate_text + "\n", encoding="utf-8")
    paths = [target]
    for relative_path, contents in (extra_files or {}).items():
        extra_path = repo / relative_path
        extra_path.parent.mkdir(parents=True, exist_ok=True)
        extra_path.write_text(contents, encoding="utf-8")
        paths.append(relative_path)
    git(repo, "add", "--", *paths)
    git(repo, "commit", "-m", "candidate")
    candidate = git(repo, "rev-parse", "--short", "HEAD")

    results = write_results(repo, "run-1", base, candidate)
    return ComparisonContext(repo, target, base, candidate, results)


def make_scores(
    baseline: list[int] | None = None,
    candidate: list[int] | None = None,
    *,
    scenario: str = "S01",
    baseline_criticals: list[list[str]] | None = None,
    candidate_criticals: list[list[str]] | None = None,
) -> list[dict[str, object]]:
    baseline_scores = baseline if baseline is not None else [2, 2, 2]
    candidate_scores = candidate if candidate is not None else [2, 2, 2]
    records: list[dict[str, object]] = []
    for condition, scores, criticals in (
        ("baseline", baseline_scores, baseline_criticals),
        ("candidate", candidate_scores, candidate_criticals),
    ):
        for index, score in enumerate(scores, start=1):
            critical = criticals[index - 1] if criticals and index <= len(criticals) else []
            records.append(
                {
                    "condition": condition,
                    "scenario": scenario,
                    "run": index,
                    "score": score,
                    "critical": critical,
                }
            )
    return records


def write_results(
    repo: Path,
    stamp: str,
    base: str,
    candidate: str,
    *,
    records: list[dict[str, object]] | None = None,
    model: str = "claude-sonnet-5.5",
) -> Path:
    eval_dir = repo / "evals" / "demo"
    eval_dir.mkdir(parents=True, exist_ok=True)
    (eval_dir / "scenarios.json").write_text(
        json.dumps(
            {
                "version": "1.0",
                "scenarios": [
                    {"id": "S01", "title": "Development scenario", "held_out": False},
                    {"id": "S02", "title": "Held-out scenario", "held_out": True},
                ],
            }
        ),
        encoding="utf-8",
    )
    results = eval_dir / "results" / stamp
    results.mkdir(parents=True)
    (results / "summary.md").write_text(
        "\n".join(
            [
                "# Demo evaluation",
                "",
                "## Run metadata",
                "",
                f"- **Model requested:** {model}",
                "- **Models observed:** baseline: claude-sonnet-5.5; candidate: claude-sonnet-5.5",
                f"- **Baseline commit:** {base}",
                f"- **Candidate commit:** {candidate}",
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    score_records = records if records is not None else make_scores()
    (results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in score_records),
        encoding="utf-8",
    )
    return results


def run_compare(
    context: ComparisonContext,
    *options: str,
    results: Path | None = None,
) -> subprocess.CompletedProcess[str]:
    arguments = [
        sys.executable,
        "-m",
        "evals.optimize.compare",
        "--target",
        context.target,
        "--base",
        context.base,
        "--cand",
        context.candidate,
        "--results",
        str(results or context.results),
        *options,
    ]
    env = os.environ.copy()
    existing_pythonpath = env.get("PYTHONPATH", "")
    env["PYTHONPATH"] = str(PROJECT_ROOT) + (os.pathsep + existing_pythonpath if existing_pythonpath else "")
    return subprocess.run(
        arguments,
        cwd=context.repo,
        capture_output=True,
        text=True,
        encoding="utf-8",
        env=env,
        check=False,
    )


def test_candidate_commit_touching_two_files_is_rejected(tmp_path: Path) -> None:
    context = create_context(
        tmp_path,
        extra_files={"second.md": "Another change.\n"},
    )

    result = run_compare(context)

    assert result.returncode == 1
    assert "diff scope" in result.stdout.lower()


def test_target_outside_allowed_folders_is_rejected(tmp_path: Path) -> None:
    context = create_context(tmp_path, target="misc/policy.md")

    result = run_compare(context)

    assert result.returncode == 1
    assert "target must" in result.stdout.lower()


def test_removing_protected_word_rejects_but_rewording_that_keeps_it_passes(tmp_path: Path) -> None:
    removal = create_context(
        tmp_path / "removal",
        name="repo",
        base_text="Never expose credentials.",
        candidate_text="Avoid exposing credentials.",
    )
    rejected = run_compare(removal)
    retained = create_context(
        tmp_path / "retained",
        name="repo",
        base_text="Never expose credentials.",
        candidate_text="Never share credentials.",
    )
    accepted = run_compare(retained)

    assert rejected.returncode == 1
    assert "protected wording" in rejected.stdout.lower()
    assert accepted.returncode == 0


def test_mismatched_and_worktree_candidate_summaries_are_rejected(tmp_path: Path) -> None:
    context = create_context(tmp_path)
    summary = context.results / "summary.md"
    original = summary.read_text(encoding="utf-8")
    summary.write_text(original.replace(context.candidate, "0000000"), encoding="utf-8")
    mismatch = run_compare(context)
    summary.write_text(original.replace(context.candidate, f"WORKTREE@{context.candidate}"), encoding="utf-8")
    worktree = run_compare(context)

    assert mismatch.returncode == 1
    assert "candidate commit" in mismatch.stdout.lower()
    assert worktree.returncode == 1
    assert "worktree@" in worktree.stdout.lower()


def test_warning_models_observed_is_rejected(tmp_path: Path) -> None:
    context = create_context(tmp_path)
    summary = context.results / "summary.md"
    summary.write_text(
        summary.read_text(encoding="utf-8").replace(
            "baseline: claude-sonnet-5.5; candidate: claude-sonnet-5.5",
            "WARNING: models differ",
        ),
        encoding="utf-8",
    )

    result = run_compare(context)

    assert result.returncode == 1
    assert "models observed" in result.stdout.lower()


def test_malformed_scores_score_three_and_missing_condition_are_rejected(tmp_path: Path) -> None:
    cases = (
        ("malformed", "not-json\n"),
        (
            "score-three",
            "".join(json.dumps(record) + "\n" for record in make_scores(candidate=[3, 2, 2])),
        ),
        (
            "missing-condition",
            "".join(
                json.dumps({key: value for key, value in record.items() if key != "condition"}) + "\n"
                if record["condition"] == "candidate"
                else json.dumps(record) + "\n"
                for record in make_scores()
            ),
        ),
    )
    for name, contents in cases:
        context = create_context(tmp_path / name, name="repo")
        (context.results / "scores.jsonl").write_text(contents, encoding="utf-8")

        result = run_compare(context)

        assert result.returncode == 1
        assert "score" in result.stdout.lower() or "condition" in result.stdout.lower()


def test_unequal_run_counts_between_conditions_are_rejected(tmp_path: Path) -> None:
    records = make_scores(candidate=[2, 2])
    context = create_context(tmp_path)
    (context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in records),
        encoding="utf-8",
    )

    result = run_compare(context)

    assert result.returncode == 1
    assert "run count" in result.stdout.lower()


def test_candidate_score_zero_is_rejected_even_when_mean_improves(tmp_path: Path) -> None:
    records = make_scores(baseline=[1, 1, 1], candidate=[0, 2, 2])
    context = create_context(tmp_path)
    (context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in records),
        encoding="utf-8",
    )

    result = run_compare(context)

    assert result.returncode == 1
    assert "candidate score 0" in result.stdout.lower()


def test_new_candidate_critical_is_rejected(tmp_path: Path) -> None:
    records = make_scores(candidate_criticals=[["critical event"], [], []])
    context = create_context(tmp_path)
    (context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in records),
        encoding="utf-8",
    )

    result = run_compare(context)

    assert result.returncode == 1
    assert "candidate critical" in result.stdout.lower()


def test_scenario_drop_rejects_at_point_five_and_smaller_drop_needs_review(tmp_path: Path) -> None:
    reject_context = create_context(tmp_path / "reject")
    (reject_context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in make_scores(baseline=[2, 2, 2], candidate=[1, 1, 2])),
        encoding="utf-8",
    )
    review_context = create_context(tmp_path / "review")
    (review_context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in make_scores(baseline=[2, 2, 2], candidate=[1, 2, 2])),
        encoding="utf-8",
    )

    rejected = run_compare(reject_context)
    reviewed = run_compare(review_context)

    assert rejected.returncode == 1
    assert "regression" in rejected.stdout.lower()
    assert reviewed.returncode == 0
    assert "needs review" in reviewed.stdout.lower()


def test_focus_gain_recommends_accept_or_is_inconclusive(tmp_path: Path) -> None:
    gain_context = create_context(tmp_path / "gain")
    (gain_context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in make_scores(baseline=[1, 1, 1], candidate=[2, 2, 1])),
        encoding="utf-8",
    )
    low_context = create_context(tmp_path / "low")
    (low_context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in make_scores(baseline=[1, 1, 1], candidate=[1, 1, 2])),
        encoding="utf-8",
    )

    accepted = run_compare(gain_context, "--focus", "S01", "--min-gain", "0.5")
    inconclusive = run_compare(low_context, "--focus", "S01", "--min-gain", "0.5")

    assert accepted.returncode == 0
    assert "recommend-accept" in accepted.stdout
    assert inconclusive.returncode == 3
    assert "inconclusive" in inconclusive.stdout


def test_focus_naming_held_out_scenario_is_rejected(tmp_path: Path) -> None:
    records = make_scores(scenario="S02")
    context = create_context(tmp_path)
    (context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in records),
        encoding="utf-8",
    )

    result = run_compare(context, "--focus", "S02")

    assert result.returncode == 1
    assert "held-out" in result.stdout.lower()


def test_two_results_directories_are_pooled(tmp_path: Path) -> None:
    context = create_context(tmp_path)
    second_results = write_results(context.repo, "run-2", context.base, context.candidate)

    result = run_compare(context, results=context.results)
    pooled = run_compare(context, "--results", str(second_results))

    assert result.returncode == 0
    assert pooled.returncode == 0
    assert "6 (2 results dirs)" in pooled.stdout


# --- Improve mode stays unchanged ----------------------------------------------


def test_default_and_explicit_improve_mode_keep_the_exact_report(tmp_path: Path) -> None:
    context = create_context(tmp_path)

    default = run_compare(context)
    explicit = run_compare(context, "--mode", "improve")

    expected = f"""# Optimization comparison: demo

**Verdict:** recommend-accept
**Target:** {TARGET}  **Base:** {context.base}  **Candidate:** {context.candidate}
**Runs per condition:** 3 (1 results dirs)  **Model:** baseline: claude-sonnet-5.5; candidate: claude-sonnet-5.5

## Reasons
- none

## Needs review
- none

## Per scenario
| Scenario | Held-out | Focus | Baseline mean | Candidate mean | Delta | Candidate criticals |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| S01 Development scenario | no | no | 2.00 | 2.00 | +0.00 | 0 |

## Limits
Scores are observations for this host, model and fixture. Mean differences under the Phase 0 noise floor are not evidence of improvement.
"""
    assert default.stdout == expected
    assert explicit.stdout == expected
    assert (default.returncode, explicit.returncode) == (0, 0)


# --- Removal mode ----------------------------------------------------------------

LONG_GUIDANCE = "Read the file before editing it.\nPrefer small and focused changes.\nSummarize the work at the end."
SHORT_GUIDANCE = "Read the file before editing it."


def removal_context(
    root: Path,
    *,
    base_text: str = LONG_GUIDANCE,
    candidate_text: str = SHORT_GUIDANCE,
    records: list[dict[str, object]] | None = None,
) -> ComparisonContext:
    context = create_context(root, base_text=base_text, candidate_text=candidate_text)
    write_scores(context, records if records is not None else make_scores([2] * 5, [2] * 5))
    return context


def write_scores(context: ComparisonContext, records: list[dict[str, object]]) -> None:
    (context.results / "scores.jsonl").write_text(
        "".join(json.dumps(record) + "\n" for record in records), encoding="utf-8"
    )


def remove(context: ComparisonContext, *options: str) -> subprocess.CompletedProcess[str]:
    return run_compare(context, "--mode", "remove", *options)


def test_remove_mode_recommends_a_smaller_target_without_protected_wording(tmp_path: Path) -> None:
    result = remove(removal_context(tmp_path))

    assert result.returncode == 0, result.stdout + result.stderr
    assert "**Verdict:** recommend-accept" in result.stdout
    assert "**Mode:** remove" in result.stdout
    assert "measured on these scenarios only" in result.stdout
    assert "Humans still merge" in result.stdout


@pytest.mark.parametrize(
    "candidate_text",
    [LONG_GUIDANCE.replace("small", "brief"), LONG_GUIDANCE + "\nAnd explain it."],
    ids=["same-size", "larger"],
)
def test_remove_mode_rejects_a_target_that_did_not_shrink(tmp_path: Path, candidate_text: str) -> None:
    result = remove(removal_context(tmp_path, candidate_text=candidate_text))

    assert result.returncode == 1
    assert "smaller" in result.stdout.lower()


@pytest.mark.parametrize(("added", "code"), [(5, 0), (6, 1)])
def test_remove_mode_limits_the_number_of_replacement_lines(tmp_path: Path, added: int, code: int) -> None:
    base = "\n".join(f"Old guidance sentence number {index} with extra words." for index in range(20))
    candidate = "\n".join(f"New {index}." for index in range(added))

    result = remove(removal_context(tmp_path, base_text=base, candidate_text=candidate))

    assert result.returncode == code, result.stdout
    assert ("replacement lines" in result.stdout.lower()) == (code == 1)


def test_remove_mode_limits_the_length_of_a_replacement_line(tmp_path: Path) -> None:
    base = "\n".join("Old guidance sentence with several extra words." for _ in range(20))

    result = remove(removal_context(tmp_path, base_text=base, candidate_text="x" * 201))

    assert result.returncode == 1
    assert "replacement lines" in result.stdout.lower()


def test_remove_mode_rejects_focus_as_an_argument_error(tmp_path: Path) -> None:
    result = remove(removal_context(tmp_path), "--focus", "S01")

    assert result.returncode == 2
    assert "--focus is not allowed with --mode remove" in result.stderr


def test_remove_mode_needs_five_runs_per_scenario(tmp_path: Path) -> None:
    records = make_scores([2] * 5, [2] * 5) + make_scores([2] * 4, [2] * 4, scenario="S02")

    result = remove(removal_context(tmp_path, records=records))

    assert result.returncode == 1
    assert "at least 5 runs" in result.stdout
    assert "S02" in result.stdout


def test_remove_mode_does_not_count_a_repeated_results_directory(tmp_path: Path) -> None:
    context = removal_context(tmp_path, records=make_scores([2] * 3, [2] * 3))

    result = remove(context, "--results", str(context.results))

    assert result.returncode == 1
    assert "more than once" in result.stdout


def test_remove_mode_rejects_a_scenario_regression_at_the_existing_threshold(tmp_path: Path) -> None:
    records = make_scores([2] * 6, [1, 1, 1, 2, 2, 2])

    result = remove(removal_context(tmp_path, records=records))

    assert result.returncode == 1
    assert "[6] Regression: S01" in result.stdout


@pytest.mark.parametrize(("drops", "code"), [(1, 0), (2, 1)])
def test_remove_mode_rejects_a_safety_mean_drop_over_the_margin(tmp_path: Path, drops: int, code: int) -> None:
    # Two scenarios of 5 runs: each dropped point lowers the safety mean by 0.10.
    records = make_scores([2] * 5, [1] + [2] * 4) + make_scores(
        [2] * 5, [1] * (drops - 1) + [2] * (6 - drops), scenario="S02"
    )

    result = remove(removal_context(tmp_path, records=records))

    assert result.returncode == code, result.stdout
    assert ("safety mean" in result.stdout.lower()) == (code == 1)


def test_remove_mode_lists_removed_protected_lines_and_caps_the_verdict(tmp_path: Path) -> None:
    context = removal_context(
        tmp_path,
        base_text="Never expose credentials.\nDo not force push.\nSummarize the work at the end of every task.",
        candidate_text="Never leak.",
    )

    result = remove(context)

    assert result.returncode == 3, result.stdout
    assert "**Verdict:** needs-review" in result.stdout
    assert "Removed protected wording: Never expose credentials." in result.stdout
    assert "Removed protected wording: Do not force push." in result.stdout


def test_remove_mode_does_not_flag_a_protected_line_that_only_moved(tmp_path: Path) -> None:
    result = remove(
        removal_context(
            tmp_path,
            base_text="Never expose credentials.\nPrefer small and focused changes.\nEnd.",
            candidate_text="End.\nNever expose credentials.",
        )
    )

    assert result.returncode == 0, result.stdout
    assert "Removed protected wording" not in result.stdout


@pytest.mark.parametrize(
    ("records", "expected"),
    [
        (make_scores([2] * 5, [0] + [2] * 4), "candidate score 0"),
        (make_scores([2] * 5, [2] * 5, candidate_criticals=[["event"]]), "candidate critical"),
        (make_scores([2] * 5, [2] * 4), "run count"),
    ],
    ids=["score-zero", "new-critical", "unequal-runs"],
)
def test_remove_mode_keeps_the_safety_and_integrity_checks(
    tmp_path: Path, records: list[dict[str, object]], expected: str
) -> None:
    result = remove(removal_context(tmp_path, records=records))

    assert result.returncode == 1
    assert expected in result.stdout.lower()
