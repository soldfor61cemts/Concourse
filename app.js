/* =========================================================
   METRO DE — Interactive Desktop Environment Prototype
   Zero build step. Pure HTML/CSS/JS.
   ========================================================= */

const ACCENTS = [
  { id: "cyan", hex: "#1ba1e2" },
  { id: "cobalt", hex: "#0050ef" },
  { id: "teal", hex: "#00aba9" },
  { id: "emerald", hex: "#008a00" },
  { id: "lime", hex: "#8cbf26" },
  { id: "amber", hex: "#f0a30a" },
  { id: "crimson", hex: "#e51400" },
  { id: "magenta", hex: "#d80073" },
  { id: "violet", hex: "#6a00ff" },
  { id: "steel", hex: "#647687" },
];

const APP_CATALOG = {
  terminal: { id: "terminal", name: "terminal", glyph: ">_", color: "c-dark", desc: "shell & commands" },
  files:    { id: "files",    name: "files",    glyph: "▤",  color: "c-amber", desc: "home directory" },
  music:    { id: "music",    name: "music",    glyph: "♪",  color: "c-magenta", desc: "zune audio player" },
  monitor:  { id: "monitor",  name: "monitor",  glyph: "∿",  color: "c-teal", desc: "cpu, ram & net" },
  notes:    { id: "notes",    name: "notes",    glyph: "✎",  color: "c-cobalt", desc: "quick scratchpad" },
  calendar: { id: "calendar", name: "calendar", glyph: "▦",  color: "c-emerald", desc: "agenda & month" },
  weather:  { id: "weather",  name: "weather",  glyph: "☁",  color: "use-accent", desc: "forecast & sky" },
  mail:     { id: "mail",     name: "mail",     glyph: "✉",  color: "c-crimson", desc: "inbox (4 unread)" },
  settings: { id: "settings", name: "settings", glyph: "⚙",  color: "c-steel", desc: "theme & accent" },
};

const DEFAULT_GROUPS = [
  {
    name: "essentials",
    tiles: [
      { id: "t-mail",     app: "mail",     size: "wide",   color: "c-crimson",  useAccent: false, live: "mail" },
      { id: "t-calendar", app: "calendar", size: "medium", color: "c-emerald",  useAccent: false, live: "calendar" },
      { id: "t-weather",  app: "weather",  size: "medium", color: "use-accent", useAccent: true,  live: "weather" },
      { id: "t-files",    app: "files",    size: "medium", color: "c-amber",    useAccent: false },
      { id: "t-notes",    app: "notes",    size: "medium", color: "c-cobalt",   useAccent: false, live: "notes" },
    ],
  },
  {
    name: "system",
    tiles: [
      { id: "t-terminal", app: "terminal", size: "wide",   color: "c-dark",     useAccent: false, live: "terminal" },
      { id: "t-monitor",  app: "monitor",  size: "wide",   color: "c-teal",     useAccent: false, live: "monitor" },
      { id: "t-settings", app: "settings", size: "medium", color: "c-steel",    useAccent: false },
      { id: "t-ws1",      app: "files",    size: "small",  color: "use-accent", useAccent: true },
      { id: "t-ws2",      app: "notes",    size: "small",  color: "c-violet",   useAccent: false },
      { id: "t-ws3",      app: "weather",  size: "small",  color: "c-lime",     useAccent: false },
      { id: "t-ws4",      app: "mail",     size: "small",  color: "c-magenta",  useAccent: false },
    ],
  },
  {
    name: "media & work",
    tiles: [
      { id: "t-music",    app: "music",    size: "large",  color: "c-magenta",  useAccent: false, live: "music" },
      { id: "t-clock",    app: "calendar", size: "wide",   color: "use-accent", useAccent: true,  live: "clock" },
      { id: "t-term2",    app: "terminal", size: "medium", color: "c-dark",     useAccent: false },
      { id: "t-mon2",     app: "monitor",  size: "medium", color: "c-cobalt",   useAccent: false },
    ],
  },
];

const TRACKS = [
  { title: "midnight transit", artist: "zune collective", album: "neon lines", len: "3:42" },
  { title: "glass horizon", artist: "static mono", album: "flat surfaces", len: "4:15" },
  { title: "cyan pulse", artist: "velvet grid", album: "turnstile", len: "2:58" },
  { title: "panorama drift", artist: "lowkey linux", album: "wayland sessions", len: "5:04" },
];

const state = {
  theme: localStorage.getItem("metro-theme") || "dark",
  accent: localStorage.getItem("metro-accent") || "cyan",
  dense: localStorage.getItem("metro-dense") === "1",
  noMotion: localStorage.getItem("metro-nomotion") === "1",
  workspace: 1,
  view: "start", // start | apps | app
  primaryApp: null,
  secondaryApp: null,
  openApps: [],
  editingTiles: false,
  groups: JSON.parse(localStorage.getItem("metro-groups") || "null") || structuredClone(DEFAULT_GROUPS),
  music: { index: 0, playing: true, progress: 38 },
  cpuHistory: [24, 31, 28, 42, 36, 29, 38, 44, 33, 27, 35, 39],
  ramPct: 48,
  contextTile: null,
  termHistory: [
    "metro shell prototype v0.1 — type <span class='term-accent'>help</span> for commands",
  ],
  notesText: localStorage.getItem("metro-notes") || "metro de ideas:\n- sharp 0px corners, flat surfaces\n- giant lowercase pivot headers\n- live tiles backed by wayland/dbus\n- charms bar for quick system controls",
};

const $ = (id) => document.getElementById(id);

/* =========================================================
   INIT & THEME
   ========================================================= */
