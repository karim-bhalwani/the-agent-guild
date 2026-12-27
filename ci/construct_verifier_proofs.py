"""Deterministic proofs for complete and declared-partial Construct verification."""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
VERIFIER = REPO_ROOT / "skills" / "context-engineer" / "scripts" / "verify_construct.py"
SCAFFOLDER = REPO_ROOT / "skills" / "context-engineer" / "scripts" / "scaffold_construct.py"
REQUIRED_FILES = (
    "PROJECT_CONTEXT.md",
    "ARCHITECTURE.md",
    "CODEBASE_PATTERNS.md",
    "AGENT_GUIDE.md",
    "DECISIONS.md",
    "ORIENTATION.md",
)


def _write_construct(
    output_dir: Path,
    *,
    incomplete: tuple[str, ...] = (),
    declaration_lines: tuple[str, ...] = (),
    empty_reason: bool = False,
) -> None:
    output_dir.mkdir(parents=True, exist_ok=True)
    for filename in REQUIRED_FILES:
        if filename in incomplete:
            reason = "" if empty_reason and filename == incomplete[0] else "not explored in this authorized mode"
            body = f"> **Status:** INCOMPLETE - {reason}\n"
        else:
            body = "Verified project detail. " * 30
        if filename == "PROJECT_CONTEXT.md":
            body = "\n".join(declaration_lines) + ("\n" if declaration_lines else "") + body
        (output_dir / filename).write_text(f"# {filename}\n{body}", encoding="utf-8")


def _write_scaffold_construct(
    output_dir: Path,
    *,
    incomplete: tuple[str, ...] = (),
    declaration: str | None = None,
) -> bool:
    scaffolded = subprocess.run(
        [sys.executable, str(SCAFFOLDER), "--output-dir", str(output_dir)],
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=30,
    )
    if scaffolded.returncode != 0:
        sys.stderr.write(scaffolded.stdout)
        sys.stderr.write(scaffolded.stderr)
        return False

    for filename in REQUIRED_FILES:
        path = output_dir / filename
        lines = [
            line for line in path.read_text(encoding="utf-8").splitlines() if not line.startswith("> **Status:** STUB")
        ]
        if filename == "PROJECT_CONTEXT.md" and declaration is not None:
            lines.insert(1, declaration)
        if filename in incomplete:
            lines.insert(1, "> **Status:** INCOMPLETE - not explored in this authorized mode")
        path.write_text(f"{'\n'.join(lines)}\n{'Verified project detail. ' * 30}", encoding="utf-8")
    return True


def _run(output_dir: Path, *arguments: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(VERIFIER), "--output-dir", str(output_dir), *arguments],
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=30,
    )


def _expect(
    case: str,
    output_dir: Path,
    *,
    returncode: int,
    output: str,
    arguments: tuple[str, ...] = (),
) -> bool:
    completed = _run(output_dir, *arguments)
    combined = completed.stdout + completed.stderr
    if completed.returncode == returncode and output in combined:
        return True
    sys.stderr.write(f"FAIL: {case}\n")
    sys.stderr.write(f"Expected exit {returncode} and output containing {output!r}, got {completed.returncode}:\n")
    sys.stderr.write(combined)
    return False


def main() -> int:
    passed = True
    with tempfile.TemporaryDirectory(prefix="construct-verifier-proof-") as temp_dir:
        root = Path(temp_dir)

        complete = root / "complete"
        if not _write_scaffold_construct(complete):
            return 1
        passed &= _expect("complete Construct", complete, returncode=0, output="All 6 Construct files are complete.")

        stub = root / "plain-stub"
        _write_construct(stub)
        (stub / "ARCHITECTURE.md").write_text("# Architecture\n**Status:** STUB\n", encoding="utf-8")
        passed &= _expect(
            "plain STUB is rejected",
            stub,
            returncode=1,
            output="ARCHITECTURE.md - contains stub marker",
        )

        undeclared = root / "undeclared-incomplete"
        _write_construct(undeclared, incomplete=("ARCHITECTURE.md",))
        passed &= _expect("undeclared partial Construct is rejected", undeclared, returncode=1, output="INCOMPLETE")

        authorized = root / "authorized-partial"
        partial_files = ("ARCHITECTURE.md", "CODEBASE_PATTERNS.md", "DECISIONS.md", "ORIENTATION.md")
        if not _write_scaffold_construct(
            authorized,
            incomplete=partial_files,
            declaration="Construct mode: quick-surface-scan (authorized 2026-12-03)",
        ):
            return 1
        passed &= _expect(
            "authorized partial Construct",
            authorized,
            returncode=0,
            output="authorized incomplete: quick-surface-scan, 4 files",
        )

        for index, declaration in enumerate(
            (
                "Construct mode: quick-surface-scan",
                "Construct mode: quick-surface-scan (authorized 2026-2-03)",
                "Construct mode: unknown-mode (authorized 2026-12-03)",
                "Construct mode: targeted-dig (authorized 2026-12-03)\n"
                "Construct mode: targeted-dig (authorized 2026-12-03)",
            )
        ):
            malformed = root / f"malformed-declaration-{index}"
            _write_construct(
                malformed,
                incomplete=("ARCHITECTURE.md",),
                declaration_lines=tuple(declaration.splitlines()),
            )
            passed &= _expect(
                f"malformed or duplicate declaration {index}",
                malformed,
                returncode=1,
                output="declaration",
            )

        empty_reason = root / "empty-reason"
        _write_construct(
            empty_reason,
            incomplete=("ARCHITECTURE.md",),
            declaration_lines=("Construct mode: targeted-dig (authorized 2026-12-03)",),
            empty_reason=True,
        )
        passed &= _expect("empty INCOMPLETE reason is rejected", empty_reason, returncode=1, output="reason")

        for filename in ("PROJECT_CONTEXT.md", "AGENT_GUIDE.md"):
            core_file = root / f"incomplete-{filename}"
            _write_construct(
                core_file,
                incomplete=(filename, "ARCHITECTURE.md"),
                declaration_lines=("Construct mode: targeted-dig (authorized 2026-12-03)",),
            )
            passed &= _expect(
                f"{filename} cannot be INCOMPLETE",
                core_file,
                returncode=1,
                output=filename,
            )

        stale = root / "stale-declaration"
        _write_construct(
            stale,
            declaration_lines=("Construct mode: targeted-dig (authorized 2026-12-03)",),
        )
        passed &= _expect("stale declaration is rejected", stale, returncode=1, output="stale declaration")

        require_complete = root / "require-complete"
        _write_construct(
            require_complete,
            incomplete=("ARCHITECTURE.md",),
            declaration_lines=("Construct mode: targeted-dig (authorized 2026-12-03)",),
        )
        passed &= _expect(
            "--require-complete rejects partial Construct",
            require_complete,
            returncode=1,
            output="--require-complete",
            arguments=("--require-complete",),
        )

    if not passed:
        return 1
    print("PASS: Construct verifier (9 rule groups)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
