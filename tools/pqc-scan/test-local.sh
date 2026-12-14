#!/bin/bash
# Runs the scan script embedded in 05-configmap.yaml, in the Job's image, against local
# test servers with known answers. Needs podman, python3, and host openssl >= 3.5.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
image=$(awk '/image:/ {print $2; exit}' "$here/06-job.yaml")
work=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null; wait 2>/dev/null; rm -rf "$work"' EXIT

python3 -I - "$here/05-configmap.yaml" "$work/scan.sh" <<'EOF'
import sys
lines = open(sys.argv[1]).read().split("\n")
start = lines.index("  scan.sh: |") + 1
body = []
for line in lines[start:]:
    if line.startswith("---"):
        break
    body.append(line[4:])
open(sys.argv[2], "w").write("\n".join(body))
EOF

# Prints a certificate date N days from now (negative N is in the past).
day() { python3 -I -c 'import datetime as d, sys; print((d.datetime.now(d.timezone.utc) + d.timedelta(days=int(sys.argv[1]))).strftime("%Y%m%d%H%M%SZ"))' "$1"; }
cert() {  # name, key spec, not-before day, not-after day, extra req options
  openssl req -x509 -newkey "$2" -nodes -keyout "$work/$1.key" -out "$work/$1.pem" -subj "/CN=$1" \
    -not_before "$(day "$3")" -not_after "$(day "$4")" "${@:5}" 2>/dev/null
}
cert good rsa:2048 0 1
cert weak rsa:1024 -30 3 -sha1      # SHA-1 signature, 1024-bit RSA, 3 of 33 days left
cert expired rsa:2048 -10 -1
cert rotating rsa:2048 -4 26        # like OpenShift platform certs: 30-day life, 26 days left
srv() {  # port, cert name, s_server options
  openssl s_server -quiet -www -accept "$1" -cert "$work/$2.pem" -key "$work/$2.key" "${@:3}" >/dev/null 2>&1 &
}
srv 18443 good -groups X25519MLKEM768:X25519
srv 18444 good -groups X25519:P-256
srv 18445 good -tls1_2 -cipher AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384
python3 -I -m http.server 18446 --bind 0.0.0.0 >/dev/null 2>&1 &
srv 18450 good -tls1 -cipher 'DEFAULT:@SECLEVEL=0'
srv 18451 good -tls1 -cipher 'DEFAULT:@SECLEVEL=0' -Verify 1
srv 18452 good -tls1_2 -cipher ECDHE-RSA-AES128-SHA
srv 18453 good -tls1_2 -cipher AES128-GCM-SHA256
srv 18454 good -tls1_2 -cipher DHE-RSA-AES128-GCM-SHA256
srv 18455 good -tls1_2 -cipher ECDHE-RSA-AES128-GCM-SHA256:ECDHE-RSA-CHACHA20-POLY1305
srv 18456 good -tls1_3
srv 18457 good -tls1_2 -cipher ECDHE-RSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-SHA -Verify 1
srv 18458 weak -tls1_3 -cipher 'DEFAULT:@SECLEVEL=0'
srv 18459 expired -tls1_3
srv 18460 rotating -tls1_3
sleep 1

h=host.containers.internal
ports=(18443 18444 18445 18446 18447 18450 18451 18452 18453 18454 18455 18456 18457 18458 18459 18460)
out=$(podman run --rm -i --arch amd64 --user 54321:0 --cap-drop ALL --security-opt no-new-privileges \
  "$image" bash -s -- "${ports[@]/#/$h:}" cloudflare.com:443 < "$work/scan.sh")
echo "$out"

fail=0
# Matches one whole scored row: PQC TLS GROUP HARDEN TARGET SOURCE NAME FINDINGS.
expect() {
  if tr -s ' ' <<<"$out" | grep -Fxq "$1"; then echo "PASS $1"; else echo "FAIL expected row: $1"; fail=1; fi
}
expect "yes TLSv1.3 X25519MLKEM768 FLAG $h:18443 manual - DHE(DHE-RSA-AES256-GCM-SHA384)"
expect "no TLSv1.3 x25519 FLAG $h:18444 manual - DHE(DHE-RSA-AES256-GCM-SHA384)"
expect "no TLSv1.2 x25519 FLAG $h:18445 manual - RSA-KEX(AES256-GCM-SHA384)"
expect "no TLSv1.0 - FLAG $h:18450 manual - TLS1.0,cert-unread"
expect "no TLSv1.0 - FLAG $h:18451 manual - TLS1.0,cert-unread"
expect "no TLSv1.2 x25519 FLAG $h:18452 manual - CBC(ECDHE-RSA-AES128-SHA)"
expect "no TLSv1.2 [blank] FLAG $h:18453 manual - RSA-KEX(AES128-GCM-SHA256)"
expect "no TLSv1.2 [blank] FLAG $h:18454 manual - DHE(DHE-RSA-AES128-GCM-SHA256)"
expect "no TLSv1.2 x25519 ok $h:18455 manual - -"
expect "yes TLSv1.3 X25519MLKEM768 ok $h:18456 manual - -"
expect "no TLSv1.2 - FLAG $h:18457 manual - WEAK12(suite hidden),cert-unread"
expect "yes TLSv1.3 X25519MLKEM768 FLAG $h:18458 manual - SHA1-SIG,RSA1024,EXPIRES-2d"
expect "yes TLSv1.3 X25519MLKEM768 FLAG $h:18459 manual - EXPIRED"
expect "yes TLSv1.3 X25519MLKEM768 ok $h:18460 manual - -"
grep -Eq "^yes +.*cloudflare.com:443" <<<"$out" && echo "PASS cloudflare.com:443 -> PQC yes" || { echo "FAIL cloudflare.com:443"; fail=1; }
grep -q "$h:18446 .*handshake failed" <<<"$out" && echo "PASS $h:18446 -> no TLS" || { echo "FAIL $h:18446"; fail=1; }
grep -q "$h:18447 .*connection refused" <<<"$out" && echo "PASS $h:18447 -> refused" || { echo "FAIL $h:18447"; fail=1; }
exit $fail
