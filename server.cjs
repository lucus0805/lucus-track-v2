
const express = require("express");
const { Pool } = require("pg");

const app = express();
const PORT = process.env.PORT || 3000;

app.use(express.json({ limit: "1mb" }));

// PostgreSQL is the permanent store. Maps below are an in-memory cache only.
if (!process.env.DATABASE_URL) {
  throw new Error("DATABASE_URL is missing. Add it in Render Environment.");
}

const pool = new Pool({
  connectionString: process.env.DATABASE_URL,
  ssl: { rejectUnauthorized: false },
  max: 5,
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 10000
});

const accounts = new Map();
const trades = [];

const HISTORY_MS = 6 * 60 * 60 * 1000;
const ONLINE_THRESHOLD_MS = 60000;

const TRACKED = {
  FINS: ["sea king's fin", "sea kings fin"],
  TAILS: ["hydra's tail", "hydras tail"],
  WRAITHS: ["sea's wraith", "seas wraith"],
  EREBUS: ["erebus fruit"]
};

function num(v) {
  return Math.max(0, Number(v) || 0);
}

function cleanObject(obj) {
  if (!obj || typeof obj !== "object" || Array.isArray(obj)) {
    return {};
  }

  const out = {};

  for (const [key, value] of Object.entries(obj)) {
    out[String(key)] = num(value);
  }

  return out;
}

function normalize(value) {
  return String(value)
    .toLowerCase()
    .replace(/[^a-z0-9]/g, "");
}

// Record signed inventory changes. Positive = gained, negative = spent/transferred out.
// Summing these across all tracked accounts prevents a transfer between accounts
// from being permanently counted as newly farmed stock.
function addPositiveDiff(target, oldObj, newObj) {
  const keys = new Set([
    ...Object.keys(oldObj || {}),
    ...Object.keys(newObj || {})
  ]);

  for (const key of keys) {
    const before = num(oldObj?.[key]);
    const after = num(newObj?.[key]);
    const diff = after - before;

    if (diff !== 0) {
      target[key] = diff;
    }
  }
}

