import importlib.util
import http.client
import json
import os
import socket
import ssl
import subprocess
import sys
from pathlib import Path
from types import ModuleType

import jsonschema
import pytest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "skills" / "data-narrative" / "inspector" / "scripts" / "verify_claims.py"
SCHEMA = ROOT / "skills" / "data-narrative" / "inspector" / "references" / "output-schema.json"


@pytest.fixture
def verifier_module() -> ModuleType:
    spec = importlib.util.spec_from_file_location("verify_claims", SCRIPT)
    assert spec is not None
    assert spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.mark.parametrize("port_suffix", ["", ":443"])
def test_public_https_url_allows_default_port_and_443(
    monkeypatch: pytest.MonkeyPatch,
    verifier_module: ModuleType,
    port_suffix: str,
) -> None:
    monkeypatch.setattr(
        verifier_module.socket,
        "getaddrinfo",
        lambda *_args, **_kwargs: [(socket.AF_INET, socket.SOCK_STREAM, socket.IPPROTO_TCP, "", ("8.8.8.8", 443))],
    )

    is_valid, reason, address = verifier_module._is_public_https_url(f"https://example.com{port_suffix}/")

    assert is_valid
    assert reason == "URL is valid"
    assert address == "8.8.8.8"


def test_https_url_rejects_non_global_address(
    monkeypatch: pytest.MonkeyPatch,
    verifier_module: ModuleType,
) -> None:
    monkeypatch.setattr(
        verifier_module.socket,
        "getaddrinfo",
        lambda *_args, **_kwargs: [(socket.AF_INET, socket.SOCK_STREAM, socket.IPPROTO_TCP, "", ("100.64.0.1", 443))],
    )

    is_valid, reason, address = verifier_module._is_public_https_url("https://example.com/")

    assert not is_valid
    assert reason == "Non-public IP not allowed: 100.64.0.1"
    assert address is None


def test_ac_004_reference_check_has_hard_deadline_for_dns_and_slow_headers(
    monkeypatch: pytest.MonkeyPatch,
    verifier_module: ModuleType,
) -> None:
    calls: list[tuple[list[str], float, str]] = []

    def time_out_worker(
        command: list[str],
        *,
        timeout: float,
        input: str,
        **_kwargs: object,
    ) -> subprocess.CompletedProcess[str]:
        calls.append((command, timeout, input))
        raise subprocess.TimeoutExpired(command, timeout)

    monkeypatch.setattr(subprocess, "run", time_out_worker)
    monkeypatch.setattr(
        verifier_module,
        "_is_public_https_url",
        lambda _url: (True, "URL is valid", "8.8.8.8"),
    )
    monkeypatch.setattr(
        verifier_module.socket,
        "create_connection",
        lambda *_args, **_kwargs: (_ for _ in ()).throw(OSError("offline test")),
    )

    result = verifier_module._verify_reference_claim({"url": "https://example.com/"})

    assert calls, "reference verification must run inside a deadline-enforced worker"
    assert calls[0][1] == 15
    assert calls[0][0][-1] == "--_reference-check-worker"
    assert json.loads(calls[0][2]) == {"url": "https://example.com/"}
    assert result == (False, "URL check exceeded the 15-second deadline")


def test_reference_check_returns_worker_result_without_network(
    monkeypatch: pytest.MonkeyPatch,
    verifier_module: ModuleType,
) -> None:
    def successful_worker(
        _command: list[str],
        *,
        timeout: float,
        **_kwargs: object,
    ) -> subprocess.CompletedProcess[str]:
        assert timeout == 15
        return subprocess.CompletedProcess(
            args=[],
            returncode=0,
            stdout=json.dumps({"ok": True, "note": "URL reachable (HTTP 200)"}),
            stderr="",
        )

    monkeypatch.setattr(subprocess, "run", successful_worker)

    result = verifier_module._verify_reference_claim({"url": "https://example.com/"})

    assert result == (True, "URL reachable (HTTP 200)")


def test_reference_worker_is_terminated_when_deadline_expires(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    verifier_module: ModuleType,
) -> None:
    worker = tmp_path / "slow_worker.py"
    worker.write_text("import time\ntime.sleep(10)\n", encoding="utf-8")
    monkeypatch.setattr(verifier_module, "__file__", str(worker))
    monkeypatch.setattr(verifier_module, "_REFERENCE_CHECK_TIMEOUT_SECONDS", 0.2)

    result = verifier_module._verify_reference_claim({"url": "https://example.com/"})

    assert result == (False, "URL check exceeded the 0.2-second deadline")


def test_reference_worker_rejects_private_address_without_network(verifier_module: ModuleType) -> None:
    ok, note = verifier_module._verify_reference_claim({"url": "https://127.0.0.1/"})

    assert not ok
    assert "Non-public IP not allowed" in note


