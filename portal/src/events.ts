import { DatabaseSync } from "node:sqlite";

export const statuses = ["running", "succeeded", "warning", "failed", "unknown"] as const;
export type Status = typeof statuses[number];
export interface BackupEvent {
  runId: string;
  kind: "L0" | "L1" | "ARCHIVELOG" | "UNKNOWN";
  status: Status;
  startedAt: string;
  endedAt: string | null;
}
export interface StoredRun extends BackupEvent { receivedAt: string }

const idPattern = /^[a-zA-Z0-9_.-]{1,100}$/;
export function parseEvent(value: unknown): BackupEvent | undefined {
  if (!value || typeof value !== "object") return;
  const {runId, kind, status, startedAt, endedAt} = value as BackupEvent;
  if (!idPattern.test(typeof runId === "string" ? runId : "")) return;
  if (!["L0", "L1", "ARCHIVELOG", "UNKNOWN"].includes(kind) || !statuses.includes(status)) return;
  const iso = (s: unknown): s is string =>
    typeof s === "string" && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,3})?Z$/.test(s) && Number.isFinite(Date.parse(s));
  if (!iso(startedAt) || (endedAt !== null && (!iso(endedAt) || Date.parse(endedAt) < Date.parse(startedAt)))) return;
  if ((status === "running" && endedAt !== null) || (["succeeded", "warning", "failed"].includes(status) && endedAt === null)) return;
  return {runId, kind, status, startedAt: new Date(startedAt).toISOString(),
    endedAt: endedAt === null ? null : new Date(endedAt).toISOString()};
}

export function createStore(path: string) {
  const db = new DatabaseSync(path);
  db.exec(`PRAGMA journal_mode = WAL;
    CREATE TABLE IF NOT EXISTS backup_runs (
      dbId TEXT NOT NULL, runId TEXT NOT NULL, kind TEXT NOT NULL,
      status TEXT NOT NULL, startedAt TEXT NOT NULL, endedAt TEXT,
      receivedAt TEXT NOT NULL, PRIMARY KEY (dbId, runId)
    );
    CREATE TABLE IF NOT EXISTS collectors (dbId TEXT PRIMARY KEY, seenAt TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS redo_observations (dbId TEXT PRIMARY KEY, observedAt TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS runs_time ON backup_runs(dbId, startedAt DESC);
    CREATE INDEX IF NOT EXISTS runs_success ON backup_runs(dbId, status, endedAt DESC);`);
  const beat = db.prepare("INSERT INTO collectors VALUES (?, ?) ON CONFLICT(dbId) DO UPDATE SET seenAt=excluded.seenAt");
  const observeRedo = db.prepare(`INSERT INTO redo_observations VALUES (?, ?)
    ON CONFLICT(dbId) DO UPDATE SET observedAt=excluded.observedAt`);
  const lastRedo = db.prepare("SELECT observedAt FROM redo_observations WHERE dbId=?");
  const save = db.prepare(`INSERT INTO backup_runs VALUES (?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(dbId, runId) DO UPDATE SET kind=excluded.kind, status=excluded.status,
      startedAt=excluded.startedAt, endedAt=excluded.endedAt, receivedAt=excluded.receivedAt
    WHERE backup_runs.status IN ('unknown', 'running')
      AND (excluded.status != 'running' OR backup_runs.status='running')
      AND (backup_runs.kind != excluded.kind OR backup_runs.status != excluded.status
        OR backup_runs.startedAt != excluded.startedAt OR backup_runs.endedAt IS NOT excluded.endedAt)`);
  return {
    heartbeat: (id: string) => { beat.run(id, new Date().toISOString()); },
    observeRedo: (id: string) => { observeRedo.run(id, new Date().toISOString()); },
    lastRedo: (id: string) => (lastRedo.get(id)?.observedAt as string | undefined) ?? null,
    save(id: string, run: BackupEvent) {
      save.run(id, run.runId, run.kind, run.status, run.startedAt, run.endedAt, new Date().toISOString());
    },
    summary(id: string) {
      const runs = db.prepare("SELECT runId,kind,status,startedAt,endedAt,receivedAt FROM backup_runs WHERE dbId=? ORDER BY startedAt DESC,runId DESC LIMIT 50")
        .all(id) as unknown as StoredRun[];
      const lastSuccess = db.prepare("SELECT max(endedAt) AS time FROM backup_runs WHERE dbId=? AND status='succeeded'")
        .get(id)?.time as string | null;
      const lastSeen = db.prepare("SELECT seenAt FROM collectors WHERE dbId=?").get(id)?.seenAt as string | undefined;
      return {runs, lastSuccess, lastSeen: lastSeen ?? null, stale: !lastSeen || Date.now() - Date.parse(lastSeen) > 180_000};
    },
    close: () => db.close()
  };
}
