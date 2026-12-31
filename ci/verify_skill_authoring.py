#!/usr/bin/env python3
"""Validate canonical skill authoring rules with stable human and JSON output.

Compatibility mode reports legacy authoring gaps as warnings and exits zero.
Strict mode treats those gaps as failures for new or migrated skills. Structural
input errors fail in both modes; body-size and progressive-disclosure findings
are advisory in both modes.
"""

from __future__ import annotations

import argparse
import logging
import re
import sys
from dataclasses import dataclass
from pathlib import Path, PurePosixPath
from typing import Literal
from urllib.parse import unquote, urlsplit

import yaml
from yaml.nodes import MappingNode, ScalarNode


_REPO_ROOT = Path(__file__).resolve().parents[1]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from skills.verification_result import VerificationResult, write_verification_result  # noqa: E402


Mode = Literal["compatibility", "strict"]
Severity = Literal["failure", "warning"]

BUNDLE_DIRECTORIES = ("assets", "references", "scripts", "templates")
BODY_LINE_WARNING = 500
PROGRESSIVE_DISCLOSURE_LINE_WARNING = 200

_FRONTMATTER_RE = re.compile(r"\A---\s*\n(.*?)\n---\s*\n", re.DOTALL)
_MARKDOWN_LINK_RE = re.compile(r"(?<!!)\[[^\]]*\]\(([^)]+)\)")
_FENCED_BLOCK_RE = re.compile(r"^```(?P<language>[\w+-]*)\s*\n(?P<body>.*?)^```\s*$", re.MULTILINE | re.DOTALL)
_HEADING_RE = re.compile(r"^#{2,4}\s+(?P<title>.+?)\s*$", re.MULTILINE)
_HEADING_NUMBER_RE = re.compile(r"^\d+(?:\.\d+)*[.)]?\s+")
_SCRIPT_LANGUAGES = frozenset({"bash", "javascript", "js", "powershell", "ps1", "python", "sh", "shell"})
_TEMPLATE_LANGUAGES = frozenset({"html", "json", "markdown", "md", "toml", "xml", "yaml", "yml"})
_COMPLETION_HEADINGS = frozenset(
    {
        "acceptance criteria",
        "definition of done",
        "exit criteria",
        "outputs",
        "outputs & deliverables",
        "quality gate",
        "success criteria",
        "validation",
        "verification",
    }
)
_MISUSE_HEADINGS = frozenset(
    {
        "common pitfalls",
        "common rationalizations",
        "common traps",
        "constraints",
        "fail closed",
        "failure modes",
        "red flags",
        "stop conditions",
        "when not to use",
    }
)
_DECLARATION_PATTERNS = {
    "deterministic-operation": re.compile(
        r"<!--\s*deterministic-operation:\s*([^>]+?)\s*-->",
        re.IGNORECASE,
    ),
    "output-template": re.compile(
        r"<!--\s*output-template:\s*([^>]+?)\s*-->",
        re.IGNORECASE,
    ),
}
_IGNORED_BUNDLE_PARTS = frozenset({".gitkeep", "__pycache__"})
_SKILL_NAME_RE = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*")
NAME_MAX_LENGTH = 64
COMPATIBILITY_MAX_LENGTH = 500
_BOOLEAN_FLAGS = ("user-invocable", "disable-model-invocation")
_MISSPELLED_FLAGS = {
    "disable_model_invocation": "disable-model-invocation",
    "user-invokable": "user-invocable",
    "user_invocable": "user-invocable",
}
_FENCE_LINE_RE = re.compile(r"^ {0,3}(?P<fence>`{3,}|~{3,})(?P<info>.*)$")
_HEADING_LINE_RE = re.compile(r"^(?P<marks>#{2,4})\s+(?P<title>.+?)\s*$")
_EXPLICIT_LOAD_MARKER = "★"
_SKILL_PATH_RE = re.compile(r"skills/(?P<name>[a-z0-9-]+)/SKILL\.md")
_DEPENDENCIES_SECTION_RE = re.compile(r"^## Dependencies\s*$\n(?P<text>.*?)(?=^## |\Z)", re.MULTILINE | re.DOTALL)
_ALWAYS_LOAD_RE = re.compile(
    r"\bload (?:the following|these|all)\b[^.:\n]*\b(?:before (?:using this skill|starting)|first)\b", re.IGNORECASE
)
_TEXT_SUFFIXES = frozenset({".json", ".md", ".ps1", ".py", ".txt", ".yaml", ".yml"})
_OLD_PROBLEM_DETAILS_RE = re.compile(r"\bRFC[ -]?7807\b", re.IGNORECASE)
_OWASP_LABEL_RE = re.compile(r"\bA(?P<number>0[1-9]|1[01])(?::2025)?[:*\s-]+(?P<title>[A-Za-z][A-Za-z -]*)")
# OWASP Top 10:2025 number for the start of each category name. None marks a 2021 category that is gone.
_OWASP_2025_NUMBERS: dict[str, int | None] = {
    "broken access": 1,
    "security misconfig": 2,
    "misconfig": 2,
    "software supply chain": 3,
    "cryptographic": 4,
    "injection": 5,
    "insecure design": 6,
    "auth": 7,
    "software or data": 8,
    "data integrity": 8,
    "security logging": 9,
    "logging": 9,
    "mishandling": 10,
    "vulnerable": None,
    "server-side request": None,
    "ssrf": None,
}
_OWASP_AGENTIC_LABEL_RE = re.compile(r"\bASI(?P<number>0[1-9]|10)(?::2026)?[:*|\s-]+(?P<title>[A-Za-z][A-Za-z &-]*)")
# OWASP Agentic Top 10 (2026) number for the start of each category name. None marks a name OWASP never published.
_OWASP_AGENTIC_NUMBERS: dict[str, int | None] = {
    "agent goal hijack": 1,
    "tool misuse": 2,
    "identity & privilege": 3,
    "identity and privilege": 3,
    "agentic supply chain": 4,
    "supply chain": 4,
    "unexpected code": 5,
    "memory & context": 6,
    "memory and context": 6,
    "insecure inter-agent": 7,
    "cascading failures": 8,
    "human-agent trust": 9,
    "rogue agents": 10,
    "broken agent authentication": None,
    "lack of human oversight": None,
    "agent communication manipulation": None,
    "unmonitored agent": None,
}
_OWASP_2021_NAMES = (
    "vulnerable and outdated components",
    "identification and authentication failures",
    "software and data integrity failures",
    "security logging and monitoring failures",
)


