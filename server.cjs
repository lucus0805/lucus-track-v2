const express = require("express");

const app = express();
const PORT = process.env.PORT || 3000;

app.use(express.json({ limit: "1mb" }));

const accounts = new Map();
const HISTORY_TIME = 60 * 60 * 1000;
const ONLINE_TIME = 35000;

function number(value) {
  return Math.max(0, Number(value) || 0);
}

function cleanObject(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    return {};
  }

  const result = {};

  for (const [key, val] of Object.entries(value)) {
    result[String(key)] = number(val);
  }

  return result;
}

function addGains(target, previous, current) {
  const keys = new Set([
    ...Object.keys(previous || {}),
    ...Object.keys(current || {})
  ]);

  for (const key of keys) {
    const diff = number(current?.[key]) - number(previous?.[key]);

    if (diff > 0) {
      target[key] = number(target[key]) + diff;
    }
  }
}

function pruneHistory(account, now) {
  account.history = account.history.filter(
    entry => now - entry.time <= HISTORY_TIME
  );
}

function calculateGains(account, now) {
  const result = {
    gem: 0,
    beli: 0,
    materials: {},
    fruits: {}
  };

  for (const entry of account.history) {
    if (now - entry.time > HISTORY_TIME) continue;

    result.gem += entry.gem;
    result.beli += entry.beli;

    addGains(result.materials, {}, entry.materials);
    addGains(result.fruits, {}, entry.fruits);
  }

  return result;
}

app.get("/healthz", (req, res) => {
  res.status(200).json({
    status: "ok",
    service: "Lucus Track V2"
  });
});

app.post("/api/track2/report", (req, res) => {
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

    const entry = {
      time: now,
      gem: 0,
      beli: 0,
      materials: {},
      fruits: {}
    };

    if (previous) {
      entry.gem = Math.max(0, number(data.gem) - previous.gem);
      entry.beli = Math.max(0, number(data.beli) - previous.beli);

      addGains(entry.materials, previous.materials, materials);
      addGains(entry.fruits, previous.fruits, fruits);

      previous.history.push(entry);
      pruneHistory(previous, now);
    }

    const history = previous ? previous.history : [];

    accounts.set(key, {
      device,
      player: String(data.player),
      user_id: userId,
      sea: number(data.sea),
      place_id: number(data.place_id),
      job: String(data.job || ""),
      level: number(data.level),
      gem: number(data.gem),
      beli: number(data.beli),
      materials,
      fruits,
      history,
      last_seen: now
    });

    console.log("[TRACK V2] Received:", data.player, userId);

    return res.status(200).json({
      success: true,
      message: "Account updated"
    });

  } catch (error) {
    console.error("[TRACK V2] Error:", error);

    return res.status(500).json({
      success: false,
      error: "Internal server error"
    });
  }
});

app.get("/api/track2/accounts", (req, res) => {
  const now = Date.now();

  const result = Array.from(accounts.values()).map(account => {
    pruneHistory(account, now);

    return {
      ...account,
      history: undefined,
      hourly: calculateGains(account, now),
      online: now - account.last_seen < ONLINE_TIME
    };
  });

  res.json({
    success: true,
    total: result.length,
    accounts: result
  });
});

