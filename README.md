# オンプレミスOracle Database向け Cloud Protect導入キット

既存DB 1台と顧客名義のOCIテナンシーを想定する。IPSecを新設する場合は、既存のルートベースIKEv2対応VPN機器1台を使う。

Cloud Protect基盤と状況ポータルをまとめて構築する場合は、[統合Resource Manager ZIP](cloud-protect-unified-resource-manager.zip)と[統合スタック手順](unified/README.md)を使う。接続方式の既定値は `deferred`。VPN機器の情報がなくてもOCI側を先行構築できる。

| 担当 | 使う成果物 | 到達点 |
| --- | --- | --- |
| 営業・顧客担当 | Resource Managerの「変数の構成」 · [記入用Excel](onprem-discovery.xlsx) | DBの適合性、回線と保管要件、配置先、担当を整理。ExcelはOCI開設前の打合せや結果の記録にも使える |
| OCI・ネットワーク担当 | [Resource Manager用ZIP](cloud-protect-resource-manager.zip) · [Terraformソース](resource-manager/main.tf) | OCI側のVPN、DNS、ZRCV、IAMを構築し、引き渡し情報を取得 |
| DBA | [コマンド集](dba/README.md) · [事前照会SQL](dba/preflight.sql) · [疎通確認](dba/check-network.sh) | DBの前提確認、保護登録、初回L0、復旧可能範囲を確認 |
| 運用者 | [バックアップ状況ポータルとMCP](portal/README.md) · [ポータル用Resource Manager ZIP](portal/cloud-protect-portal-resource-manager.zip) | 実行結果とOCIの保護状態を表示し、運用者がOracle Recovery MCPで調査 |

## Cloud Protect基盤を個別に構築する

| Cloud Protect基盤 | 状況ポータル |
| --- | --- |
| [![Deploy to Oracle Cloud — Cloud Protect基盤](https://oci-resourcemanager-plugin.plugins.oci.oraclecloud.com/latest/deploy-to-oracle-cloud.svg)](https://cloud.oracle.com/resourcemanager/stacks/create?zipUrl=https://github.com/shunsuke2828/oci-cloud-protect-onprem/releases/download/v0.1.0/cloud-protect-resource-manager.zip) | [![Deploy to Oracle Cloud — 状況ポータル](https://oci-resourcemanager-plugin.plugins.oci.oraclecloud.com/latest/deploy-to-oracle-cloud.svg)](https://cloud.oracle.com/resourcemanager/stacks/create?zipUrl=https://github.com/shunsuke2828/oci-cloud-protect-onprem/releases/download/v0.1.0/cloud-protect-portal-resource-manager.zip) |

ボタンを押すと、対象ZIPが選択された状態でOCI Consoleのスタック作成画面が開きます。

1. 顧客テナンシーに専用コンパートメントとFleet AgentのAPI署名ユーザーおよび所属IAMグループを用意する。Resource Managerの実行主体には、そのコンパートメントのネットワーク、Recovery Service、IAMポリシーを作成する権限が必要。IAMポリシーを作るテナンシーのホームリージョンと、ZRCVを置くリージョンを確認する。
2. ZRCVを置くリージョンを選び、Cloud Protect基盤のスタックを作る。「変数の構成」でヒアリング回答と構築に必要な値を入力する。先に差分を確認するため、作成画面で「Run apply（適用の実行）」の選択を外し、スタック作成後にPlanを確認してからApplyする。IAMの権限伝播中にRecovery Service作成が権限エラーになった場合は、ポリシーと実行主体を確認し、権限反映後にPlanを見直してからApplyを再実行する。
3. `network_handoff` のトンネルIP、Recovery Serviceサブネット、DNSリスナーIPをネットワーク担当へ渡す。OCI Consoleから両トンネルのCPE構成情報を取得し、既存機器に接続先、IKEv2、静的ルーティング、事前共有キーを設定する。事前共有キーはOCIで生成される。Resource ManagerのTerraform stateとジョブログへのアクセスは、作業に必要な担当者に限定する。両トンネルの状態、DB・DNSへの戻り経路、DNS転送を確認する。
4. `dba_registration` の識別子と承認済みの署名プロファイルをDBAに渡す。オンプレミスホストからOCI APIへの外向きHTTPSは、顧客の既存経路を使う。DBAはコマンド集に沿って事前検証と初回L0を実施し、「検証結果」タブを記入する。

スタックは専用VCN、DRG、Site-to-Site VPN（静的経路、2本のIKEv2トンネル）、プライベートDNSとRecovery Serviceサブネット、IAM、保持ポリシーを作る。認証キー、オンプレミス機器の設定、DB登録は各担当者が顧客の運用手順で実施する。オンプレミス側のVPNがNAT配下で、装置のIKE識別子がOCIから見える固定IPと異なる場合や、BGP・既存DRGを使う場合は、ネットワーク担当が構成を個別設計する。

[Resource Managerのスタック作成](https://docs.oracle.com/en-us/iaas/Content/ResourceManager/Tasks/create-stack.htm) · [CPE設定](https://docs.oracle.com/en-us/iaas/Content/Network/Tasks/configuringCPE.htm) · [Recovery Serviceサブネット](https://docs.oracle.com/en-us/iaas/recovery-service/doc/register-recovery-subnet.html)

## Resource Managerで初回ヒアリングを記録する

「変数の構成」に、案件・体制、対象データベース、回線・時間枠、保管・復旧・運用の4グループが表示される。初回ヒアリングの回答は任意で、後からスタックの変数画面で追記できる。リージョン、VPN機器の固定パブリックIPv4、DBとDNSの送信元CIDR、VCN CIDR、保持日数は、構築用の欄に一度入力する。

回答はスタックの変数として保存する。DBのバージョン・RU、容量、バックアップ可能時間、VPN機器の機種などは構成レビューに使う。Terraformで設定するのはOCI側の構成で、DBの適合性や回線の帯域、バックアップの完了時刻は担当者が確認する。パスワード、秘密鍵、VPN事前共有キーは入力欄に記載しない。拠点での疎通、L0バックアップとリストアの実績はExcelの「検証結果」タブに記録できる。

[Resource Managerの入力フォーム仕様](https://docs.oracle.com/en-us/iaas/Content/ResourceManager/Concepts/terraformconfigresourcemanager_topic-schema.htm)

## OCIでの検証結果

2026年12月2日（UTC）にムンバイリージョン（`ap-mumbai-1`）で、初回ヒアリング欄の追加前にリソース構成を検証した。

| 確認項目 | 結果 |
| --- | --- |
| Plan | 追加16、変更0、削除0 |
| Apply | 16リソース作成成功。ネットワーク担当・DBA向けの出力を確認 |
| OCI API | Recovery Serviceサブネット、14日保持ポリシー、DNSリスナーが `ACTIVE`。VPNトンネル2本が静的経路・IKEv2で構成済み |
| Destroy | 16リソース削除成功。Terraform管理対象が0件であることを確認し、検証用スタックも削除 |

2026年12月3日（UTC）に同リージョンで、初回ヒアリング欄を追加したZIPを再検証した。OCI APIで架空の回答20項目の保存・読み戻しを確認し、Planは追加16、変更0、削除0で成功した。入力フォームはOracle公式のメタスキーマで検証した。検証用スタックはPlan後に削除した。

検証用のVPN対向機器は接続せず、両トンネルは `DOWN`。拠点VPNでのトンネル確立、オンプレミスDBからの疎通、Fleet Agentでの登録、L0バックアップおよび実リストアは、顧客環境で「検証結果」タブに沿って確認する。
