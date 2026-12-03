#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
target=${1:-"$root/cloud-protect-portal-resource-manager.zip"}
python3 - "$root" "$target" <<'PY'
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED, ZipInfo
import base64, gzip, hashlib, io, subprocess, sys, tarfile

root, target = map(Path, sys.argv[1:])
app = ("package.json", "package-lock.json", "tsconfig.json", "src/events.ts", "src/server.ts",
       "web/index.html", "web/portal.ts", "web/portal.css")
archive = io.BytesIO()
with tarfile.open(fileobj=archive, mode="w") as tf:
    for name in app:
        payload = (root / name).read_bytes()
        entry = tarfile.TarInfo(name)
        entry.size = len(payload)
        tf.addfile(entry, io.BytesIO(payload))
infra = (".terraform.lock.hcl", "versions.tf", "main.tf", "variables.tf", "outputs.tf", "schema.yaml", "bootstrap.tftpl")
bundle = subprocess.check_output(["node", "-e", """
const fs = require("node:fs");
const zlib = require("node:zlib");
const params = {[zlib.constants.BROTLI_PARAM_QUALITY]: 11};
process.stdout.write(zlib.brotliCompressSync(fs.readFileSync(0), {params}));
"""], input=archive.getvalue())
bootstrap = (root / "infra/bootstrap.tftpl").read_bytes()
# OCI counts the encoded metadata. Leave room for the base64-encoded stack configuration.
sample = bootstrap.replace(b"${payload}", base64.b64encode(bundle)).replace(
    b"${digest}", hashlib.sha256(bundle).hexdigest().encode())
encoded_ceiling = len(base64.b64encode(gzip.compress(sample, mtime=0))) + 1200
if encoded_ceiling > 32768:
    raise SystemExit(f"Estimated OCI user_data encoding exceeds the 32 KiB budget ({encoded_ceiling} bytes).")
def put(z, name, data):
    entry = ZipInfo(name)
    entry.compress_type = ZIP_DEFLATED
    z.writestr(entry, data)
with ZipFile(target, "w") as z:
    for name in infra:
        put(z, name, (root / "infra" / name).read_bytes())
    put(z, "portal-source.tar.br", bundle)
print(f"{target} ({len(bundle)} bytes app bundle, <= {encoded_ceiling} bytes encoded metadata)")
PY