class _SkillFrontmatterLoader(yaml.SafeLoader):
    yaml_implicit_resolvers = {
        first: [(tag, resolver) for tag, resolver in resolvers if tag != "tag:yaml.org,2002:bool"]
        for first, resolvers in yaml.SafeLoader.yaml_implicit_resolvers.items()
    }


_SkillFrontmatterLoader.add_implicit_resolver(
    "tag:yaml.org,2002:bool",
    re.compile(r"^(?:true|false)$", re.IGNORECASE),
    list("tTfF"),
)


@dataclass(frozen=True, slots=True)
class Finding:
    """One stable, sortable authoring finding."""

    code: str
    location: str
    message: str
    severity: Severity


def _relative_location(skills_dir: Path, path: Path) -> str:
    """Return a stable POSIX location relative to the skills root."""
    return path.relative_to(skills_dir).as_posix()


def _authoring_severity(mode: Mode) -> Severity:
    """Promote migration-oriented authoring rules only in strict mode."""
    return "failure" if mode == "strict" else "warning"


def _parse_frontmatter(content: str) -> tuple[dict[str, object] | None, str]:
    """Parse frontmatter and return it with the Markdown body."""
    match = _FRONTMATTER_RE.match(content)
    if match is None:
        return None, content
    try:
        frontmatter = match.group(1)
        node = yaml.compose(frontmatter, Loader=_SkillFrontmatterLoader)
        if isinstance(node, MappingNode):
            keys: set[str] = set()
            for key_node, _ in node.value:
                if isinstance(key_node, ScalarNode):
                    if key_node.value in keys:
                        return None, content[match.end() :]
                    keys.add(key_node.value)
        parsed = yaml.load(frontmatter, Loader=_SkillFrontmatterLoader)
    except yaml.YAMLError:
        return None, content[match.end() :]
    if not isinstance(parsed, dict):
        return None, content[match.end() :]
    return parsed, content[match.end() :]


