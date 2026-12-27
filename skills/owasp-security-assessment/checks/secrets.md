# Check: Secrets

**Purpose**: Verify credentials, API keys, and tokens are never hardcoded, logged, or exposed in prompts/config committed to source control.

**When to use**: Any target with configuration, environment variables, system prompts, or CI/CD pipelines.

**What to inspect**: source code and config files for literal credentials, `.env` files committed to version control, secrets in system prompts or LLM context, secrets in logs, CI/CD pipeline variable exposure.

**Evidence to collect**: exact file:line of any hardcoded value that looks like a credential/key; confirm it's a real secret pattern, not a placeholder/test fixture, before flagging as confirmed.

**Common failure modes**: API keys committed to source control, credentials embedded in hidden context (LLM02/LLM08), secrets printed in logs or error messages, shared long-lived secrets instead of short-lived scoped tokens.

**Attack patterns**: source-control history mining, log scraping, prompt-extraction of embedded secrets.

**Validation strategy**: never fabricate that a secret exists , quote the exact string pattern found (redacted in the report) and its location; distinguish an obvious placeholder (`YOUR_API_KEY_HERE`) from a real-looking value.

**OWASP mappings**: Cryptographic Failures / Security Misconfiguration (Top 10); LLM02 Sensitive Information Disclosure; LLM08 Hidden Context Exposure.

**Remediation guidance**: move to a secrets manager/vault or environment injection at deploy time, rotate any exposed credential, add secret-scanning to CI.

**False-positive considerations**: test fixtures with obviously fake values, `.env.example` templates.

