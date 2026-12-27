"""Write the hook registration files, so the launcher text lives in one place.

Copilot reads these JSON files at session start. Each entry starts one PowerShell process.

Run ``python ci/generate_hook_registrations.py`` after a change here. ``--check`` only compares.
"""

from __future__ import annotations

import argparse
import json
import sys
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]

PROFILE = (
    "$(if ($env:COPILOT_HOME) { $env:COPILOT_HOME } elseif ($env:USERPROFILE) "
    "{ Join-Path $env:USERPROFILE '.copilot' } else { Join-Path $HOME '.copilot' })"
)
# Database servers whose MCP tools privacy mode blocks. db-call-guard.ps1 holds the same list.
DATABASE_SERVERS = (
    "azure-sql|bigquery|clickhouse|databricks|dbhub|duckdb|mariadb|mongo|mongodb|mysql|oracle"
    "|postgres|postgresql|redshift|snowflake|sqlite|sqlserver|sql-server|supabase"
)
DATABASE_TOOLS = (
    "^(?:mssql_run_query|mssql-.+|mcp_mssql_.+|(?:mcp_)?(?:[a-z0-9]+[-_]){0,2}"
    f"(?:{DATABASE_SERVERS})(?:[-_](?:mcp|server|db))*[-_].+)$"
)
# Tools of the GitHub MCP server that do what the command guard blocks in the terminal, after any server
# name. command-guard.ps1 holds the same list.
GITHUB_TOOLS = "merge_pull_request|delete_repository"
GUARDED_TOOLS = f"^(?:powershell|create|edit|apply_patch|(?:.+[-_])?(?:{GITHUB_TOOLS}))$"
PRIVACY_DENIAL = json.dumps(
    {
        "permissionDecision": "deny",
        "permissionDecisionReason": "TAG data privacy mode is on, but its database guard could not run. "
        "Do not retry. Ask the user to reinstall TAG or to check it with tag-observe doctor.",
    },
    separators=(",", ":"),
)


@dataclass(frozen=True)
class Hook:
    """One hook entry."""

    event: str
    category: str
    script: str
    launcher: str = "open"
    matcher: str = ""
    arguments: str = ""
    timeout: int = 5

    def command(self) -> str:
        """Return the PowerShell command the host runs."""
        path = f"-ChildPath 'hooks' -AdditionalChildPath '{self.category}', '{self.script}.ps1'"
        if self.launcher == "plain":
            return f"& (Join-Path -Path {PROFILE} {path})"
        if self.launcher == "open":
            # A missing or broken script must not block the host.
            run = f"& $p{self.arguments}"
            return (
                f"try {{ $p = Join-Path -Path {PROFILE} {path}; if (Test-Path -LiteralPath $p) "
                f"{{ {run} }} else {{ '{{}}' }} }} catch {{ '{{}}' }}; exit 0"
            )
        # Privacy mode must not end quietly: with its flag file present, a guard that cannot run denies.
        return (
            f"$r = {PROFILE}; try {{ $p = Join-Path -Path $r {path}; if (Test-Path -LiteralPath $p) "
            "{ & $p; exit 0 } } catch { $null = $_ }; $o = '{}'; try { if (Test-Path -LiteralPath "
            f"(Join-Path $r 'tag-data-privacy' 'block-mssql-tool')) {{ $o = '{PRIVACY_DENIAL}' }} }} "
            "catch { $null = $_ }; $o; exit 0"
        )

    def entry(self) -> dict[str, object]:
        """Return the JSON entry."""
        entry: dict[str, object] = {"type": "command"}
        if self.matcher:
            entry["matcher"] = self.matcher
        entry["powershell"] = self.command()
        entry["timeoutSec"] = self.timeout
        return entry


CORE = "the-agent-guild-core"
DATA = "the-agent-guild-data"
EVOLVE = "the-agent-guild-evolve"
OBSERVE = "the-agent-guild-observe"
SAFETY = "the-agent-guild-safety"

