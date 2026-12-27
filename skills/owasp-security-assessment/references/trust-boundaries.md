# Trust-Boundary Model & Security Graph

## Node Types

`ACTOR, SYSTEM, AGENT, MODEL, TOOL, DATA, MEMORY, NETWORK, IDENTITY, EXTERNAL SERVICE`

## Relationship Types

`READ, WRITE, EXECUTE, DELETE, NETWORK, AUTHENTICATED, UNTRUSTED, USER_CONTROLLED, MODEL_CONTROLLED, SECRET_ACCESS, PRIVILEGED, DESTRUCTIVE`

Pay special attention to transitions between trusted and untrusted components , that's where most real findings live.

## Security Graph

Where sufficient evidence exists, construct a conceptual graph, e.g.:

```
User
 └─ Application
     └─ Agent
         ├─ Model
         ├─ Memory
         ├─ Tool ── API
         ├─ MCP Server ── Tool
         ├─ Database
         └─ Network
```

Only include nodes and edges the repository/evidence actually establishes. Do not invent graph nodes.

Use the graph to trace attack paths: follow edges from `UNTRUSTED`/`USER_CONTROLLED` nodes toward `PRIVILEGED`/`DESTRUCTIVE`/`SECRET_ACCESS` nodes and note any missing authorization or validation gate along the way.

## Boundaries to Explicitly Assess (per `workflows/ai-agent-assessment.md`)

- **Prompt boundary**: trusted instructions vs. user input, retrieved content, tool output, external documents
- **Tool boundary**: authorization, input/output validation, privilege, destructive-op confirmation
- **Memory boundary**: isolation, persistence, cross-user access, poisoning, sensitive-data retention
- **Autonomy boundary**: human approval, irreversible actions, transaction/action limits, escalation paths
- **Network boundary**: internal services, cloud metadata endpoints, localhost, external APIs, unrestricted internet
- **Identity boundary**: user identity, agent identity, service identity, delegated credentials, privilege escalation

## Reuse for Threat-Model Output

The `threat model` output mode (see `SKILL.md` → Finding & Reporting Rules) presents: assets, actors, trust boundaries, attack surfaces, attack paths, security controls, residual risk , derived directly from this graph.