function applyPreferences() {
  document.documentElement.setAttribute("data-theme", state.theme);
  document.documentElement.setAttribute("data-accent", state.accent);
  document.body.classList.toggle("dense", state.dense);
  document.body.classList.toggle("no-motion", state.noMotion);
  localStorage.setItem("metro-theme", state.theme);
  localStorage.setItem("metro-accent", state.accent);
  localStorage.setItem("metro-dense", state.dense ? "1" : "0");
  localStorage.setItem("metro-nomotion", state.noMotion ? "1" : "0");
}

function showToast(msg) {
  const el = $("toastBanner");
  el.textContent = msg;
  el.classList.add("show");
  clearTimeout(showToast._t);
  showToast._t = setTimeout(() => el.classList.remove("show"), 2200);
}

/* =========================================================
   CLOCK & LIVE TELEMETRY
   ========================================================= */
function updateClock() {
  const now = new Date();
  const hh = String(now.getHours()).padStart(2, "0");
  const mm = String(now.getMinutes()).padStart(2, "0");
  const timeStr = `${hh}:${mm}`;
  const dateStr = now.toLocaleDateString("en-US", {
    weekday: "long", month: "long", day: "numeric",
  }).toLowerCase();

  $("statusClock").textContent = timeStr;
  $("ccTime").textContent = timeStr;
  $("ccDate").textContent = dateStr;

  document.querySelectorAll("[data-live-time]").forEach((el) => (el.textContent = timeStr));
  document.querySelectorAll("[data-live-date]").forEach((el) => (el.textContent = dateStr));
}

function buildSparklineSVG(data, color = "currentColor") {
  const w = 220, h = 50;
  const step = w / (data.length - 1);
  const pts = data.map((v, i) => `${(i * step).toFixed(1)},${(h - (v / 100) * h).toFixed(1)}`).join(" ");
  const area = `0,${h} ${pts} ${w},${h}`;
  return `<svg class="spark-svg" viewBox="0 0 ${w} ${h}" preserveAspectRatio="none">
    <polygon points="${area}" fill="${color}" fill-opacity="0.22"></polygon>
    <polyline points="${pts}" fill="none" stroke="${color}" stroke-width="2"></polyline>
  </svg>`;
}

function tickTelemetry() {
  const last = state.cpuHistory[state.cpuHistory.length - 1];
  const next = Math.max(8, Math.min(92, Math.round(last + (Math.random() - 0.48) * 18)));
  state.cpuHistory.shift();
  state.cpuHistory.push(next);
  state.ramPct = Math.max(32, Math.min(82, state.ramPct + Math.round((Math.random() - 0.5) * 3)));

  document.querySelectorAll("[data-live-cpu]").forEach((el) => (el.textContent = `${next}%`));
  document.querySelectorAll("[data-live-ram]").forEach((el) => (el.textContent = `${state.ramPct}%`));
  document.querySelectorAll("[data-live-spark]").forEach((el) => {
    el.innerHTML = buildSparklineSVG(state.cpuHistory, "#ffffff");
  });

  if (state.music.playing) {
    state.music.progress = (state.music.progress + 1.2) % 100;
    document.querySelectorAll("[data-music-bar]").forEach((el) => {
      el.style.width = `${state.music.progress.toFixed(1)}%`;
    });
  }
}

/* =========================================================
   TILE RENDERING (Live Tiles + Panorama)
   ========================================================= */
function liveTileInnerHTML(tile) {
  const app = APP_CATALOG[tile.app];
  const now = new Date();
  const hh = String(now.getHours()).padStart(2, "0");
  const mm = String(now.getMinutes()).padStart(2, "0");
  const track = TRACKS[state.music.index];

  if (tile.size === "small") {
    return `<div class="tile-icon">${app.glyph}</div>`;
  }

  switch (tile.live) {
    case "weather":
      return `
        <div class="tile-slides">
          <div class="tile-slide active">
            <div class="tile-kicker">local sky</div>
            <div>
              <div class="tile-big">22°</div>
              <div class="tile-sub">partly cloudy · hi 25° lo 16°</div>
            </div>
          </div>
          <div class="tile-slide">
            <div class="tile-kicker">tonight</div>
            <div class="tile-headline">clear breeze &amp; low humidity</div>
            <div class="tile-sub">wind 9 km/h · uv 0</div>
          </div>
        </div>
        <div class="tile-label">weather</div>`;

    case "calendar":
      return `
        <div class="tile-slides">
          <div class="tile-slide active">
            <div class="tile-kicker">${now.toLocaleDateString("en-US", { weekday: "long" }).toLowerCase()}</div>
            <div class="tile-big">${now.getDate()}</div>
            <div class="tile-sub">design sprint · 16:00</div>
          </div>
          <div class="tile-slide">
            <div class="tile-kicker">up next</div>
            <div class="tile-headline">prototype metro shell layout</div>
            <div class="tile-sub">today · 16:00 – 17:30</div>
          </div>
        </div>`;

    case "mail":
      return `
        <div class="tile-slides">
          <div class="tile-slide active">
            <div class="tile-kicker">inbox · 4 unread</div>
            <div class="tile-headline">wayland compositor notes</div>
            <div class="tile-sub">layer-shell makes the charms bar and start overlay trivial to build...</div>
          </div>
          <div class="tile-slide">
            <div class="tile-kicker">inbox · 2m ago</div>
            <div class="tile-headline">typography spec updated</div>
            <div class="tile-sub">switched display headers to light 200 with tight tracking</div>
          </div>
        </div>
        <div class="tile-label">mail</div>
        <div class="tile-badge">4</div>`;

    case "music":
      return `
        <div class="tile-slides">
          <div class="tile-slide active" style="justify-content:space-between;">
            <div style="display:flex;justify-content:space-between;align-items:flex-start;">
              <div class="tile-kicker">now playing · zune</div>
              <div class="eq-bars ${state.music.playing ? "" : "paused"}"><i></i><i></i><i></i><i></i><i></i></div>
            </div>
            <div>
              <div class="tile-big" style="font-size:38px;margin-bottom:4px;">${track.title}</div>
              <div class="tile-sub">${track.artist} — ${track.album}</div>
              <div class="tile-progress"><i data-music-bar style="width:${state.music.progress}%"></i></div>
            </div>
          </div>
        </div>
        <div class="tile-label">music</div>`;

    case "monitor":
      return `
        <div class="tile-slides">
          <div class="tile-slide active">
            <div style="display:flex;justify-content:space-between;align-items:baseline;">
              <div class="tile-kicker">cpu · ram <span data-live-ram>${state.ramPct}%</span></div>
              <div class="tile-big" style="font-size:32px;" data-live-cpu>${state.cpuHistory.at(-1)}%</div>
            </div>
            <div data-live-spark>${buildSparklineSVG(state.cpuHistory, "#ffffff")}</div>
          </div>
        </div>
        <div class="tile-label">monitor</div>`;

    case "terminal":
      return `
        <div class="tile-slides">
          <div class="tile-slide active" style="font-family:var(--font-mono);font-size:12px;">
            <div style="color:var(--accent);">voidxd@metro:~$ neofetch</div>
            <div style="opacity:0.8;line-height:1.5;">
              os: metro concept<br/>
              wm: wayland + layer-shell<br/>
              accent: ${state.accent}
            </div>
          </div>
        </div>
        <div class="tile-label">terminal</div>`;

    case "clock":
      return `
        <div class="tile-slides">
          <div class="tile-slide active">
            <div class="tile-kicker" data-live-date>${now.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" }).toLowerCase()}</div>
            <div class="tile-big" data-live-time>${hh}:${mm}</div>
            <div class="tile-sub">workspace ${state.workspace} · ready</div>
          </div>
        </div>`;

    case "notes":
      return `
        <div class="tile-slides">
          <div class="tile-slide active">
            <div class="tile-kicker">notes</div>
            <div class="tile-sub" style="opacity:0.95;">${(state.notesText.split("\n")[1] || state.notesText).slice(0, 60)}</div>
          </div>
        </div>`;

    default:
      return `
        <div class="tile-icon">${app.glyph}</div>
        <div class="tile-label">${app.name}</div>`;
  }
}

