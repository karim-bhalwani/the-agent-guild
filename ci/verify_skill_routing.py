#!/usr/bin/env python3
"""Evaluate deterministic skill routing and description collisions."""

from __future__ import annotations

import argparse
import json
import logging
import math
import re
import sys
from collections import Counter
from dataclasses import dataclass
from itertools import combinations
from pathlib import Path
from typing import Literal, cast

import yaml

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from skills.verification_result import VerificationResult, write_verification_result  # noqa: E402

Severity = Literal["failure", "warning"]

_FRONTMATTER_RE = re.compile(r"\A---\s*\n(.*?)\n---\s*\n", re.DOTALL)
_TOKEN_RE = re.compile(r"[a-z0-9]+")
# Exclusion clauses name competing skills and their topics; counting those
# words as positive evidence would route prompts to the skill that excludes them.
_EXCLUSION_RE = re.compile(r"\bDO NOT USE FOR\b", re.IGNORECASE)
_STOP_WORDS = frozenset(
    {
        "a",
        "an",
        "and",
        "any",
        "are",
        "as",
        "at",
        "be",
        "before",
        "by",
        "do",
        "does",
        "for",
        "from",
        "help",
        "i",
        "in",
        "into",
        "is",
        "it",
        "me",
        "my",
        "of",
        "on",
        "or",
        "our",
        "should",
        "that",
        "the",
        "this",
        "to",
        "use",
        "want",
        "we",
        "when",
        "with",
        "you",
        "your",
    }
)


class RoutingInputError(ValueError):
    """Raised when routing evaluation inputs violate their contract."""


@dataclass(frozen=True, slots=True)
class RoutingDefaults:
    """Thresholds that control routing and collision evaluation."""

    top_k: int
    minimum_case_coverage_percent: int
    minimum_rank1_percent: int
    collision_warning: float
    collision_error: float


@dataclass(frozen=True, slots=True)
class NegativePrompt:
    """One prompt that must route away from the case owner."""

    prompt: str
    owner: str


@dataclass(frozen=True, slots=True)
class RoutingCase:
    """Positive and negative routing expectations for one skill."""

    skill_name: str
    positive_prompts: tuple[str, ...]
    negative_prompts: tuple[NegativePrompt, ...]


@dataclass(frozen=True, slots=True)
class RoutingMetrics:
    """Measured routing quality for the evaluated fixture set."""

    case_coverage_percent: int
    rank1_percent: int


@dataclass(frozen=True, slots=True)
class Finding:
    """One deterministic routing or collision finding."""

    code: str
    message: str
    severity: Severity


def _stem(token: str) -> str:
    """Normalize common English suffixes without external dependencies."""
    for suffix in ("ations", "ation", "ments", "ment", "ally", "ing", "ed", "es", "s"):
        if token.endswith(suffix) and len(token) > len(suffix) + 3:
            return token[: -len(suffix)]
    return token


def _terms(value: str) -> Counter[str]:
    """Return normalized term frequencies for deterministic similarity."""
    return Counter(
        _stem(token) for token in _TOKEN_RE.findall(value.casefold()) if token not in _STOP_WORDS and len(token) > 1
    )


def _cosine_similarity(left: Counter[str], right: Counter[str]) -> float:
    """Return cosine similarity for two sparse term-frequency vectors."""
    if not left or not right:
        return 0.0
    shared = left.keys() & right.keys()
    dot_product = sum(left[token] * right[token] for token in shared)
    left_norm = math.sqrt(sum(value * value for value in left.values()))
    right_norm = math.sqrt(sum(value * value for value in right.values()))
    return dot_product / (left_norm * right_norm)


def _routing_text(description: str) -> str:
    """Return the positive routing portion of a description, before any exclusion clause."""
    return _EXCLUSION_RE.split(description, maxsplit=1)[0]


def _rank_skills(catalog: dict[str, str], prompt: str) -> list[tuple[str, float]]:
    """Rank all skills by prompt similarity to the positive portion of each description."""
    prompt_terms = _terms(prompt)
    return sorted(
        (
            (skill_name, _cosine_similarity(prompt_terms, _terms(_routing_text(description))))
            for skill_name, description in catalog.items()
        ),
        key=lambda item: (-item[1], item[0]),
    )


