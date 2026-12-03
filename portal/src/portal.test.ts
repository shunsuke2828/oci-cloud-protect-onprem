import assert from "node:assert/strict";
import {test} from "node:test";
import {createStore, parseEvent} from "./events.js";
import {parseLog, type LogProfile} from "./collector.js";

const start = "2026-12-03T00:00:00.000Z", end = "2026-12-03T00:40:00.000Z";
const run = {runId: "test-1", kind: "L0", status: "succeeded", startedAt: start, endedAt: end} as const;

test("plain completion requires a valid finish time", () => {
  assert.equal(parseEvent({...run, endedAt: null}), undefined);
  assert.equal(parseEvent({...run, endedAt: "not-a-date"}), undefined);
  assert.deepEqual(parseEvent(run), run);
});

test("retries are idempotent and late running cannot overwrite completion", () => {
  const store = createStore(":memory:");
  try {
    store.save("db", {...run, status: "unknown", endedAt: null});
    store.save("db", run);
    store.save("db", {...run, status: "running", endedAt: null});
    store.save("db", run);
    store.save("other-db", {...run, runId: "other"});
    assert.equal(store.summary("db").runs.length, 1);
    assert.equal(store.summary("db").runs[0].status, "succeeded");
    assert.equal(store.summary("db").lastSuccess, end);
    assert.equal(store.summary("db").stale, true);
    store.heartbeat("db");
    assert.equal(store.summary("db").stale, false);
  } finally { store.close(); }
});

test("a later failure remains visible without replacing the prior success", () => {
  const store = createStore(":memory:");
  try {
    store.save("db", run);
    store.save("db", {...run, runId: "test-2", status: "failed", startedAt: end, endedAt: end});
    assert.equal(store.summary("db").runs[0].status, "failed");
    assert.equal(store.summary("db").lastSuccess, end);
  } finally { store.close(); }
});

const profile: LogProfile = {
  logGlob: "/example/*.log",
  utcOffset: "+09:00",
  startPattern: "^(?<startedAt>[0-9 :\\-]{19}) CloudProtect (?<runId>[a-z0-9-]+) (?<kind>L[01])$",
  outcomes: [
    {pattern: "^CloudProtect RUNNING$", status: "running"},
    {pattern: "^(?<endedAt>[0-9 :\\-]{19}) CloudProtect SUCCESS$", status: "succeeded"},
    {pattern: "^(?<endedAt>[0-9 :\\-]{19}) CloudProtect WARNING$", status: "warning"},
    {pattern: "^(?<endedAt>[0-9 :\\-]{19}) CloudProtect FAILED$", status: "failed"}
  ]
};

test("configured Cloud Protect evidence is required for success", () => {
  const log = "2026-12-03 09:00:00 CloudProtect test-1 L0\n";
  assert.deepEqual(parseLog(log + "2026-12-03 09:40:00 CloudProtect SUCCESS", profile), run);
  assert.equal(parseLog(log + "2026-12-03 09:40:00 CloudProtect FAILED", profile)?.status, "failed");
  assert.equal(parseLog(log + "2026-12-03 09:40:00 CloudProtect WARNING", profile)?.status, "warning");
  assert.equal(parseLog(log + "RMAN job submitted", profile)?.status, "unknown");
  assert.equal(parseLog(log + "CloudProtect RUNNING", profile)?.status, "running");
  assert.equal(parseLog("Other vendor SBT backup completed", profile), undefined);
});
