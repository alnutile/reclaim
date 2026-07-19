// Dev fallback: when opened in a plain browser (no Tauri backend), stub the
// API with mock data so the UI can be previewed. Inert inside the real app.
if (!window.__TAURI__) {
  const listeners = {};
  window.__TAURI__ = {
    core: {
      invoke: async (cmd, args) => {
        if (cmd === "get_status")
          return {
            disk: { total_gb: 460, used_gb: 346, free_gb: 114, used_pct: 75 },
            drive_connected: true,
            drive_free_gb: 851,
            schedule_enabled: true,
            script_present: true,
            running: false,
          };
        if (cmd === "get_history")
          return {
            total_files: 16,
            total_bytes: 15_100_000_000,
            moves: [
              { name: "Alfred Nutile.mp4", folder: "Downloads", size_bytes: 5_147_792_356, moved_at: "2026-07-11T09:31:22", dest: "" },
              { name: "Zapier SDK.mp4", folder: "Downloads", size_bytes: 1_400_000_000, moved_at: "2026-07-11T09:31:20", dest: "" },
              { name: "Eval-driven AI Evals Tutorial and Demos.mp4", folder: "Desktop", size_bytes: 1_807_676_544, moved_at: "2026-07-11T09:31:12", dest: "" },
              { name: "riverside_matt_& alfred.mp4", folder: "Downloads", size_bytes: 699_000_000, moved_at: "2026-07-11T09:30:58", dest: "" },
              { name: "screen.mp4", folder: "Downloads", size_bytes: 638_000_000, moved_at: "2026-07-11T09:30:40", dest: "" },
            ],
          };
        if (cmd === "run_mover") {
          const lines =
            args && args.mode === "relink"
              ? [
                  "────────────────────────────────────────────",
                  " Re-link — restoring symlinks for offloaded files",
                  "────────────────────────────────────────────",
                  "  🔗 linked: ~/Downloads/Alfred Nutile.mp4",
                  "  🔗 linked: ~/Downloads/Zapier SDK.mp4",
                  "  ✅ Created 2 symlink(s).  0 already present, 0 missing on drive.",
                ]
              : [
                  "────────────────────────────────────────────",
                  " MODE:       ⚡ LIVE — files will be moved",
                  " Symlinks:   ON — original paths keep working",
                  "────────────────────────────────────────────",
                  "  ➜  moving (4.8G): ~/Downloads/Alfred Nutile.mp4",
                  "     ↳ left symlink at original location",
                  "  ⏭  skip (online-only): ~/Downloads/cloud.mov",
                  "  ➜  moving (1.3G): ~/Downloads/Zapier SDK.mp4",
                  "     ↳ left symlink at original location",
                  "  ✅ Moved 2 file(s), 6.1GB freed.",
                  "  🔗 Left 2 symlink(s) so original paths keep working.",
                ];
          let i = 0;
          const t = setInterval(() => {
            (listeners["mover-log"] || []).forEach((f) => f({ payload: lines[i] }));
            if (++i >= lines.length) {
              clearInterval(t);
              (listeners["mover-done"] || []).forEach((f) => f({ payload: 0 }));
            }
          }, 350);
          return;
        }
      },
    },
    event: {
      listen: async (name, cb) => {
        (listeners[name] = listeners[name] || []).push(cb);
        return () => {};
      },
    },
  };
}

const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;

const $ = (id) => document.getElementById(id);