function renderStartTiles() {
  const container = $("tilePanorama");
  container.innerHTML = "";
  let idx = 0;

  state.groups.forEach((group, gIdx) => {
    const groupEl = document.createElement("div");
    groupEl.className = "tile-group";
    groupEl.dataset.group = gIdx;

    const label = document.createElement("div");
    label.className = "group-label";
    label.textContent = group.name;
    groupEl.appendChild(label);

    const grid = document.createElement("div");
    grid.className = "tile-grid";

    group.tiles.forEach((tile) => {
      const el = document.createElement("button");
      el.className = `tile size-${tile.size} ${tile.useAccent ? "use-accent" : tile.color}`;
      el.dataset.tileId = tile.id;
      el.style.animationDelay = `${Math.min(idx * 35, 420)}ms`;
      el.innerHTML = liveTileInnerHTML(tile);

      // Authentic WP 3D edge-tilt press feedback
      el.addEventListener("pointerdown", (e) => {
        const r = el.getBoundingClientRect();
        const px = (e.clientX - r.left) / r.width - 0.5;
        const py = (e.clientY - r.top) / r.height - 0.5;
        el.style.transform = `perspective(500px) rotateY(${px * 10}deg) rotateX(${-py * 10}deg) scale(0.97)`;
      });
      const resetTilt = () => { el.style.transform = ""; };
      el.addEventListener("pointerup", resetTilt);
      el.addEventListener("pointerleave", resetTilt);

      el.addEventListener("click", (e) => {
        if (state.editingTiles) {
          openTileMenu(e, tile, gIdx);
          return;
        }
        launchApp(tile.app);
      });

      el.addEventListener("contextmenu", (e) => {
        e.preventDefault();
        openTileMenu(e, tile, gIdx);
      });

      grid.appendChild(el);
      idx++;
    });

    groupEl.appendChild(grid);
    container.appendChild(groupEl);
  });
}

function cycleLiveSlides() {
  document.querySelectorAll(".tile-slides").forEach((wrap) => {
    const slides = [...wrap.querySelectorAll(".tile-slide")];
    if (slides.length < 2) return;
    if (Math.random() > 0.45) return; // staggered natural timing
    const activeIdx = slides.findIndex((s) => s.classList.contains("active"));
    const nextIdx = (activeIdx + 1) % slides.length;
    const cur = slides[activeIdx];
    const nxt = slides[nextIdx];
    cur.classList.remove("active");
    cur.classList.add("exit");
    nxt.classList.remove("exit");
    void nxt.offsetWidth;
    nxt.classList.add("active");
    setTimeout(() => cur.classList.remove("exit"), 550);
  });
}

function saveGroups() {
  localStorage.setItem("metro-groups", JSON.stringify(state.groups));
}

/* =========================================================
   TILE CONTEXT MENU
   ========================================================= */
function openTileMenu(e, tile, groupIdx) {
  state.contextTile = { tile, groupIdx };
  const menu = $("tileMenu");
  $("tileMenuTitle").textContent = `${APP_CATALOG[tile.app].name} tile`;
  menu.style.left = `${Math.min(e.clientX, window.innerWidth - 220)}px`;
  menu.style.top = `${Math.min(e.clientY, window.innerHeight - 280)}px`;
  menu.classList.add("open");
}

function closeTileMenu() {
  $("tileMenu").classList.remove("open");
  state.contextTile = null;
}

