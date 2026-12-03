moved {
  from = oci_core_drg.vpn
  to   = oci_core_drg.vpn[0]
}

moved {
  from = oci_core_drg_attachment.backup
  to   = oci_core_drg_attachment.backup[0]
}

moved {
  from = oci_core_cpe.onprem
  to   = oci_core_cpe.onprem[0]
}

moved {
  from = oci_core_ipsec.onprem
  to   = oci_core_ipsec.onprem[0]
}