// ---------- helpers ----------
function fmtGb(gb) {
  return gb >= 100 ? Math.round(gb).toString() : gb.toFixed(1);
}
function fmtSize(bytes) {
  const u = ["B", "KB", "MB", "GB", "TB"];
  let b = bytes,
    i = 0;
  while (b >= 1024 && i < u.length - 1) {
    b /= 1024;
    i++;
  }
  return `${b.toFixed(b >= 100 || i < 2 ? 0 : 1)} ${u[i]}`;
}
function relTime(iso) {
  // iso like 2026-07-10T17:31:22 (local, no tz)
  const t = new Date(iso.replace(" ", "T"));
  if (isNaN(t)) return iso;
  const s = (Date.now() - t.getTime()) / 1000;
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.floor(s / 60)}m ago`;
  if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
  return `${Math.floor(s / 86400)}d ago`;
}

// ---------- status ----------
async function refreshStatus() {
  let s;
  try {
    s = await invoke("get_status");
  } catch (e) {
    setTitlebar(false, "backend error");
    return;
  }

  // titlebar reflects drive connection
  setTitlebar(s.drive_connected, s.drive_connected ? "drive connected" : "drive offline");

  // internal disk
  const d = s.disk;
  $("disk-pct").textContent = `${d.used_pct.toFixed(0)}%`;
  $("disk-pct").style.color = d.used_pct >= 90 ? "var(--amber)" : "var(--green)";
  $("disk-used").textContent = fmtGb(d.used_gb);
  $("disk-total").textContent = fmtGb(d.total_gb);
  $("disk-used-lbl").textContent = `${fmtGb(d.used_gb)} GB used`;
  $("disk-free-lbl").textContent = `${fmtGb(d.free_gb)} GB free`;
  renderSegbar(d.used_pct);

  // drive
  toggleDot($("drive-dot"), s.drive_connected);
  $("drive-state-text").textContent = s.drive_connected ? "Connected" : "Not mounted";
  $("drive-free").textContent = s.drive_connected ? `${fmtGb(s.drive_free_gb)} GB` : "—";

  // schedule
  toggleDot($("sched-dot"), s.schedule_enabled);
  $("sched-state-text").textContent = s.schedule_enabled ? "Enabled" : "Off";

  // if a run is happening (e.g. the daily job), reflect it
  if (s.running) setBadge("running");
}

function renderSegbar(pct) {
  const bar = $("disk-bar");
  const N = 28;
  const filled = Math.round((pct / 100) * N);
  bar.innerHTML = "";
  for (let i = 0; i < N; i++) {
    const seg = document.createElement("i");
    if (i < filled) seg.className = pct >= 90 ? "hot" : "fill";
    bar.appendChild(seg);
  }
}

function setTitlebar(ok, text) {
  const dot = $("tb-dot");
  dot.className = "dot " + (ok ? "on" : "off");
  $("tb-status-text").textContent = text;
}
function toggleDot(el, ok) {
  el.className = "dot " + (ok ? "on" : "off");
}

// ---------- history ----------
async function refreshHistory() {
  let h;
  try {
    h = await invoke("get_history");
  } catch (e) {
    return;
  }
  $("freed-gb").textContent = fmtGb(h.total_bytes / 1024 ** 3);
  $("freed-files").textContent = h.total_files;

  const box = $("moves");
  if (!h.moves.length) {
    box.innerHTML = `<div class="moves-empty">No moves logged yet.</div>`;
    return;
  }
  box.innerHTML = "";
  for (const m of h.moves) {
    const row = document.createElement("div");
    row.className = "move-item";
    row.innerHTML = `
      <div class="move-main">
        <div class="move-name" title="${escapeHtml(m.name)}">${escapeHtml(m.name)}</div>
        <div class="move-meta">${escapeHtml(m.folder || "—")} · ${relTime(m.moved_at)}</div>
      </div>
      <div class="move-size">${fmtSize(m.size_bytes)}</div>`;
    box.appendChild(row);
  }
}

function escapeHtml(s) {
  return s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
}

// ---------- log streaming ----------
const logEl = () => $("log");
let logStarted = false;

function appendLog(line) {
  if (!logStarted) {
    logEl().innerHTML = "";
    logStarted = true;
  }
  const div = document.createElement("div");
  div.textContent = line;
  const t = line.trim();
  if (t.startsWith("➜") && t.includes("moving")) div.className = "l-move";
  else if (t.startsWith("➜")) div.className = "l-head";
  else if (t.startsWith("⏭")) div.className = "l-skip";
  else if (t.startsWith("🔗") || t.startsWith("↳")) div.className = "l-link";
  else if (t.startsWith("✅") || t.startsWith("✓")) div.className = "l-ok";
  else if (t.startsWith("─")) div.className = "l-rule";
  else if (/MODE:|Moving:|Destination:|Skipping:|Symlinks:/.test(t)) div.className = "l-head";
  logEl().appendChild(div);
  logEl().scrollTop = logEl().scrollHeight;
}

function setBadge(state) {
  const b = $("run-badge");
  const map = {
    idle: ["idle", ""],
    running: ["running…", "running"],
    ok: ["done", "ok"],
    err: ["failed", "err"],
  };
  const [txt, cls] = map[state] || map.idle;
  b.textContent = txt;
  b.className = "run-badge" + (cls ? " " + cls : "");
}

function setRunning(on) {
  $("btn-dry").disabled = on;
  $("btn-go").disabled = on;
  $("btn-relink").disabled = on;
  setBadge(on ? "running" : "idle");
}

async function run(mode) {
  logStarted = false;
  logEl().innerHTML = "";
  setRunning(true);
  try {
    await invoke("run_mover", { mode });
  } catch (e) {
    appendLog("❌ " + e);
    setRunning(false);
    setBadge("err");
  }
}

// ---------- boot ----------
window.addEventListener("DOMContentLoaded", () => {
  $("btn-dry").addEventListener("click", () => run("dry"));
  $("btn-go").addEventListener("click", () => run("go"));
  $("btn-relink").addEventListener("click", () => run("relink"));

  listen("mover-log", (e) => appendLog(e.payload));
  listen("mover-done", (e) => {
    const code = e.payload;
    setRunning(false);
    setBadge(code === 0 ? "ok" : "err");
    // refresh numbers after a run
    refreshStatus();
    refreshHistory();
  });

  refreshStatus();
  refreshHistory();
  setInterval(refreshStatus, 5000);
});
