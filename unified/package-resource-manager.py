#!/usr/bin/env python3
"""Build a single ORM ZIP from the shared foundation and portal sources."""

from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

import yaml


HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
FOUNDATION = ROOT / "resource-manager"
PORTAL = ROOT / "portal" / "infra"
PORTAL_FIELDS = (
    "availability_domain", "image_id", "shape", "viewer_cidrs", "collector_cidrs",
    "operator_cidrs", "operator_ssh_public_key", "protected_database_id", "portal_dynamic_group_id",
)
INTERNAL_FOUNDATION = {"portal_enabled", "portal_onprem_cidrs"}


def variable_blocks(path):
    text = path.read_text()
    return {
        block.split('"', 2)[1]: block.strip()
        for block in re.split(r'(?=^variable ")', text, flags=re.MULTILINE)
        if block.startswith('variable "')
    }


def put(archive, name, data):
    entry = ZipInfo(name)
    entry.compress_type = ZIP_DEFLATED
    archive.writestr(entry, data)


def put_file(archive, source, name=""):
    put(archive, name or source.name, source.read_bytes())


def yaml_content(data):
    return yaml.safe_dump(data, allow_unicode=True, sort_keys=False)


foundation_form = yaml.safe_load((FOUNDATION / "schema.yaml").read_text())
portal_form = yaml.safe_load((PORTAL / "schema.yaml").read_text())
foundation_fields = {
    name: block for name, block in variable_blocks(FOUNDATION / "variables.tf").items()
    if name not in INTERNAL_FOUNDATION
}
portal_blocks = variable_blocks(PORTAL / "variables.tf")
unified_fields = dict(foundation_fields)
unified_fields["connection_mode"] = foundation_fields["connection_mode"].replace(
    'default     = "ipsec"', 'default     = "deferred"'
)
assert 'default     = "deferred"' in unified_fields["connection_mode"]
unified_fields.update((name, portal_blocks[name]) for name in PORTAL_FIELDS)

unified_form = {
    **foundation_form,
    "title": "Cloud Protect 基盤・バックアップ状況ポータル",
    "description": "単一VCNにRecovery Serviceとプライベートポータルをデプロイします。IPSecは任意です。",
    "version": "20261203",
    "variableGroups": [
        *foundation_form["variableGroups"],
        {"title": "ポータルの配置", "variables": list(PORTAL_FIELDS[:3])},
        {"title": "ポータルのプライベートアクセス", "variables": list(PORTAL_FIELDS[3:])},
    ],
    "variables": {
        **foundation_form["variables"],
        **{name: portal_form["variables"][name] for name in PORTAL_FIELDS},
        "connection_mode": {**foundation_form["variables"]["connection_mode"], "default": "deferred"},
    },
}
assert set(unified_form["variables"]) == set(unified_fields) | set(variable_blocks(FOUNDATION / "discovery.tf"))

with tempfile.TemporaryDirectory() as temp:
    portal_zip = Path(temp) / "portal.zip"
    subprocess.run([ROOT / "portal/ops/package-resource-manager.sh", portal_zip], check=True)
    with ZipFile(portal_zip) as source, ZipFile(ROOT / "cloud-protect-unified-resource-manager.zip", "w") as archive:
        put_file(archive, HERE / "main.tf")
        put_file(archive, FOUNDATION / ".terraform.lock.hcl")
        put_file(archive, FOUNDATION / "discovery.tf")
        put(archive, "variables.tf", "\n\n".join(unified_fields.values()) + "\n")
        put(archive, "schema.yaml", yaml_content(unified_form))
        for path in sorted(FOUNDATION.glob("*.tf")):
            if path.name != "discovery.tf":
                put_file(archive, path, "modules/foundation/" + path.name)
        for name in source.namelist():
            if name not in (".terraform.lock.hcl", "schema.yaml"):
                put(archive, "modules/portal/" + name, source.read(name))

print(ROOT / "cloud-protect-unified-resource-manager.zip")
