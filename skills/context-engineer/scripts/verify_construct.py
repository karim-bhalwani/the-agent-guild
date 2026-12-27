# /// script
# requires-python = ">=3.12"
# dependencies = []
#
# # For the type checker only: it checks a script with this header apart from the project.
# [tool.ty.environment]
# extra-paths = ["../../.."]
# ///
"""
verify_construct.py
===============
Verification gate for complete and declared-partial Constructs.

Complete Constructs need six filled files and no partial-mode declaration.
Partial discovery passes only with one valid declaration and reasoned INCOMPLETE files.

Usage (agent context):
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/context-engineer/scripts/verify_construct.py" --output-dir .copilot/context

Exit codes:
    0 = Complete or authorized partial Construct
    1 = Invalid or incomplete Construct
    2 = Construct input or result output error
"""

from __future__ import annotations

import argparse
import datetime
import io
import re
import sys
from pathlib import Path

# Allow standalone execution from either the repository or installed profile.
_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from skills.verification_result import VerificationResult, write_verification_result  # noqa: E402

REQUIRED_FILES = [
    "PROJECT_CONTEXT.md",
    "ARCHITECTURE.md",
    "CODEBASE_PATTERNS.md",
    "AGENT_GUIDE.md",
    "DECISIONS.md",
    "ORIENTATION.md",
]

# If a file contains this marker, it's still a stub
STUB_MARKER = "**Status:** STUB"
INCOMPLETE_MARKER = "**Status:** INCOMPLETE"
DECLARATION_PATTERN = re.compile(
    r"^Construct mode: (quick-surface-scan|targeted-dig) \(authorized (\d{4}-\d{2}-\d{2})\)$"
)

# Minimum content length (bytes) to consider a file "filled" beyond the stub template
MIN_CONTENT_LENGTH = 500


def verify_construct(
    output_dir: Path,
    require_complete: bool = False,
) -> tuple[list[str], list[str], list[str], dict[str, str], list[str], str | None]:
    """
    Verify complete Constructs or explicitly declared partial discovery output.

    Returns:
        passed, stubs, missing, incomplete, errors, partial_mode
    """
    passed: list[str] = []
    stubs: list[str] = []
    missing: list[str] = []
    incomplete: dict[str, str] = {}
    errors: list[str] = []
    declaration_lines: list[str] = []

    for filename in REQUIRED_FILES:
        filepath = output_dir / filename
        if not filepath.exists():
            missing.append(filename)
            continue

        content = filepath.read_text(encoding="utf-8")
        scannable_content = re.sub(r"<!--.*?-->", "", content, flags=re.DOTALL)
        if filename == "PROJECT_CONTEXT.md":
            declaration_lines = [line.strip() for line in scannable_content.splitlines() if "Construct mode" in line]

        if STUB_MARKER in scannable_content:
            stubs.append(filename)
            continue

        incomplete_lines = [line.strip() for line in scannable_content.splitlines() if INCOMPLETE_MARKER in line]
        if incomplete_lines:
            if len(incomplete_lines) != 1:
                errors.append(f"{filename} must contain exactly one INCOMPLETE status")
                continue
            status_match = re.fullmatch(r">\s*\*\*Status:\*\*\s*INCOMPLETE\s*-\s*(.*)", incomplete_lines[0])
            if not status_match or not status_match.group(1).strip():
                errors.append(f"{filename} has an INCOMPLETE status with an empty or malformed reason")
                continue
            incomplete[filename] = status_match.group(1).strip()
            continue

        if len(content) < MIN_CONTENT_LENGTH:
            stubs.append(filename)
        else:
            passed.append(filename)

    partial_mode: str | None = None
    if declaration_lines:
        if len(declaration_lines) != 1:
            errors.append("PROJECT_CONTEXT.md must contain exactly one Construct mode declaration")
        else:
            match = DECLARATION_PATTERN.fullmatch(declaration_lines[0])
            if not match:
                errors.append("PROJECT_CONTEXT.md contains a malformed Construct mode declaration")
            else:
                try:
                    datetime.date.fromisoformat(match.group(2))
                except ValueError:
                    errors.append("PROJECT_CONTEXT.md contains an invalid authorization date")
                else:
                    partial_mode = match.group(1)

    incomplete_files = set(incomplete)
    if incomplete_files and partial_mode is None and not errors:
        errors.append("INCOMPLETE files require one valid Construct mode declaration")
    if partial_mode is not None and not incomplete_files and not errors:
        errors.append("stale declaration; remove it when no files are INCOMPLETE")
    if partial_mode is not None and incomplete_files:
        for required_file in ("PROJECT_CONTEXT.md", "AGENT_GUIDE.md"):
            if required_file not in passed:
                errors.append(f"{required_file} must be complete for partial Construct verification")
    if require_complete and (partial_mode is not None or incomplete_files):
        errors.append("partial Construct is not allowed with --require-complete")

    return passed, stubs, missing, incomplete, errors, partial_mode


