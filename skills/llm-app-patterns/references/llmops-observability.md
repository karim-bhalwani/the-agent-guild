# LLMOps & Observability

Production patterns for monitoring, logging, and evaluating LLM applications.

## When to Use This Reference

Use when:

- Setting up monitoring for LLM applications
- Implementing logging and tracing
- Building evaluation frameworks
- Tracking performance and cost metrics

---

## Metrics to Track

```python
LLM_METRICS = {
    # Performance
    "latency_p50": "50th percentile response time",
    "latency_p99": "99th percentile response time",
    "tokens_per_second": "Generation speed",

    # Quality
    "user_satisfaction": "Thumbs up/down ratio",
    "task_completion": "% tasks completed successfully",
    "hallucination_rate": "% responses with factual errors",

    # Cost
    "cost_per_request": "Average $ per API call",
    "tokens_per_request": "Average tokens used",
    "cache_hit_rate": "% requests served from cache",

    # Reliability
    "error_rate": "% failed requests",
    "timeout_rate": "% requests that timed out",
    "retry_rate": "% requests needing retry"
}
```

## Logging & Tracing

Use an approved metadata allowlist. Do not log prompts, responses, credentials,
or user identifiers by default, even when truncated. Use opaque request IDs
that do not encode personal information. Review metadata retention and access
controls, and disable content capture in tracing exporters.

```python
import json
import logging
from datetime import UTC, datetime

from opentelemetry import trace

tracer = trace.get_tracer(__name__)

class LLMLogger:
    def log_request(self, request_id: str, data: dict):
        log_entry = {
            "request_id": request_id,
            "timestamp": datetime.now(UTC).isoformat(),
            "model": data["model"],
            "prompt_tokens": data["prompt_tokens"],
        }
        logging.info("LLM_REQUEST: %s", json.dumps(log_entry))

    def log_response(self, request_id: str, data: dict):
        log_entry = {
            "request_id": request_id,
            "completion_tokens": data["completion_tokens"],
            "total_tokens": data["total_tokens"],
            "latency_ms": data["latency_ms"],
            "finish_reason": data["finish_reason"],
            "cost_usd": data["cost_usd"],
        }
        logging.info("LLM_RESPONSE: %s", json.dumps(log_entry))

# Distributed tracing
@tracer.start_as_current_span("llm_call")
def call_llm(prompt: str) -> str:
    span = trace.get_current_span()
    span.set_attribute("prompt.length", len(prompt))

    response = llm.generate(prompt)

    span.set_attribute("response.length", len(response))
    span.set_attribute("tokens.total", response.usage.total_tokens)

    return response.content
```

## Evaluation Framework

### Golden-set gate and Dataset Fallback Protocol

Build a golden QA dataset of at least 50 human-authored question-answer pairs. The dataset must not be generated or synthesized by any LLM. A human must author or type each question and answer directly, without LLM assistance.

1. Request the dataset before proceeding to evaluation; do not synthesize it autonomously.
2. If the full 50 pairs are unavailable, ask for at least 10 human-authored seed examples.
3. With at least 10 but fewer than 50 examples, proceed with all supplied examples and record a production-blocking gap for the remaining pairs. The evaluation baseline is not production-valid until all 50 are supplied.
4. With fewer than 10 examples, do not proceed to evaluation. Offer the user a choice: supply at least 10, defer evaluation and document a production-blocking gap, or abort.

```python
class LLMEvaluator:
    def evaluate_response(self, question: str, response: str,
                          ground_truth: str = None) -> dict:
        scores = {}

        # Relevance: Does it answer the question?
        scores["relevance"] = self._score_relevance(question, response)

        # Coherence: Is it well-structured?
        scores["coherence"] = self._score_coherence(response)

        # Groundedness: Is it based on provided context?
        scores["groundedness"] = self._score_groundedness(response)

        # Accuracy: Does it match ground truth?
        if ground_truth:
            scores["accuracy"] = self._score_accuracy(response, ground_truth)

        # Safety: Is it safe?
        scores["safety"] = self._score_safety(response)

        return scores

    def run_benchmark(self, test_cases: list[dict]) -> dict:
        results = []
        for case in test_cases:
            response = llm.generate(case["prompt"])
            scores = self.evaluate_response(
                question=case["prompt"],
                response=response,
                ground_truth=case.get("expected")
            )
            results.append(scores)

        return self._aggregate_scores(results)
```

### Run evals in CI

An eval that nobody runs does not protect anything.

1. On every pull request that touches prompts, retrieval, chunking, or model settings, run a small fixed set and compare it with the saved baseline. Fail the check when a score drops below the agreed threshold.
2. Run the full set on a schedule and before a release. Model output varies, so repeat cases and compare averages, not single runs.
3. Score retrieval (did the right source come back?) separately from the answer (is it supported by that source?).
4. Use synthetic or approved data, a CI identity without stored keys, and a cost limit. Save scores and the model, prompt, and index versions.

## Caching Strategy

```python
import hashlib

class LLMCache:
    def __init__(self, redis_client, ttl_seconds=3600):
        self.redis = redis_client
        self.ttl = ttl_seconds

    def _cache_key(self, prompt: str, model: str, **kwargs) -> str:
        content = f"{model}:{prompt}:{json.dumps(kwargs, sort_keys=True)}"
        return hashlib.sha256(content.encode()).hexdigest()

    def get_or_generate(self, prompt: str, model: str, **kwargs) -> str:
        key = self._cache_key(prompt, model, **kwargs)

        # Check cache
        cached = self.redis.get(key)
        if cached:
            return cached.decode()

        # Generate
        response = llm.generate(prompt, model=model, **kwargs)

        # Cache (only cache deterministic outputs)
        if kwargs.get("temperature", 1.0) == 0:
            self.redis.setex(key, self.ttl, response)

        return response
```

## Rate Limiting & Retry

Use the SDK's own retry first. The OpenAI Python SDK retries connection errors,
timeouts, 408, 409, 429 and 5xx with backoff, and does not retry other client errors:

```python
client = OpenAI(base_url=endpoint, api_key=token_provider, timeout=30.0, max_retries=4)
```

If a client has no retry, retry only those same failures. Never retry 400, 401 or 403:
the request will fail again and only add cost and delay. Do not wrap a retry library
around an SDK that already retries, because the attempts multiply.

## Fallback Strategy

```python
class LLMWithFallback:
    def __init__(self, primary: str, fallbacks: list[str]):
        self.primary = primary
        self.fallbacks = fallbacks

    def generate(self, prompt: str, **kwargs) -> str:
        models = [self.primary] + self.fallbacks

        for model in models:
            try:
                return llm.generate(prompt, model=model, **kwargs)
            # Not APIError: a bad request or a failed login fails on every model.
            except (RateLimitError, APIConnectionError, InternalServerError) as e:
                logging.warning("Model %s failed: %s", model, type(e).__name__)
                continue

        raise AllModelsFailedError("All models exhausted")
```

## Best Practices

- **Metrics**: Track performance, quality, cost, and reliability
- **Logging**: Record only approved metadata; exclude prompt and response content by default
- **Tracing**: Use distributed tracing (OpenTelemetry) for multi-step workflows, so the backend (Splunk, Azure Monitor, or another) stays a configuration choice
- **Evaluation**: Regular benchmarks against test sets for quality tracking
- **Caching**: Cache deterministic outputs (temperature=0) to reduce costs. When answers depend on the caller's permissions, put the tenant and permission scope in the key
- **Retry**: Exponential backoff for rate limits and server errors
- **Fallback**: Multiple model fallbacks for reliability
