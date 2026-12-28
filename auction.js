// Shared by auction-admin.html and auction-view.html. All rules are enforced in the database.
(function () {
  const db = supabase.createClient("https://izcmltsynxecmvwpvpwf.supabase.co", "sb_publishable_bsOWgTYMvizka3LfftaIYg_naJI0ukF",
    { auth: { persistSession: true, autoRefreshToken: true, storageKey: "hbpl-auth-session" } });
  const PURSE = 28000, MAX = 11, BASE = 700, STEP = 100;
  const isAdmin = document.body.dataset.page === "admin";
  const app = document.getElementById("app"), msg = document.getElementById("msg");
  let S = null, tab = "A", busy = false, online = true, shown = "", photo = { path: null, url: "", at: 0 };
  let queue = [], thumbs = {}, thumbsAt = 0;

  const esc = t => String(t ?? "").replace(/[&<>"']/g, c => "&#" + c.charCodeAt(0) + ";");
  const rs = n => "₹" + Number(n).toLocaleString("en-IN");
  const say = t => { msg.textContent = t || ""; };
  const team = slot => S.teams.find(t => t.slot === slot);
  const FACE = '<svg preserveAspectRatio="xMidYMid slice" viewBox="0 0 100 100"><rect width="100" height="100" fill="#1d4233"/><circle cx="50" cy="38" r="17" fill="#5f8a76"/><path d="M16 100c3-28 18-40 34-40s31 12 34 40z" fill="#5f8a76"/></svg>';
  const btn = (a, label, cls, off) => `<button data-a="${a}" class="${cls || ""}" ${off ? "disabled" : ""}>${label}</button>`;

  async function load() {
    const { data, error } = await db.rpc("auction_snapshot");
    online = !error;
    if (error) return draw();
    if (S && data.version < S.version) return;
    const changed = S && data.version !== S.version;
    S = data;
    if (changed && tab === "Q" && !busy) await loadQueue();
    const path = S.status !== "ready" && S.player ? S.player.photo : null;
    if (path !== photo.path || (path && (!photo.url || Date.now() - photo.at > 3000000))) {
      let url = "";
      if (path) url = (await db.storage.from("registration-photos").createSignedUrl(path, 3600)).data?.signedUrl || "";
      photo = { path, url, at: Date.now() };
    }
    draw();
  }

  async function loadQueue() {
    const { data, error } = await db.rpc("auction_queue");
    if (error) return say(error.message);
    queue = data;
    if (Date.now() - thumbsAt > 3000000) { thumbs = {}; thumbsAt = Date.now(); }
    const need = queue.map(q => q.photo).filter(path => path && !thumbs[path]);
    if (need.length) {
      const res = await db.storage.from("registration-photos").createSignedUrls(need, 3600);
      (res.data || []).forEach(x => { if (x.signedUrl) thumbs[x.path] = x.signedUrl; });
    }
  }

  function queueHtml() {
    let n = 0;
    const open = S.status === "live" || S.status === "paused";
    return `<h2>Player queue</h2><input id="find" placeholder="Search name or ID" aria-label="Search name or ID">` + queue.map(q => {
      const waiting = q.status === "waiting", pos = waiting ? ++n : 0;
      const label = { current: "On screen", waiting: q.again ? "Waiting (second round)" : "Waiting", sold: "Sold", unsold: "Unsold" }[q.status];
      return `<div class="card q" data-find="${esc((q.name + " " + q.uid).toLowerCase())}"><div class="qrow">${thumbs[q.photo] ? `<img src="${esc(thumbs[q.photo])}" alt="" loading="lazy">` : "<span></span>"}<div><b>${waiting ? pos + ". " : ""}${esc(q.name)}</b><small>${esc(q.uid)} · ${label}</small></div></div>` +
        (waiting ? `<div class="row">${`<button data-a="move" data-u="${esc(q.uid)}" data-x="${pos - 1}" aria-label="Move up" ${busy || pos === 1 ? "disabled" : ""}>▲</button>`}<button data-a="move" data-u="${esc(q.uid)}" data-x="${pos + 1}" aria-label="Move down" ${busy ? "disabled" : ""}>▼</button><button data-a="moveto" data-u="${esc(q.uid)}" ${busy ? "disabled" : ""}>Set No.</button><button class="gold" data-a="show" data-u="${esc(q.uid)}" ${busy || !open || (S.lead && !S.result) ? "disabled" : ""}>Show Now</button></div>` : "") + "</div>";
    }).join("") + (S.lead && !S.result ? "<small>Clear the bid to change the player on screen.</small>" : "");
  }

  function filter() {
    const t = (document.getElementById("find")?.value || "").trim().toLowerCase();
    app.querySelectorAll(".q").forEach(el => { el.hidden = !el.dataset.find.includes(t); });
  }

  function draw() {
    if (!S) { app.innerHTML = `<div class="card">${online ? "Loading..." : "No connection. Retrying..."}</div>`; return; }
    const live = S.status === "live", done = S.status === "done", ready = S.status === "ready", p = S.player;
    const state = !online ? "⚠️ OFFLINE (data may be old)" : { ready: "⏳ Starting soon", live: "🔴 LIVE", paused: "⏸️ PAUSED", done: "🏁 Auction finished" }[S.status];
    let h = `<div class="stats"><div><b>${S.total}</b><small>Total players</small></div><div><b>${p && !ready ? p.number : "–"}</b><small>Current player no.</small></div><div><b>${S.sales.length}</b><small>Sold</small></div><div><b>${S.total - S.sales.length - S.unsold}</b><small>Remaining</small></div></div>`;
    h += `<div class="row">${btn("tabA", isAdmin ? "Control" : "Live", tab === "A" ? "on" : "")}${btn("tabR", "Record", tab === "R" ? "on" : "")}${isAdmin ? btn("tabQ", "Queue", tab === "Q" ? "on" : "") : ""}</div>`;
    if (tab === "R") {
      h += "<h2>Purchase record</h2><div class='card'>" + (S.sales.length
        ? "<table><tr><th>Player</th><th>Team</th><th>Price</th></tr>" + S.sales.map(x => `<tr><td>${esc(x.name)}<small>${esc(x.uid)}</small></td><td>${esc(team(x.slot).name)}</td><td>${rs(x.price)}</td></tr>`).join("") + "</table>"
        : "No player has been sold yet.") + "</div><h2>Team-wise squad</h2>";
      h += S.teams.map(t => `<div class="card"><b>${esc(t.name)}</b><small>${t.count}/${MAX} players · Spent ${rs(t.spent)} · Left ${rs(PURSE - t.spent)}</small>${S.sales.filter(x => x.slot === t.slot).map(x => `<div>${esc(x.name)} — ${rs(x.price)}</div>`).join("")}</div>`).join("");
    } else if (tab === "Q") {
      h += queueHtml();
    } else {
      const res = p && !ready ? S.result : null;
      const sale = res === "sold" ? S.sales.find(x => x.uid === p.uid) : null;
      const price = rs(sale ? sale.price : S.lead ? S.bid : BASE);
      h += `<div class="card center hero ${sale ? "win" : ""}">`;
      if (p && !ready) {
        const place = [p.village, p.district].filter(Boolean).join(", ");
        h += `<div class="pic">${photo.url ? `<img src="${esc(photo.url)}" alt="${esc(p.name)}">` : FACE}<div class="stamp ${online ? res || S.status : "paused"}">${res && online ? res.toUpperCase() : state}</div><div class="name">${esc(p.name)}<div class="uid">${esc(p.uid)}</div></div></div>
          <div class="row"><div class="chip">${esc(p.role)}${p.again && !res ? " · Second round" : ""}</div>${place ? `<div class="chip">📍 ${esc(place)}</div>` : ""}</div>
          <div class="bidbox"><small>${sale ? "SOLD PRICE" : "CURRENT BID"}</small><div class="price">${price}</div><small>Base price ${rs(BASE)}</small></div>`;
        if (sale) h += `<div class="congrats"><strong>🎉 Congratulations! 🎉</strong><b>${esc(team(sale.slot).name)}</b><span>${esc(p.name)} bought for ${price} — welcome to your team!</span></div>`;
        else h += `<div class="lead2">${res ? "Player UNSOLD" : S.lead ? "Leading: <b>" + esc(team(S.lead).name) + "</b>" : "No bids yet"}</div>`;
        if (res) h += isAdmin ? `<div class="row">${btn("next", "Next Player ▶", "next", busy)}</div>` : "<small>⏳ Next player coming soon...</small>";
      } else h += `<b>${state}</b>`;
      h += "</div>";
      if (isAdmin) {
        const next = S.lead ? S.bid + STEP : BASE;
        if (ready) h += `<div class="row">${btn("start", "▶ Start Auction", "gold", busy)}</div>`;
        else if (!done) {
          h += `<h2>Tap a team · next bid ${rs(next)}</h2><div class="grid">` + S.teams.map(t =>
            `<button data-a="bid" data-x="${t.slot}" class="${S.lead === t.slot ? "lead" : ""}" ${busy || !live || S.result || t.count >= MAX || PURSE - t.spent < next ? "disabled" : ""}>${esc(t.name)}<small>${rs(PURSE - t.spent)} · ${t.count}/${MAX}</small></button>`).join("") + "</div>";
          h += `<div class="row">${btn("sold", "SOLD", "gold", busy || !live || !S.lead || S.result)}${btn("unsold", "UNSOLD", "no", busy || !live || S.result)}</div>
            <div class="row">${btn(live ? "pause" : "resume", live ? "Pause" : "Resume", "", busy)}${btn("less", "−₹100", "", busy || !live || !S.lead || S.result)}${btn("clear", "Clear Bid", "", busy || !live || !S.lead || S.result)}</div>`;
        }
        if (!ready) h += `<div class="row">${btn("undo", "Undo", "", busy)}${btn("reset", "Reset Auction", "", busy)}</div>`;
        h += `<h2>Rename team</h2><div class="card"><select id="sel" aria-label="Select team">${S.teams.map(t => `<option value="${t.slot}">${esc(t.name)}</option>`).join("")}</select><input id="nm" maxlength="30" placeholder="New name" aria-label="New name"><div class="row">${btn("rename", "Save Name", "gold", busy)}</div></div>`;
      }
      h += "<h2>Team Purse</h2><div class='grid'>" + S.teams.map(t => `<div class="tm ${S.lead === t.slot ? "lead" : ""}"><b>${esc(t.name)}</b><small>${rs(PURSE - t.spent)} · ${t.count}/${MAX}</small></div>`).join("") + "</div>";
    }
    h += isAdmin ? `<div class="row">${btn("logout", "Logout")}</div>` : "";
    if (h === shown) return;
    // keep what the admin is typing while live updates arrive
    const sel = document.getElementById("sel")?.value, nm = document.getElementById("nm"), typed = nm?.value, focused = nm && document.activeElement === nm;
    const find = document.getElementById("find"), term = find?.value || "", finding = find && document.activeElement === find;
    app.innerHTML = shown = h;
    const n2 = document.getElementById("nm");
    if (n2) { if (sel) document.getElementById("sel").value = sel; n2.value = typed || ""; if (focused) n2.focus(); }
    const f2 = document.getElementById("find");
    if (f2) { f2.value = term; if (finding) f2.focus(); filter(); }
  }

  app.addEventListener("input", e => { if (e.target.id === "find") filter(); });

  app.addEventListener("click", async e => {
    const b = e.target.closest("button"); if (!b || b.disabled) return;
    const a = b.dataset.a;
    if (a === "tabA" || a === "tabR") { tab = a.slice(3); return draw(); }
    if (a === "tabQ") { tab = "Q"; await loadQueue(); return draw(); }
    if (a === "logout") { await db.auth.signOut(); location.href = "auction-login.html"; return; }
    if (busy) return;
    if (a === "reset" && !confirm("The whole auction record will be deleted. Reset the auction?")) return;
    if (a === "unsold" && !confirm("Mark this player UNSOLD?")) return;
    if (a === "sold" && !confirm(`${S.player.name} → ${team(S.lead).name}, ${rs(S.bid)}. Mark as SOLD?`)) return;
    const args = { p_action: a, p_version: S.version };
    if (a === "bid") args.p_slot = Number(b.dataset.x);
    if (a === "show") args.p_name = b.dataset.u;
    if (a === "move" || a === "moveto") {
      args.p_action = "move"; args.p_name = b.dataset.u;
      args.p_slot = a === "move" ? Number(b.dataset.x) : parseInt(prompt("Move to which number in the queue?"), 10);
      if (!args.p_slot) return;
    }
    if (a === "rename") {
      args.p_slot = Number(document.getElementById("sel").value);
      args.p_name = document.getElementById("nm").value.trim();
      if (!args.p_name) return say("Enter a new name.");
    }
    busy = true; say(""); draw();
    const { error } = await db.rpc("auction_admin", args);
    if (error) say(error.message); else if (a === "rename") document.getElementById("nm").value = "";
    await load();
    if (tab === "Q") await loadQueue();
    busy = false; draw();
  });

  async function start() {
    if (isAdmin) {
      const { data: { session } } = await db.auth.getSession();
      const ok = session && (await db.rpc("is_hbpl_admin")).data === true;
      if (!ok) { location.replace("auction-login.html"); return; }
    }
    draw();
    await load();
    db.channel("auction").on("postgres_changes", { event: "*", schema: "public", table: "auction_state" }, load).subscribe();
    setInterval(load, 5000); // fallback if the realtime connection drops
  }
  start();
})();
