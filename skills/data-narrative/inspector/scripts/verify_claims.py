# /// script
# requires-python = ">=3.12"
# dependencies = []
#
# # For the type checker only: it checks a script with this header apart from the project.
# [tool.ty.environment]
# extra-paths = ["../../../.."]
# ///
"""
verify_claims.py
================
Inspector evidence-availability utility for the data-narrative skill.

Reads narrative-output/inspector.json, then for each claim:
  - code evidence   → checks that the referenced Analyst source and cited
                       lines exist; never executes the script.
  - reference evidence → HTTP HEAD check that the cited URL is reachable.

Records evidence checks in inspector.json. Source availability or URL
reachability does not prove a claim; each claim remains unverified pending
human review.
Running the check again resets any prior manual verification.

Usage, from the project root:
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/data-narrative/inspector/scripts/verify_claims.py" `
        --inspector narrative-output/inspector.json

Exit codes:
    1 = human claim review is required or evidence checks failed
    2 = invalid input or inspector.json not found
"""

from __future__ import annotations

import argparse
import ipaddress
import json
import os
import socket
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

# Allow standalone execution from either the repository or installed profile.
_REPO_ROOT = Path(__file__).resolve().parents[4]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from skills.verification_result import VerificationResult, write_verification_result  # noqa: E402

# ---------------------------------------------------------------------------
# Verification helpers
# ---------------------------------------------------------------------------

_REFERENCE_CHECK_TIMEOUT_SECONDS = 15


def _verify_code_claim(evidence: dict, allowed_base: Path) -> tuple[bool, str]:
    """Check that the referenced Analyst source and its cited lines exist."""
    script = evidence.get("script")
    if not isinstance(script, str) or not script.strip():
        return False, "No 'script' path in code evidence"

    line_start = evidence.get("line_start")
    line_end = evidence.get("line_end")
    if not isinstance(line_start, int) or isinstance(line_start, bool) or line_start < 1:
        return False, "Code evidence must have a positive integer line_start"
    if line_end is None:
        line_end = line_start
    if not isinstance(line_end, int) or isinstance(line_end, bool) or line_end < line_start:
        return False, "Code evidence line_end must be an integer at or after line_start"

    try:
        script_path = Path(script).resolve()
        allowed_base = allowed_base.resolve()
        script_path.relative_to(allowed_base)
    except ValueError:
        return False, "Script path is outside allowed directory"
    except (OSError, RuntimeError) as exc:
        return False, f"Unable to resolve script path: {exc}"

    if script_path.suffix.casefold() != ".py":
        return False, f"Script is not a Python file: {script_path}"

    if not script_path.is_file():
        return False, f"Script not found: {script_path}"

    last_line = 0
    try:
        with script_path.open(encoding="utf-8") as source:
            for last_line, _ in enumerate(source, start=1):
                if last_line >= line_end:
                    break
    except (OSError, UnicodeError) as exc:
        return False, f"Unable to read script source: {exc}"

    if last_line < line_end:
        return (
            False,
            f"Cited line range ends at {line_end}, but the script has {last_line} lines",
        )

    return True, f"Source available at lines {line_start}-{line_end}; script not executed"


def _is_public_https_url(url: str) -> tuple[bool, str, str | None]:
    """Validate an HTTPS URL and return the vetted public address."""
    try:
        parsed = urllib.parse.urlparse(url)
        port = parsed.port
    except Exception:
        return False, "Invalid URL format", None

    if parsed.scheme.lower() != "https":
        return False, "Only https URLs are allowed", None

    if not parsed.hostname:
        return False, "URL must include a hostname", None

    if port not in (None, 443):
        return False, "Only HTTPS port 443 is allowed", None

    try:
        addrinfos = socket.getaddrinfo(parsed.hostname, 443, proto=socket.IPPROTO_TCP)
    except Exception as exc:
        return False, f"Hostname resolution failed: {exc}", None

    vetted_address: str | None = None
    for info in addrinfos:
        ip_text = info[4][0]
        ip_obj = ipaddress.ip_address(ip_text)
        if not ip_obj.is_global or ip_obj.is_multicast:
            return False, f"Non-public IP not allowed: {ip_obj}", None
        if vetted_address is None:
            vetted_address = str(ip_obj)

    if vetted_address is None:
        return False, "Hostname resolution returned no addresses", None
    return True, "URL is valid", vetted_address