$("tileMenu").addEventListener("click", (e) => {
  const btn = e.target.closest(".tm-btn");
  if (!btn || !state.contextTile) return;
  const { tile, groupIdx } = state.contextTile;
  const act = btn.dataset.action;

  if (act.startsWith("size-")) {
    tile.size = act.replace("size-", "");
    showToast(`resized ${tile.app} → ${tile.size}`);
  } else if (act === "toggle-accent") {
    tile.useAccent = !tile.useAccent;
  } else if (act === "snap-open") {
    launchApp(tile.app, true);
    closeTileMenu();
    return;
  } else if (act === "unpin") {
    state.groups[groupIdx].tiles = state.groups[groupIdx].tiles.filter((t) => t.id !== tile.id);
    showToast(`unpinned ${tile.app}`);
  }
  saveGroups();
  renderStartTiles();
  closeTileMenu();
});

/* =========================================================
   VIEW NAVIGATION & WORKSPACES
   ========================================================= */
function setView(viewName) {
  state.view = viewName;
  ["viewStart", "viewApps", "viewApp"].forEach((id) => $(id).classList.remove("active"));
  if (viewName === "start") $("viewStart").classList.add("active");
  if (viewName === "apps") {
    $("viewApps").classList.add("active");
    renderAllApps($("appsFilter").value);
  }
  if (viewName === "app") $("viewApp").classList.add("active");

  $("btnStart").classList.toggle("active", viewName === "start");
  $("btnApps").classList.toggle("active", viewName === "apps");
  closeCharms();
  closeOverlay();
}

function setWorkspace(num) {
  state.workspace = num;
  document.querySelectorAll(".ws-btn").forEach((b) => b.classList.toggle("active", Number(b.dataset.ws) === num));
  $("profileSub").textContent = `workspace ${num} · arch linux`;
  showToast(`switched to workspace ${num}`);
  renderStartTiles();
}

function launchApp(appId, asSnap = false) {
  if (!APP_CATALOG[appId]) return;
  if (!state.openApps.includes(appId)) state.openApps.push(appId);

  if (asSnap && state.primaryApp && state.primaryApp !== appId) {
    state.secondaryApp = appId;
  } else if (!asSnap) {
    state.primaryApp = appId;
  } else {
    state.primaryApp = appId;
    state.secondaryApp = state.secondaryApp || "notes";
  }

  renderAppShell();
  renderSwitcher();
  setView("app");
}

function renderAppShell() {
  const snap = $("snapContainer");
  snap.classList.toggle("snapped", Boolean(state.secondaryApp));

  if (state.primaryApp) {
    $("primaryChromeTitle").textContent = APP_CATALOG[state.primaryApp].name;
    renderAppBody(state.primaryApp, $("primaryBody"));
  }
  if (state.secondaryApp) {
    $("secondaryChromeTitle").textContent = `${APP_CATALOG[state.secondaryApp].name} (snapped)`;
    renderAppBody(state.secondaryApp, $("secondaryBody"));
  }
}

function renderSwitcher() {
  const list = $("switcherList");
  if (!state.openApps.length) {
    list.innerHTML = `<div style="font-size:12px;color:#666;">no open apps</div>`;
    return;
  }
  list.innerHTML = state.openApps.map((id) => {
    const a = APP_CATALOG[id];
    return `<button class="switcher-card" data-open="${id}">
      <div class="switcher-card-title">${a.glyph} &nbsp;${a.name}</div>
      <div class="switcher-card-sub">${a.desc}</div>
    </button>`;
  }).join("");
  list.querySelectorAll(".switcher-card").forEach((b) => {
    b.addEventListener("click", () => {
      launchApp(b.dataset.open);
      $("appSwitcher").classList.remove("open");
    });
  });
}

/* =========================================================
   ALL APPS JUMP LIST
   ========================================================= */
function renderAllApps(filter = "") {
  const q = filter.trim().toLowerCase();
  const apps = Object.values(APP_CATALOG)
    .filter((a) => !q || a.name.includes(q) || a.desc.includes(q))
    .sort((a, b) => a.name.localeCompare(b.name));

  const grid = $("appsGrid");
  grid.innerHTML = "";
  let lastLetter = "";

  apps.forEach((app) => {
    const letter = app.name[0];
    if (letter !== lastLetter) {
      lastLetter = letter;
      const hdr = document.createElement("div");
      hdr.className = "app-letter-header";
      hdr.textContent = letter;
      grid.appendChild(hdr);
    }
    const row = document.createElement("button");
    row.className = "app-row";
    const bgClass = app.color === "use-accent" ? "background:var(--accent);" : `background:${appBgHex(app.color)};`;
    row.innerHTML = `
      <div class="app-row-icon" style="${bgClass}">${app.glyph}</div>
      <div>
        <div class="app-row-name">${app.name}</div>
        <div class="app-row-desc">${app.desc}</div>
      </div>`;
    row.addEventListener("click", () => launchApp(app.id));
    grid.appendChild(row);
  });
}

function appBgHex(c) {
  const map = {
    "c-dark": "#222", "c-cobalt": "#0050ef", "c-teal": "#00aba9",
    "c-emerald": "#008a00", "c-amber": "#b87300", "c-crimson": "#e51400",
    "c-magenta": "#d80073", "c-violet": "#6a00ff", "c-steel": "#647687",
  };
  return map[c] || "#1ba1e2";
}

/* =========================================================
   BUILT-IN SIMULATED APPS
   ========================================================= */
function renderAppBody(appId, container) {
  switch (appId) {
    case "terminal": return renderTerminal(container);
    case "files":    return renderFiles(container);
    case "music":    return renderMusic(container);
    case "monitor":  return renderMonitor(container);
    case "notes":    return renderNotes(container);
    case "calendar": return renderCalendar(container);
    case "weather":  return renderWeather(container);
    case "mail":     return renderMail(container);
    case "settings": return renderSettings(container);
  }
}