# verify-installed-core.ps1 compares the core file word for word, so its two launchers stay plain.
REGISTRATIONS: dict[str, tuple[Hook, ...]] = {
    f"{CORE}.json": (
        Hook("sessionStart", CORE, "session-start", launcher="plain"),
        Hook("postToolUse", CORE, "file-advisors", launcher="plain", matcher="^(?:create|edit|apply_patch)$"),
    ),
    f"{DATA}.json": (Hook("preToolUse", DATA, "db-call-guard", launcher="closed", matcher=DATABASE_TOOLS),),
    "the-agent-guild-guards.json": (Hook("preToolUse", SAFETY, "pre-tool-guards", matcher=GUARDED_TOOLS),),
    f"{OBSERVE}.json": (Hook("errorOccurred", OBSERVE, "host-error"),),
    f"{SAFETY}.json": (
        Hook("postToolUse", SAFETY, "secret-redactor", matcher="^(?:view|grep|rg|powershell|read_powershell)$"),
        Hook("agentStop", SAFETY, "stop-gate", timeout=600),
    ),
    "the-agent-guild-subagents.json": (Hook("subagentStart", CORE, "subagent-start"),),
    # Not active here. 'tag-observe enable-usage' copies it to hooks/the-agent-guild-usage.json.
    # The name must not end in .json: VS Code loads those from subfolders of hooks too.
    f"{OBSERVE}/usage-registration.json.template": (
        Hook(
            "postToolUse",
            OBSERVE,
            "usage-recorder",
            matcher="^(?:skill|view|tag-data-privacy-.+)$",
            arguments=" -EventName postToolUse",
        ),
        # Copilot CLI ignored a matcher on postToolUseFailure.
        Hook("postToolUseFailure", OBSERVE, "usage-recorder", arguments=" -EventName postToolUseFailure"),
        Hook("subagentStart", OBSERVE, "usage-recorder", arguments=" -EventName subagentStart"),
    ),
    # Not active here. 'tag-evolve enable' copies it to hooks/the-agent-guild-evolve.json.
    f"{EVOLVE}/evolve-registration.json.template": (Hook("postToolUseFailure", EVOLVE, "evolve-recorder"),),
}


def render(hooks: tuple[Hook, ...]) -> str:
    """Return the text of one registration file."""
    events: dict[str, list[dict[str, object]]] = {}
    for hook in hooks:
        events.setdefault(hook.event, []).append(hook.entry())
    return json.dumps({"version": 1, "hooks": events}, indent=2) + "\n"


def stale_files(root: Path) -> list[str]:
    """Return the registration files that differ from this script, plus unknown ones."""
    hooks_root = root / "hooks"
    stale = []
    for name, hooks in REGISTRATIONS.items():
        path = hooks_root / name
        if not path.is_file() or path.read_text(encoding="utf-8") != render(hooks):
            stale.append(name)
    found = sorted(path.relative_to(hooks_root).as_posix() for path in hooks_root.rglob("*.json"))
    stale.extend(sorted((name for name in found if name not in REGISTRATIONS), key=lambda name: ("/" in name, name)))
    return stale


def main(argv: list[str] | None = None) -> int:
    """Write or check the registration files."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Compare only; exit 1 when a file is stale.")
    args = parser.parse_args(argv)
    if args.check:
        stale = stale_files(REPO_ROOT)
        for name in stale:
            print(f"STALE hooks/{name}: run python ci/generate_hook_registrations.py")
        if not stale:
            print(f"Hook registrations match the generator: {len(REGISTRATIONS)} files.")
        return int(bool(stale))
    for name, hooks in REGISTRATIONS.items():
        path = REPO_ROOT / "hooks" / name
        path.write_text(render(hooks), encoding="utf-8", newline="\n")
    print(f"Wrote {len(REGISTRATIONS)} hook registrations.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