def _verify_reference_claim(evidence: dict) -> tuple[bool, str]:
    """Run a bounded HTTPS check for the cited URL.

    A worker process lets the parent enforce one deadline across DNS lookup,
    connection setup, TLS, and response headers; a thread or socket timeout
    cannot reliably interrupt a blocking resolver or slow-drip response.
    """
    url = evidence.get("url")
    if not isinstance(url, str) or not url:
        return False, "No 'url' in reference evidence"

    command = [
        sys.executable,
        str(Path(__file__).resolve()),
        "--_reference-check-worker",
    ]

    try:
        completed = subprocess.run(
            command,
            input=json.dumps({"url": url}),
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=_REFERENCE_CHECK_TIMEOUT_SECONDS,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return False, f"URL check exceeded the {_REFERENCE_CHECK_TIMEOUT_SECONDS}-second deadline"
    except (OSError, ValueError) as exc:
        return False, f"Unable to start URL check worker: {exc}"

    if completed.returncode != 0:
        return False, f"URL check worker failed (exit code {completed.returncode})"
    try:
        result = json.loads(completed.stdout)
    except json.JSONDecodeError:
        return False, "URL check worker returned an invalid result"
    if (
        not isinstance(result, dict)
        or not isinstance(result.get("ok"), bool)
        or not isinstance(result.get("note"), str)
    ):
        return False, "URL check worker returned an invalid result"
    return result["ok"], result["note"]


def _check_reference_url(url: str) -> tuple[bool, str]:
    """Perform the validated HTTPS HEAD check inside the bounded worker."""
    import http.client

    is_valid, reason, ip_text = _is_public_https_url(url)
    if not is_valid or ip_text is None:
        return False, f"URL not allowed: {reason}"

    parsed = urllib.parse.urlparse(url)
    hostname = parsed.hostname
    if hostname is None:
        return False, "URL not allowed: URL must include a hostname"
    port = int(parsed.port or 443)

    try:
        import ssl

        # Pin the connection to the single validated IP while still sending the
        # real hostname for SNI and certificate verification. Python 3.11 lacks
        # HTTPSConnection's `server_hostname` kwarg, so we wrap the socket
        # manually and hand it to the connection (bypassing its internal
        # connect()). This keeps the DNS-rebinding TOCTOU window closed.
        raw_sock = socket.create_connection((ip_text, port), timeout=_REFERENCE_CHECK_TIMEOUT_SECONDS)
        ssl_ctx = ssl.create_default_context()
        ssl_ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ssl_sock = ssl_ctx.wrap_socket(raw_sock, server_hostname=hostname)
        conn = http.client.HTTPSConnection(
            ip_text,
            port=port,
            timeout=_REFERENCE_CHECK_TIMEOUT_SECONDS,
        )
        conn.sock = ssl_sock
        conn.request(
            "HEAD",
            parsed.path or "/",
            headers={"User-Agent": "data-narrative-inspector/1.0", "Host": hostname},
        )
        resp = conn.getresponse()
        status = resp.status
        resp.read()
        conn.close()
    except Exception as exc:
        return False, f"URL check failed: {exc}"

    # Refuse redirects: do not follow to an unvalidated target.
    if 300 <= status < 400:
        return False, f"URL returned redirect (HTTP {status}); redirects are not followed"
    if status < 400:
        return True, f"URL reachable (HTTP {status})"
    return False, f"URL returned HTTP {status}"


# ---------------------------------------------------------------------------
# Main verification loop
# ---------------------------------------------------------------------------


def _write_result(path: Path | None, result: VerificationResult) -> bool:
    """Write an optional result and report whether publication succeeded."""
    if path is None:
        return True
    try:
        write_verification_result(path, result)
    except OSError as exc:
        print(f"ERROR: cannot write verification result to {path}: {exc}", file=sys.stderr)
        return False
    return True


def _write_manifest_atomic(path: Path, manifest: dict) -> None:
    """Atomically replace an Inspector manifest after complete serialization."""
    payload = json.dumps(manifest, indent=2, ensure_ascii=False)
    temporary_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=path.parent,
            prefix=f".{path.name}.",
            suffix=".tmp",
            delete=False,
        ) as handle:
            temporary_path = Path(handle.name)
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary_path, path)
        temporary_path = None
    finally:
        if temporary_path is not None:
            temporary_path.unlink(missing_ok=True)


