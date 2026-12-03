# Cloud Protect バックアップ状況ポータル

Cloud Protectに登録したオンプレミスDB 1台について、初回L0・定期バックアップの結果とRecovery Serviceの保護状態を表示します。画面とAPIはTypeScript、APIサーバーはExpressです。

## Resource Manager

[![Deploy to Oracle Cloud — 状況ポータル](https://oci-resourcemanager-plugin.plugins.oci.oraclecloud.com/latest/deploy-to-oracle-cloud.svg)](https://cloud.oracle.com/resourcemanager/stacks/create?zipUrl=https://github.com/shunsuke2828/oci-cloud-protect-onprem/releases/download/v0.1.0/cloud-protect-portal-resource-manager.zip)

1. ボタンからスタック作成画面を開き、リージョン、IAMホームリージョン、コンパートメント、Availability Domain、Oracle Linux 9のx86-64イメージを指定します。Terraform 1.5.xを選び、「Run apply（適用の実行）」の選択を外してスタックを作成します。Planを確認してからApplyします。
2. OCI側だけを構築する場合は、保護DB・既存サブネット・受信CIDRを空欄にします。専用VCNとNATを使う非公開Computeに配置され、ポータルはVM内の `127.0.0.1:8080` で起動します。Computeのシリアルコンソール履歴で `CLOUD_PROTECT_PORTAL_SMOKE_OK` を確認します。起動処理は画面、JavaScript、状態API、受信停止状態を照合したうえで、この行を出力します。失敗の詳細はVM内の `/var/log/cloud-protect-portal-bootstrap.log` に記録されます。
3. Terraform出力 `portal_handoff` で、Compute、プライベートIP、サブネット、リージョン、Recovery Serviceコンパートメント、アプリのSHA-256、保護DB OCID（登録後）を引き渡します。OCI ConsoleのApplyジョブの「出力」またはResource Manager APIから参照できます。 [ジョブ出力の取得](https://docs.oracle.com/en-us/iaas/Content/ResourceManager/Tasks/list-job-outputs.htm)

OCI側だけの確認では、保護DBの表示は「未設定」、実行履歴は空欄です。検証を終えた環境を撤去する場合は、ポータル側のスタックでDestroyを実行します。

## オンプレミスへの接続を開始するとき

以下は接続承認後の作業です。

- 既存のCloud Protect VCN内にポータル用プライベートサブネットを用意して `existing_subnet_id` に指定します。DRGとVPNの戻り経路、社内SSO、OCI API、OSリポジトリ、npmレジストリへの経路を用意します。ポータル専用のサブネットのセキュリティリスト、NSG、OSのファイアウォールを確認し、必要な閲覧元のTCP 443、収集元のTCP 9443、管理元のTCP 22だけを許可します。SSHが必要な場合は `operator_cidrs` と `operator_ssh_public_key` を設定し、社内経路または踏み台経由で `opc` として接続します。
- 専用動的グループのマッチングをポータルのComputeだけに設定し、`portal_dynamic_group_id` と `protected_database_id` を指定します。IaCは保護DBのあるコンパートメントに参照用ポリシーを設定します。空欄の専用VCN構成から既存サブネットへ切り替えるとComputeが置き換わるため、履歴を保存した運用環境で変更する場合は先にSQLiteを退避します。
- VM上で [site.example.json](ops/site.example.json) を元に `/etc/cloud-protect-portal/site.json` を作成し、同じディレクトリの `site.env` に `PORTAL_CONFIG=/etc/cloud-protect-portal/site.json` を設定します。既存VMを使う場合も、`portal_handoff` の `region`、`recovery_compartment`、`protected_database` を、それぞれ `OCI_REGION`、`OCI_COMPARTMENT_ID`、`PROTECTED_DATABASE_ID` として `site.env` に設定します。これらの値で初回起動時の値を上書きできます。OIDCクライアントに `https://<ポータルのDNS名>/auth/callback` を登録し、閲覧者のOIDC `sub`、TLS証明書、収集CA、収集端末証明書のSHA-256フィンガープリントを指定します。プロセスユーザー `cp-portal` に必要なファイルの読み取り権限を付けてサービスを再起動します。秘密鍵やOIDCクライアントシークレットをTerraformやGitHubに置きません。
- DBAが実際のFleet Agentの初回L0・定期バックアップの記録をRMAN履歴と照合し、ジョブ単位の専用ログに合う収集プロファイルを用意します。[collector.example.json](ops/collector.example.json) の正規表現は架空ログの例です。実機で確認した開始行・終了行の形式、タイムゾーン、ログの範囲に置き換えてから使います。結果を受けるサーバーのURLと証明書、ローカル状態ファイルも設定します。
- オンプレの監視用OSユーザーに対象ログの読み取り権限を付与します。Node.js 22.13以降で `npm ci && npm run build` した成果物から、既存運用に合わせて `node dist/src/collector.js /path/to/collector.json` を1分間隔かつ単一起動で実行します。例のsystemd設定はローカル状態を永続化します。バックアップのスケジュールとDB権限は変更不要です。収集は過去7日以内に更新された、設定と一致する最大4 MiBのジョブ単位ログを対象にします。実行結果の元データが識別できない場合に成功を推測しません。

`POST /api/collector/events` と `POST /api/collector/heartbeat` はTCP 9443の相互TLSリスナーで受け付けます。画面の参照APIは `GET /api/summary` と `GET /api/protection` です。ジョブ結果は保護DBと実行IDの組でSQLiteに保存し、直近50件を表示します。最終成功時刻は履歴全体から算出します。最終受信から3分を過ぎると更新停止を示します。バックアップの成功と実リストアの確認は別々に記録します。

## 運用者向けのOracle Recovery MCP

[MCP設定例](ops/mcp.example.json) は公開パッケージ `oracle.oci-recovery-mcp-server@3.1.0` を `stdio` で起動します。運用者端末の `uv` とPython 3.13以降、対象コンパートメントを参照できる各自のOCIプロファイルを使います。設定例のプロファイル名を承認済みのものに置き換え、対応クライアントに読み込ませます。ポータルとMCPは個別に動作します。

- `portal_handoff` または画面に表示されるリージョンと保護DBのOCIDを `get_protected_database` に渡して保護状態を照合します。
- `get_recovery_service_metrics` にコンパートメント、同じ保護DB、期間を指定してバックアップ容量などの推移を見ます。必要に応じて `get_protection_policy` や `diagnose_recovery_service_issue` を参照します。
- オンプレミスの個別バックアップはこのポータルの実行履歴で確認します。公開MCPの `list_backups` はOCI Database Serviceのバックアップ照会です。 [Oracle Recovery MCP](https://github.com/oracle/mcp/tree/main/src/oci-recovery-mcp-server)

## 開発と再梱包

Node.js 22.13以降で `npm ci`、`npm test` を実行します。更新後は `./ops/package-resource-manager.sh` でIaCとアプリソースを同梱したZIPを再生成します。起動時にOCI Computeが固定ロックファイルでビルドします。

## OCIでの検証

2026年12月3日（UTC）にムンバイリージョンでResource ManagerのPlan・Applyを実行し、9リソースを作成しました。Computeは公開IPなしで起動し、VM内の自己テストで画面・JavaScript・状態APIのHTTP 200と収集APIの無効状態を確認しました。最終ZIPで再Planし、リソース差分は0件でした。

ローカルでは架空の成功ジョブの参照と、重複・順序逆転・警告・失敗の判定を確認しました。Oracle MCPは `stdio` で起動し、保護DB参照、メトリクス参照、診断ガイドのツールを列挙できました。実DBの登録、VPNでの接続、OIDC・相互TLSの有効化、実バックアップの収集は次の段階で確認します。