async function initializeDatabase() {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS tracker_accounts (
      device TEXT NOT NULL,
      user_id TEXT NOT NULL,
      account_data JSONB NOT NULL,
      updated_at BIGINT NOT NULL,
      PRIMARY KEY (device, user_id)
    )
  `);

  await pool.query(`
    CREATE TABLE IF NOT EXISTS tracker_trades (
      id BIGSERIAL PRIMARY KEY,
      trade_data JSONB NOT NULL,
      created_at BIGINT NOT NULL
    )
  `);

  const accountResult = await pool.query(
    "SELECT account_data FROM tracker_accounts"
  );

  for (const row of accountResult.rows) {
    const account = row.account_data;

    if (account && account.device != null && account.user_id != null) {
      accounts.set(
        String(account.device) + ":" + String(account.user_id),
        account
      );
    }
  }

  const tradeResult = await pool.query(
    "SELECT trade_data FROM tracker_trades ORDER BY created_at DESC, id DESC LIMIT 30"
  );

  trades.push(...tradeResult.rows.map(row => row.trade_data));

  console.log(
    `[DATABASE] Loaded ${accounts.size} accounts and ${trades.length} trades`
  );
}

async function saveAccount(account) {
  await pool.query(
    `INSERT INTO tracker_accounts (device, user_id, account_data, updated_at)
     VALUES ($1, $2, $3::jsonb, $4)
     ON CONFLICT (device, user_id)
     DO UPDATE SET account_data = EXCLUDED.account_data,
                   updated_at = EXCLUDED.updated_at`,
    [
      account.device,
      account.user_id,
      JSON.stringify(account),
      account.last_seen
    ]
  );
}

let lastPruneAt = 0;
const PRUNE_INTERVAL_MS = 60 * 1000;

function prune(force = false) {
  const now = Date.now();

  if (!force && now - lastPruneAt < PRUNE_INTERVAL_MS) return;

  lastPruneAt = now;

  // Offline accounts are retained. Only old history entries are trimmed.
  for (const account of accounts.values()) {
    account.history = (account.history || []).filter(
      entry => now - Number(entry.time || 0) <= HISTORY_MS
    );
  }

  while (trades.length > 30) trades.pop();

  for (let i = trades.length - 1; i >= 0; i--) {
    if (now - Number(trades[i].time || 0) > HISTORY_MS) {
      trades.splice(i, 1);
    }
  }
}

function allInventory(account) {
  return {
    ...account.materials,
    ...account.fruits
  };
}

function trackedAmount(accountList, type) {
  const aliases = TRACKED[type].map(normalize);
  let total = 0;

  for (const account of accountList) {
    const inventory = allInventory(account);

    for (const [name, amount] of Object.entries(inventory)) {
      const normalized = normalize(name);

      if (
        aliases.some(alias =>
          normalized.includes(alias) || alias.includes(normalized)
        )
      ) {
        total += num(amount);
      }
    }
  }

  return total;
}

// Aggregate all four materials in a single history pass.
function dashboardSummary(accountList, now) {
  const types = Object.keys(TRACKED);
  const aliases = types.map(type => TRACKED[type].map(normalize));
  const matches = new Map();
  function matching(name) {
    if (!matches.has(name)) {
      const n = normalize(name);
      matches.set(name, aliases.map((list, i) => list.some(a => n.includes(a) || a.includes(n)) ? i : -1).filter(i => i >= 0));
    }
    return matches.get(name);
  }
  const start = now - HISTORY_MS;
  const since = now - 3600000;
  const size = HISTORY_MS / 36;
  const totals = types.map(() => 0);
  const gains = types.map(() => 0);
  const buckets = types.map(() => Array(36).fill(0));
  const receiver = TRADE_DEFAULTS.receiver.toLowerCase();
  for (const account of accountList) {
    for (const [name, amount] of Object.entries(allInventory(account))) {
      for (const i of matching(name)) totals[i] += num(amount);
    }
    for (const entry of account.history || []) {
      if (entry.deltaVersion !== 2) continue;
      const t = Number(entry.time) || 0;
      if (t < start) continue;
      const index = Math.min(35, Math.floor((t - start) / size));
      for (const [name, amount] of Object.entries({ ...(entry.materials || {}), ...(entry.fruits || {}) })) {
        const value = Number(amount) || 0;
        if (!value) continue;
        for (const i of matching(name)) {
          if (t >= since) gains[i] += value;
          if (t <= now) buckets[i][index] += value;
        }
      }
    }
  }
  const labels = Array.from({length: 36}, (_, i) => new Date(start + (i + 1) * size).toLocaleTimeString("ko-KR", {hour: "2-digit", minute: "2-digit"}));
  return Object.fromEntries(types.map((type, i) => {
    let running = 0;
    return [type, {total: totals[i], hourly: Math.max(0, Math.round(gains[i])), chart: buckets[i].map((amount, j) => ({label: labels[j], value: Math.max(0, Math.round(running += amount))}))}];
  }));
}

// 계정의 온라인 상태 및 오프라인 경과 시간 계산
function accountStatus(account, now = Date.now()) {
  const lastSeen = Number(account.last_seen || 0);
  const elapsed = Math.max(0, now - lastSeen);
  const online = elapsed < ONLINE_THRESHOLD_MS;

  return {
    online,
    offline_seconds: online ? 0 : Math.floor(elapsed / 1000)
  };
}

// 서버 상태 확인
app.get("/healthz", (req, res) => {
  res.json({
    status: "ok",
    service: "Lucus Track V2"
  });
});

// 계정 데이터 수신
app.post("/api/track2/report", async (req, res) => {
  try {
    const data = req.body;

    if (!data || !data.user_id || !data.player) {
      return res.status(400).json({
        success: false,
        error: "Invalid account data"
      });
    }

    const userId = String(data.user_id);
    const device = String(data.device || "unknown");
    const key = device + ":" + userId;
    const now = Date.now();

    const materials = cleanObject(data.materials);
    const fruits = cleanObject(data.fruits);

    const previous = accounts.get(key);

    const historyEntry = {
      time: now,
      deltaVersion: 2,
      gem: 0,
      beli: 0,
      materials: {},
      fruits: {}
    };

    let history = previous
      ? (previous.history || []).slice()
      : [];

    if (previous) {
      historyEntry.gem = Math.max(
        0,
        num(data.gem) - previous.gem
      );

      historyEntry.beli = Math.max(
        0,
        num(data.beli) - previous.beli
      );

      addPositiveDiff(
        historyEntry.materials,
        previous.materials,
        materials
      );

      addPositiveDiff(
        historyEntry.fruits,
        previous.fruits,
        fruits
      );

      const hasChange =
        historyEntry.gem !== 0 ||
        historyEntry.beli !== 0 ||
        Object.keys(historyEntry.materials).length > 0 ||
        Object.keys(historyEntry.fruits).length > 0;

      // Empty polling snapshots do not need to be stored in PostgreSQL.
      if (hasChange) history.push(historyEntry);
    }

    accounts.set(key, {
      device,
      player: String(data.player),
      user_id: userId,
      sea: num(data.sea),
      place_id: num(data.place_id),
      job: String(data.job || ""),
      level: num(data.level),
      gem: num(data.gem),
      beli: num(data.beli),
      materials,
      fruits,
      history,
      last_seen: now
    });

    prune();

    await saveAccount(accounts.get(key));

    console.log("[TRACK V2] Received:", data.player, userId);

    res.json({
      success: true,
      message: "Account updated"
    });

  } catch (error) {
    console.error("[TRACK V2] Error:", error);

    res.status(500).json({
      success: false,
      error: "Internal server error"
    });
  }
});

// 거래 기록 수신용 API
app.post("/api/track2/trade", async (req, res) => {
  const data = req.body || {};

  if (!data.from || !data.to || !data.items) {
    return res.status(400).json({
      success: false,
      error: "Invalid trade data"
    });
  }

  trades.unshift({
    from: String(data.from),
    to: String(data.to),
    items: String(data.items),
    time: Date.now()
  });

  while (trades.length > 30) {
    trades.pop();
  }

  try {
    await pool.query(
      "INSERT INTO tracker_trades (trade_data, created_at) VALUES ($1::jsonb, $2)",
      [JSON.stringify(trades[0]), trades[0].time]
    );

    await pool.query(`
      DELETE FROM tracker_trades
      WHERE id NOT IN (
        SELECT id FROM tracker_trades ORDER BY created_at DESC, id DESC LIMIT 30
      )
    `);

  } catch (error) {
    console.error("[DATABASE] Trade save failed:", error);

    return res.status(500).json({
      success: false,
      error: "Trade save failed"
    });
  }

  res.json({ success: true });
});

// 계정 목록
app.get("/api/track2/accounts", (req, res) => {
  prune();

  const now = Date.now();

  const result = Array.from(accounts.values()).map(account => ({
    ...account,
    history: undefined,
    ...accountStatus(account, now)
  }));

  res.json({
    success: true,
    total: result.length,
    accounts: result
  });
});

// 대시보드 데이터
let dashboardCache = null;
const DASHBOARD_CACHE_MS = 3000;
app.get("/api/track2/dashboard", (req, res) => {
  const started = process.hrtime.bigint();
  const timing = (kind) => res.set("Server-Timing", kind + ";dur=" + (Number(process.hrtime.bigint() - started) / 1e6).toFixed(2));
  res.set(
    "Cache-Control",
    "no-store, no-cache, must-revalidate, proxy-revalidate"
  );

  if (dashboardCache && Date.now() - dashboardCache.time < DASHBOARD_CACHE_MS) {
    timing("cache");
    return res.type("application/json").send(dashboardCache.body);
  }

  prune();

  const accountList = Array.from(accounts.values());
  const now = Date.now();

  const summary = dashboardSummary(accountList, now);

  const payload = {
    success: true,
    total: accountList.length,
    online: accountList.filter(
      account => accountStatus(account, now).online
    ).length,
    updated: now,
    summary,

    accounts: accountList.map(account => ({
      ...account,
      history: undefined,
      ...accountStatus(account, now)
    })),

    trades: trades.slice(0, 30)
  };
  dashboardCache = { time: now, body: JSON.stringify(payload) };
  timing("dashboard");
  res.type("application/json").send(dashboardCache.body);
});

// 계정 삭제
app.post("/api/track2/accounts/delete", async (req, res) => {
  const keys = Array.isArray(req.body?.keys)
    ? req.body.keys
    : [];

  let deleted = 0;

  for (const key of keys) {
    if (accounts.delete(String(key))) {
      dashboardCache = null;
      deleted++;
    }
  }

  try {
    for (const key of keys) {
      const value = String(key);
      const splitAt = value.lastIndexOf(":");

      if (splitAt < 0) continue;

      const device = value.slice(0, splitAt);
      const userId = value.slice(splitAt + 1);

      await pool.query(
        "DELETE FROM tracker_accounts WHERE device = $1 AND user_id = $2",
        [device, userId]
      );
    }

  } catch (error) {
    console.error("[DATABASE] Account delete failed:", error);

    return res.status(500).json({
      success: false,
      error: "Account delete failed"
    });
  }

  res.json({
    success: true,
    deleted
  });
});

// --- Original KL trade API compatibility layer (Lucus) ---
// Accept both https://host/api/... and the original https://host/kl/api/... form.
app.use((req, res, next) => {
  if (req.url === "/kl") {
    req.url = "/";
  } else if (req.url.startsWith("/kl/")) {
    req.url = req.url.slice(3);
  }

  next();
});

app.use(express.text({
  type: "text/plain",
  limit: "32kb"
}));

const TRADE_DEFAULTS = {
receiver: process.env.TRADE_RECEIVER || "kamishi029",
  trade_all: process.env.TRADE_ALL !== "false",
  items: [],
  max_slots: Math.min(
    8,
    Math.max(1, Number(process.env.TRADE_MAX_SLOTS) || 8)
  ),
  trade_cooldown_sec: Math.max(
    0,
    Number(process.env.TRADE_COOLDOWN_SEC) || 12
  ),
  put_delay_sec: Math.max(
    0.05,
    Number(process.env.TRADE_PUT_DELAY_SEC) || 0.12
  ),
  invite_interval: Math.max(
    1,
    Number(process.env.TRADE_INVITE_INTERVAL) || 15
  ),
  farm_url: process.env.TRADE_FARM_URL || "",
  job_id: process.env.TRADE_JOB_ID || "lucus-hub",
  notify_receiver_done:
    process.env.TRADE_NOTIFY_RECEIVER_DONE === "true",
  notify_sender_done:
    process.env.TRADE_NOTIFY_SENDER_DONE !== "false",
  done_delay: Math.max(
    0,
    Number(process.env.TRADE_DONE_DELAY) || 0
  )
};

async function ensureTradeTables() {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS trade_farm_heartbeats (
      player TEXT PRIMARY KEY,
      role TEXT NOT NULL,
      receiver TEXT NOT NULL DEFAULT '',
      job_id TEXT NOT NULL DEFAULT '',
      place_id BIGINT NOT NULL DEFAULT 0,
      job TEXT NOT NULL DEFAULT '',
      items JSONB NOT NULL DEFAULT '{}'::jsonb,
      trade_partner TEXT NOT NULL DEFAULT '',
      last_seen BIGINT NOT NULL
    )
  `);

  await pool.query(`
    CREATE TABLE IF NOT EXISTS trade_farm_events (
      id BIGSERIAL PRIMARY KEY,
      event_data JSONB NOT NULL,
      created_at BIGINT NOT NULL
    )
  `);

  await pool.query(`
    CREATE TABLE IF NOT EXISTS trade_harvest_pings (
      player TEXT PRIMARY KEY,
      kinds INTEGER NOT NULL DEFAULT 0,
      total INTEGER NOT NULL DEFAULT 0,
      fins INTEGER NOT NULL DEFAULT 0,
      last_seen BIGINT NOT NULL,
      completed_at BIGINT NOT NULL DEFAULT 0
    )
  `);
}