def _validate_claim_shape(claim: dict) -> str | None:
    """Return an input error when an Inspector claim has an invalid shape."""
    claim_id = claim.get("claim_id")
    if not isinstance(claim_id, str) or not claim_id.strip():
        return "claim_id must be a non-empty string"
    if not isinstance(claim.get("text", ""), str):
        return "claim text must be a string"
    evidence_type = claim.get("evidence_type")
    if evidence_type not in {"code", "reference", "both", "unverifiable"}:
        return "claim evidence_type must be code, reference, both, or unverifiable"
    evidence = claim.get("evidence")
    if not isinstance(evidence, dict):
        return "claim evidence must be an object"
    if evidence_type == "unverifiable" and (
        not isinstance(claim.get("verify_note"), str) or not claim["verify_note"].strip()
    ):
        return "unverifiable claims must include a non-empty verify_note"
    if evidence_type in {"code", "both"}:
        code = evidence.get("code")
        if not isinstance(code, dict) or not isinstance(code.get("script"), str) or not code["script"].strip():
            return "code evidence must contain a non-empty script string"
        line_start = code.get("line_start")
        if not isinstance(line_start, int) or isinstance(line_start, bool) or line_start < 1:
            return "code evidence line_start must be a positive integer"
        line_end = code.get("line_end")
        if line_end is not None and (
            not isinstance(line_end, int) or isinstance(line_end, bool) or line_end < line_start
        ):
            return "code evidence line_end must be an integer at or after line_start"
    if evidence_type in {"reference", "both"}:
        reference = evidence.get("reference")
        if not isinstance(reference, dict) or not isinstance(reference.get("url"), str) or not reference["url"].strip():
            return "reference evidence must contain a non-empty URL string"
        try:
            urllib.parse.urlparse(reference["url"]).port
        except ValueError:
            return "reference evidence URL has an invalid port"
    return None