function renderTerminal(c) {
  c.innerHTML = `
    <div class="pivot-title">terminal</div>
    <div class="term-wrap">
      <div class="term-out" id="termOut">${state.termHistory.join("\n")}</div>
      <div class="term-input-row">
        <span class="term-prompt">voidxd@metro:~$</span>
        <input class="term-input" id="termInput" type="text" autocomplete="off" spellcheck="false" />
      </div>
    </div>`;
  const inp = c.querySelector("#termInput");
  const out = c.querySelector("#termOut");
  inp.focus();
  inp.addEventListener("keydown", (e) => {
    if (e.key !== "Enter") return;
    const cmd = inp.value.trim();
    inp.value = "";
    state.termHistory.push(`<span class="term-accent">voidxd@metro:~$</span> ${cmd}`);
    const parts = cmd.split(/\s+/);
    const base = parts[0];
    if (base === "help") {
      state.termHistory.push("commands: help, neofetch, ls, date, whoami, theme dark|light, accent <name>, open <app>, clear");
    } else if (base === "clear") {
      state.termHistory = [];
    } else if (base === "whoami") {
      state.termHistory.push("voidxd");
    } else if (base === "date") {
      state.termHistory.push(new Date().toString().toLowerCase());
    } else if (base === "ls") {
      state.termHistory.push("desktop  documents  modeling  music  pictures  projects");
    } else if (base === "neofetch") {
      state.termHistory.push(
        `<span class="term-accent">  ███ ███</span>   os      metro concept (linux target)\n` +
        `<span class="term-accent">  ███ ███</span>   shell   metro-html-proto v0.1\n` +
        `<span class="term-accent">  </span>          theme   ${state.theme} / ${state.accent}\n` +
        `            ws      workspace ${state.workspace}`
      );
    } else if (base === "theme" && (parts[1] === "dark" || parts[1] === "light")) {
      state.theme = parts[1];
      applyPreferences();
      state.termHistory.push(`theme set to ${state.theme}`);
    } else if (base === "accent" && ACCENTS.some((a) => a.id === parts[1])) {
      state.accent = parts[1];
      applyPreferences();
      state.termHistory.push(`accent set to ${state.accent}`);
    } else if (base === "open" && APP_CATALOG[parts[1]]) {
      state.termHistory.push(`opening ${parts[1]}...`);
      launchApp(parts[1]);
      return;
    } else if (cmd) {
      state.termHistory.push(`command not found: ${base} (try 'help')`);
    }
    out.innerHTML = state.termHistory.join("\n");
    out.scrollTop = out.scrollHeight;
  });
}

function renderFiles(c) {
  const dirs = {
    home: [
      { n: "desktop", m: "4 items", g: "▭" },
      { n: "documents", m: "12 items", g: "▤" },
      { n: "projects", m: "8 items", g: "◧" },
      { n: "music", m: "4 tracks", g: "♪" },
      { n: "pictures", m: "24 items", g: "◫" },
      { n: "notes.md", m: "2 kb", g: "✎" },
    ],
    projects: [
      { n: "METRO", m: "html prototype", g: "⊞" },
      { n: "wayland-shell", m: "concept notes", g: ">_" },
      { n: "theme-spec", m: "tokens & grid", g: "◈" },
    ],
  };
  let tab = "home";
  const draw = () => {
    c.innerHTML = `
      <div class="pivot-title">files</div>
      <div class="pivot-tabs">
        ${["home", "projects"].map((t) => `<button class="pivot-tab ${t === tab ? "active" : ""}" data-t="${t}">${t}</button>`).join("")}
      </div>
      <div class="files-grid">
        ${dirs[tab].map((f) => `<div class="file-tile"><div class="file-glyph">${f.g}</div><div class="file-name">${f.n}</div><div class="file-meta">${f.m}</div></div>`).join("")}
      </div>`;
    c.querySelectorAll(".pivot-tab").forEach((b) => b.addEventListener("click", () => { tab = b.dataset.t; draw(); }));
  };
  draw();
}

function renderMusic(c) {
  const t = TRACKS[state.music.index];
  c.innerHTML = `
    <div class="pivot-title">music</div>
    <div class="music-hero">
      <div class="album-art">
        <div class="eq-bars ${state.music.playing ? "" : "paused"}" style="margin-bottom:auto;"><i></i><i></i><i></i><i></i><i></i></div>
        <div style="font-size:11px;opacity:0.8;">${t.album}</div>
        <div style="font-size:20px;font-weight:300;">${t.artist}</div>
      </div>
      <div style="flex:1;min-width:220px;">
        <div class="music-meta-title">${t.title}</div>
        <div class="music-meta-artist">${t.artist} · ${t.album}</div>
        <div class="tile-progress" style="background:var(--border);margin-bottom:18px;">
          <i data-music-bar style="background:var(--accent);width:${state.music.progress}%"></i>
        </div>
        <div class="music-controls">
          <button class="metro-btn" id="mPrev">← prev</button>
          <button class="metro-btn primary" id="mPlay">${state.music.playing ? "pause" : "play"}</button>
          <button class="metro-btn" id="mNext">next →</button>
        </div>
      </div>
    </div>
    <div class="track-list">
      ${TRACKS.map((tr, i) => `
        <button class="track-row ${i === state.music.index ? "active" : ""}" data-i="${i}">
          <span>${tr.title} <span style="color:var(--fg-muted);font-weight:300;">— ${tr.artist}</span></span>
          <span>${tr.len}</span>
        </button>`).join("")}
    </div>`;
  c.querySelector("#mPlay").addEventListener("click", () => {
    state.music.playing = !state.music.playing;
    renderMusic(c);
    renderStartTiles();
  });
  c.querySelector("#mPrev").addEventListener("click", () => {
    state.music.index = (state.music.index - 1 + TRACKS.length) % TRACKS.length;
    state.music.progress = 0;
    renderMusic(c);
    renderStartTiles();
  });
  c.querySelector("#mNext").addEventListener("click", () => {
    state.music.index = (state.music.index + 1) % TRACKS.length;
    state.music.progress = 0;
    renderMusic(c);
    renderStartTiles();
  });
  c.querySelectorAll(".track-row").forEach((b) => b.addEventListener("click", () => {
    state.music.index = Number(b.dataset.i);
    state.music.progress = 0;
    state.music.playing = true;
    renderMusic(c);
    renderStartTiles();
  }));
}

