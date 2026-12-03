terraform {
  required_version = ">= 1.5, < 2.0"
  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "8.29.0"
    }
  }
}

module "foundation" {
  source              = "./modules/foundation"
  region              = var.region
  iam_home_region     = var.iam_home_region
  compartment_id      = var.compartment_id
  name_prefix         = var.name_prefix
  dba_group_id        = var.dba_group_id
  vcn_cidr            = var.vcn_cidr
  connection_mode     = var.connection_mode
  existing_drg_id     = var.existing_drg_id
  cpe_public_ip       = var.cpe_public_ip
  db_source_cidr      = var.db_source_cidr
  dns_source_cidr     = var.dns_source_cidr
  retention_days      = var.retention_days
  portal_enabled      = true
  portal_onprem_cidrs = distinct(concat(var.viewer_cidrs, var.collector_cidrs, var.operator_cidrs))
}

module "portal" {
  source                     = "./modules/portal"
  region                     = var.region
  iam_home_region            = var.iam_home_region
  compartment_id             = var.compartment_id
  name_prefix                = "${var.name_prefix}-portal"
  availability_domain        = var.availability_domain
  image_id                   = var.image_id
  shape                      = var.shape
  use_managed_private_subnet = true
  existing_subnet_id         = module.foundation.portal_network.subnet_id
  managed_vcn_id             = module.foundation.portal_network.vcn_id
  viewer_cidrs               = var.connection_mode == "deferred" ? [] : var.viewer_cidrs
  collector_cidrs            = var.connection_mode == "deferred" ? [] : var.collector_cidrs
  operator_cidrs             = var.connection_mode == "deferred" ? [] : var.operator_cidrs
  operator_ssh_public_key    = var.connection_mode == "deferred" ? "" : var.operator_ssh_public_key
  protected_database_id      = var.protected_database_id
  portal_dynamic_group_id    = var.portal_dynamic_group_id
}

output "dba_registration" {
  description = "DBAへ引き渡すRecovery Serviceサブネット・保護ポリシーの識別子。"
  value       = module.foundation.dba_registration
}

output "network_handoff" {
  description = "接続方式、DNS、DRG、IPSecを新設した場合のトンネル情報。"
  value       = module.foundation.network_handoff
}

output "portal_handoff" {
  description = "ポータルのCompute・プライベートサブネットと運用引き渡し用の識別子。"
  value       = module.portal.portal_handoff
}