def verify_inspector(
    inspector_path: Path,
    allowed_base: Path | None = None,
    json_output: Path | None = None,
) -> int:
    """Check evidence availability and leave claim truth for human review."""
    if allowed_base is None:
        allowed_base = Path("narrative-output/analyst").resolve()
    if not inspector_path.exists():
        print(f"ERROR: inspector.json not found: {inspector_path}", file=sys.stderr)
        result = VerificationResult(
            check="inspector_claims",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"inspector.json not found: {inspector_path}"],
            finding_codes=["INSPECTOR_INPUT_ERROR"],
        )
        if not _write_result(json_output, result):
            return 2
        return 2

    try:
        raw = inspector_path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as exc:
        print(f"ERROR: cannot read inspector.json: {inspector_path} ({exc})", file=sys.stderr)
        result = VerificationResult(
            check="inspector_claims",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"cannot read inspector.json: {exc}"],
            finding_codes=["INSPECTOR_INPUT_ERROR"],
        )
        _write_result(json_output, result)
        return 2
    try:
        manifest: dict = json.loads(raw)
    except json.JSONDecodeError as exc:
        print(
            f"ERROR: inspector.json is malformed or not valid JSON: {inspector_path} ({exc})",
            file=sys.stderr,
        )
        result = VerificationResult(
            check="inspector_claims",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"inspector.json is malformed: {exc}"],
            finding_codes=["INSPECTOR_INPUT_ERROR"],
        )
        if not _write_result(json_output, result):
            return 2
        return 2
    if not isinstance(manifest, dict) or not isinstance(manifest.get("claims", []), list):
        print("ERROR: inspector.json must be an object with a claims array", file=sys.stderr)
        result = VerificationResult(
            check="inspector_claims",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=["inspector.json must be an object with a claims array"],
            finding_codes=["INSPECTOR_INPUT_ERROR"],
        )
        _write_result(json_output, result)
        return 2
    claims: list[dict] = manifest.get("claims", [])
    if any(not isinstance(claim, dict) for claim in claims):
        print("ERROR: every inspector claim must be an object", file=sys.stderr)
        result = VerificationResult(
            check="inspector_claims",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=["every inspector claim must be an object"],
            finding_codes=["INSPECTOR_INPUT_ERROR"],
        )
        _write_result(json_output, result)
        return 2
    shape_errors = [error for claim in claims if (error := _validate_claim_shape(claim)) is not None]
    if shape_errors:
        print(f"ERROR: invalid inspector claim: {shape_errors[0]}", file=sys.stderr)
        result = VerificationResult(
            check="inspector_claims",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=shape_errors,
            finding_codes=["INSPECTOR_INPUT_ERROR"],
        )
        _write_result(json_output, result)
        return 2

    if not claims:
        print("ERROR: no claims found in inspector.json", file=sys.stderr)
        result = VerificationResult(
            check="inspector_claims",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=["No claims found in inspector.json"],
            finding_codes=["INSPECTOR_NO_CLAIMS"],
        )
        if not _write_result(json_output, result):
            return 2
        return 2

    evidence_passed = 0
    evidence_failed = 0
    evidence_lines: list[str] = []

    col_w = 65
    print(f"\n{'=' * 75}")
    print(f"  data-narrative Inspector — checking evidence for {len(claims)} claim(s)")
    print(f"{'=' * 75}\n")
    print(f"  {'ID':<12} {'STATUS':<6}  {'Claim (truncated)'}")
    print(f"  {'-' * 12} {'-' * 6}  {'-' * col_w}")

    for claim in claims:
        claim_id = claim.get("claim_id", "?")
        text = claim.get("text", "")
        preview = (text[:col_w] + "…") if len(text) > col_w else text
        etype = claim.get("evidence_type", "")
        evidence = claim.get("evidence", {})

        ok, note = False, "No matching evidence type"

        if etype == "code":
            ok, note = _verify_code_claim(evidence.get("code", {}), allowed_base)
        elif etype == "reference":
            ok, note = _verify_reference_claim(evidence.get("reference", {}))
        elif etype == "both":
            code_ok, code_note = _verify_code_claim(evidence.get("code", {}), allowed_base)
            ref_ok, ref_note = _verify_reference_claim(evidence.get("reference", {}))
            ok = code_ok and ref_ok
            # both must pass; report the failing side's note
            if not code_ok:
                note = code_note
            elif not ref_ok:
                note = ref_note
            else:
                note = ref_note
        elif etype == "unverifiable":
            note = claim["verify_note"]

        status = "PASS" if ok else ("UNBOUND" if etype == "unverifiable" else "FAIL")
        evidence_lines.append(f"{claim_id}: evidence {status}; claim requires human review ({note})")
        print(f"  {claim_id:<12} {status:<6}  {preview}")
        if not ok:
            print(f"  {'':12}         -> {note}")

        claim["verified"] = None
        claim["evidence_check"] = {
            "status": "passed" if ok else ("unavailable" if etype == "unverifiable" else "failed"),
            "note": note,
        }
        claim["verify_note"] = f"{note}. Human review required; evidence availability does not verify the claim."
        if ok:
            evidence_passed += 1
        else:
            evidence_failed += 1

    total = len(claims)

    manifest["summary"] = {
        "total_claims": total,
        "verified": 0,
        "failed": 0,
        "unverified": total,
        "verifiability_rate": 0.0,
        "evidence_checks_passed": evidence_passed,
        "evidence_checks_failed": evidence_failed,
        "evidence_checked_at": datetime.now(timezone.utc).isoformat(),
    }

    try:
        _write_manifest_atomic(inspector_path, manifest)
    except OSError as exc:
        print(f"ERROR: cannot update inspector.json: {exc}", file=sys.stderr)
        result = VerificationResult(
            check="inspector_claims",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"cannot update inspector.json: {exc}"],
            finding_codes=["INSPECTOR_OUTPUT_ERROR"],
        )
        _write_result(json_output, result)
        return 2

    print(f"\n{'=' * 75}")
    print(f"  Evidence checks    : {evidence_passed} passed, {evidence_failed} failed or unavailable")
    print(f"  Claim verification : {total} require human review")
    print(f"  Result written to  : {inspector_path}")
    print(f"{'=' * 75}\n")

    exit_code = 1
    result = VerificationResult(
        check="inspector_claims",
        status="fail",
        executed=True,
        discovered=total,
        passed=0,
        failed=total,
        exit_code=exit_code,
        evidence=evidence_lines,
        finding_codes=["INSPECTOR_HUMAN_REVIEW_REQUIRED"],
    )
    if not _write_result(json_output, result):
        return 2
    return exit_code


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Check evidence availability; all claims require human review.",
    )
    parser.add_argument(
        "--inspector",
        type=Path,
        default=Path("narrative-output/inspector.json"),
        help="Path to inspector.json (default: narrative-output/inspector.json)",
    )
    parser.add_argument(
        "--allowed-base",
        type=Path,
        default=Path("narrative-output/analyst"),
        help="Base directory allowed for code-evidence scripts (default: narrative-output/analyst)",
    )
    parser.add_argument(
        "--json-output",
        type=Path,
        help="Write the canonical verification result JSON to this path.",
    )
    parser.add_argument("--_reference-check-worker", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args._reference_check_worker:
        try:
            worker_input = json.load(sys.stdin)
        except (json.JSONDecodeError, UnicodeError) as exc:
            print(f"Invalid URL check worker input: {exc}", file=sys.stderr)
            sys.exit(2)
        url = worker_input.get("url") if isinstance(worker_input, dict) else None
        result = _check_reference_url(url) if isinstance(url, str) else (False, "No 'url' in reference evidence")
        print(json.dumps({"ok": result[0], "note": result[1]}))
        return
    sys.exit(verify_inspector(args.inspector, args.allowed_base.resolve(), args.json_output))


if __name__ == "__main__":
    main()
