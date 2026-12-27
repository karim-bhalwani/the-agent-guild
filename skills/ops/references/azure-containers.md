# Azure Container Apps and AKS in a Zero Trust Environment

Deployment defaults for containerized apps on Azure. Follow the organization's landing zone and policies when they differ. Check feature status and limits in the linked pages.

## Choose the host

| Choose | When |
| --- | --- |
| **Azure Container Apps** | One workload or a few related services, one owning team, and no need for the Kubernetes API |
| **AKS** | Several workloads or teams on one platform, network rules between components, custom operators, or an existing cluster and the skills to run it |

- Apps in one Container Apps environment can reach each other without restriction. Put workloads that must not trust each other in separate environments, or use AKS with network policies.
- The choice affects cost, operations, and security boundaries, so it belongs in the spec. Ask `architect` when the spec does not say.

## Zero trust rules for both

Assume that the network is hostile, even when it is private. A private endpoint limits who can connect. It does not prove who is calling.

1. **Identity for the app:** use a managed identity per app, with the smallest role at the smallest scope. No keys or connection strings where Entra ID works. Separate the identities that deploy, run, and ingest data.
2. **Identity for the caller:** the app checks a token on every request, also from internal services. See the `implementer` skill's `references/web-app.md`.
3. **Way in:** one approved entry, such as Application Gateway or Front Door with a web application firewall. Internal ingress for everything else. No second public path that skips it.
4. **Way out:** route outbound traffic through the approved firewall and allow only needed destinations. List them early: identity, registry, model endpoint, search, storage, and telemetry.
5. **Azure services:** private endpoints with public access disabled. Private DNS must resolve from the app's network. Test this first, because it is the usual cause of "works locally, fails in Azure".
6. **Secrets:** Key Vault through managed identity, only for what cannot use Entra ID. Plan rotation.
7. **Images:** pull from a private registry with managed identity, not an admin account or a personal token. Scan, pin by digest for release, and promote the same image.
8. **Pipeline:** sign in with OIDC. When the target is private, the runner needs network access to it. Do not open public access to make a deployment work.
9. **Evidence:** send platform, app, and audit logs to the organization's tool, such as Splunk or Azure Monitor. Alert on denied access and role changes.

## Container Apps

- Set `allowInsecure: false`, and internal ingress unless the app is the approved entry.
- Use Key Vault references for secrets. Some built-in roles can list secret values in plain text, so read a role's actions before you assign it.
- Define startup, readiness, and liveness probes. Only HTTP and TCP probes work; `exec` and gRPC do not.
- Set minimum replicas on purpose. Zero saves money but makes the first request slow, which hurts when the image or a local model is large.
- Release with revisions: send a small share of traffic to the new one, check it, then move the rest. Keep the last good revision for rollback.
- Use a job, not a web app, for scheduled or queued work.

## AKS

- Use Microsoft Entra Workload ID. The pod template needs the label `azure.workload.identity/use: "true"`, and its service account needs a federated credential. Pod-managed identity is deprecated.
- Use Entra ID with Azure RBAC for cluster access, and disable local accounts. Restrict or privatize the API server.
- Pods can all reach each other until a network policy says otherwise. Start each namespace with default deny, then allow what is needed. Allow DNS, or everything breaks at once.
- Enforce the `restricted` Pod Security Standard on application namespaces.
- Run at least two replicas across zones, with a disruption budget and requests and limits.
- Release with a rolling update, watch `kubectl rollout status`, and have `kubectl rollout undo` or the previous GitOps commit ready.
- For manifest rules, see [IaC standards](../../../instructions/iac.instructions.md).

## Check before release

- [ ] The app reaches each Azure service with its managed identity, tested from inside the network
- [ ] A request without a token, and one from another internal app without the right role, are both refused
- [ ] Public access is off for data, model, search, and key services
- [ ] An outbound call to a destination that is not allowed fails
- [ ] Stopping one replica loses no request that matters
- [ ] Rollback was run once, not only written down
- [ ] Logs from the new version arrive in the organization's tool

Creating or changing cloud resources needs the user's approval of a reviewed plan or what-if result.

## Microsoft documentation

- [Choose an Azure container service](https://learn.microsoft.com/azure/architecture/guide/choose-azure-container-service)
- [Container Apps architecture best practices](https://learn.microsoft.com/azure/well-architected/service-guides/azure-container-apps)
- [Container Apps security](https://learn.microsoft.com/azure/container-apps/security)
- [AKS workload identity](https://learn.microsoft.com/azure/aks/workload-identity-overview)
- [AKS network policy best practices](https://learn.microsoft.com/azure/aks/network-policy-best-practices)
- [AKS baseline architecture](https://learn.microsoft.com/azure/architecture/reference-architectures/containers/aks/baseline-aks)
