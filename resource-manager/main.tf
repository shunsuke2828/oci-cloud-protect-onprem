locals {
  recovery_cidr = cidrsubnet(var.vcn_cidr, 2, 0)
  dns_cidr      = cidrsubnet(var.vcn_cidr, 2, 1)
  portal_cidr   = cidrsubnet(var.vcn_cidr, 2, 2)
  connected     = var.connection_mode != "deferred"
  new_ipsec     = var.connection_mode == "ipsec"
  drg_id        = local.new_ipsec ? oci_core_drg.vpn[0].id : var.existing_drg_id
  onprem_cidrs  = local.connected ? distinct(compact([var.db_source_cidr, var.dns_source_cidr])) : []
  portal_cidrs  = local.connected ? distinct(var.portal_onprem_cidrs) : []
  routed_cidrs  = distinct(concat(local.onprem_cidrs, local.portal_cidrs))
  tags          = { Project = var.name_prefix }

  # Compare IPv4 intervals so the plan catches overlap before creating network resources.
  ranges = {
    for cidr in toset(concat([var.vcn_cidr], local.routed_cidrs)) : cidr => {
      start = sum([for i, octet in split(".", cidrhost(cidr, 0)) : tonumber(octet) * pow(256, 3 - i)])
      end   = sum([for i, octet in split(".", cidrhost(cidr, -1)) : tonumber(octet) * pow(256, 3 - i)])
    }
  }
}

resource "oci_core_vcn" "backup" {
  compartment_id = var.compartment_id
  display_name   = var.name_prefix
  cidr_blocks    = [var.vcn_cidr]
  dns_label      = "cprotect"
  freeform_tags  = local.tags

  lifecycle {
    precondition {
      condition     = !local.connected || (var.db_source_cidr != "" && var.dns_source_cidr != "")
      error_message = "オンプレ接続を設定する場合はDB・DNS転送元CIDRを両方指定してください。"
    }
    precondition {
      condition     = !local.new_ipsec || var.cpe_public_ip != ""
      error_message = "IPSecを新設する場合はVPN機器の固定パブリックIPv4が必要です。"
    }
    precondition {
      condition     = !local.new_ipsec || length(local.routed_cidrs) <= 10
      error_message = "IPSecで設定できる静的ルートは、DB・DNS・ポータル用を合わせて10件までです。"
    }
    precondition {
      condition     = var.connection_mode != "existing_private" || var.existing_drg_id != ""
      error_message = "既存のプライベート接続を使う場合は接続先DRGのOCIDが必要です。"
    }
    precondition {
      condition = alltrue([
        for cidr in local.routed_cidrs :
        local.ranges[cidr].end < local.ranges[var.vcn_cidr].start ||
        local.ranges[cidr].start > local.ranges[var.vcn_cidr].end
      ])
      error_message = "VCNのCIDRとオンプレミスの送信元CIDRに重複があります。"
    }
  }
}

resource "oci_core_drg" "vpn" {
  count          = local.new_ipsec ? 1 : 0
  compartment_id = var.compartment_id
  display_name   = var.name_prefix
  freeform_tags  = local.tags
}

resource "oci_core_drg_attachment" "backup" {
  count        = local.connected ? 1 : 0
  drg_id       = local.drg_id
  display_name = var.name_prefix
  network_details {
    id   = oci_core_vcn.backup.id
    type = "VCN"
  }
}

resource "oci_core_route_table" "onprem" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.backup.id
  display_name   = "${var.name_prefix}-onprem"
  dynamic "route_rules" {
    for_each = toset(local.onprem_cidrs)
    content {
      destination       = route_rules.value
      destination_type  = "CIDR_BLOCK"
      network_entity_id = local.drg_id
    }
  }

  depends_on = [oci_core_drg_attachment.backup]
}

resource "oci_core_security_list" "recovery" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.backup.id
  display_name   = "${var.name_prefix}-recovery"
  dynamic "ingress_security_rules" {
    for_each = local.connected ? toset([2484, 8005]) : toset([])
    content {
      protocol = "6"
      source   = var.db_source_cidr
      tcp_options {
        min = ingress_security_rules.value
        max = ingress_security_rules.value
      }
    }
  }
}

