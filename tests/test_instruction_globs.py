"""The LLM rules must load for the files that hold LLM code, whatever the project layout."""

import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]


def apply_to(name: str) -> list[str]:
    text = (ROOT / "instructions" / f"{name}.instructions.md").read_text(encoding="utf-8")
    match = re.search(r'^applyTo: "(.+)"$', text, re.MULTILINE)
    assert match, f"{name} has no applyTo"
    return [glob.strip() for glob in match.group(1).split(",")]


def matches(path: str, globs: list[str]) -> bool:
    def to_regex(glob: str) -> str:
        pattern = re.escape(glob).replace(r"\*\*/", "(?:.*/)?").replace(r"\*\*", ".*")
        return pattern.replace(r"\*", "[^/]*")

    return any(re.fullmatch(to_regex(glob), path) for glob in globs)


@pytest.mark.parametrize(
    "path",
    [
        "src/app/retrieval/retriever.py",
        "src/app/retrieval/router.py",
        "src/app/chunking/chunker.py",
        "src/app/enrichment/prompts.py",
        "core/llm_client.py",
        "core/prompt_loader.py",
        "core/prompts.yaml",
        "modules/rag/engine.py",
        "src/services/openaiClient.ts",
        "src/embeddings.py",
    ],
)
def test_llm_rules_load_for_llm_code(path: str) -> None:
    assert matches(path, apply_to("llm-apps"))


@pytest.mark.parametrize(
    "path", ["src/storage/blob.py", "src/fragment.py", "api/routes/health.py", "README.md"]
)
def test_llm_rules_stay_out_of_other_code(path: str) -> None:
    assert not matches(path, apply_to("llm-apps"))


@pytest.mark.parametrize(
    "path", ["k8s/deployment.yaml", "deploy/charts/api/templates/deployment.yaml", "infra/main.bicep"]
)
def test_iac_rules_load_for_kubernetes(path: str) -> None:
    assert matches(path, apply_to("iac"))


def test_iac_rules_stay_out_of_other_yaml() -> None:
    assert not matches(".github/workflows/ci.yml", apply_to("iac"))


@pytest.mark.parametrize("language", ["python-standards", "typescript-standards"])
def test_language_rules_point_to_the_llm_rules(language: str) -> None:
    text = (ROOT / "instructions" / f"{language}.instructions.md").read_text(encoding="utf-8")
    assert "llm-apps.instructions.md" in text


def test_no_guidance_tells_agents_to_log_prompts_by_default() -> None:
    pattern = re.compile(r"^- (?:\[ \] )?(?:Log|Observability captures) prompts?,", re.MULTILINE)
    files = [*ROOT.glob("instructions/*.md"), *ROOT.glob("agents/*.md"), *ROOT.glob("skills/**/*.md")]
    assert [str(f.relative_to(ROOT)) for f in files if pattern.search(f.read_text("utf-8"))] == []
