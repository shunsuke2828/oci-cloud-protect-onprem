# Intake answers are saved as stack variables for reference only.
# Keep the defaults so existing stacks and CLI deployments can omit them.

variable "discovery_project" {
  type        = string
  description = "顧客・案件・対象拠点"
  default     = ""
}

variable "discovery_oci_readiness" {
  type        = string
  description = "OCI契約・テナンシーの準備状況"
  default     = ""
}

variable "discovery_objective" {
  type        = string
  description = "導入目的と期限"
  default     = ""
}

variable "discovery_roles" {
  type        = string
  description = "承認者・作業担当"
  default     = ""
}

variable "discovery_db_identifier" {
  type        = string
  description = "対象DBの識別子"
  default     = ""
}

variable "discovery_db_release" {
  type        = string
  description = "DBバージョン・RU・COMPATIBLE"
  default     = ""
}

variable "discovery_db_platform" {
  type        = string
  description = "DBホストのOS・アーキテクチャ・構成"
  default     = ""
}

variable "discovery_db_capacity" {
  type        = string
  description = "データファイル容量・使用量"
  default     = ""
}

variable "discovery_archive_redo" {
  type        = string
  description = "直近7日間のアーカイブREDO量"
  default     = ""
}

variable "discovery_archivelog_tde" {
  type        = string
  description = "ARCHIVELOG・TDEウォレット状態"
  default     = ""
}

variable "discovery_fleet_agent" {
  type        = string
  description = "Fleet Agent・SBT・DB権限"
  default     = ""
}

variable "discovery_current_backups" {
  type        = string
  description = "現行のRMAN・バックアップ製品"
  default     = ""
}

variable "discovery_vpn_device" {
  type        = string
  description = "既存VPN機器とトンネル要件"
  default     = ""
}

variable "discovery_site_cidrs" {
  type        = string
  description = "拠点・社内ネットワークのCIDR"
  default     = ""
}

variable "discovery_api_egress" {
  type        = string
  description = "DBホストからOCI APIへのHTTPS"
  default     = ""
}

variable "discovery_backup_window" {
  type        = string
  description = "バックアップ可能時間と実効上り帯域"
  default     = ""
}

variable "discovery_data_residency" {
  type        = string
  description = "データ保管・監査要件"
  default     = ""
}

variable "discovery_recovery_targets" {
  type        = string
  description = "RPO・RTO・復旧検証の合格条件"
  default     = ""
}

variable "discovery_operations" {
  type        = string
  description = "メンテナンス枠・障害通知"
  default     = ""
}

variable "discovery_realtime_redo" {
  type        = string
  description = "リアルタイムREDOの要否"
  default     = ""
}
