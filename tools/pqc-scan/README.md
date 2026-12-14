# PQC TLS scan for OpenShift and Kubernetes

This tool checks which TLS endpoints in your cluster accept a post-quantum hybrid key exchange (ML-KEM, for example `X25519MLKEM768`). The same run checks each endpoint's protocol versions, TLS 1.2 cipher suites, and leaf certificate against the OpenShift Intermediate TLS profile. It runs as one Job on OpenShift or any other Kubernetes cluster, such as GKE. The Job runs as a fixed non-root user, UID 1001. It needs no privileged access, no `pods/exec`, and no custom image.

## Run the scan

```bash
oc apply -f tools/pqc-scan/
oc -n pqc-scan wait --for=condition=complete job/pqc-scan --timeout=15m
oc -n pqc-scan logs job/pqc-scan
```

On a cluster without `oc`, use `kubectl` with the same arguments.

To copy the tool to another cluster or a workstation as one file, use `all-in-one/deploy.yaml`. It creates the same objects: `oc apply -f all-in-one/deploy.yaml`.

The scan discovers these endpoints automatically.

- The API server (`kubernetes.default.svc:443`).
- Each node's kubelet (`<InternalIP>:10250`).
- TCP ports of Services other than `ExternalName`, in all namespaces. On OpenShift, this includes etcd, kube-controller-manager, and monitoring.
- On OpenShift, TLS Routes on port 443. Other clusters do not serve the Route API, and the log says `Routes skipped`. If `spec.host` is empty, the scan uses the hostnames reported by routers that admitted the Route. For edge and reencrypt Routes, the scan tests the ingress router. For passthrough Routes, it tests the backend.

To run the scan again, delete the Job first. A Job's spec cannot be changed in place.

```bash
oc -n pqc-scan delete job pqc-scan && oc apply -f tools/pqc-scan/
```

## Read the results

```
HARDEN baseline: OpenShift Intermediate (TLS 1.2 or later; TLS 1.2 suites ECDHE with AES-GCM or CHACHA20). This client cannot test SSLv3, 3DES or RC4.

== TLS endpoints (PQC = ML-KEM hybrid key exchange negotiated; HARDEN = checked against the baseline above)
PQC  TLS      GROUP           HARDEN   TARGET                      SOURCE   NAME                FINDINGS
no   TLSv1.0  -               FLAG     legacy.my-app.svc:8443      service  my-app/legacy       TLS1.0,cert-unread
no   TLSv1.2  x25519          FLAG     foo.my-app.svc:8443         service  my-app/foo          CBC(ECDHE-RSA-AES128-SHA)
no   TLSv1.2  -               unknown  bar.my-app.svc:9443         service  my-app/bar          cert-unread
yes  TLSv1.3  X25519MLKEM768  ok       kubernetes.default.svc:443  api      default/kubernetes  -
yes  TLSv1.3  X25519MLKEM768  ok       web.apps.example.com:443    route    my-app/web (edge)   NO-HSTS

== Not scored (TLS negotiation not confirmed)
TARGET                    SOURCE   NAME            REASON
metrics.my-app.svc:8080   service  my-app/metrics  TLS handshake failed (invalid TLS response)

SUMMARY: 2 PQC-ready, 3 NOT PQC-ready, 1 not scored, 6 total; HARDEN: 2 ok, 2 FLAG, 1 unknown
```

### PQC

- A `TLSv1.2` endpoint is never PQC-ready. ML-KEM hybrid key exchange exists only in TLS 1.3, so the hybrid-only probe pins TLS 1.3. To flag TLS 1.2 itself, grade against the Modern profile (TLS 1.3 only) instead of Intermediate.
- `PQC yes` means curl reported a TLS 1.3 connection with one of the offered hybrid groups (`X25519MLKEM768`, `SecP256r1MLKEM768`, `SecP384r1MLKEM1024`). The endpoint can still require a client certificate. For example, etcd can negotiate a hybrid group and then reject the request with a `certificate required` alert.
- `PQC no` means the hybrid-only probe did not negotiate a hybrid group, and the server answered another probe with a TLS ServerHello. `TLS` and `GROUP` show what the default probe negotiated. `GROUP` is `-` when no handshake completed: a TLS 1.2 server that requires a client certificate, or a TLS 1.0 or 1.1 server that only the legacy probe reached.
- `Not scored` means no probe received a ServerHello. The reason describes what curl observed from the scan pod. For example, NetworkPolicy can cause a timeout and a Service without ready backends can refuse connections.

### HARDEN

`HARDEN` grades each scored endpoint against the OpenShift Intermediate TLS profile: TLS 1.2 or later, and TLS 1.2 cipher suites limited to ECDHE key exchange with AES-GCM or CHACHA20-POLY1305. `oc explain apiserver.spec.tlsSecurityProfile.intermediate` prints the profile's cipher list.

- `ok` means every check ran and found nothing.
- `FLAG` means at least one check found a weakness. Each weakness is listed in `FINDINGS`.
- `unknown` means no check found a weakness, but at least one check could not run.

`HARDEN` is independent of `PQC`. An endpoint can be PQC-ready and still accept CBC suites in TLS 1.2.

Each scored endpoint gets two extra probes. One offers only TLS 1.0 and 1.1. The other offers TLS 1.2 with every suite except ECDHE with AES-GCM or CHACHA20. The certificate check reads the leaf certificate from the probe that completed the handshake.

