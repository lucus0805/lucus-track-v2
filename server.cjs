
const express = require("express");

const app = express();
const PORT = process.env.PORT || 3000;

// JSON 요청 처리
app.use(express.json({ limit: "1mb" }));

// 계정 데이터 저장소
const accounts = new Map();

// 서버 상태 확인
app.get("/healthz", (req, res) => {
  res.status(200).json({
    status: "ok",
    service: "Lucus Track V2"
  });
});

// 계정 정보 수신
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

    accounts.set(userId, {
      device: String(data.device || "unknown"),
      player: String(data.player),
      user_id: userId,
      sea: Number(data.sea) || 0,
      place_id: Number(data.place_id) || 0,
      job: String(data.job || ""),
      level: Number(data.level) || 0,
      gem: Number(data.gem) || 0,
      beli: Number(data.beli) || 0,
      materials: data.materials || {},
      fruits: data.fruits || {},
      last_seen: Date.now()
    });

    console.log(
      "[TRACK V2] Received:",
      data.player,
      userId
    );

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

// 계정 목록 조회
app.get("/api/track2/accounts", (req, res) => {
  const now = Date.now();

  const result = Array.from(accounts.values()).map(account => ({
    ...account,
    online: now - account.last_seen < 35000
  }));

  res.json({
    success: true,
    total: result.length,
    accounts: result
  });
});

// 대시보드
app.get("/", (req, res) => {
  res.send(`
<!DOCTYPE html>
<html lang="ko">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Lucus Track V2</title>
<style>
body {
  margin: 0;
  padding: 30px;
  background: #101116;
  color: #eee;
  font-family: Arial, sans-serif;
}
h1 { margin-bottom: 8px; }
.sub { color: #999; margin-bottom: 25px; }
.stats {
  display: flex;
  gap: 15px;
  flex-wrap: wrap;
}
.card {
  background: #1c1e27;
  border: 1px solid #30323c;
  border-radius: 12px;
  padding: 20px;
  min-width: 150px;
}
.number {
  font-size: 28px;
  font-weight: bold;
  margin-top: 10px;
}
.accounts {
  margin-top: 25px;
  display: grid;
  grid-template-columns: repeat(auto-fit,minmax(260px,1fr));
  gap: 15px;
}
.account {
  background: #1c1e27;
  border: 1px solid #30323c;
  border-radius: 12px;
  padding: 18px;
}
.online { color: #55dc91; }
.offline { color: #ff7777; }
small { color: #999; }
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
<div class="accounts" id="accounts">
  Loading...
</div>

<script>
async function update() {
  try {
    const response = await fetch("/api/track2/accounts");
    const data = await response.json();

    document.getElementById("total").textContent =
      data.total;

    document.getElementById("online").textContent =
      data.accounts.filter(a => a.online).length;

    const container = document.getElementById("accounts");

    if (!data.accounts.length) {
      container.textContent = "No accounts connected";
      return;
    }

    container.innerHTML = data.accounts.map(a => {
      const safe = value => String(value ?? "")
        .replace(/[&<>"']/g, c => ({
          "&":"&amp;",
          "<":"&lt;",
          ">":"&gt;",
          '"':"&quot;",
          "'":"&#39;"
        })[c]);

      return `
        <div class="account">
          <h3>${safe(a.player)}</h3>
          <div class="${a.online ? "online" : "offline"}">
            ${a.online ? "● Online" : "● Offline"}
          </div>
          <p>Device: ${safe(a.device)}</p>
          <p>User ID: ${safe(a.user_id)}</p>
          <p>Sea: ${safe(a.sea)}</p>
          <p>Level: ${safe(a.level)}</p>
          <p>Gems: ${safe(a.gem)}</p>
          <p>Beli: ${safe(a.beli)}</p>
          <p>Fruits: ${Object.keys(a.fruits || {}).length}</p>
          <p>Materials: ${Object.keys(a.materials || {}).length}</p>
        </div>
      `;
    }).join("");

  } catch (error) {
    document.getElementById("accounts").textContent =
      "Connection error";
  }
}

update();
setInterval(update, 5000);
</script>
</body>
</html>
  `);
});

app.listen(PORT, "0.0.0.0", () => {
  console.log("Lucus Track V2 running on port " + PORT);
});