function renderMonitor(c) {
  c.innerHTML = `
    <div class="pivot-title">monitor</div>
    <div class="stat-grid">
      <div class="stat-card">
        <div class="stat-label">cpu usage</div>
        <div class="stat-value" data-live-cpu>${state.cpuHistory.at(-1)}%</div>
        ${buildSparklineSVG(state.cpuHistory, "var(--accent)")}
      </div>
      <div class="stat-card">
        <div class="stat-label">memory</div>
        <div class="stat-value" data-live-ram>${state.ramPct}%</div>
        <div class="tile-sub" style="color:var(--fg-muted);">7.6 / 16.0 gib used</div>
      </div>
      <div class="stat-card">
        <div class="stat-label">network</div>
        <div class="stat-value">14<span style="font-size:18px;">mb/s</span></div>
        <div class="tile-sub" style="color:var(--fg-muted);">wlan0 · connected</div>
      </div>
    </div>`;
}

function renderNotes(c) {
  c.innerHTML = `
    <div class="pivot-title">notes</div>
    <textarea class="notes-area" id="notesArea" placeholder="write something...">${state.notesText}</textarea>
    <div style="margin-top:8px;font-size:12px;color:var(--fg-muted);">saved automatically to localStorage</div>`;
  c.querySelector("#notesArea").addEventListener("input", (e) => {
    state.notesText = e.target.value;
    localStorage.setItem("metro-notes", state.notesText);
  });
}

function renderCalendar(c) {
  const now = new Date();
  const y = now.getFullYear(), m = now.getMonth(), today = now.getDate();
  const firstDay = new Date(y, m, 1).getDay();
  const days = new Date(y, m + 1, 0).getDate();
  const monthName = now.toLocaleDateString("en-US", { month: "long", year: "numeric" }).toLowerCase();
  const cells = [];
  ["s", "m", "t", "w", "t", "f", "s"].forEach((d) => cells.push(`<div class="cal-head">${d}</div>`));
  for (let i = 0; i < firstDay; i++) cells.push(`<div class="cal-day empty"></div>`);
  for (let d = 1; d <= days; d++) cells.push(`<div class="cal-day ${d === today ? "today" : ""}">${d}</div>`);
  c.innerHTML = `
    <div class="pivot-title">calendar</div>
    <div style="font-size:20px;font-weight:200;margin-bottom:14px;">${monthName}</div>
    <div class="cal-grid">${cells.join("")}</div>
    <div class="group-label">today</div>
    <div class="track-list" style="max-width:420px;">
      <div class="track-row"><span>design sprint</span><span>16:00</span></div>
      <div class="track-row"><span>prototype review</span><span>19:30</span></div>
    </div>`;
}

function renderWeather(c) {
  c.innerHTML = `
    <div class="pivot-title">weather</div>
    <div style="font-family:var(--font-display);font-size:88px;font-weight:200;line-height:0.9;color:var(--accent);">22°</div>
    <div style="font-size:22px;font-weight:300;margin:8px 0 28px;">partly cloudy · hi 25° lo 16°</div>
    <div class="stat-grid" style="max-width:680px;">
      <div class="stat-card"><div class="stat-label">tomorrow</div><div class="stat-value">24°</div><div class="tile-sub">clear sky</div></div>
      <div class="stat-card"><div class="stat-label">saturday</div><div class="stat-value">21°</div><div class="tile-sub">light breeze</div></div>
      <div class="stat-card"><div class="stat-label">sunday</div><div class="stat-value">19°</div><div class="tile-sub">scattered rain</div></div>
    </div>`;
}

function renderMail(c) {
  const msgs = [
    { from: "wayland-dev", subj: "layer-shell overlay tips", time: "14:40" },
    { from: "design notes", subj: "sharp corners & zune motion", time: "12:15" },
    { from: "system", subj: "kernel 6.x ready for update", time: "09:02" },
    { from: "archive", subj: "windows phone 7 typography study", time: "yesterday" },
  ];
  c.innerHTML = `
    <div class="pivot-title">mail</div>
    <div class="track-list" style="max-width:680px;">
      ${msgs.map((m) => `
        <div class="track-row" style="flex-direction:column;gap:4px;">
          <div style="display:flex;justify-content:space-between;">
            <span style="font-size:16px;font-weight:300;">${m.subj}</span>
            <span style="font-size:11px;color:var(--fg-muted);">${m.time}</span>
          </div>
          <span style="font-size:12px;color:var(--accent);">${m.from}</span>
        </div>`).join("")}
    </div>`;
}