def _normalize_local_target(raw_target: str) -> str | None:
    """Normalize a local Markdown link target to a safe POSIX path."""
    target = raw_target.strip()
    if target.startswith("<") and target.endswith(">"):
        target = target[1:-1]
    split = urlsplit(target)
    if split.scheme or split.netloc or not split.path:
        return None
    decoded = unquote(split.path).replace("\\", "/")
    normalized = PurePosixPath(decoded.removeprefix("./"))
    if normalized.is_absolute() or ".." in normalized.parts:
        return None
    return normalized.as_posix()


def _linked_bundle_paths(content: str) -> set[str]:
    """Return normalized Markdown links that target canonical bundle directories."""
    linked_paths: set[str] = set()
    for raw_target in _MARKDOWN_LINK_RE.findall(content):
        target = _normalize_local_target(raw_target)
        if target is not None and PurePosixPath(target).parts[0] in BUNDLE_DIRECTORIES:
            linked_paths.add(target)
    return linked_paths


def _bundled_files(skill_dir: Path) -> list[Path]:
    """Return author-owned files under optional bundle directories."""
    files: list[Path] = []
    for directory_name in BUNDLE_DIRECTORIES:
        directory = skill_dir / directory_name
        if not directory.is_dir():
            continue
        for path in directory.rglob("*"):
            relative_parts = path.relative_to(skill_dir).parts
            if (
                path.is_file()
                and path.suffix != ".pyc"
                and not any(part in _IGNORED_BUNDLE_PARTS for part in relative_parts)
            ):
                files.append(path)
    return sorted(files, key=lambda path: path.relative_to(skill_dir).as_posix())


def _semantic_headings(body: str) -> set[str]:
    """Return normalized workflow headings from a skill body."""
    headings: set[str] = set()
    for match in _HEADING_RE.finditer(body):
        title = match.group("title").strip().strip("`").casefold()
        headings.add(_HEADING_NUMBER_RE.sub("", title))
    return headings


def _duplicate_headings(body: str) -> list[str]:
    """Return headings that repeat under the same parent, ignoring fenced text."""
    fence = ""
    parents: dict[int, str] = {}
    counts: dict[tuple[str, ...], int] = {}
    titles: dict[tuple[str, ...], str] = {}
    for line in body.splitlines():
        fence_match = _FENCE_LINE_RE.match(line)
        if fence:
            closes = fence_match is not None and fence_match["fence"].startswith(fence)
            if closes and not fence_match["info"].strip():
                fence = ""
            continue
        if fence_match is not None:
            fence = fence_match["fence"]
            continue
        heading = _HEADING_LINE_RE.match(line)
        if heading is None:
            continue
        level = len(heading["marks"])
        title = _HEADING_NUMBER_RE.sub("", heading["title"].strip("`"))
        parents = {parent: name for parent, name in parents.items() if parent < level}
        parents[level] = title.casefold()
        key = (str(level), *parents.values())
        counts[key] = counts.get(key, 0) + 1
        titles.setdefault(key, title)
    return [titles[key] for key, count in counts.items() if count > 1]


def _disables_model_invocation(skill_md: Path) -> bool:
    """Return whether a skill exists and only loads when it is named."""
    if not skill_md.is_file():
        return False
    frontmatter, _ = _parse_frontmatter(skill_md.read_text(encoding="utf-8"))
    return frontmatter is not None and frontmatter.get("disable-model-invocation") is True


def _false_flag_claims(body: str, skills_dir: Path) -> list[str]:
    """Return skills marked for explicit loading whose frontmatter does not say so."""
    named = {
        match["name"]
        for line in body.splitlines()
        if _EXPLICIT_LOAD_MARKER in line
        for match in _SKILL_PATH_RE.finditer(line)
    }
    return sorted(name for name in named if not _disables_model_invocation(skills_dir / name / "SKILL.md"))


