import express, {type Request, type Response, type NextFunction} from "express";
import {createServer} from "node:https";
import {createHash, randomBytes, timingSafeEqual} from "node:crypto";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import type {TLSSocket} from "node:tls";
import {fileURLToPath} from "node:url";
import * as oidc from "openid-client";
import {createStore, parseEvent} from "./events.js";

const env = process.env;
const id = env.PROTECTED_DATABASE_ID || "";
const compartment = env.OCI_COMPARTMENT_ID || "";
const region = env.OCI_REGION || "";
const refreshIntervalSeconds = 60;
const redoConfirmationTtlMs = 150_000;
const config = env.PORTAL_CONFIG ? JSON.parse(readFileSync(env.PORTAL_CONFIG, "utf8")) as
  { origin: string; issuer: string; clientId: string; clientSecret: string; allowedSubjects: string[];
    tlsCert: string; tlsKey: string; collectorCA?: string; collectorFingerprint?: string } : undefined;
const store = createStore(env.PORTAL_DB_PATH || "portal.sqlite");
const web = express();
const ingest = express();
for (const app of [web, ingest]) {
  app.disable("x-powered-by");
  app.use((_req, res, next) => {
    res.set({"Cache-Control": "no-store", "X-Content-Type-Options": "nosniff",
      "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"});
    next();
  });
}
const protection = async () => {
  if (!id) return {state: "unconfigured", region, protectedDatabaseId: null};
  let fetchedAt: string | null = null;
  try {
    const {InstancePrincipalsAuthenticationDetailsProviderBuilder, Region} = await import("oci-common");
    const {DatabaseRecoveryClient} = await import("oci-recovery");
    const provider = await new InstancePrincipalsAuthenticationDetailsProviderBuilder().build();
    const client = new DatabaseRecoveryClient({authenticationDetailsProvider: provider});
    try {
      client.region = Region.fromRegionId(region);
      const {protectedDatabase: database} = await client.getProtectedDatabase({protectedDatabaseId: id});
      if (database.compartmentId !== compartment) throw new Error("Outside configured compartment");
      fetchedAt = new Date().toISOString();
      return {state: "available", region, protectedDatabaseId: id, health: database.health ?? null,
        lifecycle: database.lifecycleState ?? null, realTimeProtection: database.isRedoLogsShipped ?? null,
        realTimeRedoEnabled: database.metrics?.isRedoLogsEnabled ?? null, fetchedAt};
    } finally { client.close(); }
  } catch {
    return {state: "unavailable", region, protectedDatabaseId: id, fetchedAt};
  }
};
let latest: {at: number; value: ReturnType<typeof protection>} | undefined;
const getProtection = () => {
  if (!latest || Date.now() - latest.at >= refreshIntervalSeconds * 1000) latest = {at: Date.now(), value: protection()};
  return latest.value;
};
const root = fileURLToPath(new URL("../../", import.meta.url));
const cookieValue = (req: Request, key: string) => req.headers.cookie?.split(";")
  .map((x) => x.trim()).find((x) => x.startsWith(key + "="))?.slice(key.length + 1);
const nonce = () => randomBytes(32).toString("base64url");

