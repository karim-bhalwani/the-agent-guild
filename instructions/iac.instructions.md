---
name: "Infrastructure as Code Standards"
description: "Bicep, Terraform and Kubernetes manifest conventions: validation, what-if or plan before apply, secure parameters, managed identity, pod security and pinned versions. Use when writing or editing Bicep, Terraform, Helm or Kubernetes files."
applyTo: "**/*.bicep, **/*.bicepparam, **/*.tf, **/*.tfvars, **/*.tftest.hcl, **/k8s/**/*.yaml, **/k8s/**/*.yml, **/kubernetes/**/*.yaml, **/kubernetes/**/*.yml, **/helm/**/*.yaml, **/charts/**/*.yaml, **/kustomization.yaml, **/containerapp*.yaml"
version: "2.0.1"
updated: "28-December-2026"
---

# Infrastructure as Code Standards

Defaults for any IaC project. If the project's platform conventions differ, follow the project.

## Change Safety

- Validate after every edit: `az bicep build` and `az bicep lint`, or `terraform fmt -check`, `terraform validate` and `tflint`.
- Run `az deployment group what-if` or `terraform plan` and show the diff before any deployment.
- Never run `az deployment ... create` or `terraform apply` without explicit user approval of the reviewed plan.
- Protect stateful resources with resource locks or provider-native deletion protection. Terraform `prevent_destroy` blocks destruction only while its resource block remains configured; Terraform does not persist this lifecycle rule in state. Review the plan before applying, especially when removing resource configuration.

## Secrets and Identity

- Mark secret parameters `@secure()` and resolve them from Key Vault references; never commit secrets in `.bicepparam` or `.tfvars`.
- Prefer managed identities and Azure RBAC role assignments over access keys and connection strings.
- Disable public network access and local or key-based auth where the service supports Entra ID.

## Kubernetes

- Validate with `kubeconform -strict` (or `helm template` piped into it) and review `kubectl diff` before any apply. Never apply to a shared cluster without explicit user approval.
- Set `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `capabilities.drop: [ALL]` and `seccompProfile.type: RuntimeDefault`.
- Set CPU and memory requests, a memory limit, and separate startup, readiness and liveness probes. Pin images to a version tag or digest.
- Start each namespace with a default-deny NetworkPolicy, then allow the needed paths, including DNS egress.
- On AKS, use Microsoft Entra Workload ID for Azure access. Base64 in a `Secret` manifest is not encryption; do not commit it.

## Structure

- Prefer Azure Verified Modules (AVM) over hand-written resource modules where one exists.
- Pin Bicep API versions, Terraform provider and module versions; commit `.terraform.lock.hcl`.
- Store Terraform state remotely with locking (Azure Storage backend); never commit state files.
- Add `@description` to every Bicep parameter and output, and `@allowed` for small fixed value sets.
- Apply a consistent naming convention and required tags (owner, environment, cost center) to every resource.
