"""Build the release archive from a Git tag.

The archive holds the tagged files plus ``release-files.sha256``, which ``install.ps1`` checks before
it changes anything. ``SHA256SUMS`` next to it lets a user check the download itself.

The same commit always gives the same bytes, so anyone can rebuild and compare.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import subprocess
import sys
import tarfile
import time
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
LIST_NAME = "release-files.sha256"
MARKER_NAME = ".the-agent-guild-version"
INSTALLED_FOLDERS = ("agents/", "hooks/", "instructions/", "skills/", "mcp/")
CHECKED_FILES = ("install.ps1", "verify-installed-core.ps1", MARKER_NAME)


class ReleaseError(Exception):
    """The release cannot be built."""


def _git(root: Path, *arguments: str) -> bytes:
    result = subprocess.run(["git", *arguments], cwd=root, capture_output=True, check=False)
    if result.returncode != 0:
        raise ReleaseError(result.stderr.decode("utf-8", errors="replace").strip())
    return result.stdout


def read_tree(root: Path, ref: str) -> dict[str, bytes]:
    """Return the files of a commit, as ``git archive`` exports them."""
    files = {}
    with tarfile.open(fileobj=io.BytesIO(_git(root, "archive", "--format=tar", ref))) as archive:
        for member in archive:
            if member.isdir() or member.type in (tarfile.XGLTYPE, tarfile.XHDTYPE):
                continue
            stream = archive.extractfile(member) if member.isreg() else None
            if stream is None:
                raise ReleaseError(f"only plain files can be released: {member.name}")
            files[member.name] = stream.read()
    return files


def check_version(files: dict[str, bytes], tag: str) -> str:
    """Return the version, after checking that the tag matches the version marker."""
    marker = files.get(MARKER_NAME, b"").decode("utf-8")
    versions = [line.partition("=")[2].strip() for line in marker.splitlines() if line.startswith("version=")]
    if len(versions) != 1:
        raise ReleaseError(f"{MARKER_NAME} has no version")
    if tag != f"v{versions[0]}":
        raise ReleaseError(f"tag {tag} does not match version {versions[0]}. Run update_versions.py, or fix the tag.")
    return versions[0]


def file_list(files: dict[str, bytes]) -> bytes:
    """Return the checksum list for everything the installer reads."""
    names = sorted(name for name in files if name.startswith(INSTALLED_FOLDERS) or name in CHECKED_FILES)
    return "".join(f"{hashlib.sha256(files[name]).hexdigest()}  {name}\n" for name in names).encode("utf-8")


def build(root: Path, tag: str, output: Path) -> Path:
    """Write the archive and SHA256SUMS to output, and return the archive path."""
    files = read_tree(root, f"refs/tags/{tag}")
    version = check_version(files, tag)
    if LIST_NAME in files:
        raise ReleaseError(f"{LIST_NAME} must not be committed")
    files[LIST_NAME] = file_list(files)
    stamp = time.gmtime(max(int(_git(root, "log", "-1", "--format=%ct", f"refs/tags/{tag}")), 315532800))[:6]

    output.mkdir(parents=True, exist_ok=True)
    folder = f"the-agent-guild-{version}"
    archive_path = output / f"{folder}.zip"
    with zipfile.ZipFile(archive_path, "w", zipfile.ZIP_DEFLATED) as archive:
        for name in sorted(files):
            info = zipfile.ZipInfo(f"{folder}/{name}", stamp)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            archive.writestr(info, files[name])
    digest = hashlib.sha256(archive_path.read_bytes()).hexdigest()
    (output / "SHA256SUMS").write_text(f"{digest}  {archive_path.name}\n", encoding="utf-8", newline="\n")
    return archive_path


def main(argv: list[str] | None = None) -> int:
    """Build a release from the command line."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", required=True, help="An existing tag, such as v2.0")
    parser.add_argument("--output", type=Path, default=REPO_ROOT / "dist")
    args = parser.parse_args(argv)
    try:
        path = build(REPO_ROOT, args.tag, args.output)
    except ReleaseError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    print(f"Built {path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