def build_verification_result(
    output_dir: Path,
    passed: list[str],
    stubs: list[str],
    missing: list[str],
    incomplete: dict[str, str],
    errors: list[str],
    partial_mode: str | None,
) -> VerificationResult:
    """Translate Construct completeness checks into the shared result contract."""
    authorized_partial = partial_mode is not None and not errors and not stubs and not missing
    failed_files = set(stubs) | set(missing)
    if not authorized_partial:
        failed_files.update(incomplete)
    for error in errors:
        named_file = next((filename for filename in REQUIRED_FILES if filename in error), "PROJECT_CONTEXT.md")
        failed_files.add(named_file)
    failed = len(failed_files)
    evidence = [f"Complete: {filename}" for filename in passed if filename not in failed_files]
    evidence.extend(f"Stub: {filename}" for filename in stubs)
    evidence.extend(f"Missing: {filename}" for filename in missing)
    evidence.extend(f"Incomplete: {filename} - {reason}" for filename, reason in incomplete.items())
    evidence.extend(errors)
    if not evidence:
        evidence.append(f"No Construct files found in {output_dir}")
    if authorized_partial:
        evidence.insert(0, f"authorized incomplete: {partial_mode}, {len(incomplete)} files")
    return VerificationResult(
        check="project_construct",
        status="fail" if failed else "pass",
        executed=True,
        discovered=len(REQUIRED_FILES),
        passed=len(REQUIRED_FILES) - failed,
        failed=failed,
        exit_code=1 if failed else 0,
        evidence=evidence,
        finding_codes=["PROJECT_CONSTRUCT_INVALID"] if failed else [],
    )


def main() -> None:
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if isinstance(sys.stderr, io.TextIOWrapper):
        sys.stderr.reconfigure(encoding="utf-8", errors="replace")

    default_output_dir = Path(".copilot/context")
    parser = argparse.ArgumentParser(description="Verify complete or declared-partial Construct output")
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=default_output_dir,
        help="Directory containing Construct files (default: .copilot/context)",
    )
    parser.add_argument(
        "--json-output",
        type=Path,
        help="Write the canonical verification result JSON to this path.",
    )
    parser.add_argument(
        "--require-complete",
        action="store_true",
        help="Reject declared partial Constructs.",
    )
    args = parser.parse_args()

    output_dir = args.output_dir
    if not output_dir.exists() and args.output_dir == default_output_dir:
        fallback_dir = _REPO_ROOT / ".copilot" / "context"
        if fallback_dir.exists():
            output_dir = fallback_dir

    if not output_dir.exists():
        result = build_verification_result(
            output_dir,
            [],
            [],
            list(REQUIRED_FILES),
            {},
            [],
            None,
        )
        if args.json_output is not None:
            try:
                write_verification_result(args.json_output, result)
            except OSError as exc:
                print(f"ERROR: cannot write verification result to {args.json_output}: {exc}", file=sys.stderr)
                sys.exit(2)
        print(f"❌ Output directory does not exist: {output_dir.resolve()}")
        print("   Run scaffold_construct.py first to create the directory and stub files.")
        sys.exit(1)

    try:
        passed, stubs, missing, incomplete, errors, partial_mode = verify_construct(
            output_dir,
            args.require_complete,
        )
    except (OSError, UnicodeError) as exc:
        result = VerificationResult(
            check="project_construct",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"cannot read the Construct: {exc}"],
            finding_codes=["PROJECT_CONSTRUCT_INPUT_ERROR"],
        )
        try:
            if args.json_output is not None:
                write_verification_result(args.json_output, result)
        except OSError as write_exc:
            print(f"ERROR: cannot write verification result to {args.json_output}: {write_exc}", file=sys.stderr)
            sys.exit(2)
        print(f"ERROR: cannot read the Construct: {exc}", file=sys.stderr)
        sys.exit(2)
    result = build_verification_result(
        output_dir,
        passed,
        stubs,
        missing,
        incomplete,
        errors,
        partial_mode,
    )
    if args.json_output is not None:
        try:
            write_verification_result(args.json_output, result)
        except OSError as exc:
            print(f"ERROR: cannot write verification result to {args.json_output}: {exc}", file=sys.stderr)
            sys.exit(2)

    print(f"Construct Verification: {args.output_dir.resolve()}")
    print(f"{'=' * 60}")

    if passed:
        print(f"\n✅ Complete ({len(passed)}/{len(REQUIRED_FILES)}):")
        for f in passed:
            print(f"   ✓ {f}")

    if stubs:
        print(f"\n⚠️  Still stubs ({len(stubs)}/{len(REQUIRED_FILES)}):")
        for f in stubs:
            print(f"   ⊘ {f} - contains stub marker or insufficient content (<{MIN_CONTENT_LENGTH} bytes)")

    if missing:
        print(f"\n❌ Missing ({len(missing)}/{len(REQUIRED_FILES)}):")
        for f in missing:
            print(f"   ✗ {f}")

    if incomplete:
        print(f"\nℹ️  Incomplete ({len(incomplete)}/{len(REQUIRED_FILES)}):")
        for filename, reason in incomplete.items():
            print(f"   - {filename}: {reason}")

    if errors:
        print("\n❌ Invalid Construct state:")
        for error in errors:
            print(f"   - {error}")

    print(f"\n{'=' * 60}")
    total = len(REQUIRED_FILES)
    if result.exit_code == 0 and partial_mode is not None:
        print(f"✅ authorized incomplete: {partial_mode}, {len(incomplete)} files")
        sys.exit(0)
    if result.exit_code == 0 and len(passed) == total:
        print(f"✅ PASSED: All {total} Construct files are complete.")
        sys.exit(0)
    else:
        print(f"❌ FAILED: {result.failed} Construct checks failed.")
        print("   The agent MUST fill all files before declaring the Construct complete.")
        sys.exit(1)


if __name__ == "__main__":
    main()
