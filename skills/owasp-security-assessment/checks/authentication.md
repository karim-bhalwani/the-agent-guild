# Check: Authentication

**Purpose**: Verify identity is established correctly before granting access.

**When to use**: Any target with login, session, API key, service account, or agent/tool identity.

**What to inspect**: password/credential storage and hashing, session token generation/expiry, MFA presence, API key issuance/rotation, service-account/workload-identity scoping, agent-to-agent auth mechanism.

**Evidence to collect**: hashing algorithm used (e.g., bcrypt/argon2 vs. plain/MD5/SHA1), session token entropy/expiry config, presence of MFA enforcement, API key storage location, credential rotation policy.

**Common failure modes**: plaintext or weakly-hashed passwords, predictable/long-lived session tokens, no MFA on privileged accounts, shared static credentials for agent/service identity, missing rate limiting on login endpoints.

**Attack patterns**: credential stuffing, session fixation, token prediction, brute force.

**Validation strategy**: confirm the exact hashing/token library and configuration in code , do not assume weak auth from the mere presence of a login form.

**OWASP mappings**: Identification and Authentication Failures (Top 10); ASI03/ASI07 (agentic identity/auth) if agent-related.

**Remediation guidance**: use vetted libraries (argon2/bcrypt), short-lived rotated tokens, enforce MFA for privileged operations, per-agent scoped credentials.

**False-positive considerations**: test/dev-only auth bypass flags, feature-flagged auth paths not yet enabled in production.