// A sender asks for the active receiver and the shared trade settings.
app.get("/api/trade-farm/config", (req, res) => {
  res.json({
    ok: true,
    ...TRADE_DEFAULTS
  });
});

// The receiver heartbeat is the source of truth for the hub server instance.
app.get("/api/trade-farm/hub", async (req, res) => {
  try {
    const receiver = TRADE_DEFAULTS.receiver.toLowerCase();

    const result = await pool.query(
      `SELECT job_id, place_id, job, last_seen
       FROM trade_farm_heartbeats
       WHERE lower(player) = $1 AND role = 'receiver'
       ORDER BY last_seen DESC LIMIT 1`,
      [receiver]
    );

    const row = result.rows[0];

    if (!row || Date.now() - Number(row.last_seen) > 90000) {
      return res.json({
        ok: false,
        job: "",
        place_id: 0
      });
    }

    res.json({
      ok: true,
      job: row.job || row.job_id,
      place_id: Number(row.place_id) || 0
    });

  } catch (error) {
    console.error("[TRADE API] hub:", error);

    res.status(500).json({
      ok: false,
      error: "hub lookup failed"
    });
  }
});

app.post("/api/trade-farm/heartbeat", async (req, res) => {
  try {
    const d = req.body || {};

    if (!d.player || !d.job_id) {
      return res.status(400).json({
        ok: false,
        error: "player and job_id required"
      });
    }

    const playerName = String(d.player);

    const role =
      String(d.role || "sender").toLowerCase() === "receiver"
        ? "receiver"
        : "sender";

    const items =
      d.items &&
      typeof d.items === "object" &&
      !Array.isArray(d.items)
        ? d.items
        : {};

    await pool.query(
      `INSERT INTO trade_farm_heartbeats
        (player, role, receiver, job_id, place_id, job, items, trade_partner, last_seen)
       VALUES ($1,$2,$3,$4,$5,$6,$7::jsonb,$8,$9)
       ON CONFLICT (player) DO UPDATE SET
         role=EXCLUDED.role, receiver=EXCLUDED.receiver, job_id=EXCLUDED.job_id,
         place_id=EXCLUDED.place_id, job=EXCLUDED.job, items=EXCLUDED.items,
         trade_partner=EXCLUDED.trade_partner, last_seen=EXCLUDED.last_seen`,
      [
        playerName,
        role,
        String(d.receiver || ""),
        String(d.job_id),
        Number(d.place_id) || 0,
        String(d.job || ""),
        JSON.stringify(items),
        String(d.trade_partner || ""),
        Date.now()
      ]
    );

    res.json({ ok: true });

  } catch (error) {
    console.error("[TRADE API] heartbeat:", error);

    res.status(500).json({
      ok: false,
      error: "heartbeat save failed"
    });
  }
});

app.post("/api/trade-farm/event", async (req, res) => {
  try {
    const d = req.body || {};
    const now = Date.now();

    await pool.query(
      "INSERT INTO trade_farm_events (event_data, created_at) VALUES ($1::jsonb, $2)",
      [JSON.stringify(d), now]
    );

    if (
      d.event === "trade_success" ||
      d.event === "trade_received"
    ) {
      const from = String(d.player || d.partner || "unknown");
      const to = String(d.receiver || TRADE_DEFAULTS.receiver);

      const itemData =
        d.items && typeof d.items === "object"
          ? d.items
          : {};

      const itemText =
        Object.entries(itemData)
          .map(([name, qty]) => `${name} x${qty}`)
          .join(", ") ||
        String(d.reason || d.event);

      const trade = {
        from,
        to,
        items: itemText,
        time: now
      };

      trades.unshift(trade);

      while (trades.length > 30) {
        trades.pop();
      }

      await pool.query(
        "INSERT INTO tracker_trades (trade_data, created_at) VALUES ($1::jsonb, $2)",
        [JSON.stringify(trade), now]
      );

      await pool.query(`
        DELETE FROM tracker_trades
        WHERE id NOT IN (
          SELECT id FROM tracker_trades
          ORDER BY created_at DESC, id DESC LIMIT 30
        )
      `);
    }

    res.json({ ok: true });

  } catch (error) {
    console.error("[TRADE API] event:", error);

    res.status(500).json({
      ok: false,
      error: "event save failed"
    });
  }
});

// Stock endpoint used by the original script to enforce the receiver fruit cap.
app.get("/api/stock/counts", (req, res) => {
  const expected = process.env.STOCK_API_KEY;
  const supplied = req.get("X-API-Key") || "";

  if (!expected || supplied !== expected) {
    return res.status(401).json({
      connected: false,
      error: "invalid API key"
    });
  }

  const receiver = TRADE_DEFAULTS.receiver.toLowerCase();
  const now = Date.now();

  const account = Array.from(accounts.values()).find(a =>
    String(a.player || "").toLowerCase() === receiver &&
    now - Number(a.last_seen || 0) < ONLINE_THRESHOLD_MS
  );

  if (!account) {
    return res.json({
      connected: false,
      items: {}
    });
  }

  res.json({
    connected: true,
    items: account.fruits || {}
  });
});

// Small local coordination module: vending is deliberately disabled; farm lock is a no-op.
app.get("/shop/kl_trade_coord.lua", (req, res) => {
  res.type("text/plain").send(`local coord = {}
function coord.acquire(kind, ttl) return true end
function coord.release(kind) return true end
function coord.vendingBusy() return false end
getgenv().KpTradeCoord = coord
return coord`);
});

// The script discovers the harvest coordination base from this text file.
app.get("/shop/kl2s_url.txt", (req, res) => {
  const forwardedProto = String(
    req.get("x-forwarded-proto") || "https"
  ).split(",")[0];

  const host = req.get("host");

  res.type("text/plain").send(`${forwardedProto}://${host}`);
});

