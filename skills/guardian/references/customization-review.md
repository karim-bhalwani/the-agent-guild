# Customization Review

Load when reviewing changes to agents, skills, instructions, or hooks.

## Capability Risk

For changes to agents, skills, or instructions, identify the most powerful
capability actually granted or requested. Unknown authority remains unverified.
Apply existing review and approval requirements at every level.

- **Read-only:** Check scoped evidence and verify that writes and execution are
  not granted unnecessarily.
- **Writes or external access:** Also check target boundaries, data exposure,
  permissions, and relevant failure or rollback evidence.
- **Destructive or privileged actions:** Also require independent review and
  evidence of the existing human approval boundary before release.

Report missing evidence rather than treating instructions as technical
permission enforcement. Never relax a stronger existing gate.
