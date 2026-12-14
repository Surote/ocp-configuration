# ocp-configuration

This repository holds the configuration for an OpenShift 4.x cluster. ArgoCD (OpenShift GitOps) deploys it. Most resources are plain YAML manifests. There are two exceptions: `config/openshift-ai-maas-config/` uses Kustomize, and `csi-driver-nfs` installs an upstream Helm chart.

- [Repository Layout](#repository-layout)
- [Bootstrap (App of Apps)](#bootstrap-app-of-apps)
- [ArgoCD Applications](#argocd-applications)
- [Operators](#operators)
- [Cluster Configuration](#cluster-configuration)
- [OpenShift AI — Model-as-a-Service (MaaS)](#openshift-ai--model-as-a-service-maas)
- [Contributing](#contributing)

---

## Repository Layout

```
ocp-configuration/
├── argocd/                     # ArgoCD Application CRs
│   └── roundtable-ai/          # Child apps for the OpenShift AI stack
├── bgp/                        # FRR BGP, NNCP, ClusterUserDefinedNetwork, RouterAdvertisement
├── config/
│   ├── cluster-observability/  # COO UIPlugin (monitoring / Perses)
│   ├── csi-driver-nfs/         # NFS CSI driver namespace, SCC bindings, examples
│   ├── gatekeeper/             # Gatekeeper Assign mutations
│   ├── gatewayapi/             # GatewayClass + ArgoCD RBAC for Gateway API
│   ├── kubeletconfig/          # KubeletConfig per MachineConfigPool
│   ├── machineconfig/          # Chrony and timezone MachineConfigs
│   ├── machineconfigpool/      # infra / infra-worker pools
│   ├── metallb-l2/             # IPAddressPool + L2Advertisement
│   ├── monitoring/             # cluster-monitoring-config (platform monitoring on infra nodes)
│   ├── networkpolicy/          # Allow ingress and monitoring traffic
│   ├── nfd/                    # NodeFeatureDiscovery instance
│   ├── nvidia-clusterpolicy/   # NVIDIA GPU ClusterPolicy
│   ├── openshift-ai-dsc/       # DSCInitialization, DataScienceCluster, GPU HardwareProfile
│   ├── openshift-ai-maas-config/  # MaaS runtime config (Kustomize)
│   ├── openshift-ai-mlflow-dev/   # MLflow CR
│   ├── openshift-ai-mlflow-pg/    # PostgreSQL cluster for MLflow
│   └── sa-clusteradmin/        # Service account with a long-lived token
├── monitor/                    # Custom AlertingRules and Perses dashboards
├── nncp/                       # NodeNetworkConfigurationPolicy examples (bond, bridge, VLAN)
├── operators/                  # OLM operator installs, one directory per operator
├── pipelines/build-and-update/ # Tekton pipeline: build image, update kustomization
├── tools/pqc-scan/             # One-off PQC (ML-KEM) TLS scan Job, applied by hand, not ArgoCD
└── virtualization/             # KubeVirt VMs, descheduler, MTV OVA NFS, NodeHealthCheck
```

Each directory with extra setup steps has its own README:

- [config/kubeletconfig/README.md](config/kubeletconfig/README.md)
- [config/machineconfig/README.md](config/machineconfig/README.md)
- [config/machineconfigpool/README.md](config/machineconfigpool/README.md)
- [nncp/README.md](nncp/README.md)
- [operators/openshift-ai-operator-set/README.md](operators/openshift-ai-operator-set/README.md)
- [pipelines/build-and-update/README.md](pipelines/build-and-update/README.md)
- [virtualization/selfnoderemediation/README.md](virtualization/selfnoderemediation/README.md)

---

## Bootstrap (App of Apps)

The `roundtable` Application ([argocd/roundtable-app.yaml](argocd/roundtable-app.yaml)) points at `argocd/`. It creates every top-level `*-app.yaml` Application in that directory. One of these, `roundtable-ai`, points at `argocd/roundtable-ai/` and creates the OpenShift AI child apps.

To bootstrap a new cluster, install OpenShift GitOps first. Then run:

```bash
oc apply -f argocd/roundtable-app.yaml
```

`roundtable` has no automated sync policy. Sync it manually from the ArgoCD UI or CLI. The child apps it creates sync automatically, with `prune` and `selfHeal` on.

---

## ArgoCD Applications

All Applications live in the `openshift-gitops` namespace and track `main`.

### Top level (`argocd/`)

| Application | Path | Auto-sync |
|---|---|---|
| `roundtable` | `argocd/` | No (manual) |
| `roundtable-ai` | `argocd/roundtable-ai/` | Yes |
| `cert-manager` | `operators/cert-manager` | Yes |
| `cluster-observability-operator` | `operators/cluster-observability-operator` | Yes |
| `compliance-operator` | `operators/compliance-operator` | Yes |
| `connectivity-link-operator` | `operators/connectivity-link` | Yes |
| `lvm-storage-operator` | `operators/lvm-storage` | Yes |
| `metallb-operator` | `operators/metallb` | Yes |
| `nmstate-operator` | `operators/nmstate` | Yes |
| `openshift-logging` | `operators/openshift-logging` | Yes |
| `openshift-loki` | `operators/openshift-loki` | Yes |
| `openshift-pipelines` | `operators/openshift-pipelines` | Yes |
| `config` | `config/machineconfigpool` (recursive) | No (manual) |
| `metallb-l2` | `config/metallb-l2` | Yes |
| `gatewayapi` | `config/gatewayapi` | Yes |
| `csi-driver-nfs` | Helm chart `csi-driver-nfs` 4.13.6 + `config/csi-driver-nfs` | Yes |
| `sa-clusteradmin` | `config/sa-clusteradmin` | Yes |
| `openshift-ai-mlflow-pg` | `config/openshift-ai-mlflow-pg` | Yes |
| `openshift-ai-mlflow-dev` | `config/openshift-ai-mlflow-dev` | Yes |

### OpenShift AI (`argocd/roundtable-ai/`)

| Application | Path |
|---|---|
| `openshift-ai-operator-set` | `operators/openshift-ai-operator-set` |
| `cloudnative-pg` | `operators/cloudnative-pg` |
| `nfd` | `config/nfd` |
| `nvidia-clusterpolicy` | `config/nvidia-clusterpolicy` |
| `openshift-ai-dsc` | `config/openshift-ai-dsc` |
| `openshift-ai-maas-config` | `config/openshift-ai-maas-config` |

### Not managed by ArgoCD

No Application points at these directories. Apply them by hand with `oc apply -f` when you need them:

`bgp/`, `nncp/`, `config/machineconfig/`, `config/kubeletconfig/`, `config/networkpolicy/`, `config/gatekeeper/`, `config/monitoring/`, `config/cluster-observability/`, `monitor/`, `pipelines/`, `virtualization/`, `config/csi-driver-nfs/example/`.

---

## Operators

Every Subscription uses `installPlanApproval: Manual`. After ArgoCD syncs a Subscription, approve its InstallPlan in the console or with `oc` to finish the install.

| Directory | Package | Namespace | Channel | Source |
|---|---|---|---|---|
| `cert-manager` | `openshift-cert-manager-operator` | `cert-manager-operator` | `stable-v1` | `redhat-operators` |
| `cloudnative-pg` | `cloudnative-pg` | `openshift-cnpg` | `stable-v1` | `certified-operators` |
| `cluster-observability-operator` | `cluster-observability-operator` | `openshift-observability` | `stable` | `redhat-operators` |
| `compliance-operator` | `compliance-operator` | `openshift-compliance` | `stable` | `redhat-operators` |
| `connectivity-link` | `rhcl-operator` | `kuadrant-system` | `stable` | `redhat-operators` |
| `lvm-storage` | `lvms-operator` | `openshift-lvm-storage` | `stable-4.18` | `redhat-operators` |
| `metallb` | `metallb-operator` | `metallb-system` | `stable` | `redhat-operators` |
| `nmstate` | `kubernetes-nmstate-operator` | `openshift-nmstate` | `stable` | `redhat-operators` |
| `openshift-logging` | `cluster-logging` | `openshift-logging` | `stable-6.7` | `redhat-operators` |
| `openshift-loki` | `loki-operator` | `openshift-operators-redhat` | `stable-6.7` | `redhat-operators` |
| `openshift-pipelines` | `openshift-pipelines-operator-rh` | `openshift-pipelines` | `latest` | `redhat-operators` |
| `openshift-ai-operator-set` | 10 operators, see [below](#1-operators-operatorsopenshift-ai-operator-set) | | | |

Most operator directories use the three-file layout: `namespace.yaml`, `operator-group.yaml`, `subscription.yaml`. Some directories add extra resources:

- `compliance-operator/` adds a `ScanSetting` and a `ScanSettingBinding`.
- `cloudnative-pg/` adds the MaaS PostgreSQL cluster.

---

## Cluster Configuration

### Nodes

- **MachineConfigPools** (`config/machineconfigpool/`): the `infra` and `infra-worker` pools.
- **MachineConfigs** (`config/machineconfig/`): chrony and timezone. Content is gzip + base64 encoded Ignition 3.2.0. A change here reboots the nodes in the pool.
- **KubeletConfigs** (`config/kubeletconfig/`): one per pool (`master`, `worker`, `infra-general`, `ocp-v`). A cluster can have at most 10 KubeletConfigs.

### Networking

- **MetalLB L2** (`config/metallb-l2/`): IP pool `172.16.25.180–172.16.25.184` with an L2Advertisement.
- **BGP** (`bgp/`): FRRConfiguration for multi-VRF peering (VRFs `extranet`, `extranet2`, `primary`), plus NNCP, ClusterUserDefinedNetwork, and RouterAdvertisement resources.
- **NNCP examples** (`nncp/`): bond to OVS bridge, bond to Linux bridge, bond with VLAN, and access VLAN.
- **NetworkPolicies** (`config/networkpolicy/`): allow traffic from OpenShift ingress and monitoring.
- **Gateway API** (`config/gatewayapi/`): the `openshift-default` GatewayClass, plus RBAC that lets the ArgoCD controller manage Gateway API resources.

### Storage

- **csi-driver-nfs**: the upstream Helm chart (4.13.6). The controller runs on the control plane with 2 replicas, and the external snapshotter is enabled. `config/csi-driver-nfs/` adds the namespace and the privileged SCC bindings. To use the example StorageClass and VolumeSnapshotClass in `example/`, set the NFS server and share, then apply them.
- **LVM Storage**: the operator only. No `LVMCluster` is defined in this repository.

### Monitoring and Policy

- `config/monitoring/monitoring-cm.yaml` moves the platform monitoring components to infra nodes. It also sets 15 days of Prometheus retention and PVCs on the `standard-csi` StorageClass.
- `config/cluster-observability/` holds the COO monitoring UIPlugin.
- `monitor/custom-alert/` holds AlertingRules for PVC usage above 70% and for a broken upstream DNS.
- `config/gatekeeper/` holds Assign mutations: a service mesh annotation, and node-unreachable tolerations.

### CI/CD

`pipelines/build-and-update/` is a Tekton pipeline with four steps: clone the source, get the commit SHA, build the image with buildah, and update `kustomization.yaml` in a config repository. For prerequisites and how to run it, see [pipelines/build-and-update/README.md](pipelines/build-and-update/README.md).

### Virtualization

`virtualization/` contains sample KubeVirt VMs and DataVolumes, a descheduler guide, an NFS server for MTV OVA imports, and a NodeHealthCheck for Self Node Remediation.

---

## OpenShift AI — Model-as-a-Service (MaaS)

This section describes the GitOps install of **Red Hat OpenShift AI** with MaaS and MLflow.

| ArgoCD Application | Path | Purpose |
|---|---|---|
| `openshift-ai-operator-set` | `operators/openshift-ai-operator-set/` | All prerequisite operators |
| `openshift-logging` | `operators/openshift-logging/` | Cluster Logging operator |
| `openshift-loki` | `operators/openshift-loki/` | Loki operator for log storage |
| `cloudnative-pg` | `operators/cloudnative-pg/` | CNPG operator and MaaS PostgreSQL cluster |
| `nfd` | `config/nfd/` | NodeFeatureDiscovery instance |
| `nvidia-clusterpolicy` | `config/nvidia-clusterpolicy/` | NVIDIA GPU ClusterPolicy |
| `openshift-ai-dsc` | `config/openshift-ai-dsc/` | DSCInitialization, DataScienceCluster, GPU HardwareProfile |
| `gatewayapi` | `config/gatewayapi/` | GatewayClass and ArgoCD RBAC for Gateway API |
| `openshift-ai-maas-config` | `config/openshift-ai-maas-config/` | MaaS runtime configuration |
| `openshift-ai-mlflow-pg` | `config/openshift-ai-mlflow-pg/` | PostgreSQL cluster for MLflow |
| `openshift-ai-mlflow-dev` | `config/openshift-ai-mlflow-dev/` | MLflow experiment tracking server |

### Architecture Overview

```
┌──────────────────────────────────────────────────────────────────────────────┐
│                          ArgoCD (openshift-gitops)                           │
├──────────────────┬──────────────┬────────────────┬───────────────────────────┤
│  Operator Set    │  Platform    │  CloudNativePG │  MaaS Config              │
│                  │              │                │                           │
│  OpenShift AI    │  NFD         │  CNPG Operator │  ├─ ArgoCD RBAC           │
│  NVIDIA GPU      │  instance    │                │  ├─ Gateway (HTTPS)       │
│  NFD             │              │  MaaS DB       │  ├─ TLS Cert Rotation     │
│  Cert Manager    │  GPU         │  (3x HA)       │  ├─ Authorino TLS Setup   │
│  Observability   │  ClusterPol. │                │  ├─ DB Secret Sync        │
│  Tempo           │              │  MLflow DB     │  ├─ Telemetry             │
│  OpenTelemetry   │  DSCI + DSC  │  (3x HA)       │  └─ Managed Namespaces    │
│  Connectivity    │  HW Profile  │                │                           │
│  Link / Kuadrant │              │                │  MLflow                   │
│  JobSet          │  Logging     │                │  └─ Experiment Tracking   │
│  MCP Gateway     │  Loki        │                │                           │
└──────────────────┴──────────────┴────────────────┴───────────────────────────┘
```

---

### 1. Operators (`operators/openshift-ai-operator-set/`)

All operators use `installPlanApproval: Manual`. The ArgoCD app sets `CreateNamespace=true`.

| Operator | Namespace | Channel | Source |
|---|---|---|---|
| OpenShift AI (`rhods-operator`) | `redhat-ods-operator` | `stable-3.x` | `redhat-operators` |
| NVIDIA GPU (`gpu-operator-certified`) | `nvidia-gpu-operator` | `v26.3` | `certified-operators` |
| Node Feature Discovery (`nfd`) | `openshift-nfd` | `stable` | `redhat-operators` |
| Cert Manager (`openshift-cert-manager-operator`) | `cert-manager-operator` | `stable-v1` | `redhat-operators` |
| Cluster Observability (`cluster-observability-operator`) | `openshift-cluster-observability-operator` | `stable` | `redhat-operators` |
| Tempo (`tempo-product`) | `openshift-tempo-operator` | `stable` | `redhat-operators` |
| OpenTelemetry (`opentelemetry-product`) | `openshift-opentelemetry-operator` | `stable` | `redhat-operators` |
| Connectivity Link (`rhcl-operator`) | `kuadrant-system` | `stable` | `redhat-operators` |
| JobSet (`job-set`) | `openshift-jobset-operator` | `stable-v1.0` | `redhat-operators` |
| MCP Gateway (`mcp-gateway`) | `openshift-operators` | `preview` (pinned `mcp-gateway.v0.7.1`) | `redhat-operators` |

**Other resources in this directory:**

- `user-workload-monitoring-configmap.yaml` sets `enableUserWorkload: false`. From RHOAI 3.5, the COO MonitoringStack replaces user workload monitoring.
- `kuadrant-deployment.yaml` creates the `Kuadrant` CR in `kuadrant-system` with observability enabled.

Each operator uses the files `<name>-namespace.yaml`, `<name>-operator-group.yaml`, and `<name>-subscription.yaml`.

---

### 2. Logging and Loki

| Operator | Path | Subscription | Namespace | Channel |
|---|---|---|---|---|
| **Cluster Logging** | `operators/openshift-logging/` | `cluster-logging` | `openshift-logging` | `stable-6.7` |
| **Loki Operator** | `operators/openshift-loki/` | `loki-operator` | `openshift-operators-redhat` | `stable-6.7` |

---

### 3. GPU and DataScienceCluster

| Application | Resources |
|---|---|
| `nfd` | `NodeFeatureDiscovery` `nfd-instance` in `openshift-nfd` |
| `nvidia-clusterpolicy` | `ClusterPolicy` `gpu-cluster-policy`, plus RBAC for ArgoCD |
| `openshift-ai-dsc` | `DSCInitialization` `default-dsci` (monitoring namespace `redhat-ods-monitoring`), `DataScienceCluster` `default-dsc`, `HardwareProfile` `nvidia-gpu` ("NVIDIA GPU (H100)"), plus RBAC for ArgoCD |

---

### 4. PostgreSQL Databases

The **CloudNativePG** operator runs the PostgreSQL HA clusters for both MaaS and MLflow.

| Database | Path | Namespace | Cluster | Database / owner |
|---|---|---|---|---|
| MaaS | `operators/cloudnative-pg/postgres-ha-app-cluster.yaml` | `maas-postgres` | `postgres-ha-app` | `app` / `app` |
| MLflow | `config/openshift-ai-mlflow-pg/mlflow-postgres-cluster.yaml` | `mlflow-postgres` | `postgres-ha-app` | `mlflow` / `mlflow` |

Both clusters use the same HA settings:

```yaml
instances: 3
storage:
  size: 10Gi
postgresql:
  parameters:
    shared_buffers: 256MB
enableSuperuserAccess: true
affinity:
  enablePodAntiAffinity: true    # spread across nodes
```

---

### 5. Gateway API (`config/gatewayapi/`)

| Resource | File | Details |
|---|---|---|
| GatewayClass | `gatewayclass.yaml` | `openshift-default` using `openshift.io/gateway-controller/v1` |
| ClusterRole + ClusterRoleBinding | `argocd-gatewayapi-rbac.yaml` | Lets `openshift-gitops-argocd-application-controller` manage `gatewayclasses`, `gateways`, `httproutes`, and `referencegrants` |

> **Note:** The MaaS gateway uses the `data-science-gateway-class` GatewayClass, which OpenShift AI creates. It does not use `openshift-default`.

---

### 6. MaaS Configuration (`config/openshift-ai-maas-config/`)

This directory uses **Kustomize**. The ArgoCD app reads its `kustomization.yaml`, which includes these components.

Each job-based component has two parts: a **Job** that runs as an ArgoCD `Sync` hook, so it runs on every sync, and a **CronJob** that keeps the result current.

#### 6.1 Managed Namespaces

`managed-namespaces.yaml` makes sure the `redhat-ods-applications` and `openshift-ingress` namespaces exist, with the `argocd.argoproj.io/managed-by: openshift-gitops` label.

#### 6.2 ArgoCD RBAC (`argocd-rbac/`)

A Role and RoleBinding in `openshift-ingress`. They let ArgoCD manage `Gateway` resources there. They use sync wave `-1`.

#### 6.3 Gateway (`gateway/`)

- **Name:** `maas-default-gateway` in `openshift-ingress`
- **Gateway class:** `data-science-gateway-class`
- **Listener:** HTTPS on port 443, TLS terminated with the `maas-gateway-tls` secret
- **Annotations:** `opendatahub.io/managed: "false"` and `security.opendatahub.io/authorino-tls-bootstrap: "true"`
- **Routes:** allowed from all namespaces

Set the listener `hostname` to your cluster's apps domain.

#### 6.4 TLS Certificate Rotation (`tls-cert-rotation/`)

- **Job:** `tls-cert-rotator-initial`
- **CronJob:** `tls-cert-rotator`, which runs at 03:00 UTC on the 1st and 15th of each month
- **Namespace:** `openshift-ingress`

It copies the default IngressController TLS certificate into the `maas-gateway-tls` secret. A NetworkPolicy (`tls-cert-rotator-allow-apiserver`) allows egress to the API server on ports 6443 and 443.

#### 6.5 Authorino TLS Setup (`authorino-tls/`)

- **Job:** runs on each sync
- **CronJob:** `authorino-tls-setup`, which runs every Sunday at 04:00 UTC
- **Namespace:** `kuadrant-system`

The job does four things:

1. Annotates the Authorino service for an OpenShift serving certificate.
2. Patches the Authorino CR to reference the TLS certificate.
3. Sets `SSL_CERT_FILE` and `REQUESTS_CA_BUNDLE` on the Authorino deployment.
4. Annotates the MaaS gateway for Authorino TLS bootstrap.

#### 6.6 Database Secret Sync (`db-secret-sync/`)

- **Job:** runs on each sync
- **CronJob:** `db-secret-sync`, which runs at 03:30 UTC on the 1st and 15th of each month
- **Namespace:** `redhat-ods-applications`

It reads the CNPG app credentials from `maas-postgres`. Then it creates or updates the `maas-db-config` secret with this connection URL:

```
postgresql://<user>:<pass>@postgres-ha-app-rw.maas-postgres.svc.cluster.local:5432/app?sslmode=require
```

#### 6.7 Telemetry (`telemetry/`)

The `MaasTenantConfig` `default-tenant` in `models-as-a-service` turns on telemetry. It captures metrics for model usage, organization, and user, but not group. A Role and RoleBinding let ArgoCD manage the resource. The resource uses the sync options `ServerSideApply=true,Prune=false,Delete=false,SkipDryRunOnMissingResource=true`, so ArgoCD never prunes or deletes it.

---

### 7. MLflow Experiment Tracking (`config/openshift-ai-mlflow-dev/`)

The `MLflow` CR `mlflow` in `redhat-ods-applications`:

```yaml
spec:
  storage:
    accessModes:
      - ReadWriteOnce
    resources:
      requests:
        storage: 10Gi
  backendStoreUri: "sqlite:////mlflow/mlflow.db"
  artifactsDestination: "file:///mlflow/artifacts"
```

MLflow uses SQLite today. The MLflow PostgreSQL cluster at `postgres-ha-app-rw.mlflow-postgres.svc.cluster.local:5432` is ready for a later move to PostgreSQL.

---

### Deployment Order

All of these Applications sync automatically. They depend on each other in this order:

1. **Operators.** `openshift-ai-operator-set`, `openshift-logging`, `openshift-loki`, and `cloudnative-pg` sync. Approve every InstallPlan.
2. **GPU and platform.** `nfd`, `nvidia-clusterpolicy`, and `openshift-ai-dsc` sync after their CRDs exist.
3. **Databases.** `cloudnative-pg` and `openshift-ai-mlflow-pg` create the Postgres clusters. Wait until both are ready.
4. **Gateway API.** `gatewayapi` creates the GatewayClass and the ArgoCD RBAC.
5. **MaaS config.** `openshift-ai-maas-config` syncs. Its initial Jobs run as part of the sync. To run a CronJob by hand:
   ```bash
   oc create job --from=cronjob/tls-cert-rotator tls-cert-rotator-manual -n openshift-ingress
   oc create job --from=cronjob/db-secret-sync db-secret-sync-manual -n redhat-ods-applications
   oc create job --from=cronjob/authorino-tls-setup authorino-tls-setup-manual -n kuadrant-system
   ```
6. **MLflow.** `openshift-ai-mlflow-dev` deploys the MLflow server.

### Post-Installation Checks

```bash
# Postgres clusters are healthy
oc get cluster postgres-ha-app -n maas-postgres
oc get cluster postgres-ha-app -n mlflow-postgres

# MaaS DB secret exists
oc get secret maas-db-config -n redhat-ods-applications

# Gateway is programmed
oc get gateway maas-default-gateway -n openshift-ingress

# DataScienceCluster and MLflow are ready
oc get datasciencecluster default-dsc
oc get mlflow mlflow -n redhat-ods-applications
```

---

## Contributing

- Use kebab-case filenames, one resource per file, and 2-space indentation.
- When you add a managed directory, add a matching `argocd/<name>-app.yaml`.
- When you add an operator, create `namespace.yaml`, `operator-group.yaml`, and `subscription.yaml` with `installPlanApproval: Manual`.
- Do not run `oc apply` in a directory that ArgoCD manages. `selfHeal` reverts the change, and `prune` deletes resources that are not in git.
- Never commit real credentials. `pipelines/build-and-update/secret-*.yaml` are templates.
- Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `docs:`, `chore:`).