app.post("/harvest/ping", async (req, res) => {
  try {
    const raw = String(req.body || "");
    const [playerName, kinds, total, fins] = raw.split("|");

    if (!playerName) {
      return res.status(400).send("bad request");
    }

    await pool.query(
      `INSERT INTO trade_harvest_pings (player,kinds,total,fins,last_seen,completed_at)
       VALUES ($1,$2,$3,$4,$5,0)
       ON CONFLICT (player) DO UPDATE SET kinds=EXCLUDED.kinds,total=EXCLUDED.total,
       fins=EXCLUDED.fins,last_seen=EXCLUDED.last_seen,completed_at=0`,
      [
        playerName,
        Number(kinds) || 0,
        Number(total) || 0,
        Number(fins) || 0,
        Date.now()
      ]
    );

    res.type("text/plain").send("ok");

  } catch (error) {
    console.error("[HARVEST] ping:", error);
    res.status(500).send("error");
  }
});

app.get("/harvest", async (req, res) => {
  try {
    const now = Date.now();

    const result = await pool.query(
      `SELECT player, last_seen FROM trade_harvest_pings
       WHERE last_seen > $1 AND fins > 0 AND completed_at = 0
       ORDER BY last_seen ASC, fins DESC, player ASC LIMIT 1`,
      [now - 90000]
    );

    const leader = result.rows[0];

    res.type("text/plain").send(
      leader
        ? `${leader.player}|${Number(leader.last_seen) + 90000}`
        : "|0"
    );

  } catch (error) {
    console.error("[HARVEST] get:", error);

    res.status(500).type("text/plain").send("|0");
  }
});

app.post("/harvest/done", async (req, res) => {
  try {
    const playerName = String(req.body || "").trim();

    if (playerName) {
      await pool.query(
        "UPDATE trade_harvest_pings SET completed_at=$2 WHERE player=$1",
        [playerName, Date.now()]
      );
    }

    res.type("text/plain").send("ok");

  } catch (error) {
    console.error("[HARVEST] done:", error);
    res.status(500).send("error");
  }
});

