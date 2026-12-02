#!/usr/bin/env bash
# Run from the approved on-premises DB host, against this deployment's endpoints.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 OCI_REGION [RECOVERY_SERVICE_PRIVATE_FQDN]" >&2
  exit 2
fi
region=$1
if [[ ! $region =~ ^[a-z][a-z0-9-]+-[0-9]+$ ]]; then
  echo "Invalid OCI region" >&2
  exit 2
fi

api="recovery.$region.oci.oraclecloud.com"
http_code=$(curl --silent --show-error --output /dev/null --connect-timeout 5 --max-time 12 \
  --write-out '%{http_code}' "https://$api/")
printf 'HTTPS/TLS transport to %s: HTTP %s (no API authentication was attempted)\n' "$api" "$http_code"

if [[ $# -eq 1 ]]; then
  echo "Run again with the private endpoint FQDN after it is assigned."
  exit 0
fi
host=$2
if [[ ! $host =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*\.[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]]; then
  echo "Specify the Recovery Service private endpoint FQDN" >&2
  exit 2
fi
python3 - "$host" <<'PY'
import socket
import sys

hostname = sys.argv[1]
results = socket.getaddrinfo(hostname, None, socket.AF_INET, socket.SOCK_STREAM)
addresses = sorted({record[4][0] for record in results})
failed = False
for address in addresses:
    for port in (2484, 8005):
        try:
            with socket.create_connection((address, port), timeout=5):
                print(f"{hostname} ({address}) TCP {port}: OK")
        except OSError as error:
            print(f"{hostname} ({address}) TCP {port}: {error}", file=sys.stderr)
            failed = True
sys.exit(1 if failed else 0)
PY