def _superseded_standard(line: str) -> str | None:
    """Return a correction when a line cites a replaced standard without dating it, or a wrong category name."""
    if _OLD_PROBLEM_DETAILS_RE.search(line) and "9457" not in line:
        return "RFC 7807 is obsolete; cite RFC 9457"
    if "2021" in line:
        return None
    lowered = line.casefold()
    if any(name in lowered for name in _OWASP_2021_NAMES):
        return "OWASP Top 10:2021 category name; use the 2025 name"
    for label in _OWASP_LABEL_RE.finditer(line):
        number = int(label["number"])
        title = label["title"].casefold()
        expected = next((value for name, value in _OWASP_2025_NUMBERS.items() if title.startswith(name)), number)
        if number > 10 or expected != number:
            return f"'{label.group().strip()}' does not match OWASP Top 10:2025"
    for label in _OWASP_AGENTIC_LABEL_RE.finditer(line):
        number = int(label["number"])
        title = label["title"].casefold()
        expected = next((value for name, value in _OWASP_AGENTIC_NUMBERS.items() if title.startswith(name)), number)
        if expected != number:
            return f"'{label.group().strip()}' does not match the OWASP Agentic Top 10 (2026)"
    return None


def _contradiction_findings(skill_md: Path, body: str, skills_dir: Path, mode: Mode) -> list[Finding]:
    """Report text that contradicts itself, another skill, or a current standard."""
    severity = _authoring_severity(mode)
    location = _relative_location(skills_dir, skill_md)
    findings = [
        Finding(
            code="SKILL_AUTHORING_DUPLICATE_HEADING",
            location=location,
            message=f"heading '{title}' appears more than once under the same parent; keep one",
            severity=severity,
        )
        for title in _duplicate_headings(body)
    ]
    findings.extend(
        Finding(
            code="SKILL_AUTHORING_FALSE_FLAG_CLAIM",
            location=location,
            message=f"{_EXPLICIT_LOAD_MARKER} marks '{name}', which does not set disable-model-invocation: true",
            severity=severity,
        )
        for name in _false_flag_claims(body, skills_dir)
    )
    findings.extend(
        Finding(
            code="SKILL_AUTHORING_UNCONDITIONAL_LOAD",
            location=location,
            message="Dependencies loads every listed skill up front; say when each one is needed",
            severity=severity,
        )
        for section in _DEPENDENCIES_SECTION_RE.finditer(body)
        if _ALWAYS_LOAD_RE.search(section["text"])
    )
    for path in sorted(skill_md.parent.rglob("*")):
        if not path.is_file() or path.suffix not in _TEXT_SUFFIXES:
            continue
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
            correction = _superseded_standard(line)
            if correction is not None:
                findings.append(
                    Finding(
                        code="SKILL_AUTHORING_SUPERSEDED_STANDARD",
                        location=_relative_location(skills_dir, path),
                        message=f"line {number}: {correction}",
                        severity=severity,
                    )
                )
    return findings


def _validate_declaration(
    *,
    skill_dir: Path,
    skills_dir: Path,
    content: str,
    linked_paths: set[str],
    declaration: str,
    required_directory: str,
    code: str,
    mode: Mode,
) -> list[Finding]:
    """Require explicit declarations to point to linked files in their canonical directory."""
    findings: list[Finding] = []
    skill_md_location = _relative_location(skills_dir, skill_dir / "SKILL.md")
    for raw_target in _DECLARATION_PATTERNS[declaration].findall(content):
        target = _normalize_local_target(raw_target)
        valid_target = (
            target is not None
            and PurePosixPath(target).parts[0] == required_directory
            and target in linked_paths
            and (skill_dir / Path(*PurePosixPath(target).parts)).is_file()
        )
        if not valid_target:
            findings.append(
                Finding(
                    code=code,
                    location=skill_md_location,
                    message=(
                        f"{declaration} declaration '{raw_target.strip()}' must name an existing, linked "
                        f"file under {required_directory}/"
                    ),
                    severity=_authoring_severity(mode),
                )
            )
    return findings