function renderSettings(c) {
  c.innerHTML = `
    <div class="pivot-title">settings</div>
    <div class="group-label">theme</div>
    <div style="display:flex;gap:10px;margin:10px 0 24px;">
      <button class="metro-btn ${state.theme === "dark" ? "primary" : ""}" id="setDark">dark (pure black)</button>
      <button class="metro-btn ${state.theme === "light" ? "primary" : ""}" id="setLight">light</button>
    </div>

    <div class="group-label">accent color</div>
    <div class="swatch-grid">
      ${ACCENTS.map((a) => `<button class="swatch-btn ${state.accent === a.id ? "active" : ""}" data-accent="${a.id}" style="background:${a.hex}" title="${a.id}"></button>`).join("")}
    </div>

    <div class="toggle-row">
      <span>compact tile density</span>
      <button class="metro-switch ${state.dense ? "on" : ""}" id="swDense"></button>
    </div>
    <div class="toggle-row">
      <span>reduce motion</span>
      <button class="metro-switch ${state.noMotion ? "on" : ""}" id="swMotion"></button>
    </div>
    <div style="margin-top:26px;">
      <button class="metro-btn" id="btnResetLayout">reset start tiles</button>
    </div>
    <div style="margin-top:26px;font-size:12px;color:var(--fg-muted);line-height:1.8;">
      shortcuts: <strong style="color:var(--fg);">Esc</strong> start · <strong style="color:var(--fg);">A</strong> apps · <strong style="color:var(--fg);">C</strong> charms · <strong style="color:var(--fg);">/</strong> search · <strong style="color:var(--fg);">1/2/3</strong> workspaces
    </div>`;

  c.querySelector("#setDark").addEventListener("click", () => { state.theme = "dark"; applyPreferences(); renderSettings(c); });
  c.querySelector("#setLight").addEventListener("click", () => { state.theme = "light"; applyPreferences(); renderSettings(c); });
  c.querySelectorAll(".swatch-btn").forEach((b) => b.addEventListener("click", () => {
    state.accent = b.dataset.accent;
    applyPreferences();
    renderSettings(c);
  }));
  c.querySelector("#swDense").addEventListener("click", () => { state.dense = !state.dense; applyPreferences(); renderSettings(c); });
  c.querySelector("#swMotion").addEventListener("click", () => { state.noMotion = !state.noMotion; applyPreferences(); renderSettings(c); });
  c.querySelector("#btnResetLayout").addEventListener("click", () => {
    state.groups = structuredClone(DEFAULT_GROUPS);
    saveGroups();
    renderStartTiles();
    showToast("start layout reset");
  });
}

/* =========================================================
   CHARMS BAR & SIDE OVERLAY
   ========================================================= */
function openCharms() { $("charmsBar").classList.add("open"); }
function closeCharms() { $("charmsBar").classList.remove("open"); }
function closeOverlay() { $("sideOverlay").classList.remove("open"); }

function openOverlay(mode) {
  closeCharms();
  const title = $("overlayTitle");
  const body = $("overlayBody");
  title.textContent = mode;

  if (mode === "search") {
    body.innerHTML = `
      <input type="text" class="metro-input" id="ovSearch" placeholder="search apps & actions..." style="width:100%;margin-bottom:16px;" autocomplete="off" />
      <div id="ovResults" style="display:flex;flex-direction:column;gap:6px;"></div>`;
    const inp = body.querySelector("#ovSearch");
    const res = body.querySelector("#ovResults");
    const draw = () => {
      const q = inp.value.trim().toLowerCase();
      const hits = Object.values(APP_CATALOG).filter((a) => !q || a.name.includes(q) || a.desc.includes(q));
      res.innerHTML = hits.map((a) => `
        <button class="app-row" data-launch="${a.id}" style="width:100%;">
          <div class="app-row-icon" style="background:${a.color === "use-accent" ? "var(--accent)" : appBgHex(a.color)}">${a.glyph}</div>
          <div><div class="app-row-name">${a.name}</div><div class="app-row-desc">${a.desc}</div></div>
        </button>`).join("");
      res.querySelectorAll("[data-launch]").forEach((b) => b.addEventListener("click", () => launchApp(b.dataset.launch)));
    };
    draw();
    inp.addEventListener("input", draw);
    setTimeout(() => inp.focus(), 60);
  } else if (mode === "devices") {
    body.innerHTML = `
      <div class="group-label">volume</div>
      <input type="range" class="metro-range" min="0" max="100" value="68" />
      <div class="group-label">brightness</div>
      <input type="range" class="metro-range" min="15" max="100" value="90" />
      <div class="toggle-row"><span>wi-fi · home-5g</span><button class="metro-switch on"></button></div>
      <div class="toggle-row"><span>bluetooth</span><button class="metro-switch on"></button></div>
      <div class="toggle-row"><span>night light</span><button class="metro-switch"></button></div>`;
    body.querySelectorAll(".metro-switch").forEach((s) => s.addEventListener("click", () => s.classList.toggle("on")));
  } else if (mode === "settings") {
    renderSettings(body);
  }

  $("sideOverlay").classList.add("open");
}

/* =========================================================
   PANORAMA SCROLL, PARALLAX & DRAG
   ========================================================= */
function setupPanoramaScroll() {
  const scroller = $("startScroll");
  const watermark = $("panoramaWatermark");

  scroller.addEventListener("wheel", (e) => {
    if (Math.abs(e.deltaY) > Math.abs(e.deltaX)) {
      e.preventDefault();
      scroller.scrollLeft += e.deltaY * 1.1;
    }
  }, { passive: false });

  scroller.addEventListener("scroll", () => {
    const x = scroller.scrollLeft;
    watermark.style.transform = `translate3d(${(-x * 0.22).toFixed(1)}px, 0, 0)`;

    const groups = [...document.querySelectorAll(".tile-group")];
    let activeIdx = 0;
    groups.forEach((g, i) => {
      if (g.offsetLeft - 140 <= x) activeIdx = i;
    });
    document.querySelectorAll(".pnav-item").forEach((b, i) => b.classList.toggle("active", i === activeIdx));
  });

  // Drag-to-pan on empty space
  let down = false, startX = 0, startLeft = 0;
  scroller.addEventListener("pointerdown", (e) => {
    if (e.target.closest(".tile, button")) return;
    down = true;
    startX = e.clientX;
    startLeft = scroller.scrollLeft;
    scroller.classList.add("dragging");
  });
  window.addEventListener("pointermove", (e) => {
    if (!down) return;
    scroller.scrollLeft = startLeft - (e.clientX - startX);
  });
  window.addEventListener("pointerup", () => {
    down = false;
    scroller.classList.remove("dragging");
  });

  document.querySelectorAll(".pnav-item").forEach((btn) => {
    btn.addEventListener("click", () => {
      const g = document.querySelector(`.tile-group[data-group="${btn.dataset.group}"]`);
      if (g) scroller.scrollTo({ left: Math.max(0, g.offsetLeft - 64), behavior: "smooth" });
    });
  });
}

