# Cloud Protectと状況ポータルの統合スタック

[統合Resource Manager ZIP](../cloud-protect-unified-resource-manager.zip)をOCI Resource Managerにアップロードする。Terraform 1.5.xのスタックで、Cloud Protect基盤とポータルを1つのVCNにデプロイする。既存のヒアリング入力も同じ画面で使える。

## 接続方式を選ぶ

| `connection_mode` | 入力と動作 |
| --- | --- |
| `deferred`（既定） | VPN機器の公開IP、DRG、オンプレのDB・DNS送信元は空欄で構築できる。Recovery Serviceとポータル用のリソースを作る。CPE、DRG、トンネル、オンプレ向け経路は作成しない。 |
| `existing_private` | 既存のプライベート経路に接続済みのDRG OCIDと、DB・DNSの送信元CIDRを指定。作成したVCNを既存DRGに接続する。既存の回線・DRG側では新規VCNへの往復経路を確認する。 |
| `ipsec` | CPEの固定公開IPv4と、DB・DNSの送信元CIDRを指定。DRG、CPE、静的経路のIKEv2トンネルを2本作成する。ポータル用の送信元を含めた静的ルートは最大10件。 [OCIのIPSec静的ルート](https://docs.oracle.com/en-us/iaas/Content/Network/Tasks/workingwithIPsec.htm) |

必須入力はリージョン、IAMホームリージョン、コンパートメント、Fleet Agent用IAMグループ、VCN CIDR、ComputeのAvailability DomainとOracle Linux 9 x86-64イメージ。VCNのIPv4 /24からRecovery Service、DNSリスナー、ポータルに各 /26を割り当てる。ポータルのOSと依存パッケージの導入はNAT経由で行う。

IPSecなしでOCI側だけをデプロイする場合は `deferred` のままPlan・Applyする。ポータルはCompute内のループバックで起動し、OCI Consoleのシリアルコンソール履歴に `CLOUD_PROTECT_PORTAL_SMOKE_OK` が出る。既存のプライベート経路やIPSecを利用する場合は、必要に応じて閲覧者・収集処理・管理端末の送信元CIDRを指定し、[ポータルの運用設定手順](../portal/README.md)に沿ってSSOと相互TLSを設定する。

状態確認用出力は `dba_registration`、`network_handoff`、`portal_handoff`。後からオンプレ接続を有効にする場合は同じスタックで接続方式と必要な入力を変え、PlanでRecovery ServiceとComputeの差分を確認する。バックアップの転送にはRecovery Serviceへのプライベート経路と名前解決が必要。 [Recovery Serviceのネットワーク要件](https://docs.oracle.com/en-us/iaas/recovery-service/doc/getting-started-recovery-service.html) · [OCIのオンプレ接続方式](https://docs.oracle.com/en-us/iaas/Content/Network/Concepts/routingonprem2.htm)

## 運用と再梱包

基盤とポータルがTerraform stateを共有する。統合スタック全体のDestroyには基盤も含まれる。既存の単独スタックを置き換える案件では、Terraform stateを移すか新規構築するかを決めてから実施する。

ソースから再生成する場合はPython 3とPyYAMLを用意し、このディレクトリの `package-resource-manager.py` を実行する。パッケージは既存の基盤・ポータルのTerraformとアプリを子モジュールとして取り込む。

## ムンバイでの検証

2026年12月3日（UTC）に `ap-mumbai-1` で `deferred` を検証した。IPSecやオンプレ側の入力を空欄にしてPlan・Applyを実行し、新規18件を作成した。1つのVCNに3つのプライベートサブネットがあり、DRG・CPE・IPSecは0件。Recovery Serviceサブネット、保護ポリシー、DNSリスナーはすべて `ACTIVE` だった。

ポータルのComputeは公開IPなしで起動した。シリアル履歴から、配布アプリのハッシュの一致、画面と状態APIのHTTP 200、収集APIの未起動を確認した。最終版ZIPでの再Planは差分0件だった。`existing_private` と `ipsec` は一時スタックでPlanまで確認し、一時スタックを削除した。実デプロイした統合検証スタックは保持している。オンプレ接続、実バックアップ転送、公開閲覧の検証は未実施。