app.get("/", (req, res) => {
  res.send(`<!DOCTYPE html>
<html lang="ko">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Lucus Track V2</title>
<style>
* { box-sizing: border-box; }
body {
  margin: 0;
  padding: 30px;
  background: #101116;
  color: #eee;
  font-family: Arial, sans-serif;
}
h1 { margin-bottom: 8px; }
.sub { color: #999; margin-bottom: 25px; }
.stats { display: flex; gap: 15px; flex-wrap: wrap; }
.card, .account, .detail {
  background: #1c1e27;
  border: 1px solid #30323c;
  border-radius: 12px;
  padding: 20px;
}
.card { min-width: 150px; }
.number { font-size: 28px; font-weight: bold; margin-top: 10px; }
.accounts {
  margin-top: 25px;
  display: grid;
  grid-template-columns: repeat(auto-fit,minmax(280px,1fr));
  gap: 15px;
}
.account h3 { margin-top: 0; }
.online { color: #55dc91; }
.offline { color: #ff7777; }
.muted { color: #999; }
.detail { margin-top: 12px; padding: 14px; }
.detail h4 { margin: 0 0 10px; }
.item {
  display: flex;
  justify-content: space-between;
  gap: 10px;
  padding: 5px 0;
  border-bottom: 1px solid #30323c;
  font-size: 14px;
}
.item:last-child { border-bottom: 0; }
.gain { color: #55dc91; }
details { margin-top: 12px; }
summary { cursor: pointer; color: #aaa; }
</style>
</head>
<body>
<h1>Lucus Track V2</h1>
<div class="sub">Account Tracking Dashboard</div>

<div class="stats">
  <div class="card">
    Total Accounts
    <div class="number" id="total">0</div>
  </div>
  <div class="card">
    Online Accounts
    <div class="number" id="online">0</div>
  </div>
</div>

<h2>Connected Accounts</h2>
<div class="accounts" id="accounts">Loading...</div>

<script>
const safe = value => String(value ?? "").replace(/[&<>"']/g, c => ({
  "&": "&amp;",
  "<": "&lt;",
  ">": "&gt;",
  '"': "&quot;",
  "'": "&#39;"
})[c]);

function itemList(data) {
  const entries = Object.entries(data || {});

  if (!entries.length) return '<div class="muted">No data</div>';

  return entries.map(([name, amount]) =>
    '<div class="item"><span>' + safe(name) +
    '</span><strong>' + safe(amount) + '</strong></div>'
  ).join("");
}

function gainsList(data) {
  const entries = Object.entries(data || {});

  if (!entries.length) return '<div class="muted">No increase recorded</div>';

  return entries.map(([name, amount]) =>
    '<div class="item"><span>' + safe(name) +
    '</span><strong class="gain">+' + safe(amount) +
    '</strong></div>'
  ).join("");
}

async function update() {
  try {
    const response = await fetch("/api/track2/accounts");
    const data = await response.json();

    document.getElementById("total").textContent = data.total;
    document.getElementById("online").textContent =
      data.accounts.filter(a => a.online).length;

    const container = document.getElementById("accounts");

    if (!data.accounts.length) {
      container.textContent = "No accounts connected";
      return;
    }

    container.innerHTML = data.accounts.map(a => {
      const h = a.hourly || {};

      return '<div class="account">' +
        '<h3>' + safe(a.player) + '</h3>' +
        '<div class="' + (a.online ? "online" : "offline") + '">' +
          (a.online ? "● Online" : "● Offline") +
        '</div>' +
        '<p>Device: ' + safe(a.device) + '</p>' +
        '<p>User ID: ' + safe(a.user_id) + '</p>' +
        '<p>Sea: ' + safe(a.sea) + '</p>' +
        '<p>Level: ' + safe(a.level) + '</p>' +
        '<p>Gems: ' + safe(a.gem) + '</p>' +
        '<p>Beli: ' + safe(a.beli) + '</p>' +

        '<div class="detail">' +
          '<h4>Last 1 Hour Gains</h4>' +
          '<div class="item"><span>Gems</span><strong class="gain">+' +
            safe(h.gem || 0) + '</strong></div>' +
          '<div class="item"><span>Beli</span><strong class="gain">+' +
            safe(h.beli || 0) + '</strong></div>' +
          '<h4 style="margin-top:14px">Materials Gained</h4>' +
          gainsList(h.materials) +
          '<h4 style="margin-top:14px">Fruits Gained</h4>' +
          gainsList(h.fruits) +
        '</div>' +

        '<details><summary>Current Materials (' +
          Object.keys(a.materials || {}).length + ')</summary>' +
          '<div class="detail">' + itemList(a.materials) + '</div>' +
        '</details>' +

        '<details><summary>Current Fruits (' +
          Object.keys(a.fruits || {}).length + ')</summary>' +
          '<div class="detail">' + itemList(a.fruits) + '</div>' +
        '</details>' +
      '</div>';
    }).join("");

  } catch (error) {
    document.getElementById("accounts").textContent = "Connection error";
  }
}

update();
setInterval(update, 5000);
</script>
</body>
</html>`);
});

app.listen(PORT, "0.0.0.0", () => {
  console.log("Lucus Track V2 running on port " + PORT);
});