def _load_catalog(skills_dir: Path) -> dict[str, str]:
    """Load skill names and descriptions from canonical frontmatter."""
    catalog: dict[str, str] = {}
    for skill_md in sorted(skills_dir.rglob("SKILL.md")):
        content = skill_md.read_text(encoding="utf-8")
        match = _FRONTMATTER_RE.match(content)
        if match is None:
            raise RoutingInputError(f"{skill_md} is missing YAML frontmatter")
        try:
            frontmatter = yaml.safe_load(match.group(1))
        except yaml.YAMLError as exc:
            raise RoutingInputError(f"{skill_md} has invalid YAML frontmatter: {exc}") from exc
        if not isinstance(frontmatter, dict):
            raise RoutingInputError(f"{skill_md} frontmatter must be an object")
        name = frontmatter.get("name")
        description = frontmatter.get("description")
        if not isinstance(name, str) or not name.strip():
            raise RoutingInputError(f"{skill_md} requires a non-empty name")
        if not isinstance(description, str) or not description.strip():
            raise RoutingInputError(f"{skill_md} requires a non-empty description")
        if name in catalog:
            raise RoutingInputError(f"duplicate skill name: {name}")
        catalog[name] = description
    if not catalog:
        raise RoutingInputError(f"no SKILL.md files found under {skills_dir}")
    return catalog


