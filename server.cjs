const express = require("express");

const app = express();
const PORT = process.env.PORT || 3000;

app.use(express.json({ limit: "1mb" }));

const accounts = new Map();
const trades = [];
const HISTORY_MS = 6 * 60 * 60 * 1000;
const OFFLINE_DELETE_MS = 6 * 60 * 60 * 1000;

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
  if (!obj || typeof obj !== "object" || Array.isArray(obj)) return {};
  const out = {};
  for (const [k, v] of Object.entries(obj)) out[String(k)] = num(v);
  return out;
}

function normalize(s) {
  return String(s).toLowerCase().replace(/[^a-z0-9]/g, "");
}

function addPositiveDiff(target, oldObj, newObj) {
  const keys = new Set([
    ...Object.keys(oldObj || {}),
    ...Object.keys(newObj || {})
  ]);

  for (const key of keys) {
    const diff = num(newObj?.[key]) - num(oldObj?.[key]);
    if (diff > 0) target[key] = num(target[key]) + diff;
  }
}

function prune() {
  const now = Date.now();

  for (const [key, account] of accounts) {
    if (now - account.last_seen > OFFLINE_DELETE_MS) {
      accounts.delete(key);
      continue;
    }

    account.history = account.history.filter(
      h => now - h.time <= HISTORY_MS
    );
  }

  while (trades.length > 30) trades.pop();

  for (let i = trades.length - 1; i >= 0; i--) {
    if (now - trades[i].time > HISTORY_MS) trades.splice(i, 1);
  }
}

function allInventory(account) {
  return { ...account.materials, ...account.fruits };
}

function trackedAmount(accountsList, type) {
  const aliases = TRACKED[type].map(normalize);
  let total = 0;

  for (const a of accountsList) {
    const inventory = allInventory(a);

    for (const [name, amount] of Object.entries(inventory)) {
      const n = normalize(name);
      if (aliases.some(alias => n.includes(alias) || alias.includes(n))) {
        total += num(amount);
      }
    }
  }

  return total;
}

function trackedGains(accountsList, type, since) {
  const aliases = TRACKED[type].map(normalize);
  let total = 0;

  for (const a of accountsList) {
    for (const h of a.history) {
      if (h.time < since) continue;

      const inventory = { ...h.materials, ...h.fruits };

      for (const [name, amount] of Object.entries(inventory)) {
        const n = normalize(name);
        if (aliases.some(alias => n.includes(alias) || alias.includes(n))) {
          total += num(amount);
        }
      }
    }
  }

  return total;
}