@pytest.mark.parametrize(("status", "expected"), [(200, True), (302, False)])
def test_reference_check_pins_address_and_does_not_follow_redirects(
    monkeypatch: pytest.MonkeyPatch,
    verifier_module: ModuleType,
    status: int,
    expected: bool,
) -> None:
    observed: dict[str, object] = {}
    monkeypatch.setattr(verifier_module, "_is_public_https_url", lambda _url: (True, "valid", "8.8.8.8"))
    monkeypatch.setattr(
        socket,
        "create_connection",
        lambda address, **_kwargs: observed.setdefault("address", address),
    )

    class Context:
        minimum_version: ssl.TLSVersion

        def wrap_socket(self, _socket: object, *, server_hostname: str) -> object:
            observed["server_hostname"] = server_hostname
            return object()

    class Response:
        def __init__(self) -> None:
            self.status = status

        def read(self) -> bytes:
            return b""

    class Connection:
        def __init__(self, host: str, *, port: int, timeout: int) -> None:
            observed["connection"] = (host, port, timeout)
            self.sock: object = None

        def request(self, method: str, path: str, *, headers: dict[str, str]) -> None:
            observed["request"] = (method, path, headers["Host"])

        def getresponse(self) -> Response:
            return Response()

        def close(self) -> None:
            pass

    monkeypatch.setattr(ssl, "create_default_context", Context)
    monkeypatch.setattr(http.client, "HTTPSConnection", Connection)

    ok, note = verifier_module._check_reference_url("https://example.com/resource")

    assert ok is expected
    assert observed["address"] == ("8.8.8.8", 443)
    assert observed["server_hostname"] == "example.com"
    assert observed["connection"] == ("8.8.8.8", 443, 15)
    assert observed["request"] == ("HEAD", "/resource", "example.com")
    if status == 302:
        assert "redirects are not followed" in note


@pytest.mark.parametrize("address", ["224.0.0.1", "ff02::1"])
def test_ac_001_https_url_rejects_multicast_address(
    monkeypatch: pytest.MonkeyPatch,
    verifier_module: ModuleType,
    address: str,
) -> None:
    monkeypatch.setattr(
        verifier_module.socket,
        "getaddrinfo",
        lambda *_args, **_kwargs: [(0, socket.SOCK_STREAM, socket.IPPROTO_TCP, "", (address, 443))],
    )

    is_valid, reason, vetted_address = verifier_module._is_public_https_url("https://example.com/")

    assert not is_valid
    assert "Non-public IP not allowed" in reason
    assert vetted_address is None


@pytest.mark.parametrize("port_suffix", [":80", ":8443", ":65536"])
def test_https_url_rejects_ports_other_than_443(
    monkeypatch: pytest.MonkeyPatch,
    verifier_module: ModuleType,
    port_suffix: str,
) -> None:
    def unexpected_dns_lookup(*_args: object, **_kwargs: object) -> list[object]:
        pytest.fail("DNS lookup should not occur for a disallowed HTTPS port")

    monkeypatch.setattr(verifier_module.socket, "getaddrinfo", unexpected_dns_lookup)

    is_valid, _reason, address = verifier_module._is_public_https_url(f"https://example.com{port_suffix}/")

    assert not is_valid
    assert address is None


def test_code_evidence_source_is_checked_without_execution(tmp_path: Path) -> None:
    script = tmp_path / "analyst.py"
    marker = tmp_path / "executed.txt"
    script.write_text(
        f"from pathlib import Path\nPath({str(marker)!r}).write_text('executed', encoding='utf-8')\n",
        encoding="utf-8",
    )
    manifest = tmp_path / "inspector.json"
    manifest.write_text(
        json.dumps(
            {
                "claims": [
                    {
                        "claim_id": "claim-001",
                        "text": "The result is 99",
                        "evidence_type": "code",
                        "evidence": {"code": {"script": str(script), "line_start": 2, "line_end": 2}},
                        "verified": True,
                    }
                ]
            }
        ),
        encoding="utf-8",
    )

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--inspector", str(manifest), "--allowed-base", str(tmp_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        env={**os.environ, "PYTHONUTF8": "1"},
    )

    claim = json.loads(manifest.read_text(encoding="utf-8"))["claims"][0]
    assert result.returncode == 1
    assert claim["verified"] is None
    assert claim["evidence_check"]["status"] == "passed"
    assert "not executed" in claim["evidence_check"]["note"].lower()
    assert "human review" in claim["verify_note"].lower()
    assert not marker.exists()