def _frontmatter_field_findings(
    frontmatter: dict[str, object],
    directory_name: str,
    location: str,
    mode: Mode,
) -> list[Finding]:
    """Enforce Agent Skills specification field rules; all but the disabled-skill rule fail in every mode."""
    findings: list[Finding] = []
    name = frontmatter.get("name")
    if (
        not isinstance(name, str)
        or len(name) > NAME_MAX_LENGTH
        or _SKILL_NAME_RE.fullmatch(name) is None
        or name != directory_name
    ):
        findings.append(
            Finding(
                code="SKILL_AUTHORING_INVALID_NAME",
                location=location,
                message=(
                    f"name must equal the directory name '{directory_name}', use lowercase letters, digits and "
                    f"single hyphens without leading or trailing hyphens, and be at most {NAME_MAX_LENGTH} characters"
                ),
                severity="failure",
            )
        )
    for flag in _BOOLEAN_FLAGS:
        if flag in frontmatter and not isinstance(frontmatter[flag], bool):
            findings.append(
                Finding(
                    code="SKILL_AUTHORING_INVALID_FLAG",
                    location=location,
                    message=f"{flag} must be a YAML boolean (true or false), not {frontmatter[flag]!r}",
                    severity="failure",
                )
            )
    if frontmatter.get("user-invocable") is False and frontmatter.get("disable-model-invocation") is True:
        findings.append(
            Finding(
                code="SKILL_AUTHORING_DISABLED_SKILL",
                location=location,
                message=(
                    "user-invocable: false with disable-model-invocation: true disables the skill; "
                    "keep only user-invocable: false for a shared standard"
                ),
                severity="failure" if mode == "strict" else "warning",
            )
        )
    for misspelled, canonical in sorted(_MISSPELLED_FLAGS.items()):
        if misspelled in frontmatter:
            findings.append(
                Finding(
                    code="SKILL_AUTHORING_INVALID_FLAG",
                    location=location,
                    message=f"unknown flag '{misspelled}'; use '{canonical}'",
                    severity="failure",
                )
            )
    compatibility = frontmatter.get("compatibility")
    if "compatibility" in frontmatter and (
        not isinstance(compatibility, str) or not compatibility or len(compatibility) > COMPATIBILITY_MAX_LENGTH
    ):
        findings.append(
            Finding(
                code="SKILL_AUTHORING_COMPATIBILITY_TOO_LONG",
                location=location,
                message=f"compatibility must be a non-empty string of at most {COMPATIBILITY_MAX_LENGTH} characters",
                severity="failure",
            )
        )
    return findings


