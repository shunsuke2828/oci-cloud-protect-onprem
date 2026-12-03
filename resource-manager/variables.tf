variable "region" {
  type        = string
  description = "ZRCV配置先リージョン。スタック作成時に選択するリージョンと合わせる。"
}

variable "iam_home_region" {
  type        = string
  description = "顧客テナンシーのIAMホームリージョン。"
}

variable "compartment_id" {
  type        = string
  description = "顧客テナンシーに事前作成したCloud Protect専用コンパートメントのOCID。"
  validation {
    condition     = can(regex("^ocid1[.]compartment[.]oc1[.][.][a-z0-9]+$", var.compartment_id))
    error_message = "専用コンパートメントのOCIDを指定してください。"
  }
}

variable "dba_group_id" {
  type        = string
  description = "Fleet Agent用のAPI署名ユーザーが所属する、事前作成済みOCI IAMグループのOCID。"
  validation {
    condition     = can(regex("^ocid1[.]group[.]oc1[.][.][a-z0-9]+$", var.dba_group_id))
    error_message = "OCI IAMグループのOCIDを指定してください。"
  }
}

variable "name_prefix" {
  type        = string
  default     = "cloud-protect"
  description = "作成するOCIリソースの名前の接頭辞。"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,22}$", var.name_prefix))
    error_message = "英小文字で始まる23文字以内の英小文字・数字・ハイフンを指定してください。"
  }
}

variable "vcn_cidr" {
  type        = string
  description = "顧客ネットワークと重複しないIPv4 /24。構成内でRecoveryとDNS用の各/26に分割する。"
  validation {
    condition     = try(can(cidrnetmask(var.vcn_cidr)) && endswith(var.vcn_cidr, "/24") && "${cidrhost(var.vcn_cidr, 0)}/24" == var.vcn_cidr, false)
    error_message = "ネットワークアドレス形式のIPv4 /24を指定してください（例: 10.246.20.0/24）。"
  }
}

variable "db_source_cidr" {
  type        = string
  default     = ""
  description = "プライベート接続経由でOCIから見えるオンプレミスDBホストのIPv4 CIDR。単一ホストは/32。"
  validation {
    condition     = var.db_source_cidr == "" || try(can(cidrnetmask(var.db_source_cidr)) && tonumber(split("/", var.db_source_cidr)[1]) > 0 && cidrhost(var.db_source_cidr, 0) == split("/", var.db_source_cidr)[0], false)
    error_message = "正規化されたDB側IPv4 CIDRを指定してください。0.0.0.0/0は使用できません。"
  }
}

variable "dns_source_cidr" {
  type        = string
  default     = ""
  description = "OCI DNSリスナーへ条件付き転送するオンプレミスDNSサーバーのIPv4 CIDR。単一サーバーは/32。"
  validation {
    condition     = var.dns_source_cidr == "" || try(can(cidrnetmask(var.dns_source_cidr)) && tonumber(split("/", var.dns_source_cidr)[1]) > 0 && cidrhost(var.dns_source_cidr, 0) == split("/", var.dns_source_cidr)[0], false)
    error_message = "正規化されたDNS転送元のIPv4 CIDRを指定してください。0.0.0.0/0は使用できません。"
  }
}

variable "cpe_public_ip" {
  type        = string
  default     = ""
  description = "オンプレミス側VPN機器のインターネット到達可能な固定IPv4アドレス。"
  validation {
    condition     = var.cpe_public_ip == "" || can(cidrnetmask("${var.cpe_public_ip}/32"))
    error_message = "CIDR表記やホスト名を含まないIPv4アドレスを指定してください。"
  }
}

variable "connection_mode" {
  type        = string
  default     = "ipsec"
  description = "オンプレ接続方式。deferred、existing_private、ipsecのいずれか。"
  validation {
    condition     = contains(["deferred", "existing_private", "ipsec"], var.connection_mode)
    error_message = "接続方式には deferred、existing_private、ipsec のいずれかを指定してください。"
  }
}

variable "existing_drg_id" {
  type        = string
  default     = ""
  description = "existing_privateで利用する、既存の専用線またはVPNに接続済みのDRG。"
  validation {
    condition     = var.existing_drg_id == "" || can(regex("^ocid1[.]drg[.][a-z0-9.-]+$", var.existing_drg_id))
    error_message = "既存DRGのOCIDを指定してください。"
  }
}

variable "portal_enabled" {
  type    = bool
  default = false
}

variable "portal_onprem_cidrs" {
  type    = list(string)
  default = []
  validation {
    condition = alltrue([
      for cidr in var.portal_onprem_cidrs : try(
        can(cidrnetmask(cidr)) && tonumber(split("/", cidr)[1]) > 0 && cidrhost(cidr, 0) == split("/", cidr)[0], false
      )
    ])
    error_message = "ポータルの送信元に正規化されたIPv4 CIDRを指定してください。0.0.0.0/0は使用できません。"
  }
}

variable "retention_days" {
  type        = number
  default     = 14
  description = "作成するRecovery Service保護ポリシーの保持日数。"
  validation {
    condition     = var.retention_days >= 14 && var.retention_days <= 95 && floor(var.retention_days) == var.retention_days
    error_message = "保持日数は14〜95の整数を指定してください。"
  }
}