// 대시보드
app.get("/", (req, res) => {
  res.send(`<!DOCTYPE html>
<html lang="ko">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>KL Farm Tracker V2</title>

<style>
* {
  box-sizing: border-box;
}

html {
  -webkit-text-size-adjust: 100%;
}

body {
  margin: 0;
  background: #09090b;
  color: #e4e4e7;
  font-family: "Malgun Gothic", "Apple SD Gothic Neo",
    "Noto Sans KR", Arial, sans-serif;
  font-size: 14px;
  line-height: 1.5;
  -webkit-font-smoothing: antialiased;
  text-rendering: optimizeLegibility;
}
main {
  width: 100%;
  max-width: 1500px;
  margin: auto;
  padding: 24px 28px 40px;
}

header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 18px;
  border-bottom: 1px solid #333338;
  padding-bottom: 17px;
}

h1 {
  font-size: 22px;
  margin: 0 0 7px;
  font-weight: 700;
}

.status {
  font-size: 13px;
  color: #91a0b5;
}

.dot {
  color: #39d99a;
}

input {
  background: #111113;
  border: 1px solid #333338;
  color: #fff;
  padding: 10px 12px;
  border-radius: 7px;
  outline: none;
  font-family: inherit;
}

#search {
  width: 260px;
  font-size: 13px;
}

#search:focus {
  border-color: #4d83b8;
}

.summary {
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  gap: 12px;
  margin: 16px 0;
}

.stat {
  position: relative;
  background: linear-gradient(145deg, #242428, #1c1c20);
  border: 1px solid #333338;
  border-radius: 10px;
  padding: 16px;
  padding-right: 80px;
  border-left: 3px solid var(--c);
}

.stat-icon {
  position: absolute;
  right: 14px;
  bottom: 14px;
  width: 52px;
  height: 52px;
  object-fit: cover;
  border-radius: 12px;
  border: 1px solid rgba(255,255,255,0.15);
  box-shadow: 0 2px 8px rgba(0,0,0,0.4);
}

.stat small {
  font-size: 11px;
  letter-spacing: 1px;
  color: #91a0b5;
  font-weight: bold;
}

.stat strong {
  display: block;
  font-size: 25px;
  margin: 6px 0 2px;
}

.stat span {
  font-size: 12px;
  color: #75849b;
}

.panel {
  background: #1c1c20;
  border: 1px solid #333338;
  border-radius: 11px;
  padding: 18px;
  margin-bottom: 16px;
}

.panel h2 {
  font-size: 16px;
  margin: 0 0 5px;
}

.desc {
  font-size: 12px;
  color: #8291a7;
  margin-bottom: 12px;
}

.charts {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}

.chart {
  height: 192px;
  min-width: 0;
  background: #111113;
  border: 1px solid #333338;
  border-radius: 12px;
  padding: 12px 14px 8px;
}

.chart-head {
  display: flex;
  justify-content: space-between;
  align-items: center;
  font-size: 11px;
  letter-spacing: .7px;
  font-weight: 700;
  color: #8999b0;
}

.chart-head b {
  color: #35d99a;
  font-size: 14px;
  letter-spacing: 0;
}

canvas {
  width: 100%;
  height: 150px;
  display: block;
}

.trade-list {
  max-height: 320px;
  overflow-y: auto;
  padding-right: 3px;
}

.trade {
  display: grid;
  grid-template-columns: 100px 1fr 140px;
  gap: 12px;
  align-items: center;
  background: #111113;
  border: 1px solid #333338;
  border-radius: 7px;
  padding: 14px;
  margin-bottom: 6px;
  min-height: 65px;
  font-size: 12px;
}

.trade .time {
  color: #91a9ca;
}

.trade .items {
  color: #67baff;
}

.trade .to {
  text-align: right;
  color: #d6e3f8;
  font-weight: bold;
}

.toolbar {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}

.pill {
  border: 1px solid #38516e;
  border-radius: 20px;
  padding: 7px 12px;
  font-size: 11px;
  color: #c5d5ea;
}

button {
  background: #27272a;
  border: 1px solid #3f3f46;
  color: #e4e4e7;
  padding: 9px 12px;
  border-radius: 6px;
  cursor: pointer;
  font-size: 12px;
  font-family: inherit;
}

button:hover {
  background: #3f3f46;
}
.account-tabs, .status-tabs {
  display: flex;
  gap: 7px;
  flex-wrap: wrap;
  margin-top: 12px;
}

.tab-button {
  padding: 7px 12px;
  border-radius: 18px;
  background: #111113;
  border: 1px solid #333338;
  color: #a1a1aa;
}

.tab-button.active {
  color: #ffffff;
  background: #3f3f46;
  border-color: #52525b;
}

.tab-button b {
  color: #e4e4e7;
  margin-left: 4px;
}

.account-list {
  margin-top: 12px;
  border-top: 1px solid #333338;
}

.account {
  display: grid;
  grid-template-columns: minmax(210px, 2fr) 105px repeat(4, minmax(70px, 1fr)) 42px;
  gap: 12px;
  align-items: center;
  min-height: 63px;
  padding: 10px 5px;
  border-bottom: 1px solid #333338;
}
.account-name {
  min-width: 0;
}

.account-name strong {
  display: block;
  font-size: 13px;
  overflow: hidden;
  text-overflow: ellipsis;
}

.account-name small {
  display: block;
  color: #8493a9;
  font-size: 11px;
  margin-top: 3px;
}

.account-status {
  justify-self: start;
  border-radius: 20px;
  padding: 3px 9px;
  font-size: 10px;
  font-weight: 700;
  white-space: nowrap;
}

.account-status.online {
  color: #39d99a;
  background: rgba(57,217,154,.12);
}

.account-status.offline {
  color: #ff8585;
  background: rgba(255,119,119,.12);
}

.account-item small {
  display: block;
  color: #718199;
  font-size: 9px;
  letter-spacing: .5px;
}

.account-item b {
  display: block;
  font-size: 13px;
  margin-top: 2px;
}

.account-actions {
  display: flex;
  justify-content: flex-end;
  gap: 4px;
  align-items: center;
}

.account-actions button {
  padding: 4px 6px;
  border: 0;
  background: transparent;
  color: #61758e;
}

.account input[type=checkbox] {
  width: 15px;
  height: 15px;
  accent-color: #39d99a;
}

.account-details {
  grid-column: 1 / -1;
  margin-top: 6px;
  border-top: 1px solid #333338;
  padding: 12px 4px 4px;
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 14px;
}

.account-details h4 {
  font-size: 12px;
  margin: 0 0 8px;
  color: #9db0c9;
}

.inventory {
  max-height: 220px;
  overflow: auto;
}

.inv-row {
  display: flex;
  justify-content: space-between;
  border-bottom: 1px solid #333338;
  padding: 7px 3px;
  font-size: 12px;
}

.empty {
  text-align: center;
  color: #7d8ca2;
  padding: 26px;
  font-size: 13px;
}

@media (max-width: 800px) {
  main {
    padding: 18px;
  }

  .summary {
    grid-template-columns: 1fr 1fr;
  }
}

@media (max-width: 650px) {
  main {
    padding: 12px;
  }

  header {
    align-items: stretch;
    flex-direction: column;
  }

  #search {
    width: 100%;
  }

  .charts {
    grid-template-columns: 1fr;
  }

  .account {
    grid-template-columns: minmax(130px, 1.5fr) 85px repeat(2, minmax(55px, 1fr)) 38px;
  }

  .account-item:nth-of-type(n+4) {
    display: none;
  }

  .trade {
    grid-template-columns: 75px 1fr;
  }

  .trade .to {
    grid-column: 2;
    text-align: left;
  }

  .account-details {
    grid-template-columns: 1fr;
  }
}
/* Lucus Sidebar */
.sidebar {
  position: fixed;
  top: 0;
  left: 0;
  bottom: 0;
  width: 210px;
  background: #111113;
  border-right: 1px solid #333338;
  padding: 22px 14px;
  z-index: 100;
  overflow-y: auto;
}

.sidebar-logo {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 8px 4px 24px;
}

.sidebar-logo-img {
  width: 44px;
  height: 44px;
  border-radius: 11px;
  object-fit: cover;
  object-position: center 18%;
  flex-shrink: 0;
}

.sidebar-logo-text {
  min-width: 0;
}

.sidebar-logo-title {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 15px;
  font-weight: 800;
  color: #ffffff;
  white-space: nowrap;
}

.sidebar-logo-subtitle {
  font-size: 10px;
  font-weight: 600;
  color: #75849b;
  letter-spacing: 1.5px;
  margin-top: 4px;
}

.sidebar-logo-dot {
  width: 6px;
  height: 6px;
  background: #30d99a;
  border-radius: 50%;
  flex-shrink: 0;
}

.sidebar-menu {
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.sidebar-menu button {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  padding: 12px 14px;
  border: 1px solid transparent;
  border-radius: 9px;
  background: transparent;
  color: #91a0b5;
  text-align: left;
  font-size: 14px;
  font-weight: 600;
  cursor: pointer;
  transition: 0.2s;
}

.sidebar-menu button svg {
  width: 18px;
  height: 18px;
  flex-shrink: 0;
}

.sidebar-menu button:hover {
  background: #27272a;
  color: #ffffff;
}

.sidebar-menu button.active {
  background: #ffffff;
  border-color: #ffffff;
  color: #111722;
}

body {
  padding-left: 210px;
}

@media (max-width: 700px) {
  .sidebar {
    position: relative;
    width: 100%;
  }

  body {
    padding-left: 0;
  }
}
</style>
</head>

<body>

<aside class="sidebar">
  <div class="sidebar-logo">
  <img class="sidebar-logo-img" src="https://raw.githubusercontent.com/lucus0805/lucus-track-v2/main/치나츠.png" alt="Lucus Logo">
  <div class="sidebar-logo-text">
    <div class="sidebar-logo-title">
      Lucus Tracker
      <span class="sidebar-logo-dot"></span>
    </div>
    <div class="sidebar-logo-subtitle">KING LEGACY</div>
  </div>
</div>

  <nav class="sidebar-menu">
  <button class="active" data-page="dashboard">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
      <rect x="3" y="3" width="7" height="7" rx="1"/>
      <rect x="14" y="3" width="7" height="7" rx="1"/>
      <rect x="3" y="14" width="7" height="7" rx="1"/>
      <rect x="14" y="14" width="7" height="7" rx="1"/>
    </svg>
    <span>대시보드</span>
  </button>

  <button data-page="farming">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
      <path d="M3 3v18h18"/>
      <path d="m7 14 4-4 4 4 6-7"/>
    </svg>
    <span>채굴량</span>
  </button>

  <button data-page="accounts">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
      <path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/>
      <circle cx="9" cy="7" r="4"/>
      <path d="M22 21v-2a4 4 0 0 0-3-3.87"/>
      <path d="M16 3.13a4 4 0 0 1 0 7.75"/>
    </svg>
    <span>계정</span>
  </button>

  <button data-page="trades">
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
      <path d="m16 3 4 4-4 4"/>
      <path d="M20 7H4"/>
      <path d="m8 21-4-4 4-4"/>
      <path d="M4 17h16"/>
    </svg>
    <span>거래 내역</span>
  </button>
</nav>
</aside>

<main>

<header>
  <div>
    <h1><span style="font-size:32px; font-weight:800;">Lucus</span> Farm Tracker</h1>
    <div class="status">
      <span class="dot">●</span>
      <span id="connection">연결 중</span>
      　온라인 <b id="online">0</b>/<b id="total">0</b>
      　갱신 <span id="updated">-</span>
    </div>
  </div>

  <input id="search" placeholder="계정 / 아이템 검색">
</header>

<section class="summary" id="page-summary">
  <div class="stat" style="--c:#2563eb">
    <small>FINS</small>
    <strong id="FINS">0</strong>
    <span>Sea King's Fin</span>
    <img class="stat-icon" src="https://raw.githubusercontent.com/lucus0805/lucus-track-v2/main/바다왕의 지느러미 아이콘.png">
  </div>

  <div class="stat" style="--c:#ef4444">
    <small>TAILS</small>
    <strong id="TAILS">0</strong>
    <span>Hydra's Tail</span>
    <img class="stat-icon" src="https://raw.githubusercontent.com/lucus0805/lucus-track-v2/main/히드라의 꼬리 아이콘.png">
  </div>

  <div class="stat" style="--c:#30d99a">
    <small>WRAITHS</small>
    <strong id="WRAITHS">0</strong>
    <span>Sea's Wraith</span>
    <img class="stat-icon" src="https://raw.githubusercontent.com/lucus0805/lucus-track-v2/main/바다의 망령 게임 아이콘.png">
  </div>

  <div class="stat" style="--c:#db2777">
    <small>EREBUS</small>
    <strong id="EREBUS">0</strong>
    <span>Erebus Fruit</span>
    <img class="stat-icon" src="https://raw.githubusercontent.com/lucus0805/lucus-track-v2/main/에레보스 보랏빛 아이콘.png">
  </div>
</section>

<section class="panel" id="page-farming">
  <h2>시간당 채굴량</h2>
  <div class="desc">
    최근 6시간 누적 획득량 · 회수 계정 제외 · 최근 1시간 획득량 표시
  </div>
  <div class="charts" id="charts"></div>
</section>

<section class="panel" id="page-trades">
  <h2>최근 거래</h2>
  <div class="desc">
    성공한 거래 · 최신 30건
  </div>
  <div class="trade-list" id="trades">
    <div class="empty">거래 데이터 대기 중...</div>
  </div>
</section>

<section class="panel" id="page-accounts">
  <div class="toolbar">
    <div>
      <h2>계정</h2>
      <div class="desc">행을 누르면 전체 인벤토리 · 디바이스별 계정 표시 · 오프라인 계정도 계속 보관</div>
    </div>
    <div>
      <button id="selectAll">보이는 계정 전체 선택</button>
      <button id="deleteSelected">선택 삭제</button>
    </div>
  </div>

  <div class="status-tabs" id="statusTabs">
    <button class="tab-button active" data-status="all">전체 <b id="allCount">0</b></button>
    <button class="tab-button" data-status="online">온라인 <b id="onlineCount">0</b></button>
    <button class="tab-button" data-status="offline">오프라인 <b id="offlineCount">0</b></button>
  </div>

  <div class="account-tabs" id="deviceTabs"></div>

  <div class="account-list" id="accountList">
    <div class="empty">계정 수집 중...</div>
  </div>
</section>

</main>

<script>
const types = ["FINS", "TAILS", "WRAITHS", "EREBUS"];

const chartColors = {
  FINS: "#2563eb",
  TAILS: "#ef4444",
  WRAITHS: "#30d99a",
  EREBUS: "#db2777"
};

let latest = [];
let selected = new Set();
let expanded = new Set();
let activeStatus = "all";
let activeDevice = "all";
let lastDashboard = null;

const safe = value => String(value ?? "").replace(/[&<>"']/g, c => ({
  "&": "&amp;",
  "<": "&lt;",
  ">": "&gt;",
  '"': "&quot;",
  "'": "&#39;"
})[c]);

// 오프라인 지속 시간을 사람이 읽기 쉬운 형태로 변환
function formatOfflineDuration(lastSeen) {
  const elapsed = Math.max(
    0,
    Date.now() - Number(lastSeen || 0)
  );

  const seconds = Math.floor(elapsed / 1000);
  const minutes = Math.floor(seconds / 60);
  const hours = Math.floor(minutes / 60);
  const days = Math.floor(hours / 24);

  if (days > 0) {
    return days + "일 " + (hours % 24) + "시간째 오프라인";
  }

  if (hours > 0) {
    return hours + "시간 " + (minutes % 60) + "분째 오프라인";
  }

  if (minutes > 0) {
    return minutes + "분째 오프라인";
  }

  return seconds + "초째 오프라인";
}

function drawChart(canvas, points, color) {
  const rect = canvas.getBoundingClientRect();
  const dpr = Math.max(1, window.devicePixelRatio || 1);

  const w = Math.max(300, Math.floor(rect.width * dpr));
  const h = Math.max(170, Math.floor(rect.height * dpr));

  canvas.width = w;
  canvas.height = h;

  const ctx = canvas.getContext("2d");

  ctx.clearRect(0, 0, w, h);

  const left = 34 * dpr;
  const right = 10 * dpr;
  const top = 12 * dpr;
  const bottom = 26 * dpr;

  const plotW = w - left - right;
  const plotH = h - top - bottom;

  const max = Math.max(
    1,
    ...points.map(p => Number(p.value) || 0)
  );

  const niceMax =
    Math.ceil(max / (max <= 5 ? 1 : max <= 20 ? 5 : 10)) *
    (max <= 5 ? 1 : max <= 20 ? 5 : 10);

  ctx.font = (9 * dpr) + "px Arial";
  ctx.textAlign = "right";
  ctx.textBaseline = "middle";
  ctx.fillStyle = "#718199";

  for (let i = 0; i <= 3; i++) {
    const y = top + plotH * i / 3;

    ctx.strokeStyle = "#202b3b";
    ctx.lineWidth = 1 * dpr;

    ctx.beginPath();
    ctx.moveTo(left, y);
    ctx.lineTo(w - right, y);
    ctx.stroke();

    ctx.fillText(
      String(Math.round(niceMax * (3 - i) / 3 * 10) / 10),
      left - 7 * dpr,
      y
    );
  }

  if (!points.length) return;

  const coords = points.map((p, i) => ({
    x: left + (
      points.length === 1
        ? plotW
        : plotW * i / (points.length - 1)
    ),
    y: top + plotH - (
      (Number(p.value) || 0) / niceMax
    ) * plotH
  }));

  const gradient = ctx.createLinearGradient(
    0,
    top,
    0,
    top + plotH
  );

  gradient.addColorStop(0, color + "55");
  gradient.addColorStop(1, color + "00");

  ctx.beginPath();

  coords.forEach((p, i) => {
    if (i) ctx.lineTo(p.x, p.y);
    else ctx.moveTo(p.x, p.y);
  });

  ctx.lineTo(
    coords[coords.length - 1].x,
    top + plotH
  );

  ctx.lineTo(coords[0].x, top + plotH);
  ctx.closePath();

  ctx.fillStyle = gradient;
  ctx.fill();

  ctx.beginPath();

  coords.forEach((p, i) => {
    if (i) ctx.lineTo(p.x, p.y);
    else ctx.moveTo(p.x, p.y);
  });

  ctx.strokeStyle = color;
  ctx.lineWidth = 2 * dpr;
  ctx.lineJoin = "round";
  ctx.lineCap = "round";
  ctx.stroke();

  const last = coords[coords.length - 1];

  ctx.beginPath();
  ctx.arc(last.x, last.y, 4 * dpr, 0, Math.PI * 2);
  ctx.fillStyle = color;
  ctx.fill();

  ctx.beginPath();
  ctx.arc(last.x, last.y, 7 * dpr, 0, Math.PI * 2);
  ctx.strokeStyle = color + "66";
  ctx.lineWidth = 2 * dpr;
  ctx.stroke();

  ctx.textAlign = "left";
  ctx.textBaseline = "alphabetic";
  ctx.fillStyle = "#718199";

  const firstLabel = points[0].label || "";
  const midLabel =
    points[Math.floor(points.length / 2)].label || "";
  const lastLabel =
    points[points.length - 1].label || "";

  ctx.fillText(firstLabel, left, h - 5 * dpr);

  ctx.textAlign = "center";
  ctx.fillText(
    midLabel,
    left + plotW / 2,
    h - 5 * dpr
  );

  ctx.textAlign = "right";
  ctx.fillText(
    lastLabel,
    left + plotW,
    h - 5 * dpr
  );
}

function inventoryHtml(obj) {
  const entries = Object.entries(obj || {});

  if (!entries.length) {
    return '<div class="empty">아이템 없음</div>';
  }

  return entries.map(([name, amount]) =>
    '<div class="inv-row">' +
      '<span>' + safe(name) + '</span>' +
      '<b>' + safe(amount) + '</b>' +
    '</div>'
  ).join("");
}

function accountCard(account) {
  const key = account.device + ":" + account.user_id;
  const open = expanded.has(key);

  const normalizeItem = value =>
    String(value).toLowerCase().replace(/[^a-z0-9]/g, "");

  const totalFor = aliases => {
    const wanted = aliases.map(normalizeItem);

    const inventory = {
      ...(account.materials || {}),
      ...(account.fruits || {})
    };

    return Object.entries(inventory).reduce(
      (sum, [name, amount]) => {
        const normalized = normalizeItem(name);

        return sum + (
          wanted.some(alias =>
            normalized.includes(alias) ||
            alias.includes(normalized)
          )
            ? Number(amount || 0)
            : 0
        );
      },
      0
    );
  };

  const fins = totalFor([
    "Sea King's Fin",
    "Sea Kings Fin"
  ]);

  const tails = totalFor([
    "Hydra's Tail",
    "Hydras Tail"
  ]);

  const wraiths = totalFor([
    "Sea's Wraith",
    "Seas Wraith"
  ]);

  const erebus = totalFor([
    "Erebus Fruit"
  ]);

  const devices = [
    ...new Set(
      latest.map(a => String(a.device || "unknown"))
    )
  ].sort((a, b) => a.localeCompare(b));

  const deviceIndex = devices.indexOf(
    String(account.device || "unknown")
  );

  const deviceName =
    deviceIndex >= 0
      ? "farm" + (deviceIndex + 1)
      : "farm1";

  const meta =
    safe(deviceName) +
    " · " +
    safe(account.sea) +
    "세계 · Lv " +
    safe(Number(account.level || 0).toLocaleString());

  // 온라인/오프라인 상태 표시
  const statusText = account.online
    ? "ONLINE"
    : formatOfflineDuration(account.last_seen);

  const statusTitle = account.online
    ? "마지막 보고가 35초 이내입니다."
    : "마지막 보고 이후 경과 시간입니다.";

  return '<div class="account">' +

    '<div class="account-name" data-expand="' +
      safe(key) +
      '" style="cursor:pointer">' +
      '<strong>' + safe(account.player) + '</strong>' +
      '<small>' + meta + '</small>' +
    '</div>' +

    '<span class="account-status ' +
      (account.online ? 'online' : 'offline') +
      '" title="' + statusTitle + '">' +
      safe(statusText) +
    '</span>' +

    '<div class="account-item">' +
      '<small>FINS</small>' +
      '<b>' + fins + '</b>' +
    '</div>' +

    '<div class="account-item">' +
      '<small>TAILS</small>' +
      '<b>' + tails + '</b>' +
    '</div>' +

    '<div class="account-item">' +
      '<small>WRAITHS</small>' +
      '<b>' + wraiths + '</b>' +
    '</div>' +

    '<div class="account-item">' +
      '<small>EREBUS</small>' +
      '<b>' + erebus + '</b>' +
    '</div>' +

    '<div class="account-actions">' +
      '<input type="checkbox" data-key="' +
        safe(key) +
        '" ' +
        (selected.has(key) ? 'checked' : '') +
      '>' +

      '<button data-expand="' +
        safe(key) +
      '">' +
        (open ? '⌄' : '›') +
      '</button>' +
    '</div>' +

    (
      open
        ? '<div class="account-details">' +
            '<div>' +
              '<h4>Materials · ' +
                safe(account.user_id) +
              '</h4>' +
              '<div class="inventory">' +
                inventoryHtml(account.materials) +
              '</div>' +
            '</div>' +

            '<div>' +
              '<h4>Fruits</h4>' +
              '<div class="inventory">' +
                inventoryHtml(account.fruits) +
              '</div>' +
            '</div>' +
          '</div>'
        : ''
    ) +

  '</div>';
}

function renderAccounts() {
  const query = document
    .getElementById("search")
    .value.trim()
    .toLowerCase();

  const matchesQuery = account => [
    account.player,
    account.device,
    account.user_id,
    ...Object.keys(account.materials || {}),
    ...Object.keys(account.fruits || {})
  ].join(" ").toLowerCase().includes(query);

  const searched = latest.filter(matchesQuery);

  const devices = [
    ...new Set(
      latest.map(account =>
        String(account.device || "unknown")
      )
    )
  ].sort((a, b) => a.localeCompare(b));

  if (
    activeDevice !== "all" &&
    !devices.includes(activeDevice)
  ) {
    activeDevice = "all";
  }

  const deviceTabs = document.getElementById("deviceTabs");

  const deviceButtons = [
    {
      value: "all",
      label: "전체 디바이스",
      count: searched.length
    }
  ].concat(
    devices.map((device, index) => ({
      value: device,
      label: "farm" + (index + 1),
      count: searched.filter(
        account =>
          String(account.device || "unknown") === device
      ).length
    }))
  );

  deviceTabs.innerHTML = deviceButtons.map(item =>
    '<button class="tab-button ' +
      (activeDevice === item.value ? 'active' : '') +
      '" data-device="' +
      safe(item.value) +
    '">' +
      safe(item.label) +
      ' <b>' + item.count + '</b>' +
    '</button>'
  ).join("");

  const deviceFiltered =
    activeDevice === "all"
      ? searched
      : searched.filter(
          account =>
            String(account.device || "unknown") === activeDevice
        );

  const onlineCount = deviceFiltered.filter(
    a => a.online
  ).length;

  const offlineCount =
    deviceFiltered.length - onlineCount;

  document.getElementById("allCount").textContent =
    deviceFiltered.length;

  document.getElementById("onlineCount").textContent =
    onlineCount;

  document.getElementById("offlineCount").textContent =
    offlineCount;

  document.querySelectorAll("[data-status]").forEach(btn =>
    btn.classList.toggle(
      "active",
      btn.dataset.status === activeStatus
    )
  );

  let visible = deviceFiltered;

  if (activeStatus === "online") {
    visible = visible.filter(a => a.online);
  }

  if (activeStatus === "offline") {
    visible = visible.filter(a => !a.online);
  }

  const list = document.getElementById("accountList");

  list.innerHTML = visible.length
    ? visible.map(accountCard).join("")
    : '<div class="empty">표시할 계정이 없습니다</div>';

  list.querySelectorAll("[data-key]").forEach(el =>
    el.addEventListener("change", () => {
      if (el.checked) {
        selected.add(el.dataset.key);
      } else {
        selected.delete(el.dataset.key);
      }

      updateSelectAllButton();
    })
  );

  updateSelectAllButton();

  list.querySelectorAll("[data-expand]").forEach(el =>
    el.addEventListener("click", () => {
      const key = el.dataset.expand;

      if (expanded.has(key)) {
        expanded.delete(key);
      } else {
        expanded.add(key);
      }

      renderAccounts();
    })
  );

  deviceTabs.querySelectorAll("[data-device]").forEach(el =>
    el.addEventListener("click", () => {
      activeDevice = el.dataset.device;
      renderAccounts();
    })
  );
}

function renderTrades(list) {
  const box = document.getElementById("trades");

  if (!list.length) {
    box.innerHTML =
      '<div class="empty">거래 데이터 대기 중...</div>';

    return;
  }

  box.innerHTML = list.map(trade => {
    const date = new Date(trade.time);

    return '<div class="trade">' +
      '<div class="time">' +
        safe(date.toLocaleTimeString("ko-KR")) +
      '</div>' +

      '<div class="items">' +
        safe(trade.from) +
        ' → ' +
        safe(trade.to) +
        '<br>' +
        safe(trade.items) +
      '</div>' +

      '<div class="to">' +
        safe(date.toLocaleDateString("ko-KR")) +
      '</div>' +

    '</div>';
  }).join("");
}

let updateInProgress = false;
async function update() {
  if (updateInProgress) return;
  updateInProgress = true;
  try {
    const response = await fetch(
      "/api/track2/dashboard",
      {
        cache: "no-store"
      }
    );

    if (!response.ok) {
      throw new Error("API error");
    }

    const data = await response.json();

    lastDashboard = data;

    document.getElementById("connection").textContent =
      "연결됨";

    document.getElementById("online").textContent =
      data.online;

    document.getElementById("total").textContent =
      data.total;

    // Offline account count is rendered in the account section from data.accounts.

    document.getElementById("updated").textContent =
      new Date(data.updated).toLocaleTimeString("ko-KR");

    types.forEach(type => {
      const info = data.summary[type];

      document.getElementById(type).textContent =
        info.total.toLocaleString();

      const canvasId = "chart-" + type;

      let canvas = document.getElementById(canvasId);

      if (!canvas) {
        const card = document.createElement("div");

        card.className = "chart";

        card.innerHTML =
          '<div class="chart-head">' +
            '<span>' + type + '</span>' +
            '<b id="rate-' + type + '">0/h</b>' +
          '</div>' +
          '<canvas id="' + canvasId + '"></canvas>';

        document.getElementById("charts").appendChild(card);

        canvas = document.getElementById(canvasId);
      }

      document.getElementById("rate-" + type).textContent =
        info.hourly.toLocaleString() + "/h";

      drawChart(
        canvas,
        info.chart,
        chartColors[type]
      );
    });

    latest = data.accounts;

    renderAccounts();
    renderTrades(data.trades);

  } catch (error) {
    console.error("[DASHBOARD] Update failed:", error);

    document.getElementById("connection").textContent =
      "연결 오류";
  } finally {
    updateInProgress = false;
  }
}

document.getElementById("search").addEventListener(
  "input",
  renderAccounts
);

document.getElementById("statusTabs").addEventListener(
  "click",
  event => {
    const button = event.target.closest("[data-status]");

    if (!button) return;

    activeStatus = button.dataset.status;

    renderAccounts();
  }
);

function getVisibleAccounts() {
  const query = document
    .getElementById("search")
    .value.trim()
    .toLowerCase();

  return latest.filter(account => {
    const text = [
      account.player,
      account.device,
      account.user_id,
      ...Object.keys(account.materials || {}),
      ...Object.keys(account.fruits || {})
    ].join(" ").toLowerCase();

    const statusMatch =
      activeStatus === "all" ||
      (
        activeStatus === "online"
          ? account.online
          : !account.online
      );

    const deviceMatch =
      activeDevice === "all" ||
      String(account.device || "unknown") === activeDevice;

    return (
      text.includes(query) &&
      statusMatch &&
      deviceMatch
    );
  });
}

function updateSelectAllButton() {
  const button = document.getElementById("selectAll");

  if (!button) return;

  const visible = getVisibleAccounts();

  const allVisibleSelected =
    visible.length > 0 &&
    visible.every(account =>
      selected.has(
        account.device + ":" + account.user_id
      )
    );

  button.textContent = allVisibleSelected
    ? "보이는 계정 전체 선택 취소"
    : "보이는 계정 전체 선택";
}

document.getElementById("selectAll").addEventListener(
  "click",
  () => {
    const visible = getVisibleAccounts();

    if (!visible.length) return;

    const allVisibleSelected = visible.every(account =>
      selected.has(
        account.device + ":" + account.user_id
      )
    );

    visible.forEach(account => {
      const key = account.device + ":" + account.user_id;

      if (allVisibleSelected) {
        selected.delete(key);
      } else {
        selected.add(key);
      }
    });

    renderAccounts();
  }
);

document.getElementById("deleteSelected").addEventListener(
  "click",
  async () => {
    if (!selected.size) {
      alert("삭제할 계정을 선택해 주세요.");
      return;
    }

    if (!confirm(selected.size + "개 계정을 삭제할까요?")) {
      return;
    }

    try {
      const response = await fetch(
        "/api/track2/accounts/delete",
        {
          method: "POST",
          headers: {
            "Content-Type": "application/json"
          },
          body: JSON.stringify({
            keys: Array.from(selected)
          })
        }
      );

      if (!response.ok) {
        throw new Error("Account deletion failed");
      }

      selected.clear();

      await update();

    } catch (error) {
      console.error("[DASHBOARD] Delete failed:", error);
      alert("계정 삭제에 실패했습니다.");
    }
  }
);

window.addEventListener("resize", () => {
  if (!lastDashboard) return;

  types.forEach(type => {
    const canvas = document.getElementById(
      "chart-" + type
    );

    if (canvas) {
      drawChart(
        canvas,
        lastDashboard.summary[type].chart,
        chartColors[type]
      );
    }
  });
});


// 10초마다 대시// 사이드바 빠른 이동
const pageTargets = {
  dashboard: "page-summary",
  farming: "page-farming",
  accounts: "page-accounts",
  trades: "page-trades"
};

document.querySelectorAll(".sidebar-menu button").forEach(button => {
  button.addEventListener("click", () => {
    document.querySelectorAll(".sidebar-menu button").forEach(btn => {
      btn.classList.remove("active");
    });

    button.classList.add("active");

    if (button.dataset.page === "dashboard") {
      window.scrollTo({
        top: 0,
        behavior: "smooth"
      });
      return;
    }

    const target = document.getElementById(
      pageTargets[button.dataset.page]
    );

    if (target) {
      target.scrollIntoView({
        behavior: "smooth",
        block: "start"
      });
    }
  });
});
// 최초 데이터 불러오기
update();

// 10초마다 대시보드와 오프라인 경과 시간 갱신
setInterval(update, 10000);
</script>

</body>
</html>`);
});

async function startServer() {
  try {
    await initializeDatabase();
    await ensureTradeTables();

    app.listen(PORT, "0.0.0.0", () => {
      console.log(
        "Lucus Track V2 running on port " + PORT
      );
    });

  } catch (error) {
    console.error("[DATABASE] Startup failed:", error);
    process.exit(1);
  }
}

startServer();
