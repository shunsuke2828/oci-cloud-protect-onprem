import type {StoredRun} from "../src/events.js";

interface Summary { runs: StoredRun[]; lastSuccess: string | null; lastSeen: string | null; stale: boolean }
interface Protection {
  state: string;
  region?: string;
  protectedDatabaseId?: string;
  health?: string | null;
  fetchedAt?: string | null;
  realTimeProtection?: boolean | null;
  realTimeRedoEnabled?: boolean | null;
  redoAcknowledged?: boolean;
  lastRedoAt?: string | null;
  refreshIntervalSeconds?: number;
}
const labels = { running: "実行中", succeeded: "成功", warning: "警告あり", failed: "失敗", unknown: "確認できず" };
const tones = { running: "neutral", succeeded: "good", warning: "warn", failed: "bad", unknown: "neutral" };
const element = (id: string) => document.getElementById(id)!;
const dateFormatter = new Intl.DateTimeFormat("ja-JP", {
  timeZone: "Asia/Tokyo", dateStyle: "medium", timeStyle: "medium"
});
const date = (value?: string | null) => value ? dateFormatter.format(new Date(value)) : "—";
const regionNames: Record<string, string> = { "ap-mumbai-1": "ムンバイ", "ap-tokyo-1": "東京" };
let refreshIntervalSeconds = 60;
function renderRedo(protection?: Protection) {
  const observed = protection?.state === "available";
  const shipping = observed && protection.realTimeProtection === true &&
    (protection.realTimeRedoEnabled === true || protection.redoAcknowledged === true);
  const badge = element("redo-status");
  badge.textContent = shipping ? "転送中" : !observed ? "状態不明" :
    protection.realTimeProtection === false && protection.realTimeRedoEnabled === false ? "停止中" : "転送未確認";
  badge.dataset.tone = shipping ? "good" : "neutral";
  element("topology").dataset.motion = shipping ? "live" : "paused";
}
async function get<T>(url: string): Promise<T> {
  const response = await fetch(url, {cache: "no-store", signal: AbortSignal.timeout(10_000)});
  if (!response.ok) throw new Error(String(response.status));
  return await response.json() as T;
}
let renderedHistory = "";
async function refreshBackups() {
  try {
    const {runs, lastSuccess, lastSeen, stale} = await get<Summary>("/api/summary");
    element("notice").textContent = "";
    element("latest").textContent = runs[0] ? labels[runs[0].status] : "実行結果の受信待ち";
    element("latest").dataset.tone = runs[0] ? tones[runs[0].status] : "neutral";
    element("success").textContent = date(lastSuccess);
    element("freshness").textContent = lastSeen
      ? `収集処理の最終受信 ${date(lastSeen)}${stale ? "（更新停止）" : ""}` : "収集処理からの受信なし";
    const history = JSON.stringify(runs);
    if (history === renderedHistory) return;
    const rows = runs.map((run) => {
      const tr = document.createElement("tr");
      tr.insertCell().textContent = run.runId;
      tr.insertCell().textContent = run.kind;
      const status = tr.insertCell();
      status.textContent = labels[run.status];
      status.dataset.tone = tones[run.status];
      tr.insertCell().textContent = date(run.startedAt);
      tr.insertCell().textContent = date(run.endedAt);
      return tr;
    });
    if (!rows.length) {
      const tr = document.createElement("tr");
      const td = tr.insertCell(); td.colSpan = 5; td.textContent = "履歴はまだありません";
      rows.push(tr);
    }
    element("history").replaceChildren(...rows);
    renderedHistory = history;
  } catch (error) {
    element("notice").textContent = error instanceof Error && error.message === "401"
      ? "セッションの有効期限が切れました。再ログインしてください。"
      : "履歴を更新できません。表示中の値は前回取得時点のものです。";
  }
}
async function refreshProtection() {
  const startedAt = performance.now();
  try {
    const protection = await get<Protection>("/api/protection");
    const {state, region, protectedDatabaseId, health, fetchedAt, lastRedoAt} = protection;
    refreshIntervalSeconds = protection.refreshIntervalSeconds ?? refreshIntervalSeconds;
    element("check-interval").textContent = `備考　状態確認は${refreshIntervalSeconds}秒ごと`;
    const redoTime = date(lastRedoAt);
    if (element("last-redo").textContent !== redoTime) element("last-redo").textContent = redoTime;
    element("health").textContent = state === "unconfigured" ? "保護DBが未設定" : state === "unavailable"
      ? "OCIから取得できません" : health ?? "確認できず";
    element("health").dataset.tone = health === "PROTECTED" ? "good" :
      health === "WARNING" ? "warn" : health === "ALERT" ? "bad" : "neutral";
    if (region) {
      element("region").textContent = region;
      element("destination").textContent = regionNames[region] ?? region;
    }
    element("identity").textContent = [region, protectedDatabaseId && `保護DB ${protectedDatabaseId}`,
      fetchedAt && `OCI取得時刻 ${date(fetchedAt)}`].filter(Boolean).join("　");
    renderRedo(protection);
  } catch {
    element("health").textContent = "OCI状態を更新できません";
    element("health").dataset.tone = "neutral";
    if (element("last-redo").textContent === "読み込み中") element("last-redo").textContent = "—";
    renderRedo();
  } finally {
    setTimeout(refreshProtection, Math.max(0, refreshIntervalSeconds * 1000 - (performance.now() - startedAt)));
  }
}
void refreshProtection();
void refreshBackups();
setInterval(refreshBackups, 60_000);