if (config) {
  const origin = new URL(config.origin);
  const issuer = new URL(config.issuer);
  if (origin.protocol !== "https:" || origin.origin !== config.origin || issuer.protocol !== "https:" ||
      !config.clientId || !config.clientSecret || !config.allowedSubjects?.length) throw new Error("Invalid portal configuration.");
  const callback = config.origin + "/auth/callback";
  const client = await oidc.discovery(issuer, config.clientId, config.clientSecret);
  const pending = new Map<string, {state: string; verifier: string; nonce: string; expires: number}>();
  const sessions = new Map<string, number>();
  const cookie = {httpOnly: true, secure: true, sameSite: "lax" as const, path: "/"};
  const clean = setInterval(() => {
    for (const [key, value] of pending) if (value.expires < Date.now()) pending.delete(key);
    for (const [key, value] of sessions) if (value < Date.now()) sessions.delete(key);
  }, 60_000);
  clean.unref();
  web.get("/login", async (_req, res) => {
    if (pending.size >= 256) { res.sendStatus(429); return; }
    const key = nonce();
    const request = {state: nonce(), verifier: oidc.randomPKCECodeVerifier(), nonce: nonce(), expires: Date.now() + 300_000};
    const challenge = await oidc.calculatePKCECodeChallenge(request.verifier);
    pending.set(key, request);
    res.cookie("__Host-portal-oauth", key, {...cookie, maxAge: 300_000});
    res.redirect(oidc.buildAuthorizationUrl(client, {redirect_uri: callback, scope: "openid",
      code_challenge: challenge, code_challenge_method: "S256", state: request.state, nonce: request.nonce}).href);
  });
  web.get("/auth/callback", async (req, res) => {
    const key = cookieValue(req, "__Host-portal-oauth") ?? "";
    const request = pending.get(key);
    pending.delete(key);
    res.clearCookie("__Host-portal-oauth", cookie);
    if (!request || request.expires < Date.now()) { res.sendStatus(401); return; }
    try {
      const current = new URL(callback);
      current.search = new URL(req.originalUrl, config.origin).search;
      const tokens = await oidc.authorizationCodeGrant(client, current, {
        pkceCodeVerifier: request.verifier, expectedState: request.state, expectedNonce: request.nonce
      });
      const subject = tokens.claims()?.sub;
      if (!subject || !config.allowedSubjects.includes(subject)) { res.sendStatus(403); return; }
      if (sessions.size >= 256) { res.sendStatus(429); return; }
      const session = nonce();
      sessions.set(session, Date.now() + 28_800_000);
      res.cookie("__Host-portal-session", session, {...cookie, maxAge: 28_800_000}).redirect("/");
    } catch { res.sendStatus(401); }
  });
  web.use((req, res, next) => {
    const key = cookieValue(req, "__Host-portal-session") ?? "";
    if ((sessions.get(key) ?? 0) > Date.now()) { next(); return; }
    if (req.path.startsWith("/api/")) { res.sendStatus(401); return; }
    if (req.path === "/") { res.redirect("/login"); return; }
    res.sendStatus(401);
  });
}
web.get("/healthz", (_req, res) => { res.json({status: "ok", mode: config ? "private" : "bootstrap", collectorEnabled: Boolean(id && config?.collectorCA)}); });
web.get("/api/summary", (_req, res) => { res.json(store.summary(id)); });
web.get("/api/protection", async (_req, res) => {
  const protection = await getProtection();
  const lastRedoAt = store.lastRedo(id);
  res.json({...protection, lastRedoAt, refreshIntervalSeconds,
    redoAcknowledged: lastRedoAt !== null && Date.now() - Date.parse(lastRedoAt) < redoConfirmationTtlMs});
});
web.get("/", (_req, res) => { res.sendFile(resolve(root, "web/index.html")); });
web.get("/portal.css", (_req, res) => { res.sendFile(resolve(root, "web/portal.css")); });
web.get("/portal.js", (_req, res) => { res.sendFile(resolve(root, "dist/web/portal.js")); });
const fontRoot = resolve(root, "node_modules/@fontsource-variable/noto-sans-jp");
web.get("/fonts/noto-sans-jp/index.css", (_req, res) => { res.sendFile(resolve(fontRoot, "index.css")); });
web.use("/fonts/noto-sans-jp/files", express.static(resolve(fontRoot, "files"), {index: false, redirect: false}));

ingest.use((req: Request, res: Response, next: NextFunction) => {
  const socket = req.socket as TLSSocket;
  const peer = socket.getPeerCertificate?.();
  if (!socket.authorized || !peer?.raw || !config?.collectorFingerprint || !id) { res.sendStatus(403); return; }
  const actual = createHash("sha256").update(peer.raw).digest();
  const expected = Buffer.from(config.collectorFingerprint.replaceAll(":", ""), "hex");
  if (expected.length !== actual.length || !timingSafeEqual(actual, expected)) { res.sendStatus(403); return; }
  next();
});
ingest.use(express.json({limit: "16kb"}));
ingest.post("/api/collector/heartbeat", (_req, res) => { store.heartbeat(id); res.sendStatus(204); });
ingest.post("/api/collector/redo", (_req, res) => {
  store.observeRedo(id);
  res.sendStatus(204);
});
ingest.post("/api/collector/events", (req, res) => {
  const event = parseEvent(req.body);
  if (!event) { res.sendStatus(400); return; }
  store.save(id, event);
  res.sendStatus(204);
});
for (const app of [web, ingest]) {
  app.use((error: {status?: number}, _req: Request, res: Response, _next: NextFunction) => {
    const code = [400, 413, 415].includes(error.status ?? 0) ? error.status! : 500;
    if (code === 500) console.error("Portal request failed");
    res.sendStatus(code);
  });
}
if (!config) web.listen(8080, "127.0.0.1");
if (config) {
  const tls = {key: readFileSync(config.tlsKey), cert: readFileSync(config.tlsCert), minVersion: "TLSv1.2" as const};
  createServer(tls, web).listen(443, "0.0.0.0");
  if (id && config.collectorCA && config.collectorFingerprint) {
    createServer({...tls, ca: readFileSync(config.collectorCA), requestCert: true, rejectUnauthorized: true}, ingest).listen(9443, "0.0.0.0");
  }
}
