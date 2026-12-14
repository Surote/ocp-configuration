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

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$work/key.pem" -out "$work/cert.pem" -days 1 -subj /CN=pqc-test 2>/dev/null
srv() { openssl s_server -quiet -www -cert "$work/cert.pem" -key "$work/key.pem" "$@" >/dev/null 2>&1 & }
srv -accept 18443 -groups X25519MLKEM768:X25519
srv -accept 18444 -groups X25519:P-256
srv -accept 18445 -tls1_2 -cipher AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384
python3 -I -m http.server 18446 --bind 0.0.0.0 >/dev/null 2>&1 &
sleep 1

h=host.containers.internal
out=$(podman run --rm -i --arch amd64 --user 54321:0 --cap-drop ALL --security-opt no-new-privileges \
  "$image" bash -s -- "$h:18443" "$h:18444" "$h:18445" "$h:18446" "$h:18447" cloudflare.com:443 < "$work/scan.sh")
echo "$out"

fail=0
expect() {
  if grep -Eq "^$1 +.*$2" <<<"$out"; then echo "PASS $2 -> $1"; else echo "FAIL $2 expected $1"; fail=1; fi
}
expect yes "$h:18443"
expect no "$h:18444"
expect no "$h:18445"
expect yes cloudflare.com:443
grep -q "$h:18446 .*handshake failed" <<<"$out" && echo "PASS $h:18446 -> no TLS" || { echo "FAIL $h:18446"; fail=1; }
grep -q "$h:18447 .*connection refused" <<<"$out" && echo "PASS $h:18447 -> refused" || { echo "FAIL $h:18447"; fail=1; }
exit $fail
