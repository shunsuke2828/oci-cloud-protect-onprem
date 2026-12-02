# DBA向け Cloud Protectコマンド集

既存オンプレミスOracle Database 1台を対象とする。事前照会、OCI側の疎通確認、登録前検証、実登録と初回L0の順に進める。RACでは各ノードの前提を確認し、Fleet Agentの登録はOracleの手順に従って先頭のコンピュートノードから実施する。

## 1. 初回ヒアリング用の情報を取得する

DBホストに `oracle` としてログインし、対象DBの環境変数を指定する。権限を持つDBAが、CDB構成ではCDBルートに接続して実行する。

```bash
export ORACLE_SID=YOUR_SID
export ORACLE_HOME=/path/to/oracle/home
export PATH="$ORACLE_HOME/bin:$PATH"

uname -m
"$ORACLE_HOME/bin/sqlplus" -L -S / as sysdba @preflight.sql
rpm -q sqlcl-linux
test -r "$ORACLE_HOME/lib/libra.so" && ls -l "$ORACLE_HOME/lib/libra.so"
systemctl is-active sql-scheduler
```

`preflight.sql` は読み取り専用。DBのバージョン・RU、モード、TDEウォレット状態、割当容量と推定使用容量、直近7日間のアーカイブREDO量、最近のRMANジョブを表示する。使用容量は、CDBで該当PDBが開いていて空き領域を取得できる場合の概算。REDO量は現行の制御ファイルに残る記録から見積もる。容量・可用性設計には既存バックアップの実測値を併用する。

事前条件はLinux x86-64、Oracle Database 19c RU 19.18以降またはOracle AI Database 26ai RU 23.4以降、`COMPATIBLE >= 19.0.0`。DBは `ARCHIVELOG`、該当するCDB／PDBのTDEウォレットは `OPEN`。`libra.so` の入手方法はDBのRUに応じてOracleの手順を確認する。状態が要件を満たさない場合は、対象DBの変更計画を作成してから作業する。 [Fleet Agentの前提条件](https://docs.oracle.com/en-us/iaas/recovery-service/doc/prerequisites-oracle-cloud-protect-fleet-agent.html)

## 2. SQLclとネットワークを準備する

Fleet Agentが未導入の場合は、DBホスト管理者が対応するOracle公式SQLcl Linux x86-64 RPMをインストールする。

```bash
sudo dnf install /path/to/sqlcl-linux-VERSION.rpm
sudo systemctl enable --now sql-scheduler
/opt/oracle/sqlcl/bin/sql -version
```

オンプレミスDBホストで、OCI管理者から受領したリージョンを指定する。プライベートFQDNが割り当てられたら2引数で再確認する。OCI APIにはHTTPS 443、ZRCVへはプライベート経路のTCP 2484と8005が必要。DNS転送元でOCIリスナーへのTCP／UDP 53を確認する。

```bash
./check-network.sh ap-tokyo-1
./check-network.sh ap-tokyo-1 RECOVERY_SERVICE_PRIVATE_FQDN

# DNS転送元サーバーから、UDPとTCPをそれぞれ確認
dig +time=3 +tries=1 @OCI_DNS_LISTENER_IP RECOVERY_SERVICE_PRIVATE_FQDN A
dig +tcp +time=3 +tries=1 @OCI_DNS_LISTENER_IP RECOVERY_SERVICE_PRIVATE_FQDN A
```

大文字のプレースホルダーは実値に置き換える。HTTPSの表示はTLS／HTTPの疎通を示すためのもので、OCIの署名認証は登録前検証で確認する。Recovery Service側のエンドポイント割り当て後は、DBホストの名前解決がそのプライベートアドレスを返すことも確認する。 [SQLclのインストール](https://docs.oracle.com/en-us/iaas/recovery-service/doc/download-and-install-sqlcl.html) · [Recovery Serviceサブネットと通信ポート](https://docs.oracle.com/en-us/iaas/recovery-service/doc/register-recovery-subnet.html)

## 3. 認証と対象DBの登録前検証

OCI管理者から `dba_registration` のコンパートメントOCID、Recovery ServiceサブネットOCID、保護ポリシーOCIDを受領する。署名用プロファイルと秘密鍵は顧客承認済みの場所に保管し、DBホストの `oracle` が読み取れるようにする。秘密鍵、DBパスワード、VPN事前共有キーはヒアリングシートやIaCに記入しない。

`oracle` でSQLclを起動する。既存の `SYSBACKUP` 接続を利用する場合は、同等の承認済み接続を用意する。新規作成時は対象DBの `DB_UNIQUE_NAME` を指定し、Fleet Agentが表示する名前付き接続を控える。

```bash
/opt/oracle/sqlcl/bin/sql /nolog
```

```text
rcv configure authentication -method api_key -oci_config <OCI_CONFIG_PATH>
rcv show recovery_service_subnet -id <RECOVERY_SERVICE_SUBNET_OCID>
rcv add sysbackup_user -db_unique_name <DB_UNIQUE_NAME>
exit
```

```bash
/opt/oracle/sqlcl/bin/sql -name AGENT_REPORTED_SYSBACKUP_CONNECTION
```

```text
rcv add database -compartment_id <COMPARTMENT_OCID> -recovery_service_subnets <RECOVERY_SERVICE_SUBNET_OCID> -protection_policy_id <PROTECTION_POLICY_OCID> -validate
```

登録可能と表示されたら、現行RMAN設定・バックアップジョブへの影響を確認し、計画した時間枠で登録する。再試行前に `rcv show database` とOCI側で対象の登録状態を確認する。 [Fleet AgentのAPI認証](https://docs.oracle.com/en-us/iaas/recovery-service/doc/configure-oci-authentication-database-access-recovery-service.html) · [個別DBの登録](https://docs.oracle.com/en-us/iaas/recovery-service/doc/add-premises-database-recovery-service-using-cloud-protect.html)

## 4. 本登録・初回L0・確認

対象DBの `SYSBACKUP` セッションで順に実行する。

```text
rcv add database -compartment_id <COMPARTMENT_OCID> -recovery_service_subnets <RECOVERY_SERVICE_SUBNET_OCID> -protection_policy_id <PROTECTION_POLICY_OCID>
rcv show database
rcv show schedule
rcv backup database -level 0
```

L0のタスクIDが表示された場合は `rcv show task -task_id <TASK_ID>` で追跡する。投入成功とバックアップ完了を区別し、RMANのジョブも照合する。

```text
rcv show task -task_id <TASK_ID>
rcv show database
rcv show restore_range
```

```sql
select start_time, end_time, input_type, status, output_device_type,
       round(output_bytes/power(1024,3),2) output_gib
from v$rman_backup_job_details
where start_time >= sysdate-1
order by start_time desc;
```

記録する項目は保護DBの状態、L0の開始・終了時刻と最終結果、SBTへの出力、復旧可能範囲。復旧範囲が未表示の場合は結果欄にその時点の状態を記録する。実リストアは、復旧先を隔離して顧客と合意した手順で実施する。 [Fleet Agentのコマンド一覧](https://docs.oracle.com/en-us/iaas/recovery-service/doc/list-oracle-cloud-protect-fleet-agent-commands-sqlcl.html) · [L0バックアップの実行例](https://docs.oracle.com/en/engineered-systems/oracle-database-appliance/19.33/daten/backup-recover-restore.html) · [復旧可能範囲とRMAN復旧手順](https://docs.oracle.com/en-us/iaas/recovery-service/doc/restore-premises-database-using-backups-recovery-service.html)
