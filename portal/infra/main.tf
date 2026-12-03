locals {
  standalone           = var.use_managed_private_subnet ? false : var.existing_subnet_id == ""
  recovery_compartment = coalesce(var.recovery_compartment_id, var.compartment_id)
  subnet_id            = local.standalone ? oci_core_subnet.portal[0].id : var.existing_subnet_id
  vcn_id = var.use_managed_private_subnet ? var.managed_vcn_id : (
    local.standalone ? oci_core_vcn.portal[0].id : data.oci_core_subnet.existing[0].vcn_id
  )
  ingress = merge(
    { for cidr in toset(var.viewer_cidrs) : "ui-${cidr}" => { cidr = cidr, port = 443 } },
    { for cidr in toset(var.collector_cidrs) : "collector-${cidr}" => { cidr = cidr, port = 9443 } },
    { for cidr in toset(var.operator_cidrs) : "operator-${cidr}" => { cidr = cidr, port = 22 } }
  )
}

data "oci_core_subnet" "existing" {
  count     = var.use_managed_private_subnet ? 0 : local.standalone ? 0 : 1
  subnet_id = var.existing_subnet_id
}

resource "oci_core_vcn" "portal" {
  count          = local.standalone ? 1 : 0
  compartment_id = var.compartment_id
  display_name   = var.name_prefix
  cidr_blocks    = [var.standalone_vcn_cidr]
  dns_label      = "cpportal"
}

resource "oci_core_nat_gateway" "portal" {
  count          = local.standalone ? 1 : 0
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.portal[0].id
  display_name   = var.name_prefix
}

resource "oci_core_route_table" "portal" {
  count          = local.standalone ? 1 : 0
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.portal[0].id
  display_name   = var.name_prefix
  route_rules {
    destination       = "0.0.0.0/0"
    network_entity_id = oci_core_nat_gateway.portal[0].id
  }
}

resource "oci_core_security_list" "empty" {
  count          = local.standalone ? 1 : 0
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.portal[0].id
  display_name   = "${var.name_prefix}-empty"
}

resource "oci_core_subnet" "portal" {
  count                      = local.standalone ? 1 : 0
  compartment_id             = var.compartment_id
  vcn_id                     = oci_core_vcn.portal[0].id
  display_name               = var.name_prefix
  cidr_block                 = cidrsubnet(var.standalone_vcn_cidr, 2, 0)
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.portal[0].id
  security_list_ids          = [oci_core_security_list.empty[0].id]
  dns_label                  = "portal"
}

resource "oci_core_network_security_group" "portal" {
  compartment_id = var.compartment_id
  vcn_id         = local.vcn_id
  display_name   = var.name_prefix
}

resource "oci_core_network_security_group_security_rule" "outbound" {
  for_each                  = toset(["80", "443"])
  network_security_group_id = oci_core_network_security_group.portal.id
  direction                 = "EGRESS"
  protocol                  = "6"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
  tcp_options {
    destination_port_range {
      min = tonumber(each.value)
      max = tonumber(each.value)
    }
  }
}

resource "oci_core_network_security_group_security_rule" "ingress" {
  for_each                  = local.ingress
  network_security_group_id = oci_core_network_security_group.portal.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = each.value.cidr
  source_type               = "CIDR_BLOCK"
  tcp_options {
    destination_port_range {
      min = each.value.port
      max = each.value.port
    }
  }
}

resource "oci_core_instance" "portal" {
  availability_domain = var.availability_domain
  compartment_id      = var.compartment_id
  display_name        = var.name_prefix
  shape               = var.shape
  shape_config {
    ocpus         = 1
    memory_in_gbs = 4
  }
  source_details {
    source_type = "image"
    source_id   = var.image_id
  }
  create_vnic_details {
    subnet_id        = local.subnet_id
    assign_public_ip = false
    nsg_ids          = [oci_core_network_security_group.portal.id]
  }
  instance_options {
    are_legacy_imds_endpoints_disabled = true
  }
  metadata = merge({
    user_data = base64gzip(templatefile("${path.module}/bootstrap.tftpl", {
      payload = filebase64("${path.module}/portal-source.tar.gz")
      digest  = filesha256("${path.module}/portal-source.tar.gz")
      settings = base64encode(join("\n", [
        "OCI_REGION=${var.region}",
        "OCI_COMPARTMENT_ID=${local.recovery_compartment}",
        "PROTECTED_DATABASE_ID=${var.protected_database_id}",
        "PORTAL_DB_PATH=/var/lib/cloud-protect-portal/portal.sqlite",
      ]))
    }))
  }, var.operator_ssh_public_key == "" ? {} : { ssh_authorized_keys = trimspace(var.operator_ssh_public_key) })
  lifecycle {
    precondition {
      condition     = (var.operator_ssh_public_key == "") == (length(var.operator_cidrs) == 0)
      error_message = "管理用のSSH公開鍵と送信元CIDRはセットで指定してください。"
    }
    precondition {
      condition = var.use_managed_private_subnet ? (var.managed_vcn_id != "" && var.existing_subnet_id != "") : (
        local.standalone ? length(local.ingress) == 0 : data.oci_core_subnet.existing[0].prohibit_public_ip_on_vnic
      )
      error_message = "専用VCNは受信経路を開かず検証します。運用時は既存プライベートサブネットを指定してください。"
    }
    precondition {
      condition     = var.protected_database_id == "" || var.portal_dynamic_group_id != ""
      error_message = "保護DBを設定する場合はポータル専用動的グループを指定してください。"
    }
    precondition {
      condition     = alltrue([for v in [var.region, local.recovery_compartment, var.protected_database_id] : can(regex("^[A-Za-z0-9._-]*$", v))])
      error_message = "リージョンとリソース識別子に無効な文字があります。"
    }
  }
}

resource "oci_identity_policy" "read_recovery" {
  count          = var.portal_dynamic_group_id == "" ? 0 : 1
  provider       = oci.home
  compartment_id = local.recovery_compartment
  name           = "${var.name_prefix}-read-recovery"
  description    = "Cloud Protect portal read access"
  statements     = ["Allow dynamic-group id ${var.portal_dynamic_group_id} to read recovery-service-protected-database in compartment id ${local.recovery_compartment}"]
}
