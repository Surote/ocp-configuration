# PQC TLS scan for OpenShift

This tool checks which TLS endpoints in your cluster accept a post-quantum hybrid key exchange (ML-KEM, for example `X25519MLKEM768`). It runs as one Job under the default `restricted-v2` SCC. It needs no privileged access, no `pods/exec`, and no custom image.

## Run the scan

```bash
oc apply -f tools/pqc-scan/
oc -n pqc-scan wait --for=condition=complete job/pqc-scan --timeout=15m
oc -n pqc-scan logs job/pqc-scan
```

The scan finds these endpoints automatically:

- The API server (`kubernetes.default.svc:443`).
- Each node's kubelet (`<InternalIP>:10250`).
- Each TCP port of each Service, in all namespaces. This includes the `openshift-*` control plane, for example etcd, kube-controller-manager, and monitoring.
- Each Route that has TLS (`<host>:443`). For edge and reencrypt Routes, this tests the ingress router. For passthrough Routes, it tests the backend.

To run the scan again, delete the Job first. A Job's spec cannot be changed in place.

```bash
oc -n pqc-scan delete job pqc-scan && oc apply -f tools/pqc-scan/
```

## Read the results

```
== TLS endpoints (PQC = handshake succeeds when only ML-KEM hybrid groups are offered)
PQC  TLS      GROUP           TARGET                                SOURCE   NAME
no   TLSv1.2  x25519          foo.my-app.svc:8443                   service  my-app/foo
no   TLSv1.3  x25519          bar.my-app.svc:443                    service  my-app/bar
yes  TLSv1.3  X25519MLKEM768  kubernetes.default.svc:443            api      default/kubernetes

== No TLS handshake (not scored)
TARGET                                REASON ...
metrics.my-app.svc:8080               handshake failed (plain TCP/HTTP or client cert required)

SUMMARY: 1 PQC-ready, 2 NOT PQC-ready, 1 no TLS handshake, 4 total
```

- `PQC yes` means that the endpoint completed a TLS 1.3 handshake when the client offered only ML-KEM hybrid groups (`X25519MLKEM768`, `SecP256r1MLKEM768`, `SecP384r1MLKEM1024`). The endpoint is PQC-ready.
- `PQC no` means that the endpoint refused that handshake. It completed a normal handshake instead. `TLS` and `GROUP` show what the endpoint negotiated with a normal client. A `TLSv1.2` endpoint can never be PQC-ready, because ML-KEM requires TLS 1.3.
- `No TLS handshake` rows are not scored. The port is plain HTTP or TCP, requires a client certificate (etcd peer ports, for example), is closed, or is blocked by a NetworkPolicy.

The scanner does not verify certificates. It checks only the key exchange.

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
- RBAC is cluster-wide `list` on `services`, `nodes`, and `routes`. There are no other permissions.
- `test-local.sh` runs the embedded script in the image against local servers with known answers. It needs Podman, Python 3, and host OpenSSL 3.5 or later.
- This tool is based on [openshift/tls-scanner](https://github.com/openshift/tls-scanner). That tool scans pod ports with testssl.sh and needs a privileged SCC, `pods/exec`, and an image that you build yourself.
