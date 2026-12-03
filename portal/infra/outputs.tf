output "portal_handoff" {
  description = "ダッシュボードのCompute・ネットワーク・MCP調査に必要な識別子。"
  value = {
    instance_id          = oci_core_instance.portal.id
    private_ip           = oci_core_instance.portal.private_ip
    subnet_id            = local.subnet_id
    region               = var.region
    recovery_compartment = local.recovery_compartment
    protected_database   = var.protected_database_id == "" ? null : var.protected_database_id
    app_sha256           = filesha256("${path.module}/portal-source.tar.br")
    viewer_port          = 443
    collector_port       = 9443
  }
}