def test_code_evidence_rejects_cited_lines_beyond_source(tmp_path: Path) -> None:
    script = tmp_path / "analyst.py"
    script.write_text("result = 42\n", encoding="utf-8")
    manifest = tmp_path / "inspector.json"
    manifest.write_text(
        json.dumps(
            {
                "claims": [
                    {
                        "claim_id": "claim-001",
                        "text": "The result is 42",
                        "evidence_type": "code",
                        "evidence": {
                            "code": {
                                "script": str(script),
                                "line_start": 1,
                                "line_end": 2,
                            }
                        },
                        "verified": True,
                    }
                ]
            }
        ),
        encoding="utf-8",
    )

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--inspector", str(manifest), "--allowed-base", str(tmp_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        env={**os.environ, "PYTHONUTF8": "1"},
    )

    claim = json.loads(manifest.read_text(encoding="utf-8"))["claims"][0]
    assert result.returncode == 1
    assert claim["evidence_check"]["status"] == "failed"
    assert "script has 1 lines" in claim["evidence_check"]["note"]
    assert claim["verified"] is None


def test_unverifiable_claim_is_schema_valid_and_requires_review(tmp_path: Path) -> None:
    data = {
        "meta": {
            "dataset": "data.csv",
            "report_file": "report.md",
            "generated_at": "2026-12-11T00:00:00Z",
            "roles": {},
        },
        "claims": [
            {
                "claim_id": "claim-001",
                "text": "No evidence was found.",
                "evidence_type": "unverifiable",
                "evidence": {},
                "verify_note": "No upstream evidence found",
            }
        ],
    }
    manifest = tmp_path / "inspector.json"
    manifest.write_text(json.dumps(data), encoding="utf-8")

    jsonschema.validate(data, json.loads(SCHEMA.read_text(encoding="utf-8")))
    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--inspector", str(manifest), "--allowed-base", str(tmp_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        env={**os.environ, "PYTHONUTF8": "1"},
    )

    assert result.returncode == 1
    updated = json.loads(manifest.read_text(encoding="utf-8"))
    assert updated["claims"][0]["verified"] is None
    assert updated["claims"][0]["evidence_check"]["status"] == "unavailable"
    assert "No upstream evidence found" in updated["claims"][0]["verify_note"]
    jsonschema.validate(updated, json.loads(SCHEMA.read_text(encoding="utf-8")))


def test_empty_claim_list_is_an_input_error(tmp_path: Path) -> None:
    manifest = tmp_path / "inspector.json"
    manifest.write_text('{"claims": []}', encoding="utf-8")

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--inspector", str(manifest)],
        capture_output=True,
        text=True,
    )

    assert result.returncode == 2
    assert "no claims" in result.stderr.lower()


def _manifest_with_evidence(evidence: dict[str, object]) -> dict[str, object]:
    return {
        "meta": {
            "dataset": "data.csv",
            "report_file": "report.md",
            "generated_at": "2026-12-12T00:00:00Z",
            "roles": {},
        },
        "claims": [
            {
                "claim_id": "claim-001",
                "text": "Revenue increased.",
                "evidence_type": "code",
                "evidence": evidence,
            }
        ],
    }


def test_ac_001_existing_manifest_without_context_remains_valid() -> None:
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    manifest = _manifest_with_evidence({"code": {"script": "analyst.py", "line_start": 1}})
    jsonschema.validate(manifest, schema)


def test_ac_002_evidence_context_survives_evidence_check(tmp_path: Path) -> None:
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    script = tmp_path / "analyst.py"
    script.write_text("result = 42\n", encoding="utf-8")
    context = {
        "units": "USD",
        "period": "2026",
        "population": "active customers",
        "assumptions": ["constant prices"],
        "calculation_inputs": ["gross revenue", "discounts"],
    }
    data = _manifest_with_evidence({"code": {"script": str(script), "line_start": 1}, "context": context})
    jsonschema.validate(data, schema)
    manifest = tmp_path / "inspector.json"
    manifest.write_text(json.dumps(data), encoding="utf-8")

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--inspector", str(manifest), "--allowed-base", str(tmp_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        env={**os.environ, "PYTHONUTF8": "1"},
    )

    assert result.returncode == 1
    updated = json.loads(manifest.read_text(encoding="utf-8"))
    assert updated["claims"][0]["evidence"]["context"] == context
    assert updated["claims"][0]["verified"] is None
    jsonschema.validate(updated, schema)


@pytest.mark.parametrize(
    "context",
    [
        {"units": 12},
        {"period": "  "},
        {"assumptions": [""]},
        {"calculation_inputs": "revenue"},
        {"unknown": "value"},
    ],
)
def test_ac_003_invalid_evidence_context_is_rejected(context: dict[str, object]) -> None:
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    manifest = _manifest_with_evidence({"context": context})
    with pytest.raises(jsonschema.ValidationError):
        jsonschema.validate(manifest, schema)
