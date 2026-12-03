resource "oci_core_nat_gateway" "portal" {
  count          = var.portal_enabled ? 1 : 0
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.backup.id
  display_name   = "${var.name_prefix}-portal"
}

resource "oci_core_route_table" "portal" {
  count          = var.portal_enabled ? 1 : 0
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.backup.id
  display_name   = "${var.name_prefix}-portal"

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.portal[0].id
  }

  dynamic "route_rules" {
    for_each = toset(local.portal_cidrs)
    content {
      destination       = route_rules.value
      destination_type  = "CIDR_BLOCK"
      network_entity_id = local.drg_id
    }
  }

  depends_on = [oci_core_drg_attachment.backup]
}

resource "oci_core_security_list" "portal" {
  count          = var.portal_enabled ? 1 : 0
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.backup.id
  display_name   = "${var.name_prefix}-portal"
}

resource "oci_core_subnet" "portal" {
  count                      = var.portal_enabled ? 1 : 0
  compartment_id             = var.compartment_id
  vcn_id                     = oci_core_vcn.backup.id
  display_name               = "${var.name_prefix}-portal"
  cidr_block                 = local.portal_cidr
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.portal[0].id
  security_list_ids          = [oci_core_security_list.portal[0].id]
  dns_label                  = "portal"
}