def _validate_skill(skill_md: Path, skills_dir: Path, mode: Mode) -> list[Finding]:
    """Validate one skill package without imposing a workflow shape."""
    content = skill_md.read_text(encoding="utf-8")
    skill_dir = skill_md.parent
    skill_md_location = _relative_location(skills_dir, skill_md)
    frontmatter, body = _parse_frontmatter(content)
    if frontmatter is None:
        return [
            Finding(
                code="SKILL_AUTHORING_INVALID_FRONTMATTER",
                location=skill_md_location,
                message="SKILL.md must start with valid YAML frontmatter",
                severity="failure",
            )
        ]

    findings: list[Finding] = _frontmatter_field_findings(frontmatter, skill_dir.name, skill_md_location, mode)
    description = frontmatter.get("description")
    description_text = description if isinstance(description, str) else ""
    for boundary, code in (
        ("USE FOR", "SKILL_AUTHORING_MISSING_USE_FOR"),
        ("DO NOT USE FOR", "SKILL_AUTHORING_MISSING_DO_NOT_USE_FOR"),
    ):
        if boundary not in description_text:
            findings.append(
                Finding(
                    code=code,
                    location=skill_md_location,
                    message=f"description must include literal '{boundary}' boundary",
                    severity=_authoring_severity(mode),
                )
            )

    findings.extend(_contradiction_findings(skill_md, body, skills_dir, mode))

    headings = _semantic_headings(body)
    if not headings & _COMPLETION_HEADINGS:
        findings.append(
            Finding(
                code="SKILL_AUTHORING_MISSING_COMPLETION_EVIDENCE",
                location=skill_md_location,
                message=(
                    "skill should define an evidence-bearing completion contract "
                    "(for example Definition of Done, Validation, or Verification)"
                ),
                severity=_authoring_severity(mode),
            )
        )
    if not headings & _MISUSE_HEADINGS:
        findings.append(
            Finding(
                code="SKILL_AUTHORING_MISSING_MISUSE_BOUNDARY",
                location=skill_md_location,
                message=(
                    "skill should define a misuse or stop boundary (for example Constraints, Fail Closed, or Red Flags)"
                ),
                severity=_authoring_severity(mode),
            )
        )

    linked_paths = _linked_bundle_paths(content)
    for bundled_file in _bundled_files(skill_dir):
        relative_path = bundled_file.relative_to(skill_dir).as_posix()
        if relative_path not in linked_paths:
            findings.append(
                Finding(
                    code="SKILL_AUTHORING_UNLINKED_FILE",
                    location=_relative_location(skills_dir, bundled_file),
                    message="bundled file must be linked from SKILL.md",
                    severity=_authoring_severity(mode),
                )
            )

    for linked_path in sorted(linked_paths):
        local_path = skill_dir / Path(*PurePosixPath(linked_path).parts)
        if not local_path.exists():
            findings.append(
                Finding(
                    code="SKILL_AUTHORING_BROKEN_LINK",
                    location=f"{skill_dir.relative_to(skills_dir).as_posix()}/{linked_path}",
                    message="SKILL.md links a bundled file that does not exist",
                    severity="failure",
                )
            )

    findings.extend(
        _validate_declaration(
            skill_dir=skill_dir,
            skills_dir=skills_dir,
            content=content,
            linked_paths=linked_paths,
            declaration="deterministic-operation",
            required_directory="scripts",
            code="SKILL_AUTHORING_SCRIPT_REQUIRED",
            mode=mode,
        )
    )

    declared_operations = bool(_DECLARATION_PATTERNS["deterministic-operation"].search(content))
    declared_templates = bool(_DECLARATION_PATTERNS["output-template"].search(content))
    for block in _FENCED_BLOCK_RE.finditer(body):
        language = block.group("language").lower()
        block_body = block.group("body").strip()
        if not block_body:
            continue
        if language in _SCRIPT_LANGUAGES and not declared_operations:
            findings.append(
                Finding(
                    code="SKILL_AUTHORING_INLINE_DETERMINISTIC_OPERATION",
                    location=skill_md_location,
                    message="executable fenced block requires a linked deterministic-operation script declaration",
                    severity=_authoring_severity(mode),
                )
            )
        if language in _TEMPLATE_LANGUAGES and not declared_templates:
            findings.append(
                Finding(
                    code="SKILL_AUTHORING_INLINE_OUTPUT_SHAPE",
                    location=skill_md_location,
                    message="structured output block requires a linked output-template declaration",
                    severity=_authoring_severity(mode),
                )
            )
    findings.extend(
        _validate_declaration(
            skill_dir=skill_dir,
            skills_dir=skills_dir,
            content=content,
            linked_paths=linked_paths,
            declaration="output-template",
            required_directory="templates",
            code="SKILL_AUTHORING_TEMPLATE_REQUIRED",
            mode=mode,
        )
    )

    body_lines = len(body.splitlines())
    if body_lines > BODY_LINE_WARNING:
        findings.append(
            Finding(
                code="SKILL_AUTHORING_BODY_OVERSIZED",
                location=skill_md_location,
                message=f"SKILL.md body has {body_lines} lines; review content above {BODY_LINE_WARNING} lines",
                severity="warning",
            )
        )
    has_disclosure_link = any(path.startswith("references/") for path in linked_paths)
    if body_lines > PROGRESSIVE_DISCLOSURE_LINE_WARNING and not has_disclosure_link:
        findings.append(
            Finding(
                code="SKILL_AUTHORING_PROGRESSIVE_DISCLOSURE",
                location=skill_md_location,
                message=(
                    f"SKILL.md body has {body_lines} lines without a linked references/ resource; "
                    "consider progressive disclosure"
                ),
                severity="warning",
            )
        )
    return findings


def validate_skills(skills_dir: Path, mode: Mode) -> tuple[list[Path], list[Finding]]:
    """Validate all discovered skills and return deterministic results."""
    skill_files = sorted(skills_dir.rglob("SKILL.md"), key=lambda path: path.relative_to(skills_dir).as_posix())
    findings: list[Finding] = []
    for skill_md in skill_files:
        findings.extend(_validate_skill(skill_md, skills_dir, mode))
    findings.sort(key=lambda finding: (finding.location, finding.code, finding.message, finding.severity))
    return skill_files, findings