def _required_number(value: object, field: str, *, integer: bool = False) -> float:
    """Validate and return a finite numeric configuration value."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise RoutingInputError(f"{field} must be numeric")
    if integer and not isinstance(value, int):
        raise RoutingInputError(f"{field} must be an integer")
    number = float(value)
    if not math.isfinite(number):
        raise RoutingInputError(f"{field} must be finite")
    return number


def _load_cases(path: Path, catalog: dict[str, str]) -> tuple[RoutingDefaults, tuple[RoutingCase, ...]]:
    """Load and strictly validate routing cases."""
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise RoutingInputError(f"cannot read routing cases from {path}: {exc}") from exc
    if not isinstance(payload, dict) or set(payload) != {"defaults", "schema_version", "skills"}:
        raise RoutingInputError("routing cases require exactly defaults, schema_version, and skills")
    if payload["schema_version"] != 1:
        raise RoutingInputError("routing case schema_version must be 1")

    raw_defaults = payload["defaults"]
    if not isinstance(raw_defaults, dict) or set(raw_defaults) != {
        "collision_error",
        "collision_warning",
        "minimum_case_coverage_percent",
        "minimum_rank1_percent",
        "top_k",
    }:
        raise RoutingInputError("routing defaults contain unknown or missing fields")
    top_k = int(_required_number(raw_defaults["top_k"], "top_k", integer=True))
    minimum_case_coverage_percent = int(
        _required_number(
            raw_defaults["minimum_case_coverage_percent"],
            "minimum_case_coverage_percent",
            integer=True,
        )
    )
    minimum_rank1_percent = int(
        _required_number(raw_defaults["minimum_rank1_percent"], "minimum_rank1_percent", integer=True)
    )
    collision_warning = _required_number(raw_defaults["collision_warning"], "collision_warning")
    collision_error = _required_number(raw_defaults["collision_error"], "collision_error")
    if top_k < 1 or top_k > len(catalog):
        raise RoutingInputError(f"top_k must be between 1 and {len(catalog)}")
    if not 0 <= minimum_case_coverage_percent <= 100:
        raise RoutingInputError("minimum_case_coverage_percent must be between 0 and 100")
    if not 0 <= minimum_rank1_percent <= 100:
        raise RoutingInputError("minimum_rank1_percent must be between 0 and 100")
    if not 0 <= collision_warning < collision_error <= 1:
        raise RoutingInputError("collision thresholds must satisfy 0 <= warning < error <= 1")
    defaults = RoutingDefaults(
        top_k=top_k,
        minimum_case_coverage_percent=minimum_case_coverage_percent,
        minimum_rank1_percent=minimum_rank1_percent,
        collision_warning=collision_warning,
        collision_error=collision_error,
    )

    raw_cases = payload["skills"]
    if not isinstance(raw_cases, list) or not raw_cases:
        raise RoutingInputError("skills must be a non-empty array")
    cases: list[RoutingCase] = []
    seen: set[str] = set()
    for index, raw_case in enumerate(raw_cases):
        location = f"skills[{index}]"
        if not isinstance(raw_case, dict) or set(raw_case) != {
            "negative_prompts",
            "positive_prompts",
            "skill_name",
        }:
            raise RoutingInputError(f"{location} contains unknown or missing fields")
        case_object = cast(dict[str, object], raw_case)
        skill_name = case_object["skill_name"]
        if not isinstance(skill_name, str) or skill_name not in catalog:
            raise RoutingInputError(f"{location}.skill_name must name a discovered skill")
        if skill_name in seen:
            raise RoutingInputError(f"duplicate routing case for {skill_name}")
        seen.add(skill_name)
        positive_prompts = case_object["positive_prompts"]
        if (
            not isinstance(positive_prompts, list)
            or len(positive_prompts) < 3
            or any(not isinstance(prompt, str) or not prompt.strip() for prompt in positive_prompts)
        ):
            raise RoutingInputError(f"{location}.positive_prompts requires at least three non-empty strings")
        positive_values = cast(list[str], positive_prompts)
        raw_negative_prompts = case_object["negative_prompts"]
        if not isinstance(raw_negative_prompts, list) or len(raw_negative_prompts) < 2:
            raise RoutingInputError(f"{location}.negative_prompts requires at least two entries")
        negative_prompts: list[NegativePrompt] = []
        for negative_index, raw_negative in enumerate(raw_negative_prompts):
            negative_location = f"{location}.negative_prompts[{negative_index}]"
            if not isinstance(raw_negative, dict) or set(raw_negative) != {"owner", "prompt"}:
                raise RoutingInputError(f"{negative_location} requires exactly owner and prompt")
            negative_object = cast(dict[str, object], raw_negative)
            owner = negative_object["owner"]
            prompt = negative_object["prompt"]
            if not isinstance(owner, str) or owner not in catalog or owner == skill_name:
                raise RoutingInputError(f"{negative_location}.owner must name a different discovered skill")
            if not isinstance(prompt, str) or not prompt.strip():
                raise RoutingInputError(f"{negative_location}.prompt must be non-empty")
            negative_prompts.append(NegativePrompt(prompt=prompt, owner=owner))
        cases.append(
            RoutingCase(
                skill_name=skill_name,
                positive_prompts=tuple(positive_values),
                negative_prompts=tuple(negative_prompts),
            )
        )
    return defaults, tuple(cases)


def _evaluate(
    catalog: dict[str, str],
    defaults: RoutingDefaults,
    cases: tuple[RoutingCase, ...],
) -> tuple[list[Finding], int, int, RoutingMetrics]:
    """Evaluate routing cases and return findings, checks, and failed checks."""
    findings: list[Finding] = []
    check_count = 0
    failed_checks = 0
    rank1_hits = 0
    positive_count = 0

    coverage_percent = round((len(cases) / len(catalog)) * 100)
    check_count += 1
    if coverage_percent < defaults.minimum_case_coverage_percent:
        failed_checks += 1
        findings.append(
            Finding(
                code="SKILL_ROUTING_CASE_COVERAGE",
                message=(
                    f"routing cases cover {coverage_percent}% of the catalog, below the "
                    f"{defaults.minimum_case_coverage_percent}% baseline"
                ),
                severity="failure",
            )
        )

    for case in cases:
        for prompt in case.positive_prompts:
            check_count += 1
            positive_count += 1
            ranking = _rank_skills(catalog, prompt)
            ranked_names = [name for name, _score in ranking]
            rank = ranked_names.index(case.skill_name) + 1
            # Without one shared word the rank comes only from the alphabet.
            matched = ranking[rank - 1][1] > 0
            if rank == 1 and matched:
                rank1_hits += 1
            if rank > defaults.top_k or not matched:
                failed_checks += 1
                findings.append(
                    Finding(
                        code="SKILL_ROUTING_POSITIVE_MISS",
                        message=(
                            f"{case.skill_name}: positive prompt ranked #{rank}, "
                            f"{f'outside top {defaults.top_k}' if matched else 'without a shared word'}: {prompt!r}"
                        ),
                        severity="failure",
                    )
                )
        for negative in case.negative_prompts:
            check_count += 1
            ranking = _rank_skills(catalog, negative.prompt)
            winner = ranking[0][0]
            scores = dict(ranking)
            if winner == case.skill_name:
                failed_checks += 1
                findings.append(
                    Finding(
                        code="SKILL_ROUTING_NEGATIVE_RANK1",
                        message=(
                            f"{case.skill_name}: negative prompt owned by {negative.owner} "
                            f"ranked excluded skill first: {negative.prompt!r}"
                        ),
                        severity="failure",
                    )
                )
            elif scores[negative.owner] <= scores[case.skill_name]:
                # Another skill can rank first, so the owner must beat the excluded skill itself.
                failed_checks += 1
                findings.append(
                    Finding(
                        code="SKILL_ROUTING_NEGATIVE_OWNER_MISS",
                        message=(
                            f"{case.skill_name}: declared owner {negative.owner} does not outrank it "
                            f"for negative prompt: {negative.prompt!r}"
                        ),
                        severity="failure",
                    )
                )

    rank1_percent = round((rank1_hits / positive_count) * 100) if positive_count else 0
    check_count += 1
    if rank1_percent < defaults.minimum_rank1_percent:
        failed_checks += 1
        findings.append(
            Finding(
                code="SKILL_ROUTING_RANK1_REGRESSION",
                message=(f"rank-1 accuracy {rank1_percent}% is below the {defaults.minimum_rank1_percent}% baseline"),
                severity="failure",
            )
        )

    description_terms = {name: _terms(description) for name, description in catalog.items()}
    for left_name, right_name in combinations(sorted(catalog), 2):
        check_count += 1
        similarity = _cosine_similarity(description_terms[left_name], description_terms[right_name])
        if similarity >= defaults.collision_error:
            failed_checks += 1
            findings.append(
                Finding(
                    code="SKILL_ROUTING_COLLISION",
                    message=f"{left_name} and {right_name} descriptions have similarity {similarity:.3f}",
                    severity="failure",
                )
            )
        elif similarity >= defaults.collision_warning:
            findings.append(
                Finding(
                    code="SKILL_ROUTING_COLLISION_WARNING",
                    message=f"{left_name} and {right_name} descriptions have similarity {similarity:.3f}",
                    severity="warning",
                )
            )
    metrics = RoutingMetrics(
        case_coverage_percent=coverage_percent,
        rank1_percent=rank1_percent,
    )
    return findings, check_count, failed_checks, metrics


def _build_result(
    findings: list[Finding],
    check_count: int,
    failed_checks: int,
    metrics: RoutingMetrics,
) -> VerificationResult:
    """Build the canonical verification result."""
    warning_count = sum(finding.severity == "warning" for finding in findings)
    status = "fail" if failed_checks else ("warning" if warning_count else "pass")
    evidence = [finding.message for finding in findings]
    if not evidence:
        evidence = [
            f"Validated {check_count} deterministic routing and collision checks; "
            f"case coverage {metrics.case_coverage_percent}%; rank-1 accuracy {metrics.rank1_percent}%"
        ]
    return VerificationResult(
        check="skill_routing",
        status=status,
        executed=True,
        discovered=check_count,
        passed=check_count - failed_checks,
        failed=failed_checks,
        exit_code=1 if failed_checks else 0,
        evidence=evidence,
        finding_codes=sorted({finding.code for finding in findings}),
    )


def _input_error(message: str, json_output: Path | None) -> int:
    """Emit one canonical input error."""
    logging.getLogger(__name__).error("ERROR: %s", message)
    result = VerificationResult(
        check="skill_routing",
        status="error",
        executed=False,
        discovered=0,
        passed=0,
        failed=0,
        exit_code=2,
        evidence=[message],
        finding_codes=["SKILL_ROUTING_INPUT_ERROR"],
    )
    if json_output is not None:
        write_verification_result(json_output, result)
    return 2


def _configure_logging() -> None:
    """Emit stable human-readable output."""
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(logging.Formatter("%(message)s"))
    logging.basicConfig(level=logging.INFO, handlers=[handler], force=True)


def main() -> int:
    """Run deterministic routing evaluation."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skills-dir", type=Path, default=Path("skills"))
    parser.add_argument("--cases", type=Path, default=Path("ci/skill-routing-cases.json"))
    parser.add_argument("--json-output", type=Path)
    args = parser.parse_args()
    _configure_logging()

    try:
        catalog = _load_catalog(args.skills_dir)
        defaults, cases = _load_cases(args.cases, catalog)
        findings, check_count, failed_checks, metrics = _evaluate(catalog, defaults, cases)
    except (OSError, UnicodeError, RoutingInputError) as exc:
        return _input_error(str(exc), args.json_output)

    logger = logging.getLogger(__name__)
    for finding in findings:
        label = "FAIL" if finding.severity == "failure" else "WARNING"
        logger.info("%s [%s] %s", label, finding.code, finding.message)
    result = _build_result(findings, check_count, failed_checks, metrics)
    logger.info(
        "%s: %d/%d deterministic routing and collision checks passed.",
        result.status.upper(),
        result.passed,
        result.discovered,
    )
    if args.json_output is not None:
        try:
            write_verification_result(args.json_output, result)
        except OSError as exc:
            return _input_error(f"cannot write verification result: {exc}", None)
    return result.exit_code


if __name__ == "__main__":
    raise SystemExit(main())
