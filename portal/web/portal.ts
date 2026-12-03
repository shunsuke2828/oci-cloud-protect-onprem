import type {StoredRun} from "../src/events.js";

interface Summary { runs: StoredRun[]; lastSuccess: string | null; lastSeen: string | null; stale: boolean }
interface Protection { state: string; region?: string; protectedDatabaseId?: string; health?: string; fetchedAt?: string }
const labels = { running: "実行中", succeeded: "成功", warning: "警告あり", failed: "失敗", unknown: "確認できず" };
const element = (id: string) => document.getElementById(id)!;
const date = (value?: string | null) => value ? new Date(value).toLocaleString("ja-JP") : "—";
async function get<T>(url: string): Promise<T> {
  const response = await fetch(url, {signal: AbortSignal.timeout(10_000)});
  if (response.status === 401) location.assign("/");
  if (!response.ok) throw new Error(String(response.status));
  return await response.json() as T;
}
async function refresh() {
  const [backup, oci] = await Promise.allSettled([get<Summary>("/api/summary"), get<Protection>("/api/protection")]);
  element("notice").textContent = backup.status === "rejected" ? "履歴を更新できません。表示中の値は前回取得時点のものです。" : "";
  if (backup.status === "fulfilled") {
    const {runs, lastSuccess, lastSeen, stale} = backup.value;
    element("latest").textContent = runs[0] ? labels[runs[0].status] : "実行結果の受信待ち";
    element("success").textContent = date(lastSuccess);
    element("freshness").textContent = lastSeen
      ? `収集処理の最終受信 ${date(lastSeen)}${stale ? "（更新停止）" : ""}` : "収集処理からの受信なし";
    const rows = runs.map((run) => {
      const tr = document.createElement("tr");
      for (const value of [run.runId, run.kind, labels[run.status], date(run.startedAt), date(run.endedAt)]) {
        tr.insertCell().textContent = value;
      }
      return tr;
    });
    if (!rows.length) {
      const tr = document.createElement("tr");
      const td = tr.insertCell(); td.colSpan = 5; td.textContent = "履歴はまだありません";
      rows.push(tr);
    }
    element("history").replaceChildren(...rows);
  }
  if (oci.status === "fulfilled") {
    const {state, region, protectedDatabaseId, health, fetchedAt} = oci.value;
    element("health").textContent = state === "unconfigured" ? "保護DBが未設定" : state === "unavailable"
      ? "OCIから取得できません" : health ?? "確認できず";
    element("identity").textContent = [region, protectedDatabaseId && `保護DB ${protectedDatabaseId}`,
      fetchedAt && `OCI取得時刻 ${date(fetchedAt)}`].filter(Boolean).join("　");
  } else { element("health").textContent = "OCI状態を更新できません"; }
  setTimeout(refresh, 20_000);
}
void refresh();
