# Azure Stack Defaults

Microsoft Foundry (formerly Azure AI Foundry) is the team's default AI platform. Use a Foundry resource and project for new work; check existing classic projects before migrating. Verify feature availability, region, deployment type, quotas, lifecycle status, cost, and data residency against current documentation.

## Models and agents

- Choose a Foundry Models deployment against the application's evaluation, latency, cost, and safety requirements; do not assume one model family is best for every workload. Configure the deployment name and version rather than hardcoding them. Check regional availability and retirement dates.
- For Azure OpenAI v1 inference, use the deployment name as the `model` and select the Responses API when the deployed model supports it; use Chat Completions when it does not. Use a project endpoint and supported SDK where project capabilities are needed.
- Use a single model call when tools and orchestration are unnecessary. For agents, assess Foundry Agent Service prompt agents versus hosted agents based on control and operational requirements. Check each capability's GA or preview status before production use.

- In `azure-ai-projects` 2.x, create agents with `agents.create_version()` and talk to them through conversations and responses. The older `create_agent()`, threads and runs belong to the classic API; do not generate them for new work. Check the installed version first.

## Retrieval and data

- Use Azure AI Search (Foundry IQ) for vector or hybrid retrieval and semantic ranking. Select classic RAG or agentic retrieval based on requirements, feature availability, latency, and cost. Enforce the caller's document permissions before returning grounding content. See [azure-ai-search.md](./azure-ai-search.md) for index and query design.
- Select an embedding deployment for the corpus and evaluate retrieval quality. `text-embedding-3-small` and `text-embedding-3-large` are options where available. Use the same embedding model for indexing and queries; changing models requires a re-embedding and migration plan.
- The team's default for embedding pipeline orchestration and experiment tracking remains Databricks with MLflow when an external pipeline is needed. Foundry IQ integrated vectorization is an alternative when its supported sources and controls meet requirements.

## Identity and operations

- Prefer Microsoft Entra ID and managed identity with least-privilege RBAC for production. Use Azure Key Vault for unavoidable API keys, rotate them, and never expose secrets in prompts, responses, or logs.
- When several apps share models, put a gateway such as Azure API Management in front: limit by tokens, not only by request count, and let the gateway use its own managed identity to reach the model.
- For hosting and network controls on Container Apps or AKS, use the `ops` skill's `references/azure-containers.md`.
- Use Foundry evaluations, tracing, and monitoring where supported, and send telemetry to the organization's tool (for example Splunk or Azure Monitor). Track quality, safety, latency, token usage, errors, and cost; redact sensitive content before logging. Check preview status and consumption charges.

## Microsoft documentation

- [Microsoft Foundry overview](https://learn.microsoft.com/azure/foundry/what-is-foundry)
- [Foundry Models and endpoints](https://learn.microsoft.com/azure/foundry/foundry-models/concepts/endpoints)
- [Keyless Microsoft Entra authentication](https://learn.microsoft.com/azure/foundry/foundry-models/how-to/configure-entra-id)
- [Foundry Models region availability](https://learn.microsoft.com/azure/foundry/foundry-models/concepts/models-sold-directly-by-azure-region-availability)
- [RAG in Foundry IQ (Azure AI Search)](https://learn.microsoft.com/azure/search/retrieval-augmented-generation-overview)
- [Generate embeddings for search](https://learn.microsoft.com/azure/search/vector-search-how-to-generate-embeddings)
- [Migrate to the new agents API](https://learn.microsoft.com/azure/foundry/agents/how-to/migrate)
- [Foundry observability](https://learn.microsoft.com/azure/foundry/concepts/observability)
