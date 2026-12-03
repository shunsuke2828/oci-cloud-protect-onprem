variable "region" {
  type        = string
  description = "OCIリージョン。"
}

variable "iam_home_region" {
  type        = string
  description = "テナンシーのIAMホームリージョン。"
}

variable "compartment_id" {
  type        = string
  description = "ポータル配置先のコンパートメントOCID。"
}

variable "availability_domain" {
  type        = string
  description = "OCI Availability Domain名。"
}

variable "image_id" {
  type        = string
  description = "Oracle Linux 9 x86_64のリージョン別イメージOCID。"
}

variable "name_prefix" {
  type    = string
  default = "cloud-protect-portal"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,29}$", var.name_prefix))
    error_message = "英小文字で始まる30文字以内のリソース名接頭辞を指定してください。"
  }
}

variable "shape" {
  type    = string
  default = "VM.Standard.E5.Flex"
}

variable "existing_subnet_id" {
  type        = string
  default     = ""
  description = "本番用の既存プライベートサブネット。空欄なら検証用の専用VCNを作成。"
}

variable "use_managed_private_subnet" {
  type    = bool
  default = false
}

variable "managed_vcn_id" {
  type    = string
  default = ""
}

variable "standalone_vcn_cidr" {
  type    = string
  default = "10.248.80.0/24"
  validation {
    condition     = can(cidrnetmask(var.standalone_vcn_cidr)) && can(cidrsubnet(var.standalone_vcn_cidr, 2, 0))
    error_message = "OCIの検証用IPv4 VCN範囲を指定してください。"
  }
}

variable "viewer_cidrs" {
  type        = list(string)
  default     = []
  description = "ポータル閲覧者の送信元IPv4 CIDR。"
  validation {
    condition     = alltrue([for v in var.viewer_cidrs : can(cidrnetmask(v)) && !endswith(v, "/0")])
    error_message = "閲覧端末のIPv4 CIDRを指定してください。全インターネットへの公開は不可です。"
  }
}

variable "collector_cidrs" {
  type        = list(string)
  default     = []
  description = "収集処理のVPN送信元IPv4 CIDR。"
  validation {
    condition     = alltrue([for v in var.collector_cidrs : can(cidrnetmask(v)) && !endswith(v, "/0")])
    error_message = "収集元のIPv4 CIDRを指定してください。全インターネットへの公開は不可です。"
  }
}

variable "operator_cidrs" {
  type        = list(string)
  default     = []
  description = "運用設定を投入する管理端末または踏み台の送信元IPv4 CIDR。"
  validation {
    condition     = alltrue([for v in var.operator_cidrs : can(cidrnetmask(v)) && !endswith(v, "/0")])
    error_message = "管理端末のIPv4 CIDRを指定してください。全インターネットへの公開は不可です。"
  }
}

variable "operator_ssh_public_key" {
  type        = string
  default     = ""
  description = "運用構成を設定するためのSSH公開鍵1行。秘密鍵は入力しません。"
  validation {
    condition     = var.operator_ssh_public_key == "" || can(regex("^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256) [A-Za-z0-9+/=]+( [^\r\n]*)?$", trimspace(var.operator_ssh_public_key)))
    error_message = "OpenSSH形式の公開鍵を1行で指定してください。"
  }
}

variable "protected_database_id" {
  type        = string
  default     = ""
  description = "Cloud Protect登録後のRecovery Service保護DB OCID。空欄で未接続。"
  validation {
    condition     = var.protected_database_id == "" || can(regex("^ocid1[.]recoveryserviceprotecteddatabase[.]", var.protected_database_id))
    error_message = "Recovery Serviceの保護DB OCIDを指定してください。"
  }
}

variable "recovery_compartment_id" {
  type        = string
  default     = ""
  description = "保護DB用コンパートメントOCID。既定はポータルと同じ。"
}

variable "portal_dynamic_group_id" {
  type        = string
  default     = ""
  description = "事前作成したポータル専用動的グループOCID。空欄の場合はIAMポリシーを作成しません。"
  validation {
    condition     = var.portal_dynamic_group_id == "" || can(regex("^ocid1[.]dynamicgroup[.][a-z0-9.]+$", var.portal_dynamic_group_id))
    error_message = "ポータル専用動的グループOCIDを指定してください。"
  }
}
