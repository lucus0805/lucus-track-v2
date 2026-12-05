const express = require("express");

const app = express();
const PORT = process.env.PORT || 3000;

app.use(express.json({ limit: "1mb" }));

const accounts = new Map();
const trades = [];

const HISTORY_MS = 6 * 60 * 60 * 1000;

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

function addPositiveDiff(target, oldObj, newObj) {
  const keys = new Set([
    ...Object.keys(oldObj || {}),
    ...Object.keys(newObj || {})
  ]);

  for (const key of keys) {
    const diff = num(newObj?.[key]) - num(oldObj?.[key]);

    if (diff > 0) {
      target[key] = num(target[key]) + diff;
    }
  }
}

function prune() {
  const now = Date.now();

  // Offline accounts are retained. Only old history entries are trimmed.
  for (const account of accounts.values()) {
    account.history = (account.history || []).filter(
      entry => now - entry.time <= HISTORY_MS
    );
  }

  while (trades.length > 30) {
    trades.pop();
  }

  for (let i = trades.length - 1; i >= 0; i--) {
    if (now - trades[i].time > HISTORY_MS) {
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

function trackedGains(accountList, type, since) {
  const aliases = TRACKED[type].map(normalize);
  let total = 0;

  for (const account of accountList) {
    for (const entry of account.history) {
      if (entry.time < since) continue;

      const inventory = {
        ...entry.materials,
        ...entry.fruits
      };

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
  }

  return total;
}

function hourlyChart(accountList, type) {
  const now = Date.now();
  const aliases = TRACKED[type].map(normalize);
  const points = [];

  for (let i = 5; i >= 0; i--) {
    const start = now - (i + 1) * 60 * 60 * 1000;
    const end = now - i * 60 * 60 * 1000;

    let total = 0;

    for (const account of accountList) {
      for (const entry of account.history) {
        if (entry.time < start || entry.time >= end) continue;

        const inventory = {
          ...entry.materials,
          ...entry.fruits
        };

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
    }

    points.push({
      label: new Date(start).toLocaleTimeString("ko-KR", {
        hour: "2-digit",
        minute: "2-digit"
      }),
      value: total
    });
  }

  return points;
}

// 서버 상태 확인
app.get("/healthz", (req, res) => {
  res.json({
    status: "ok",
    service: "Lucus Track V2"
  });
});

// 계정 데이터 수신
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

    const historyEntry = {
      time: now,
      gem: 0,
      beli: 0,
      materials: {},
      fruits: {}
    };

    let history = [];

    if (previous) {
      history = previous.history;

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

      history.push(historyEntry);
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
app.post("/api/track2/trade", (req, res) => {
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

  res.json({
    success: true
  });
});

// 계정 목록
app.get("/api/track2/accounts", (req, res) => {
  prune();

  const now = Date.now();

  const result = Array.from(accounts.values()).map(account => ({
    ...account,
    history: undefined,
    online: now - account.last_seen < 35000
  }));

  res.json({
    success: true,
    total: result.length,
    accounts: result
  });
});

// 대시보드 데이터
app.get("/api/track2/dashboard", (req, res) => {
  prune();

  const accountList = Array.from(accounts.values());
  const now = Date.now();

  const summary = {};

  for (const type of Object.keys(TRACKED)) {
    summary[type] = {
      total: trackedAmount(accountList, type),
      hourly: trackedGains(
        accountList,
        type,
        now - 60 * 60 * 1000
      ),
      chart: hourlyChart(accountList, type)
    };
  }

  res.json({
    success: true,
    total: accountList.length,
    online: accountList.filter(
      account => now - account.last_seen < 35000
    ).length,
    updated: now,
    summary,
    accounts: accountList.map(account => ({
      ...account,
      history: undefined,
      online: now - account.last_seen < 35000
    })),
    trades: trades.slice(0, 30)
  });
});

// 계정 삭제
app.post("/api/track2/accounts/delete", (req, res) => {
  const keys = Array.isArray(req.body?.keys)
    ? req.body.keys
    : [];

  let deleted = 0;

  for (const key of keys) {
    if (accounts.delete(String(key))) {
      deleted++;
    }
  }

  res.json({
    success: true,
    deleted
  });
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
  background: #0b0e14;
  color: #dce4f2;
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
  border-bottom: 1px solid #202a39;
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
  background: #111722;
  border: 1px solid #263449;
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
  background: linear-gradient(145deg, #171f2c, #111722);
  border: 1px solid #263449;
  border-radius: 10px;
  padding: 16px;
  border-left: 3px solid var(--c);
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
  background: #111722;
  border: 1px solid #263449;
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
  grid-template-columns: 1fr 1fr;
  gap: 10px;
}

.chart {
  height: 165px;
  background: #0e141e;
  border: 1px solid #263449;
  border-radius: 9px;
  padding: 14px;
}

.chart-head {
  display: flex;
  justify-content: space-between;
  font-size: 12px;
  font-weight: bold;
  color: #a6b5ca;
}

.chart-head b {
  color: #35d99a;
  font-size: 14px;
}

canvas {
  width: 100%;
  height: 120px;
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
  background: #0d131d;
  border: 1px solid #202c3c;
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
  background: #151e2b;
  border: 1px solid #33465f;
  color: #dce4f2;
  padding: 9px 12px;
  border-radius: 6px;
  cursor: pointer;
  font-size: 12px;
  font-family: inherit;
}

button:hover {
  background: #223149;
}

.account-list {
  margin-top: 14px;
}

.account {
  border: 1px solid #27374b;
  background: #0d131d;
  border-radius: 8px;
  padding: 15px;
  margin-bottom: 8px;
}

.account-top {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}

.account-top strong {
  font-size: 15px;
}

.account-top input {
  accent-color: #39d99a;
  width: 16px;
  height: 16px;
}

.green {
  color: #39d99a;
}

.red {
  color: #ff7777;
}

.account-meta {
  color: #8d9cb1;
  font-size: 12px;
  margin-top: 9px;
  display: flex;
  gap: 18px;
  flex-wrap: wrap;
}

.account-details {
  margin-top: 12px;
  border-top: 1px solid #263449;
  padding-top: 12px;
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 14px;
}

.account-details h4 {
  font-size: 13px;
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
  border-bottom: 1px solid #202c3c;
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
</style>
</head>

<body>
<main>

<header>
  <div>
    <h1>KL Farm Tracker V2</h1>
    <div class="status">
      <span class="dot">●</span>
      <span id="connection">연결 중</span>
     　온라인 <b id="online">0</b>/<b id="total">0</b>
     　갱신 <span id="updated">-</span>
    </div>
  </div>

  <input id="search" placeholder="계정 / 아이템 검색">
</header>

<section class="summary">
  <div class="stat" style="--c:#55aaff">
    <small>FINS</small>
    <strong id="FINS">0</strong>
    <span>Sea King's Fin</span>
  </div>

  <div class="stat" style="--c:#a78bfa">
    <small>TAILS</small>
    <strong id="TAILS">0</strong>
    <span>Hydra's Tail</span>
  </div>

  <div class="stat" style="--c:#30d99a">
    <small>WRAITHS</small>
    <strong id="WRAITHS">0</strong>
    <span>Sea's Wraith</span>
  </div>

  <div class="stat" style="--c:#ff9066">
    <small>EREBUS</small>
    <strong id="EREBUS">0</strong>
    <span>Erebus Fruit</span>
  </div>
</section>

<section class="panel">
  <h2>시간당 채굴량</h2>
  <div class="desc">
    최근 6시간 · 활성 계정 합산 · 1시간 단위
  </div>
  <div class="charts" id="charts"></div>
</section>

<section class="panel">
  <h2>최근 거래</h2>
  <div class="desc">
    성공한 거래 · 최신 30건
  </div>
  <div class="trade-list" id="trades">
    <div class="empty">거래 데이터 대기 중...</div>
  </div>
</section>

<section class="panel">
  <div class="toolbar">
    <div>
      <h2>계정</h2>
      <div class="desc">
        오프라인 계정은 자동 삭제하지 않고 계속 보관합니다.
      </div>
      <span class="pill" id="count">전체 0</span>
    </div>

    <div>
      <span class="desc">
        FINS · TAILS · WRAITHS · EREBUS
      </span>
      <button id="selectAll">보이는 계정 전체 선택</button>
      <button id="deleteSelected">선택 삭제</button>
    </div>
  </div>

  <h3 style="margin:20px 0 8px;color:#39d99a">● Online Accounts <span class="pill" id="onlineCount">0</span></h3>
  <div class="account-list" id="onlineAccounts">
    <div class="empty">온라인 계정 수집 중...</div>
  </div>

  <h3 style="margin:24px 0 8px;color:#ff7777">● Offline Accounts <span class="pill" id="offlineCount">0</span></h3>
  <div class="account-list" id="offlineAccounts">
    <div class="empty">오프라인 계정 없음</div>
  </div>
</section>

</main>

<script>
const types = ["FINS", "TAILS", "WRAITHS", "EREBUS"];

let latest = [];
let selected = new Set();
let expanded = new Set();

const safe = value =>
  String(value ?? "").replace(/[&<>"']/g, c => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;"
  })[c]);

function drawChart(canvas, points) {
  const ctx = canvas.getContext("2d");

  const w = canvas.width = canvas.clientWidth * 2;
  const h = canvas.height = 240;

  ctx.clearRect(0, 0, w, h);

  const max = Math.max(1, ...points.map(p => p.value));
  const gap = w / Math.max(1, points.length);

  ctx.strokeStyle = "#263449";
  ctx.lineWidth = 1;

  for (let i = 1; i <= 3; i++) {
    const y = h * i / 4;

    ctx.beginPath();
    ctx.moveTo(0, y);
    ctx.lineTo(w, y);
    ctx.stroke();
  }

  ctx.strokeStyle = "#39d99a";
  ctx.lineWidth = 4;
  ctx.beginPath();

  points.forEach((point, i) => {
    const x = gap * i + gap / 2;
    const y = h - 25 - (point.value / max) * (h - 55);

    if (i === 0) {
      ctx.moveTo(x, y);
    } else {
      ctx.lineTo(x, y);
    }
  });

  ctx.stroke();

  ctx.fillStyle = "#8291a7";
  ctx.font = "20px Arial";

  points.forEach((point, i) => {
    ctx.fillText(point.label, gap * i + 2, h - 3);
  });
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
  const statusClass = account.online ? "green" : "red";
  const statusText = account.online ? "● Online" : "● Offline";

  return '<div class="account">' +
    '<div class="account-top">' +
      '<input type="checkbox" data-key="' + safe(key) + '" ' +
        (selected.has(key) ? 'checked' : '') + '>' +
      '<strong>' + safe(account.player) + '</strong>' +
      '<span class="' + statusClass + '">' + statusText + '</span>' +
      '<button data-expand="' + safe(key) + '">' +
        (open ? '접기' : '상세 보기') + '</button>' +
    '</div>' +
    '<div class="account-meta">' +
      '<span>Device: ' + safe(account.device) + '</span>' +
      '<span>ID: ' + safe(account.user_id) + '</span>' +
      '<span>Sea: ' + safe(account.sea) + '</span>' +
      '<span>Level: ' + safe(account.level) + '</span>' +
      '<span>Gems: ' + safe(account.gem) + '</span>' +
      '<span>Beli: ' + safe(account.beli) + '</span>' +
    '</div>' +
    (open ?
      '<div class="account-details">' +
        '<div><h4>Materials</h4><div class="inventory">' +
          inventoryHtml(account.materials) +
        '</div></div>' +
        '<div><h4>Fruits</h4><div class="inventory">' +
          inventoryHtml(account.fruits) +
        '</div></div>' +
      '</div>' : '') +
  '</div>';
}

function renderAccounts() {
  const query = document.getElementById("search").value.toLowerCase();

  const filtered = latest.filter(account => {
    const text = [
      account.player,
      account.device,
      account.user_id,
      ...Object.keys(account.materials || {}),
      ...Object.keys(account.fruits || {})
    ].join(" ").toLowerCase();

    return text.includes(query);
  });

  const online = filtered.filter(account => account.online);
  const offline = filtered.filter(account => !account.online);

  document.getElementById("count").textContent = "전체 " + filtered.length;
  document.getElementById("onlineCount").textContent = online.length;
  document.getElementById("offlineCount").textContent = offline.length;

  const onlineBox = document.getElementById("onlineAccounts");
  const offlineBox = document.getElementById("offlineAccounts");

  onlineBox.innerHTML = online.length
    ? online.map(accountCard).join("")
    : '<div class="empty">온라인 계정이 없습니다</div>';

  offlineBox.innerHTML = offline.length
    ? offline.map(accountCard).join("")
    : '<div class="empty">보관 중인 오프라인 계정이 없습니다</div>';

  [onlineBox, offlineBox].forEach(box => {
    box.querySelectorAll("[data-key]").forEach(element => {
      element.addEventListener("change", () => {
        if (element.checked) selected.add(element.dataset.key);
        else selected.delete(element.dataset.key);
      });
    });

    box.querySelectorAll("[data-expand]").forEach(element => {
      element.addEventListener("click", () => {
        const key = element.dataset.expand;
        if (expanded.has(key)) expanded.delete(key);
        else expanded.add(key);
        renderAccounts();
      });
    });
  });
}

function renderTrades(list) {
  const box = document.getElementById("trades");

  if (!list.length) {
    box.innerHTML = '<div class="empty">거래 데이터 대기 중...</div>';
    return;
  }

  box.innerHTML = list.map(trade => {
    const date = new Date(trade.time);

    return '<div class="trade">' +
      '<div class="time">' + safe(date.toLocaleTimeString("ko-KR")) + '</div>' +
      '<div class="items">' +
        safe(trade.from) + ' → ' + safe(trade.to) + '<br>' +
        safe(trade.items) +
      '</div>' +
      '<div class="to">' + safe(date.toLocaleDateString("ko-KR")) + '</div>' +
    '</div>';
  }).join("");
}

async function update() {
  try {
    const response = await fetch(
      "/api/track2/dashboard",
      { cache: "no-store" }
    );

    if (!response.ok) {
      throw new Error("API error");
    }

    const data = await response.json();

    document.getElementById("connection").textContent = "연결됨";
    document.getElementById("online").textContent = data.online;
    document.getElementById("total").textContent = data.total;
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

      drawChart(canvas, info.chart);
    });

    latest = data.accounts;

    renderAccounts();
    renderTrades(data.trades);

  } catch (error) {
    document.getElementById("connection").textContent = "연결 오류";
  }
}

document.getElementById("search").addEventListener(
  "input",
  renderAccounts
);

document.getElementById("selectAll").addEventListener(
  "click",
  () => {
    const query = document
      .getElementById("search")
      .value
      .toLowerCase();

    latest.filter(account => {
      const text = [
        account.player,
        account.device,
        account.user_id,
        ...Object.keys(account.materials || {}),
        ...Object.keys(account.fruits || {})
      ].join(" ").toLowerCase();

      return text.includes(query);
    }).forEach(account => {
      selected.add(account.device + ":" + account.user_id);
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

    await fetch("/api/track2/accounts/delete", {
      method: "POST",
      headers: {
        "Content-Type": "application/json"
      },
      body: JSON.stringify({
        keys: Array.from(selected)
      })
    });

    selected.clear();
    update();
  }
);

update();
setInterval(update, 2000);
</script>

</body>
</html>`);
});

app.listen(PORT, "0.0.0.0", () => {
  console.log("Lucus Track V2 running on port " + PORT);
});