resource "oci_core_security_list" "dns" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.backup.id
  display_name   = "${var.name_prefix}-dns"
  dynamic "ingress_security_rules" {
    for_each = local.connected ? toset(["6", "17"]) : toset([])
    content {
      protocol = ingress_security_rules.value
      source   = var.dns_source_cidr
      dynamic "tcp_options" {
        for_each = ingress_security_rules.value == "6" ? [53] : []
        content {
          min = tcp_options.value
          max = tcp_options.value
        }
      }
      dynamic "udp_options" {
        for_each = ingress_security_rules.value == "17" ? [53] : []
        content {
          min = udp_options.value
          max = udp_options.value
        }
      }
    }
  }
}

resource "oci_core_subnet" "recovery" {
  compartment_id             = var.compartment_id
  vcn_id                     = oci_core_vcn.backup.id
  display_name               = "${var.name_prefix}-recovery"
  cidr_block                 = local.recovery_cidr
  dns_label                  = "recovery"
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.onprem.id
  security_list_ids          = [oci_core_security_list.recovery.id]
  freeform_tags              = local.tags
}

resource "oci_core_subnet" "dns" {
  compartment_id             = var.compartment_id
  vcn_id                     = oci_core_vcn.backup.id
  display_name               = "${var.name_prefix}-dns"
  cidr_block                 = local.dns_cidr
  dns_label                  = "dns"
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.onprem.id
  security_list_ids          = [oci_core_security_list.dns.id]
  freeform_tags              = local.tags
}

data "oci_core_vcn_dns_resolver_association" "backup" {
  vcn_id = oci_core_vcn.backup.id
}

resource "oci_dns_resolver_endpoint" "listener" {
  resolver_id   = data.oci_core_vcn_dns_resolver_association.backup.dns_resolver_id
  name          = "cprotect_listener"
  is_forwarding = false
  is_listening  = true
  subnet_id     = oci_core_subnet.dns.id
  scope         = "PRIVATE"
}

resource "oci_core_cpe" "onprem" {
  count          = local.new_ipsec ? 1 : 0
  compartment_id = var.compartment_id
  display_name   = var.name_prefix
  ip_address     = var.cpe_public_ip
  freeform_tags  = local.tags
}

resource "oci_core_ipsec" "onprem" {
  count          = local.new_ipsec ? 1 : 0
  compartment_id = var.compartment_id
  display_name   = var.name_prefix
  cpe_id         = oci_core_cpe.onprem[0].id
  drg_id         = local.drg_id
  static_routes  = local.routed_cidrs
  freeform_tags  = local.tags
}

data "oci_core_ipsec_connection_tunnels" "onprem" {
  count    = local.new_ipsec ? 1 : 0
  ipsec_id = oci_core_ipsec.onprem[0].id
}

locals {
  tunnel_ids = local.new_ipsec ? sort(data.oci_core_ipsec_connection_tunnels.onprem[0].ip_sec_connection_tunnels[*].id) : []
}

resource "oci_core_ipsec_connection_tunnel_management" "onprem" {
  count        = local.new_ipsec ? 2 : 0
  ipsec_id     = oci_core_ipsec.onprem[0].id
  tunnel_id    = local.tunnel_ids[count.index]
  display_name = "${var.name_prefix}-${count.index + 1}"
  routing      = "STATIC"
  ike_version  = "V2"
}

resource "oci_identity_policy" "recovery" {
  provider       = oci.home
  compartment_id = var.compartment_id
  name           = "${var.name_prefix}-recovery-access"
  description    = "Recovery Service and Fleet Agent access in the dedicated backup compartment"
  statements = concat([
    "Allow service rcs to manage virtual-network-family in compartment id ${var.compartment_id}",
    "Allow service rcs to manage recovery-service-family in compartment id ${var.compartment_id}",
    ], [
    for grant in [
      "read recovery-service-policy",
      "read recovery-service-subnet",
      "read recovery-service-work-request",
      "read recovery-service-protected-database",
      "{RECOVERY_SERVICE_PROTECTED_DATABASE_CREATE}",
    ] : "Allow group id ${var.dba_group_id} to ${grant} in compartment id ${var.compartment_id}"
  ])
}

resource "oci_recovery_recovery_service_subnet" "backup" {
  compartment_id = var.compartment_id
  display_name   = "${var.name_prefix}-recovery"
  vcn_id         = oci_core_vcn.backup.id
  subnets        = [oci_core_subnet.recovery.id]
  freeform_tags  = local.tags
  depends_on     = [oci_identity_policy.recovery]
}

resource "oci_recovery_protection_policy" "backup" {
  compartment_id                  = var.compartment_id
  display_name                    = "${var.name_prefix}-retention"
  backup_retention_period_in_days = var.retention_days
  freeform_tags                   = local.tags
}
