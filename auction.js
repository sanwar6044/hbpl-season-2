// Shared by auction-admin.html and auction-view.html. All rules are enforced in the database.
(function () {
  const db = supabase.createClient("https://izcmltsynxecmvwpvpwf.supabase.co", "sb_publishable_bsOWgTYMvizka3LfftaIYg_naJI0ukF",
    { auth: { persistSession: true, autoRefreshToken: true, storageKey: "hbpl-auth-session" } });
  const PURSE = 28000, MAX = 11, BASE = 700, STEP = 100;
  const isAdmin = document.body.dataset.page === "admin";
  const app = document.getElementById("app"), msg = document.getElementById("msg");
  let S = null, tab = "A", busy = false, online = true, shown = "", photo = { path: null, url: "", at: 0 };

  const esc = t => String(t ?? "").replace(/[&<>"']/g, c => "&#" + c.charCodeAt(0) + ";");
  const rs = n => "₹" + Number(n).toLocaleString("en-IN");
  const say = t => { msg.textContent = t || ""; };
  const team = slot => S.teams.find(t => t.slot === slot);
  const btn = (a, label, cls, off) => `<button data-a="${a}" class="${cls || ""}" ${off ? "disabled" : ""}>${label}</button>`;

  async function load() {
    const { data, error } = await db.rpc("auction_snapshot");
    online = !error;
    if (error) return draw();
    if (S && data.version < S.version) return;
    S = data;
    const path = S.status !== "ready" && S.player ? S.player.photo : null;
    if (path !== photo.path || (path && (!photo.url || Date.now() - photo.at > 3000000))) {
      let url = "";
      if (path) url = (await db.storage.from("registration-photos").createSignedUrl(path, 3600)).data?.signedUrl || "";
      photo = { path, url, at: Date.now() };
    }
    draw();
  }

  function draw() {
    if (!S) { app.innerHTML = `<div class="card">${online ? "Loading..." : "No connection. Retrying..."}</div>`; return; }
    const live = S.status === "live", done = S.status === "done", ready = S.status === "ready", p = S.player;
    const state = !online ? "⚠️ OFFLINE (data may be old)" : { ready: "⏳ Starting soon", live: "🔴 LIVE", paused: "⏸️ PAUSED", done: "🏁 Auction finished" }[S.status];
    let h = `<div class="stats"><div><b>${S.total}</b><small>Total players</small></div><div><b>${p && !ready ? p.number : "–"}</b><small>Current player no.</small></div><div><b>${S.sales.length}</b><small>Sold</small></div><div><b>${S.total - S.sales.length - S.unsold}</b><small>Remaining</small></div></div>`;
    h += `<div class="row">${btn("tabA", isAdmin ? "Control" : "Live", tab === "A" ? "on" : "")}${btn("tabR", "Record", tab === "R" ? "on" : "")}</div>`;
    if (tab === "R") {
      h += "<h2>Purchase record</h2><div class='card'>" + (S.sales.length
        ? "<table><tr><th>Player</th><th>Team</th><th>Price</th></tr>" + S.sales.map(x => `<tr><td>${esc(x.name)}<small>${esc(x.uid)}</small></td><td>${esc(team(x.slot).name)}</td><td>${rs(x.price)}</td></tr>`).join("") + "</table>"
        : "No player has been sold yet.") + "</div><h2>Team-wise squad</h2>";
      h += S.teams.map(t => `<div class="card"><b>${esc(t.name)}</b><small>${t.count}/${MAX} players · Spent ${rs(t.spent)} · Left ${rs(PURSE - t.spent)}</small>${S.sales.filter(x => x.slot === t.slot).map(x => `<div>${esc(x.name)} — ${rs(x.price)}</div>`).join("")}</div>`).join("");
    } else {
      h += `<div class="card center"><b>${state}</b>`;
      if (p && !ready) h += (photo.url ? `<img class="ph" src="${esc(photo.url)}" alt="${esc(p.name)}">` : `<div class="ph"></div>`) +
        `<div class="name">${esc(p.name)}</div><div class="uid">${esc(p.uid)}</div>${p.village || p.district ? `<div>📍 ${esc([p.village, p.district].filter(Boolean).join(", "))}</div>` : ""}<small>${esc(p.role)} · Base ${rs(BASE)}${p.again ? " · Second round" : ""}</small>
         <div class="price">${rs(S.lead ? S.bid : BASE)}</div><div>${S.lead ? "Leading: <b>" + esc(team(S.lead).name) + "</b>" : "No bids yet"}</div>`;
      h += "</div>";
      if (isAdmin) {
        const next = S.lead ? S.bid + STEP : BASE;
        if (ready) h += `<div class="row">${btn("start", "▶ Start Auction", "gold", busy)}</div>`;
        else if (!done) {
          h += `<h2>Tap a team · next bid ${rs(next)}</h2><div class="grid">` + S.teams.map(t =>
            `<button data-a="bid" data-x="${t.slot}" class="${S.lead === t.slot ? "lead" : ""}" ${busy || !live || S.lead === t.slot || t.count >= MAX || PURSE - t.spent < next ? "disabled" : ""}>${esc(t.name)}<small>${rs(PURSE - t.spent)} · ${t.count}/${MAX}</small></button>`).join("") + "</div>";
          h += `<div class="row">${btn("sold", "SOLD", "gold", busy || !live || !S.lead)}${btn("unsold", "UNSOLD", "", busy || !live)}</div>
            <div class="row">${btn(live ? "pause" : "resume", live ? "Pause" : "Resume", "", busy)}${btn("clear", "Clear Bid", "", busy || !live || !S.lead)}</div>`;
        }
        if (!ready) h += `<div class="row">${btn("undo", "Undo", "", busy)}${btn("reset", "Reset Auction", "", busy)}</div>`;
        h += `<h2>Rename team</h2><div class="card"><select id="sel" aria-label="Select team">${S.teams.map(t => `<option value="${t.slot}">${esc(t.name)}</option>`).join("")}</select><input id="nm" maxlength="30" placeholder="New name" aria-label="New name"><div class="row">${btn("rename", "Save Name", "gold", busy)}</div></div>`;
      }
      h += "<h2>Teams aur purse</h2><div class='grid'>" + S.teams.map(t => `<div class="tm ${S.lead === t.slot ? "lead" : ""}"><b>${esc(t.name)}</b><small>${rs(PURSE - t.spent)} · ${t.count}/${MAX}</small></div>`).join("") + "</div>";
    }
    h += isAdmin ? `<div class="row">${btn("logout", "Logout")}</div>` : "";
    if (h === shown) return;
    // keep what the admin is typing while live updates arrive
    const sel = document.getElementById("sel")?.value, nm = document.getElementById("nm"), typed = nm?.value, focused = nm && document.activeElement === nm;
    app.innerHTML = shown = h;
    const n2 = document.getElementById("nm");
    if (n2) { if (sel) document.getElementById("sel").value = sel; n2.value = typed || ""; if (focused) n2.focus(); }
  }

  app.addEventListener("click", async e => {
    const b = e.target.closest("button"); if (!b || b.disabled) return;
    const a = b.dataset.a;
    if (a === "tabA" || a === "tabR") { tab = a.slice(3); return draw(); }
    if (a === "logout") { await db.auth.signOut(); location.href = "auction-login.html"; return; }
    if (busy) return;
    if (a === "reset" && !confirm("The whole auction record will be deleted. Reset the auction?")) return;
    if (a === "unsold" && !confirm("Mark this player UNSOLD?")) return;
    if (a === "sold" && !confirm(`${S.player.name} → ${team(S.lead).name}, ${rs(S.bid)}. Mark as SOLD?`)) return;
    const args = { p_action: a, p_version: S.version };
    if (a === "bid") args.p_slot = Number(b.dataset.x);
    if (a === "rename") {
      args.p_slot = Number(document.getElementById("sel").value);
      args.p_name = document.getElementById("nm").value.trim();
      if (!args.p_name) return say("Enter a new name.");
    }
    busy = true; say(""); draw();
    const { error } = await db.rpc("auction_admin", args);
    if (error) say(error.message); else if (a === "rename") document.getElementById("nm").value = "";
    await load();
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
