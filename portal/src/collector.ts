import {createHash} from "node:crypto";
import {globSync, lstatSync, readFileSync, renameSync, writeFileSync} from "node:fs";
import {request} from "node:https";
import {isAbsolute} from "node:path";
import {fileURLToPath} from "node:url";
import {parseEvent, type BackupEvent, type Status} from "./events.js";

interface Rule { pattern: string; status: Status }
export interface LogProfile {
  logGlob: string;
  startPattern: string;
  outcomes: Rule[];
  utcOffset: string;
}
interface CollectorConfig extends LogProfile {
  endpoint: string;
  caFile: string;
  certificateFile: string;
  keyFile: string;
  stateFile: string;
}
interface Queue {
  confirmed: Record<string, number>;
  pending: Record<string, BackupEvent>;
}
const lookback = 7 * 86400_000;
const maxLog = 4 * 1024 * 1024;

export function parseLog(text: string, profile: LogProfile): BackupEvent | undefined {
  const start = new RegExp(profile.startPattern, "m").exec(text);
  const fields = start?.groups;
  if (!fields?.runId || !fields.startedAt || !start) return;
  const validOffset = /^([+-](?:0\d|1[0-4]):[0-5]\d|Z)$/.test(profile.utcOffset);
  if (!validOffset) throw new Error("Invalid UTC offset");
  const utc = (value: string | undefined) => {
    if (!value || !/^\d{4}-\d\d-\d\d[ T]\d\d:\d\d:\d\d$/.test(value)) return;
    const t = Date.parse(value.replace(" ", "T") + profile.utcOffset);
    return Number.isFinite(t) ? new Date(t).toISOString() : undefined;
  };
  const evidence = text.slice(start.index + start[0].length);
  const matches = profile.outcomes.flatMap(({pattern, status}) => {
    const result = [...evidence.matchAll(new RegExp(pattern, "gm"))];
    return result.map((match) => ({index: match.index, status, endedAt: utc(match.groups?.endedAt)}));
  }).sort((a, b) => b.index - a.index);
  const last = matches[0];
  const kind = (["L0", "L1", "ARCHIVELOG"] as string[]).includes(fields.kind) ? fields.kind : "UNKNOWN";
  const status = last?.status === "running" || last?.endedAt ? last.status : "unknown";
  return parseEvent({runId: fields.runId, kind, status, startedAt: utc(fields.startedAt),
    endedAt: status === "running" ? null : last?.endedAt ?? null});
}

const fromFile = (file: string) => readFileSync(file, "utf8");

async function collect(configFile: string) {
  const config = JSON.parse(fromFile(configFile)) as CollectorConfig;
  const api = new URL(config.endpoint);
  if (api.protocol !== "https:" || api.pathname !== "/" || api.username || api.password || api.search || api.hash ||
      !isAbsolute(config.logGlob) || !isAbsolute(config.stateFile)) throw new Error("Invalid collector configuration");
  const client = {ca: fromFile(config.caFile), cert: fromFile(config.certificateFile), key: fromFile(config.keyFile)};
  const send = (path: string, value?: BackupEvent) => new Promise<void>((resolve, reject) => {
    const payload = value ? JSON.stringify(value) : "";
    const req = request(new URL(path, api), {...client, method: "POST",
      signal: AbortSignal.timeout(10_000), headers: {"Content-Type": "application/json", "Content-Length": Buffer.byteLength(payload)}
    }, (res) => {
      res.resume();
      if (res.statusCode === 204) resolve();
      else reject(new Error("Receiver rejected telemetry"));
    });
    req.on("error", reject);
    req.end(payload);
  });
  let queue: Queue;
  try { queue = JSON.parse(fromFile(config.stateFile)) as Queue; }
  catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    queue = {confirmed: {}, pending: {}};
  }
  const save = () => {
    writeFileSync(config.stateFile + ".tmp", JSON.stringify(queue), {mode: 0o600});
    renameSync(config.stateFile + ".tmp", config.stateFile);
  };
  const cutoff = Date.now() - lookback;
  for (const [digest, when] of Object.entries(queue.confirmed)) if (when < cutoff) delete queue.confirmed[digest];
  const logs = globSync(config.logGlob);
  if (!logs.length) throw new Error("No matching Fleet Agent logs");
  let hadReadError = false;
  for (const path of logs) {
    const info = lstatSync(path);
    if (!info.isFile() || info.mtimeMs < cutoff) continue;
    if (info.size > maxLog) { hadReadError = true; continue; }
    const event = parseLog(fromFile(path), config);
    // Unrecognized logs are never reported as successful backups.
    if (!event) { hadReadError = true; continue; }
    const digest = createHash("sha256").update(JSON.stringify(event)).digest("hex");
    if (!queue.confirmed[digest]) queue.pending[digest] = event;
  }
  save();
  for (const [digest, event] of Object.entries(queue.pending)) {
    await send("/api/collector/events", event);
    delete queue.pending[digest];
    queue.confirmed[digest] = Date.now();
    save();
  }
  if (hadReadError) throw new Error("Some Fleet Agent logs could not be interpreted");
  await send("/api/collector/heartbeat");
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const configFile = process.argv[2];
  if (!configFile) { console.error("Usage: collector.js <config.json>"); process.exitCode = 2; }
  else collect(configFile).catch((error: Error) => {
    console.error(`Cloud Protect telemetry collection failed (${error.name}). Check the local logs and configuration.`);
    process.exitCode = 1;
  });
}
