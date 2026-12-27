import hashlib
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "skills" / "llm-mem" / "scripts" / "verify_mem.py"


@pytest.mark.parametrize("trust, expected_code", [("quarantined", 1), ("verified", 0)])
@pytest.mark.parametrize("uppercase", [False, True])
def test_strict_verification_rejects_quarantined_source_hash(
    tmp_path: Path, trust: str, expected_code: int, uppercase: bool
) -> None:
    raw_dir = tmp_path / "raw" / "topic"
    mem_dir = tmp_path / "mem" / "topic"
    raw_dir.mkdir(parents=True)
    mem_dir.mkdir(parents=True)
    raw_content = f"> SHA-256: recorded\n> Trust: {trust}\n\nSource content.\n"
    (raw_dir / "source.md").write_text(raw_content, encoding="utf-8")
    digest = hashlib.sha256(raw_content.encode("utf-8")).hexdigest()
    if uppercase:
        digest = digest.upper()
    (tmp_path / "mem" / "index.md").write_text("raw/topic/source.md\n", encoding="utf-8")
    (tmp_path / "mem" / "log.md").write_text("", encoding="utf-8")
    (mem_dir / "article.md").write_text(f"> Sources (SHA-256): {digest}\n", encoding="utf-8")

    result = subprocess.run(
        [sys.executable, "-X", "utf8", str(SCRIPT), "--root", str(tmp_path), "--strict"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )

    assert result.returncode == expected_code, result.stdout + result.stderr
    if trust == "quarantined":
        assert "quarantined" in result.stdout


def test_strict_verification_checks_all_source_hash_fields(tmp_path: Path) -> None:
    raw_dir = tmp_path / "raw" / "topic"
    mem_dir = tmp_path / "mem" / "topic"
    raw_dir.mkdir(parents=True)
    mem_dir.mkdir(parents=True)
    safe_content = "> SHA-256: recorded\n> Trust: verified\n"
    unsafe_content = "> SHA-256: recorded\n> Trust: quarantined\n"
    (raw_dir / "safe.md").write_text(safe_content, encoding="utf-8")
    (raw_dir / "unsafe.md").write_text(unsafe_content, encoding="utf-8")
    safe_hash = hashlib.sha256(safe_content.encode()).hexdigest()
    unsafe_hash = hashlib.sha256(unsafe_content.encode()).hexdigest()
    (tmp_path / "mem" / "index.md").write_text("safe\nunsafe\n", encoding="utf-8")
    (tmp_path / "mem" / "log.md").write_text("", encoding="utf-8")
    (mem_dir / "article.md").write_text(
        f"> Sources (SHA-256): {safe_hash}\n> Sources (SHA-256): {unsafe_hash}\n",
        encoding="utf-8",
    )

    result = subprocess.run(
        [sys.executable, "-X", "utf8", str(SCRIPT), "--root", str(tmp_path), "--strict"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )

    assert result.returncode == 1, result.stdout + result.stderr
    assert "quarantined" in result.stdout


def test_strict_verification_rejects_malformed_source_hash(tmp_path: Path) -> None:
    raw_dir = tmp_path / "raw" / "topic"
    mem_dir = tmp_path / "mem" / "topic"
    raw_dir.mkdir(parents=True)
    mem_dir.mkdir(parents=True)
    raw_content = "> SHA-256: recorded\n> Trust: quarantined\n"
    (raw_dir / "source.md").write_text(raw_content, encoding="utf-8")
    digest = hashlib.sha256(raw_content.encode()).hexdigest()
    (tmp_path / "mem" / "index.md").write_text("source\n", encoding="utf-8")
    (tmp_path / "mem" / "log.md").write_text("", encoding="utf-8")
    (mem_dir / "article.md").write_text(f"> Sources (SHA-256): `{digest}`\n", encoding="utf-8")

    result = subprocess.run(
        [sys.executable, "-X", "utf8", str(SCRIPT), "--root", str(tmp_path), "--strict"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )

    assert result.returncode == 1, result.stdout + result.stderr
    assert "invalid" in result.stdout.lower()


def test_strict_verification_rejects_missing_source_hash_metadata(tmp_path: Path) -> None:
    raw_dir = tmp_path / "raw" / "topic"
    mem_dir = tmp_path / "mem" / "topic"
    raw_dir.mkdir(parents=True)
    mem_dir.mkdir(parents=True)
    (raw_dir / "source.md").write_text("> SHA-256: recorded\n> Trust: verified\n", encoding="utf-8")
    (tmp_path / "mem" / "index.md").write_text("source\n", encoding="utf-8")
    (tmp_path / "mem" / "log.md").write_text("", encoding="utf-8")
    (mem_dir / "article.md").write_text("> Trust: verified\n\nArticle text.\n", encoding="utf-8")

    result = subprocess.run(
        [sys.executable, "-X", "utf8", str(SCRIPT), "--root", str(tmp_path), "--strict"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )

    assert result.returncode == 1, result.stdout + result.stderr
    assert "missing" in result.stdout.lower()
    assert "sources (sha-256)" in result.stdout.lower()
