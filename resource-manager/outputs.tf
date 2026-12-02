output "dba_registration" {
  description = "登録用のOCI識別子。DBAに渡す。"
  value = {
    region                     = var.region
    compartment_id             = var.compartment_id
    recovery_service_subnet_id = oci_recovery_recovery_service_subnet.backup.id
    protection_policy_id       = oci_recovery_protection_policy.backup.id
    retention_days             = var.retention_days
  }
}

output "network_handoff" {
  description = "VPNと条件付きDNS転送に必要なOCI側の情報。事前共有キーは含めない。"
  value = {
    vcn_cidr             = var.vcn_cidr
    recovery_subnet_cidr = local.recovery_cidr
    dns_listener_ip      = oci_dns_resolver_endpoint.listener.listening_address
    dns_subnet_cidr      = local.dns_cidr
    ipsec_connection_id  = oci_core_ipsec.onprem.id
    onprem_static_routes = local.onprem_cidrs
    oracle_tunnel_public_ips = [
      for tunnel in oci_core_ipsec_connection_tunnel_management.onprem : tunnel.vpn_ip
    ]
  }
}