function hourlyChart(accountsList, type) {
  const now = Date.now();
  const aliases = TRACKED[type].map(normalize);
  const points = [];

  for (let i = 5; i >= 0; i--) {
    const start = now - (i + 1) * 60 * 60 * 1000;
    const end = now - i * 60 * 60 * 1000;
    let total = 0;

    for (const a of accountsList) {
      for (const h of a.history) {
        if (h.time < start || h.time >= end) continue;

        const inventory = { ...h.materials, ...h.fruits };

        for (const [name, amount] of Object.entries(inventory)) {
          const n = normalize(name);
          if (aliases.some(alias => n.includes(alias) || alias.includes(n))) {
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

app.get("/healthz", (req, res) => {
  res.json({ status: "ok", service: "Lucus Track V2" });
});

app.post("/api/track2/report", (req, res) => {
  try {
    const d = req.body;

    if (!d || !d.user_id || !d.player) {
      return res.status(400).json({ success: false });
    }

    const userId = String(d.user_id);
    const device = String(d.device || "unknown");
    const key = device + ":" + userId;
    const now = Date.now();

    const materials = cleanObject(d.materials);
    const fruits = cleanObject(d.fruits);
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

      historyEntry.gem = Math.max(0, num(d.gem) - previous.gem);
      historyEntry.beli = Math.max(0, num(d.beli) - previous.beli);

      addPositiveDiff(historyEntry.materials, previous.materials, materials);
      addPositiveDiff(historyEntry.fruits, previous.fruits, fruits);

      history.push(historyEntry);
    }

    accounts.set(key, {
      device,
      player: String(d.player),
      user_id: userId,
      sea: num(d.sea),
      place_id: num(d.place_id),
      job: String(d.job || ""),
      level: num(d.level),
      gem: num(d.gem),
      beli: num(d.beli),
      materials,
      fruits,
      history,
      last_seen: now
    });

    prune();

    res.json({ success: true, message: "Account updated" });
  } catch (error) {
    console.error(error);
    res.status(500).json({ success: false });
  }
});

// 거래 스크립트 연동용 API
app.post("/api/track2/trade", (req, res) => {
  const d = req.body || {};

  if (!d.from || !d.to || !d.items) {
    return res.status(400).json({ success: false });
  }

  trades.unshift({
    from: String(d.from),
    to: String(d.to),
    items: String(d.items),
    time: Date.now()
  });

  while (trades.length > 30) trades.pop();

  res.json({ success: true });
});

app.get("/api/track2/accounts", (req, res) => {
  prune();

  const now = Date.now();

  const result = Array.from(accounts.values()).map(a => ({
    ...a,
    history: undefined,
    online: now - a.last_seen < 35000
  }));

  res.json({
    success: true,
    total: result.length,
    accounts: result
  });
});

app.get("/api/track2/dashboard", (req, res) => {
  prune();

  const list = Array.from(accounts.values());
  const now = Date.now();

  const summary = {};

  for (const type of Object.keys(TRACKED)) {
    summary[type] = {
      total: trackedAmount(list, type),
      hourly: trackedGains(list, type, now - 60 * 60 * 1000),
      chart: hourlyChart(list, type)
    };
  }

  res.json({
    success: true,
    total: list.length,
    online: list.filter(a => now - a.last_seen < 35000).length,
    updated: now,
    summary,
    accounts: list.map(a => ({
      ...a,
      history: undefined,
      online: now - a.last_seen < 35000
    })),
    trades: trades.slice(0, 30)
  });
});

app.post("/api/track2/accounts/delete", (req, res) => {
  const keys = Array.isArray(req.body?.keys) ? req.body.keys : [];
  let deleted = 0;

  for (const key of keys) {
    if (accounts.delete(String(key))) deleted++;
  }

  res.json({ success: true, deleted });
});

app.get("/", (req, res) => {
  res.send(`<!DOCTYPE html>
<html lang="ko">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>KL Farm Tracker V2</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:#0b0e14;color:#dce4f2;font-family:Arial,sans-serif;font-size:12px}
main{max-width:1200px;margin:auto;padding:18px 22px 35px}
header{display:flex;justify-content:space-between;align-items:center;gap:15px;border-bottom:1px solid #202a39;padding-bottom:14px}
h1{font-size:15px;margin:0 0 7px}
.status{font-size:10px;color:#91a0b5}
.dot{color:#39d99a}
input{background:#111722;border:1px solid #263449;color:#fff;padding:7px 10px;border-radius:7px;outline:none}
#search{width:175px;font-size:10px}
.summary{display:grid;grid-template-columns:repeat(4,1fr);gap:9px;margin:12px 0}
.stat{background:linear-gradient(145deg,#171f2c,#111722);border:1px solid #263449;border-radius:9px;padding:11px;border-left:2px solid var(--c)}
.stat small{font-size:8px;letter-spacing:1px;color:#91a0b5;font-weight:bold}
.stat strong{display:block;font-size:17px;margin:5px 0 2px}
.stat span{font-size:8px;color:#75849b}
.panel{background:#111722;border:1px solid #263449;border-radius:10px;padding:12px;margin-bottom:11px}
.panel h2{font-size:12px;margin:0 0 5px}
.desc{font-size:9px;color:#8291a7;margin-bottom:10px}
.charts{display:grid;grid-template-columns:1fr 1fr;gap:8px}
.chart{height:128px;background:#0e141e;border:1px solid #263449;border-radius:8px;padding:10px}
.chart-head{display:flex;justify-content:space-between;font-size:9px;font-weight:bold;color:#a6b5ca}
.chart-head b{color:#35d99a}
canvas{width:100%;height:88px;display:block}
.trade-list{max-height:228px;overflow:auto}
.trade{display:grid;grid-template-columns:90px 1fr 120px;gap:10px;align-items:center;background:#0d131d;border:1px solid #202c3c;border-radius:6px;padding:10px;margin-bottom:5px;font-size:9px}
.trade .time{color:#91a9ca}
.trade .items{color:#67baff}
.trade .to{text-align:right;color:#d6e3f8}
.toolbar{display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap}
.pill{border:1px solid #38516e;border-radius:20px;padding:5px 10px;font-size:9px;color:#c5d5ea}
button{background:#151e2b;border:1px solid #33465f;color:#dce4f2;padding:6px 9px;border-radius:6px;cursor:pointer;font-size:10px}
button:hover{background:#223149}
.account-list{margin-top:12px}
.account{border:1px solid #27374b;background:#0d131d;border-radius:7px;padding:11px;margin-bottom:7px}
.account-top{display:flex;align-items:center;gap:10px;flex-wrap:wrap}
.account-top strong{font-size:12px}
.green{color:#39d99a}.red{color:#ff7777}
.account-meta{color:#8d9cb1;font-size:9px;margin-top:7px;display:flex;gap:14px;flex-wrap:wrap}
.account-details{margin-top:10px;border-top:1px solid #263449;padding-top:9px;display:grid;grid-template-columns:1fr 1fr;gap:10px}
.account-details h4{font-size:10px;margin:0 0 7px;color:#9db0c9}
.inventory{max-height:180px;overflow:auto}
.inv-row{display:flex;justify-content:space-between;border-bottom:1px solid #202c3c;padding:5px 2px;font-size:9px}
.empty{text-align:center;color:#7d8ca2;padding:22px;font-size:10px}
@media(max-width:650px){main{padding:12px}.summary{grid-template-columns:1fr 1fr}.charts{grid-template-columns:1fr}.trade{grid-template-columns:65px 1fr}.trade .to{grid-column:2;text-align:left}.account-details{grid-template-columns:1fr}header{align-items:flex-start;flex-direction:column}#search{width:100%}}
</style>
</head>
<body>
<main>
<header>
  <div>
    <h1>KL Farm Tracker V2</h1>
    <div class="status"><span class="dot">●</span> <span id="connection">연결 중</span>　온라인 <b id="online">0</b>/<b id="total">0</b>　갱신 <span id="updated">-</span></div>
  </div>
  <input id="search" placeholder="계정 / 아이템 검색">
</header>

<section class="summary">
  <div class="stat" style="--c:#55aaff"><small>FINS</small><strong id="FINS">0</strong><span>Sea King's Fin</span></div>
  <div class="stat" style="--c:#a78bfa"><small>TAILS</small><strong id="TAILS">0</strong><span>Hydra's Tail</span></div>
  <div class="stat" style="--c:#30d99a"><small>WRAITHS</small><strong id="WRAITHS">0</strong><span>Sea's Wraith</span></div>
  <div class="stat" style="--c:#ff9066"><small>EREBUS</small><strong id="EREBUS">0</strong><span>Erebus Fruit</span></div>
</section>

<section class="panel">
  <h2>시간당 채굴량</h2>
  <div class="desc">최근 6시간 · 활성 계정 합산 · 1시간 단위</div>
  <div class="charts" id="charts"></div>
</section>

<section class="panel">
  <h2>최근 거래</h2>
  <div class="desc">성공한 거래 · 최신 30건</div>
  <div class="trade-list" id="trades"><div class="empty">거래 데이터 대기 중...</div></div>
</section>

<section class="panel">
  <div class="toolbar">
    <div>
      <h2>계정</h2>
      <div class="desc">행을 누르면 전체 인벤토리 · device 별도 관리 · 6시간 이상 오프라인 자동 제거</div>
      <span class="pill" id="count">전체 0</span>
    </div>
    <div>
      <span class="desc">FINS · TAILS · WRAITHS · EREBUS</span>
      <button id="selectAll">보이는 계정 전체 선택</button>
      <button id="deleteSelected">선택 삭제</button>
    </div>
  </div>
  <div class="account-list" id="accounts"><div class="empty">데이터 수집 중...</div></div>
</section>
</main>

<script>
const types=["FINS","TAILS","WRAITHS","EREBUS"];
let latest=[];
let selected=new Set();
let expanded=new Set();

const safe=v=>String(v??"").replace(/[&<>"']/g,c=>({
  "&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"
})[c]);

function drawChart(canvas,points){
  const ctx=canvas.getContext("2d");
  const w=canvas.width=canvas.clientWidth*2;
  const h=canvas.height=176;
  ctx.clearRect(0,0,w,h);
  const max=Math.max(1,...points.map(p=>p.value));
  ctx.strokeStyle="#263449";
  ctx.lineWidth=1;
  for(let i=1;i<=3;i++){
    const y=h*i/4;
    ctx.beginPath();ctx.moveTo(0,y);ctx.lineTo(w,y);ctx.stroke();
  }
  const gap=w/Math.max(1,points.length);
  ctx.strokeStyle="#39d99a";
  ctx.lineWidth=3;
  ctx.beginPath();
  points.forEach((p,i)=>{
    const x=gap*i+gap/2;
    const y=h-12-(p.value/max)*(h-28);
    if(i===0)ctx.moveTo(x,y);else ctx.lineTo(x,y);
  });
  ctx.stroke();
  ctx.fillStyle="#8291a7";
  ctx.font="18px Arial";
  points.forEach((p,i)=>{
    ctx.fillText(p.label,gap*i+2,h-1);
  });
}

function inventoryHtml(obj){
  const entries=Object.entries(obj||{});
  if(!entries.length)return '<div class="empty">아이템 없음</div>';
  return entries.map(([name,amount])=>
    '<div class="inv-row"><span>'+safe(name)+'</span><b>'+safe(amount)+'</b></div>'
  ).join("");
}

function renderAccounts(){
  const query=document.getElementById("search").value.toLowerCase();
  const filtered=latest.filter(a=>{
    const text=[
      a.player,a.device,a.user_id,
      ...Object.keys(a.materials||{}),
      ...Object.keys(a.fruits||{})
    ].join(" ").toLowerCase();
    return text.includes(query);
  });

  document.getElementById("count").textContent="전체 "+filtered.length;
  const box=document.getElementById("accounts");

  if(!filtered.length){
    box.innerHTML='<div class="empty">조건에 맞는 계정이 없습니다</div>';
    return;
  }

  box.innerHTML=filtered.map(a=>{
    const key=a.device+":"+a.user_id;
    const open=expanded.has(key);

    return '<div class="account">' +
      '<div class="account-top">' +
        '<input type="checkbox" data-key="'+safe(key)+'" '+(selected.has(key)?"checked":"")+'>' +
        '<strong>'+safe(a.player)+'</strong>' +
        '<span class="'+(a.online?"green":"red")+'">'+(a.online?"● Online":"● Offline")+'</span>' +
        '<button data-expand="'+safe(key)+'">'+(open?"접기":"상세 보기")+'</button>' +
      '</div>' +
      '<div class="account-meta">' +
        '<span>Device: '+safe(a.device)+'</span>' +
        '<span>ID: '+safe(a.user_id)+'</span>' +
        '<span>Sea: '+safe(a.sea)+'</span>' +
        '<span>Level: '+safe(a.level)+'</span>' +
        '<span>Gems: '+safe(a.gem)+'</span>' +
        '<span>Beli: '+safe(a.beli)+'</span>' +
      '</div>' +
      (open?
        '<div class="account-details">' +
          '<div><h4>Materials</h4><div class="inventory">'+inventoryHtml(a.materials)+'</div></div>' +
          '<div><h4>Fruits</h4><div class="inventory">'+inventoryHtml(a.fruits)+'</div></div>' +
        '</div>':"") +
    '</div>';
  }).join("");

  box.querySelectorAll("[data-key]").forEach(el=>{
    el.addEventListener("change",()=>{
      if(el.checked)selected.add(el.dataset.key);
      else selected.delete(el.dataset.key);
    });
  });

  box.querySelectorAll("[data-expand]").forEach(el=>{
    el.addEventListener("click",()=>{
      const key=el.dataset.expand;
      if(expanded.has(key))expanded.delete(key);
      else expanded.add(key);
      renderAccounts();
    });
  });
}

function renderTrades(list){
  const box=document.getElementById("trades");
  if(!list.length){
    box.innerHTML='<div class="empty">거래 데이터 대기 중...</div>';
    return;
  }

  box.innerHTML=list.map(t=>{
    const d=new Date(t.time);
    return '<div class="trade">' +
      '<div class="time">'+d.toLocaleTimeString("ko-KR")+'</div>' +
      '<div class="items">'+safe(t.from)+' → '+safe(t.to)+'<br>'+safe(t.items)+'</div>' +
      '<div class="to">'+d.toLocaleDateString("ko-KR")+'</div>' +
    '</div>';
  }).join("");
}

async function update(){
  try{
    const response=await fetch("/api/track2/dashboard",{cache:"no-store"});
    if(!response.ok)throw new Error("API error");
    const data=await response.json();

    document.getElementById("connection").textContent="연결됨";
    document.getElementById("online").textContent=data.online;
    document.getElementById("total").textContent=data.total;
    document.getElementById("updated").textContent=new Date(data.updated).toLocaleTimeString("ko-KR");

    types.forEach(type=>{
      const info=data.summary[type];
      document.getElementById(type).textContent=info.total.toLocaleString();

      const canvasId="chart-"+type;
      let el=document.getElementById(canvasId);

      if(!el){
        const card=document.createElement("div");
        card.className="chart";
        card.innerHTML='<div class="chart-head"><span>'+type+'</span><b id="rate-'+type+'">0/h</b></div><canvas id="'+canvasId+'"></canvas>';
        document.getElementById("charts").appendChild(card);
        el=document.getElementById(canvasId);
      }

      document.getElementById("rate-"+type).textContent=info.hourly.toLocaleString()+"/h";
      drawChart(el,info.chart);
    });

    latest=data.accounts;
    renderAccounts();
    renderTrades(data.trades);
  }catch(e){
    document.getElementById("connection").textContent="연결 오류";
  }
}

document.getElementById("search").addEventListener("input",renderAccounts);

document.getElementById("selectAll").addEventListener("click",()=>{
  const query=document.getElementById("search").value.toLowerCase();
  latest.filter(a=>{
    const text=[a.player,a.device,a.user_id,...Object.keys(a.materials||{}),...Object.keys(a.fruits||{})].join(" ").toLowerCase();
    return text.includes(query);
  }).forEach(a=>selected.add(a.device+":"+a.user_id));
  renderAccounts();
});

document.getElementById("deleteSelected").addEventListener("click",async()=>{
  if(!selected.size)return alert("삭제할 계정을 선택해 주세요.");
  if(!confirm(selected.size+"개 계정을 삭제할까요?"))return;

  await fetch("/api/track2/accounts/delete",{
    method:"POST",
    headers:{"Content-Type":"application/json"},
    body:JSON.stringify({keys:Array.from(selected)})
  });

  selected.clear();
  update();
});

update();
setInterval(update,2000);
</script>
</body>
</html>`);
});

app.listen(PORT, "0.0.0.0", () => {
  console.log("Lucus Track V2 running on port " + PORT);
});