def _build_result(skills_dir: Path, skill_files: list[Path], findings: list[Finding]) -> VerificationResult:
    """Build the shared verification result using skills as discovered checks."""
    skill_directories = sorted(
        (skill_file.parent.relative_to(skills_dir) for skill_file in skill_files),
        key=lambda path: len(path.parts),
        reverse=True,
    )
    failing_skills: set[Path] = set()
    for finding in findings:
        if finding.severity != "failure":
            continue
        location_parts = PurePosixPath(finding.location).parts
        for skill_directory in skill_directories:
            relative_parts = PurePosixPath(skill_directory.as_posix()).parts
            if location_parts[: len(relative_parts)] == relative_parts:
                failing_skills.add(skill_directory)
                break
    failed = len(failing_skills)
    discovered = len(skill_files)
    warning_count = sum(finding.severity == "warning" for finding in findings)
    if failed:
        status = "fail"
        exit_code = 1
    elif warning_count:
        status = "warning"
        exit_code = 0
    else:
        status = "pass"
        exit_code = 0
    evidence = [f"{finding.location}: {finding.message}" for finding in findings]
    if not evidence:
        evidence = [f"Validated {discovered} skill(s) against canonical authoring rules"]
    return VerificationResult(
        check="skill_authoring",
        status=status,
        executed=True,
        discovered=discovered,
        passed=discovered - failed,
        failed=failed,
        exit_code=exit_code,
        evidence=evidence,
        finding_codes=sorted({finding.code for finding in findings}),
    )


def _write_result(path: Path | None, result: VerificationResult) -> bool:
    """Write an optional canonical result and report publication failures."""
    if path is None:
        return True
    try:
        write_verification_result(path, result)
    except OSError as exc:
        logging.getLogger(__name__).error("cannot write verification result to %s: %s", path, exc)
        return False
    return True


def _configure_logging() -> None:
    """Emit deterministic human output without logging metadata."""
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(logging.Formatter("%(message)s"))
    logging.basicConfig(level=logging.INFO, handlers=[handler], force=True)


def _emit_human_result(mode: Mode, skill_count: int, findings: list[Finding]) -> None:
    """Emit stable line-oriented findings and a summary."""
    logger = logging.getLogger(__name__)
    for finding in findings:
        label = "FAIL" if finding.severity == "failure" else "WARNING"
        logger.info("%s [%s] %s: %s", label, finding.code, finding.location, finding.message)
    failure_count = sum(finding.severity == "failure" for finding in findings)
    warning_count = sum(finding.severity == "warning" for finding in findings)
    if failure_count:
        logger.info(
            "FAIL: validated %d skill(s) in %s mode with %d failure(s) and %d warning(s).",
            skill_count,
            mode,
            failure_count,
            warning_count,
        )
    elif warning_count:
        logger.info(
            "WARNING: validated %d skill(s) in %s mode with %d warning(s).",
            skill_count,
            mode,
            warning_count,
        )
    else:
        logger.info("PASS: validated %d skill(s) in %s mode with 0 warning(s).", skill_count, mode)


def _input_error(message: str, json_output: Path | None) -> int:
    """Report an infrastructure error through both output contracts."""
    logging.getLogger(__name__).error("ERROR: %s", message)
    result = VerificationResult(
        check="skill_authoring",
        status="error",
        executed=False,
        discovered=0,
        passed=0,
        failed=0,
        exit_code=2,
        evidence=[message],
        finding_codes=["SKILL_AUTHORING_INPUT_ERROR"],
    )
    _write_result(json_output, result)
    return 2


def main() -> int:
    """Run the skill authoring validator CLI."""
    parser = argparse.ArgumentParser(description="Verify canonical skill authoring rules.")
    parser.add_argument("--skills-dir", type=Path, default=Path("skills"), help="Skills root (default: skills)")
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Fail authoring conventions intended for new or migrated skills",
    )
    parser.add_argument("--json-output", type=Path, help="Write the canonical verification result JSON")
    args = parser.parse_args()
    _configure_logging()

    skills_dir: Path = args.skills_dir
    if not skills_dir.is_dir():
        return _input_error(f"skills directory not found: {skills_dir}", args.json_output)
    mode: Mode = "strict" if args.strict else "compatibility"
    try:
        skill_files, findings = validate_skills(skills_dir, mode)
    except (OSError, UnicodeError) as exc:
        return _input_error(f"cannot read skill authoring inputs: {exc}", args.json_output)
    if not skill_files:
        return _input_error(f"no SKILL.md files found under {skills_dir}", args.json_output)

    _emit_human_result(mode, len(skill_files), findings)
    result = _build_result(skills_dir, skill_files, findings)
    if not _write_result(args.json_output, result):
        return 2
    return result.exit_code


if __name__ == "__main__":
    sys.exit(main())
