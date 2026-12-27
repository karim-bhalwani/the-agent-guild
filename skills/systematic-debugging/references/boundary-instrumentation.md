# Component Boundary Instrumentation

Load this reference when the failure spans components and the exact boundary where a value becomes incorrect is unclear.

Use this pattern when the failure path spans multiple components and the exact boundary is unclear.

Add temporary instrumentation at each layer boundary:

```python
# Data pipeline example - add at each stage boundary
import logging
logger = logging.getLogger(__name__)

# Before calling the next stage
logger.debug("BOUNDARY: entering [stage_name] | input shape=%s | sample=%s",
             df.shape, df.head(2).to_dict())

# After receiving output from a stage
logger.debug("BOUNDARY: exiting [stage_name] | output shape=%s | null_count=%s",
             df.shape, df.isnull().sum().to_dict())
```

## Rules

- Always remove boundary logging after the root cause is confirmed.
- Log at `DEBUG` level, never `INFO` or higher (boundary logging is noisy in production).
- For LLM calls, log the prompt token count and the raw response before any parsing.
- For API calls, specify request payload fields and response status capture before deserialization; redact secrets and PII.
- For Spark/data pipelines, log shape or schema and null counts at each transform stage. Where `.count()` is needed to force execution or verify cardinality, list the action, its cost, and the stage where it occurs; prefer existing metrics when they are sufficient.
- Record every temporary boundary instrumentation location in a **Cleanup Required** section. The cleanup section remains required until an implementing agent confirms removal.

## Read-only Propose-Don't-Add Variant

Read-only diagnosis agents (`debug-detective`) do not add temporary instrumentation.

- Identify and list the instrumentation needed at each boundary.
- Specify the file, line or function, event entering and exiting, and redaction requirements.
- Route implementation to `@senior-developer`.
- Never claim the instrumentation was installed or cleanup was verified.
