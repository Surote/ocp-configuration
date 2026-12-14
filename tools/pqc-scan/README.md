# PQC TLS scan for OpenShift

This tool checks which TLS endpoints in your cluster accept a post-quantum hybrid key exchange (ML-KEM, for example `X25519MLKEM768`). It runs as one Job under the default `restricted-v2` SCC. It needs no privileged access, no `pods/exec`, and no custom image.

## Run the scan

```bash
oc apply -f tools/pqc-scan/
oc -n pqc-scan wait --for=condition=complete job/pqc-scan --timeout=15m
oc -n pqc-scan logs job/pqc-scan
```

To copy the tool to another cluster or a workstation as one file, use `all-in-one/deploy.yaml`. It creates the same objects: `oc apply -f all-in-one/deploy.yaml`.

The scan discovers these endpoints automatically.

- The API server (`kubernetes.default.svc:443`).
- Each node's kubelet (`<InternalIP>:10250`).
- TCP ports of Services other than `ExternalName`, in all namespaces. This includes etcd, kube-controller-manager, and monitoring.
- TLS Routes on port 443. If `spec.host` is empty, the scan uses the hostnames reported by routers that admitted the Route. For edge and reencrypt Routes, the scan tests the ingress router. For passthrough Routes, it tests the backend.

To run the scan again, delete the Job first. A Job's spec cannot be changed in place.

```bash
oc -n pqc-scan delete job pqc-scan && oc apply -f tools/pqc-scan/
```

## Read the results

```
== TLS endpoints (PQC = ML-KEM hybrid key exchange negotiated)
PQC  TLS      GROUP           TARGET                                SOURCE   NAME
no   TLSv1.2  x25519          foo.my-app.svc:8443                   service  my-app/foo
no   TLSv1.3  x25519          bar.my-app.svc:443                    service  my-app/bar
yes  TLSv1.3  X25519MLKEM768  kubernetes.default.svc:443            api      default/kubernetes

== Not scored (TLS negotiation not confirmed)
TARGET                   SOURCE   NAME            REASON
metrics.my-app.svc:8080   service  my-app/metrics  TLS handshake failed (invalid TLS response)

SUMMARY: 1 PQC-ready, 2 NOT PQC-ready, 1 not scored, 4 total
```

- `PQC yes` means curl reported a TLS 1.3 connection with one of the offered hybrid groups (`X25519MLKEM768`, `SecP256r1MLKEM768`, `SecP384r1MLKEM1024`). The endpoint can still require a client certificate. For example, etcd can negotiate a hybrid group and then reject the request with a `certificate required` alert.
- `PQC no` means the hybrid-only probe did not negotiate a hybrid group and the default probe reported a TLS connection. `TLS` and `GROUP` show what the default probe negotiated.
- `Not scored` means neither probe confirmed TLS negotiation. The reason describes what curl observed from the scan pod. For example, NetworkPolicy can cause a timeout and a Service without ready backends can refuse connections.

The scanner probes direct TLS with certificate verification disabled. Its results describe reachability and key exchange from the scan pod.

## Scan one host

To scan from inside the cluster, use the same script and image:

```bash
oc -n pqc-scan run pqc-one -i --rm --restart=Never --image=quay.io/openshift/origin-cli:5.0 --command -- \
  bash -c "$(oc -n pqc-scan get cm pqc-scan -o jsonpath='{.data.scan\.sh}')" scan my-svc.my-ns.svc:8443 example.com:443
```

To scan from your workstation, use Podman:

```bash
oc -n pqc-scan get cm pqc-scan -o jsonpath='{.data.scan\.sh}' > scan.sh   # or copy it from 05-configmap.yaml
podman run --rm -i quay.io/openshift/origin-cli:5.0 bash -s -- example.com:443 < scan.sh
```

## Clean up

```bash
oc delete -f tools/pqc-scan/
```

This command deletes the `pqc-scan` namespace, the ClusterRole, and the ClusterRoleBinding.

## Notes

- The image is `quay.io/openshift/origin-cli:5.0`. It is CentOS Stream 10 with `oc`, curl 8.12, and OpenSSL 3.5. The tag is rebuilt often. For repeatable runs, pin a digest. In a disconnected cluster, mirror the image and change `image:` in `06-job.yaml`.
- Files are numbered so `oc apply -f tools/pqc-scan/` creates the namespace and ServiceAccount before the Job. No ArgoCD Application points here, so pushing changes deploys nothing.
- `all-in-one/deploy.yaml` is generated from the numbered files. After you edit them, regenerate it from this directory:

  ```bash
  { sed -n 1,6p all-in-one/deploy.yaml; for f in 0*.yaml; do [ "$f" = 01-namespace.yaml ] || echo ---; cat "$f"; done; } > all-in-one/deploy.yaml.new && mv all-in-one/deploy.yaml.new all-in-one/deploy.yaml
  ```
- A server-side dry run of the whole directory requires an existing `pqc-scan` namespace. A dry run of the Namespace object leaves it uncreated.
- RBAC is cluster-wide `list` on `services`, `nodes`, and `routes`. There are no other permissions.
- The Job prefers a control-plane node. Cloud firewalls, such as the AWS security groups that OpenShift creates, often admit etcd (2379, 2380) only from control-plane nodes. From a worker, these ports time out and are not scored. Clusters with no control-plane nodes, such as hosted control planes, run the Job on a worker.
- `test-local.sh` runs the embedded script in the image against local servers with known answers. It needs Podman, Python 3, and host OpenSSL 3.5 or later.
- This tool is based on [openshift/tls-scanner](https://github.com/openshift/tls-scanner). That tool scans pod ports with testssl.sh and needs a privileged SCC, `pods/exec`, and an image that you build yourself.