| Finding | HARDEN | Meaning |
|---|---|---|
| `TLS1.0`, `TLS1.1` | FLAG | The server accepts this protocol version. |
| `CBC(<suite>)` | FLAG | TLS 1.2 accepts an ECDHE suite with CBC encryption. |
| `RSA-KEX(<suite>)` | FLAG | TLS 1.2 accepts static RSA key exchange, which has no forward secrecy. |
| `DHE(<suite>)` | FLAG | TLS 1.2 accepts finite-field DHE key exchange. The Intermediate profile lists only ECDHE suites. |
| `CIPHER(<suite>)` | FLAG | TLS 1.2 accepts another suite outside the profile, such as ARIA or AES-CCM. |
| `WEAK12(suite hidden)` | FLAG | The server chose a suite outside the profile, but ended the handshake before curl printed it. Usually the server requires a client certificate. |
| `SHA1-SIG` | FLAG | The leaf certificate is signed with SHA-1. |
| `RSA<bits>` | FLAG | The leaf certificate has an RSA key shorter than 2048 bits. EC keys are not graded. |
| `EXPIRED` | FLAG | The leaf certificate has expired. |
| `EXPIRES-<n>d` | FLAG | Less than 20% of the leaf certificate's lifetime remains, `<n>` whole days. |
| `cert-unread` | unknown | No handshake completed, so curl returned no certificate. This is usual for TLS 1.2 servers that require a client certificate. |
| `legacy-untested`, `weak12-untested` | unknown | The probe got neither a ServerHello nor a TLS failure, for example a timeout. |
| `NO-HSTS` | none | An edge or reencrypt Route answered HTTPS without a `Strict-Transport-Security` header. Informational only. |

The expiry warning uses a fraction of the lifetime, not a fixed number of days. OpenShift issues many platform certificates for 30 days and rotates them automatically, so a fixed 30-day warning would flag all of them.

### Blind spots

- The client cannot offer SSLv3, 3DES, or RC4. A server that accepts only these is not scored, and a server that also accepts them can still show `ok`.
- The TLS 1.2 probe reports the one suite the server chose. Other weak suites the server accepts are not listed.
- The legacy probe stops after the ServerHello because the client rejects the SHA-1 handshake signature that TLS 1.0 and 1.1 use. The ServerHello proves that the server accepts the version.
- Certificates are read without verification. The scan does not check the trust chain, the hostname, or intermediate certificates.
- For edge and reencrypt Routes, the results describe the ingress router, not the backend.

### Read the summary

`SUMMARY` counts every endpoint once. The PQC counts add up to the total. The `HARDEN` counts cover only scored endpoints, so they add up to PQC-ready plus NOT PQC-ready. To list the flagged rows, filter the log:

```bash
oc -n pqc-scan logs job/pqc-scan | awk '$4 == "FLAG"'
```

The scanner probes direct TLS with certificate verification disabled. Its results describe reachability, key exchange, and the TLS settings that the scan pod observed.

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

- The image is `quay.io/openshift/origin-cli:5.0`. It is CentOS Stream 10 with `oc`, curl 8.12, and OpenSSL 3.5. It is built for amd64 only, so the Job cannot run on arm64 nodes, such as GKE T2A or C4A. The tag is rebuilt often. For repeatable runs, pin a digest. In a disconnected cluster, mirror the image and change `image:` in `06-job.yaml`.
- Files are numbered so `oc apply -f tools/pqc-scan/` creates the namespace and ServiceAccount before the Job. No ArgoCD Application points here, so pushing changes deploys nothing.
- `all-in-one/deploy.yaml` is generated from the numbered files. After you edit them, regenerate it from this directory:

  ```bash
  { sed -n 1,6p all-in-one/deploy.yaml; for f in 0*.yaml; do [ "$f" = 01-namespace.yaml ] || echo ---; cat "$f"; done; } > all-in-one/deploy.yaml.new && mv all-in-one/deploy.yaml.new all-in-one/deploy.yaml
  ```
- A server-side dry run of the whole directory requires an existing `pqc-scan` namespace. A dry run of the Namespace object leaves it uncreated.
- RBAC is cluster-wide `list` on `services`, `nodes`, and `routes`, and `use` of the `nonroot-v2` SCC. There are no other permissions. Clusters other than OpenShift accept the rules for `routes` and SCCs and ignore them.
- The image declares no user, so it would run as root. The Job sets `runAsUser: 1001`, the image's own non-root user, so `runAsNonRoot` passes on any cluster. OpenShift's default `restricted-v2` SCC rejects a fixed UID, so the ClusterRole grants `nonroot-v2`. To check which SCC admitted the pod, run `oc -n pqc-scan get pod -l job-name=pqc-scan -o jsonpath='{.items[0].metadata.annotations.openshift\.io/scc}'`.
- The Job prefers a control-plane node. Cloud firewalls, such as the AWS security groups that OpenShift creates, often admit etcd (2379, 2380) only from control-plane nodes. From a worker, these ports time out and are not scored. Clusters with no control-plane nodes, such as hosted control planes and GKE, run the Job on a worker.
- `test-local.sh` runs the embedded script in the image against local servers with known answers, one per PQC result and per HARDEN finding. It needs Podman, Python 3, and host OpenSSL 3.5 or later.
- This tool is based on [openshift/tls-scanner](https://github.com/openshift/tls-scanner). That tool scans pod ports with testssl.sh and needs a privileged SCC, `pods/exec`, and an image that you build yourself.