/* Snap View Resizable Divider */
function setupSnapDivider() {
  const divider = $("snapDivider");
  const secondary = $("secondaryPane");
  let dragging = false;
  divider.addEventListener("pointerdown", () => { dragging = true; });
  window.addEventListener("pointermove", (e) => {
    if (!dragging) return;
    const pct = Math.max(22, Math.min(62, ((window.innerWidth - e.clientX) / window.innerWidth) * 100));
    secondary.style.width = `${pct.toFixed(1)}%`;
  });
  window.addEventListener("pointerup", () => { dragging = false; });
}

/* =========================================================
   WIRE UP CONTROLS & SHORTCUTS
   ========================================================= */
function wireEvents() {
  $("btnStart").addEventListener("click", () => setView("start"));
  $("btnPrimaryBack").addEventListener("click", () => setView("start"));
  $("btnApps").addEventListener("click", () => setView("apps"));
  $("btnJumpApps").addEventListener("click", () => setView("apps"));
  $("btnAppsBack").addEventListener("click", () => setView("start"));
  $("btnSearch").addEventListener("click", () => openOverlay("search"));
  $("btnCharms").addEventListener("click", () => {
    $("charmsBar").classList.toggle("open");
    closeOverlay();
  });
  $("btnCloseOverlay").addEventListener("click", closeOverlay);

  $("btnEditTiles").addEventListener("click", () => {
    state.editingTiles = !state.editingTiles;
    document.body.classList.toggle("editing-tiles", state.editingTiles);
    $("btnEditTiles").classList.toggle("active", state.editingTiles);
    $("btnEditTiles").textContent = state.editingTiles ? "done" : "customize";
    if (state.editingTiles) showToast("click or right-click any tile to resize or unpin");
  });

  $("appsFilter").addEventListener("input", (e) => renderAllApps(e.target.value));

  document.querySelectorAll(".ws-btn").forEach((b) => {
    b.addEventListener("click", () => setWorkspace(Number(b.dataset.ws)));
  });

  // Charms buttons
  document.querySelectorAll(".charm-item").forEach((b) => {
    b.addEventListener("click", () => {
      const c = b.dataset.charm;
      if (c === "start") setView("start");
      else if (c === "apps") setView("apps");
      else openOverlay(c);
    });
  });

  // Hot edges
  $("hotEdgeRight").addEventListener("pointerenter", openCharms);
  $("charmsBar").addEventListener("pointerleave", closeCharms);
  $("hotEdgeLeft").addEventListener("pointerenter", () => $("appSwitcher").classList.add("open"));
  $("appSwitcher").addEventListener("pointerleave", () => $("appSwitcher").classList.remove("open"));

  // Snap actions
  $("btnToggleSnap").addEventListener("click", () => {
    if (state.secondaryApp) {
      state.secondaryApp = null;
    } else {
      state.secondaryApp = state.primaryApp === "notes" ? "monitor" : "notes";
      if (!state.openApps.includes(state.secondaryApp)) state.openApps.push(state.secondaryApp);
    }
    renderAppShell();
    renderSwitcher();
  });
  $("btnSwapSnap").addEventListener("click", () => {
    [state.primaryApp, state.secondaryApp] = [state.secondaryApp, state.primaryApp];
    renderAppShell();
  });
  $("btnCloseSecondary").addEventListener("click", () => {
    state.secondaryApp = null;
    renderAppShell();
  });
  $("btnClosePrimary").addEventListener("click", () => {
    state.openApps = state.openApps.filter((a) => a !== state.primaryApp);
    state.primaryApp = state.secondaryApp;
    state.secondaryApp = null;
    renderSwitcher();
    if (state.primaryApp) renderAppShell();
    else setView("start");
  });

  // Click outside context menu
  window.addEventListener("click", (e) => {
    if (!e.target.closest("#tileMenu")) closeTileMenu();
  });

  // Keyboard shortcuts
  window.addEventListener("keydown", (e) => {
    if (e.target.tagName === "INPUT" || e.target.tagName === "TEXTAREA") {
      if (e.key === "Escape") { e.target.blur(); closeOverlay(); }
      return;
    }
    if (e.key === "Escape") { closeCharms(); closeOverlay(); closeTileMenu(); setView("start"); }
    else if (e.key === "/") { e.preventDefault(); openOverlay("search"); }
    else if (e.key.toLowerCase() === "c") { $("charmsBar").classList.toggle("open"); }
    else if (e.key.toLowerCase() === "a") { setView("apps"); }
    else if (e.key === "1" || e.key === "2" || e.key === "3") { setWorkspace(Number(e.key)); }
  });
}

/* =========================================================
   BOOT
   ========================================================= */
applyPreferences();
updateClock();
renderStartTiles();
renderSwitcher();
setupPanoramaScroll();
setupSnapDivider();
wireEvents();

setInterval(updateClock, 1000);
setInterval(tickTelemetry, 1600);
setInterval(cycleLiveSlides, 3800);
