# Azure AI Search for RAG

Index, query, and permission design for retrieval on Azure AI Search (also shown as Foundry IQ in Microsoft documentation). Check feature status, API version, and tier limits in the linked pages before relying on them.

## Choose the approach

| Need | Start with |
| --- | --- |
| Answers from one or a few known indexes | Classic RAG: one hybrid query with semantic ranking |
| Questions that need several searches or sources | Agentic retrieval with a knowledge base, if its features, latency, and cost fit |
| Supported source and standard chunking | Indexer with integrated vectorization |
| Custom parsing, enrichment, or redaction | Your own ingestion that pushes documents |

Start with a single index. Add a second stage, such as filtering by document first and then searching chunks, only when an eval shows that it helps.

## Index design

- Store one document per chunk. Give it a stable key made from the source ID and chunk number, so a new run replaces chunks instead of adding copies.
- Keep the fields needed for citations: title, source URL, page or section, and dates.
- Mark a field `filterable` only when queries filter on it. Most field attributes cannot change later without a rebuild.
- Record the embedding model and dimensions with the index. Queries must use the same model.
- When a source document changes or shrinks, delete its leftover chunks. When it is deleted, delete all of them.
- An index holds a copy of the source. Apply the same classification, retention, and deletion rules to it.

## Query design

- Use hybrid search: text and vector together. With semantic ranking, ask for about 50 vector candidates, then return fewer with `top`. Asking for only 5 starves the ranker.
- Do not compare `@search.score` from hybrid search with a fixed similarity threshold. Hybrid scores come from rank fusion and are small by design. Use the reranker score, and set the threshold with an eval.
- Keep vector filters in `preFilter` mode when a filter decides who may see a result. Very selective filters cost more, so measure them.
- Build filters from validated values. Escape `'` as `''` in OData strings, and use `search.in` for lists with a delimiter that cannot appear in a value.
- When nothing relevant comes back, say so. Do not let the model answer without sources.

## Permissions

Decide this before the first index is built, because it changes the schema.

1. Store who may read each chunk, or use built-in permission support where the source and API version support it.
2. Take the caller's identity and groups from the validated token on the server. Never accept them from the request body or from the model.
3. Apply the permission filter to every query, including counts, suggestions, and caches.
4. Test with an allowed user, a denied user, and a user whose access was just removed. Indexed permissions can lag behind the source.

## Identity and network

- Use Microsoft Entra ID with managed identity, and disable key access where possible. The app that answers questions needs only `Search Index Data Reader`. Give write roles to the ingestion identity alone.
- Use a private endpoint and disable public network access when the environment requires private traffic. Check that indexers can still reach their sources.

## Changing an index

1. Create a new index next to the old one, for example `docs-v2`.
2. Load it, then run the retrieval eval against both.
3. Move an index alias to the new index, so the app needs no code change.
4. Keep the old index until the new one is proven, then delete it with approval.

Check the result of every upload. A batch can succeed in part, so read the status of each document and retry only the ones that failed with 429 or 503.

## Tests

- Unit tests: chunk keys, filter building and escaping, and deletion of old chunks.
- Retrieval eval: for each question, is the expected source in the top results? Run it in CI as described in [llmops-observability.md](./llmops-observability.md#run-evals-in-ci).

## Microsoft documentation

- [Hybrid queries](https://learn.microsoft.com/azure/search/hybrid-search-how-to-query)
- [Vector query filters](https://learn.microsoft.com/azure/search/vector-search-filters)
- [Document-level access control](https://learn.microsoft.com/azure/search/search-document-level-access-overview)
- [Update or rebuild an index](https://learn.microsoft.com/azure/search/search-howto-reindex)
- [Index aliases](https://learn.microsoft.com/azure/search/search-how-to-alias)
- [Security best practices](https://learn.microsoft.com/azure/search/search-security-best-practices)
