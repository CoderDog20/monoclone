"use strict";
// MonoClone phone app. Talks only to the MonoClone server on your server.
const elapsedText = seconds => { const total = Math.max(0, Math.floor(seconds)); return total < 60 ? `${total}s` : `${Math.floor(total / 60)}m ${total % 60}s`; };
const $ = (s, r = document) => r.querySelector(s);
const LS = { get: (k, d) => { try { const v = localStorage.getItem(k); return v == null ? d : JSON.parse(v); } catch { return d; } }, set: (k, v) => localStorage.setItem(k, JSON.stringify(v)) };
const SRC = { claude: "var(--claude)", codex: "var(--codex)", ollama: "var(--local)", openrouter: "var(--cloud)" };
const PROV = { claude: "Claude Code", codex: "Codex", ollama: "Local", openrouter: "Cloud" };
const PERMS = [["readOnly", "Read-only", "Inspect without changing files."], ["supervised", "Deny unapproved tools", "Claude and Codex refuse gated tools. Local and cloud models ask before each file write."], ["autoEdits", "Auto-accept edits", "Auto-approve edits in the project. Claude refuses other gated actions."], ["auto", "Auto", "Edits without prompts and can deploy with scripts/queue-update.sh. Local and cloud models can also open pages and files."], ["full", "Full access", "Anything without prompts, including commands. Local and cloud models can do all your account can."]];
const EFFORT_NAMES = { low: "Low", medium: "Medium", high: "High", xhigh: "Extra High", max: "Max", ultra: "Ultra", persistent: "waste tokens" };
const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
const uid = () => crypto.randomUUID();

const S = {
  token: LS.get("mc.token", ""), sessions: LS.get("mc.sessions", {}), dirty: LS.get("mc.dirty", {}), since: LS.get("mc.since", 0),
  sel: LS.get("mc.sel", null), prefs: LS.get("mc.prefs", { enabled: [], favorites: [], folders: [], prompts: {} }),
  models: LS.get("mc.models", null), usage: {}, slash: [], online: false, sheet: null, drawer: false, text: "", slashOpen: false,
  incognito: {}, running: {}, folder: LS.get("mc.folder", ""), model: LS.get("mc.model", { id: "sonnet", name: "Claude Sonnet", provider: "claude" }),
  effort: LS.get("mc.effort", "medium"), thinkingByModel: LS.get("mc.thinkingByModel", {}), perm: LS.get("mc.perm", null), toast: "", pick: { tab: "fav", q: "", manage: false },
};
S.prefs.projects ||= [];
S.queue = {}; S.note = {}; S.credits = null; S.before = LS.get("mc.before", null);
// Auto-pick (Jev) and Autoroute are gone from the app; only project lead chats are routed (by the server).
for (const old of ["mc.jev", "mc.autoroute", "mc.look"]) localStorage.removeItem(old);
S.textSize = ["s", "m", "l"].includes(LS.get("mc.textSize", "m")) ? LS.get("mc.textSize", "m") : "m";
S.handed = {}; S.accounts = []; S.menu = false; S.tall = false; S.usageNote = "";
S.chatQuery = ""; S.chatFilter = "all"; S.approvals = {};
S.persistent = LS.get("mc.leadPersistent", {}); S.autoTurns = {};   // lead chats remember their choice; normal chats start off
S.planMode = LS.get("mc.planMode", false);
S.webSearch = LS.get("mc.webSearch", null);
S.localOptions = LS.get("mc.localOptions", {});
const planning = () => S.models?.planMode === true && S.planMode;   // in a project lead, Plan runs read-only; otherwise a lead runs with full access
const chosenPermission = (model = S.model) => (isLead(cur()) ? cur().leadPerm || "full" : null) || S.perm || (model?.provider === "openrouter" ? "full" : S.syncedPerm || "auto");
const requestPermission = model => planning() ? "readOnly" : chosenPermission(model);
const permFor = s => planning() ? "readOnly" : isLead(s) ? s.leadPerm || "full" : requestPermission(s?.model);   // a lead sends its own stored choice; new leads default to full
const persistentOn = id => { const s = S.sessions[id]; return isLead(s) ? S.persistent[id] !== false : !!S.persistent[id]; };
function effectiveRestriction() {
  const active = cur(), last = active?.messages?.at(-1);
  if (last?.capability && (S.running[S.sel] || (active.model?.id === S.model?.id && active.model?.provider === S.model?.provider &&
      (!last.requestedPermission || last.requestedPermission === chosenPermission())))) return last.capability;
  if (S.model?.provider === "openrouter") {
    const model = S.models?.openrouter?.find(item => item.id === S.model.id) || S.model;
    if (model.outputs?.includes("image")) return "Image only · no workspace tools";
    if (model.tools === false) return "Chat only · model lacks tool support";
  }
  return "";
}
const canSearch = () => S.models?.webSearch === true && ["ollama", "openrouter"].includes(S.model.provider);
const keyOf = m => m.provider + ":" + m.id;
const onPhone = /iPhone|iPad|Android|Mobile/.test(navigator.userAgent);

// ---------- symbols ----------
const line = d => `<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${d}</svg>`;
const ICON = {
  claude: `<svg class="ic" viewBox="0 0 24 24" fill="currentColor"><path d="m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z"/></svg>`,
  codex: `<svg class="ic" viewBox="0 0 24 24" fill="currentColor">${[[12, 5], [18, 8.5], [18, 15.5], [12, 19], [6, 15.5], [6, 8.5], [12, 12]].map(([x, y]) => `<circle cx="${x}" cy="${y}" r="2.7"/>`).join("")}</svg>`,
  ollama: line('<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M9 20h6M12 16v4"/>'),
  openrouter: line('<path d="M7 18a4 4 0 0 1-.5-7.97A6 6 0 0 1 18 11a3.5 3.5 0 0 1-.5 7z"/>'),
  readOnly: line('<rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>'),
  autoEdits: line('<path d="M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"/>'),
  auto: line('<path d="M4 20 15 9M17 3v4M15 5h4M20 11v3M18.5 12.5h3M8 4v3M6.5 5.5h3"/>'),
  full: line('<path d="M12 3 4 6v6c0 4.5 3.4 7.7 8 9 4.6-1.3 8-4.5 8-9V6zM12 8v5M12 16.5v.01"/>'),
  brain: line('<path d="M9 4a3 3 0 0 0-3 3 3 3 0 0 0-2 5 3 3 0 0 0 2 5 3 3 0 0 0 6 .5V6a2 2 0 0 0-3-2zM15 4a3 3 0 0 1 3 3 3 3 0 0 1 2 5 3 3 0 0 1-2 5 3 3 0 0 1-6 .5"/>'),
  photo: line('<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="1.6"/><path d="m21 16-5-5-9 9"/>'),
  folder: line('<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'),
  ask: line('<path d="M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.6A8 8 0 1 1 21 12z"/><path d="M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.6.3-1 .8-1 1.5v.2M12 16.5v.01"/>'),
};
ICON.supervised = ICON.readOnly;
const mark = p => `<span class="mk" style="color:${SRC[p]}">${ICON[p] || ""}</span>`;
function effortBars(levels, now) {
  const at = Math.max(0, levels.indexOf(now));
  return `<span class="eff">${levels.map((_, i) => `<i class="${i <= at ? "on" : ""}" style="height:${4 + i * 10 / Math.max(1, levels.length - 1)}px"></i>`).join("")}</span>`;
}

// ---------- chat pictures (fetched with the token, then shown from memory) ----------
const PICTURES = {};
const PICTURE = /!\[([^\]]*)\]\(mc-image:([0-9a-f]{32}\.(?:png|jpg|webp|gif))\)/g;
const pictureHtml = (alt, name) => `<img class="pic" data-pic="${name}" tabindex="0" alt="${alt}"${PICTURES[name] ? ` src="${PICTURES[name]}"` : ""}>`;
async function loadPictures() {
  for (const img of document.querySelectorAll("img.pic:not([src])")) {
    const name = img.dataset.pic;
    if (PICTURES[name] === 0) continue;                       // already on its way
    PICTURES[name] = 0;
    try {
      const r = await api("/api/images/file/" + name); if (!r.ok) throw new Error("missing");
      PICTURES[name] = URL.createObjectURL(await r.blob());
    } catch { delete PICTURES[name]; img.alt = "Picture not here yet"; continue; }
    for (const same of document.querySelectorAll(`img.pic[data-pic="${name}"]`)) same.src = PICTURES[name];
  }
}
const all = () => ({ ...S.sessions, ...S.incognito });
const cur = () => S.incognito[S.sel] ?? S.sessions[S.sel];
const transcriptPage = new TranscriptPage();
const chatHistory = new ChatHistory(id => S.sessions[id]);
const persist = () => { LS.set("mc.sessions", Object.fromEntries(Object.entries(S.sessions).filter(([, s]) => s.messages?.length))); LS.set("mc.dirty", S.dirty); LS.set("mc.since", S.since); LS.set("mc.sel", S.sel); LS.set("mc.prefs", S.prefs); LS.set("mc.folder", S.folder); LS.set("mc.model", S.model); LS.set("mc.effort", S.effort); LS.set("mc.perm", S.perm); if (S.models) LS.set("mc.models", S.models); };

async function api(path, opt = {}) {
  const r = await fetch(path, { ...opt, headers: { Authorization: "Bearer " + S.token, "Content-Type": "application/json", ...(opt.headers || {}) } });
  if (r.status === 401) { const first = !!S.token; S.token = ""; LS.set("mc.token", ""); if (first) { if (!settingsBusy()) render(); toast("Sign in under Settings"); } throw new Error("unauthorized"); }
  return r;
}
const jget = async p => (await api(p)).json();
// A Settings field with focus or text must never be wiped by a background redraw (a 401, a sync, a toast).
function settingsBusy() {
  if (S.sheet?.t !== "settings") return false;
  return [...document.querySelectorAll(".sheet input:not([type=checkbox]):not([type=radio]):not([type=range]), .sheet textarea")].some(f => f === document.activeElement || f.value);
}
function paintToast(t) {
  document.querySelector(".toast")?.remove();
  if (t) { const el = document.createElement("div"); el.className = "toast"; el.textContent = t; $("#app").appendChild(el); }
}
function toast(t) {
  S.toast = t; settingsBusy() ? paintToast(t) : render();
  setTimeout(() => { if (S.toast === t) { S.toast = ""; settingsBusy() ? paintToast("") : render(); } }, 2400);
}

// ---------- sync ----------
async function sync() {
  if (!S.token || S.syncing) return;
  S.syncing = true; updateSync();
  try {
    const list = await jget("/api/sessions?since=0");
    S.online = true;
    let moved = Object.keys(S.dirty).length > 0;
    for (const m of list.sessions) {
      const local = S.sessions[m.id];
      if (m.deleted) { if (S.sessions[m.id]) { moved = true; S.stale = true; } delete S.sessions[m.id]; delete S.dirty[m.id]; if (S.sel === m.id) S.sel = null; continue; }
      if (S.running[m.id] || S.dirty[m.id]) continue;
      if (!local || local.updated < m.updated) { S.stale = true; const full = await jget("/api/sessions/" + m.id); if (full && full.id && !S.running[m.id] && !S.dirty[m.id] && S.sessions[m.id] === local) { S.sessions[m.id] = full; moved = true; } }
    }
    S.since = Math.max(S.since, list.now - 5000);
    for (const id of Object.keys(S.dirty)) {
      const s = S.sessions[id];
      if (!s) { await api("/api/sessions/" + id, { method: "DELETE" }); delete S.dirty[id]; continue; }
      if (!s.messages?.length) { delete S.dirty[id]; continue; }
      const snapshot = JSON.stringify(s);
      const r = await api("/api/sessions/" + id, { method: "PUT", body: snapshot });
      if (r.ok && !S.running[id] && JSON.stringify(S.sessions[id]) === snapshot) {
        const result = await r.json();
        if (JSON.stringify(S.sessions[id]) !== snapshot) continue;
        if (result.kept === "server" || result.transcript === "server") {
          const full = await jget("/api/sessions/" + id);
          if (S.running[id] || JSON.stringify(S.sessions[id]) !== snapshot) continue;
          S.sessions[id] = full; S.stale = true;
        } else if (result.kept && result.kept !== "client") continue;
        delete S.dirty[id];
      }
    }
    // This runs every few seconds: redraw only when a chat changed or the connection came back.
    if (moved) persist();
    if (S.stale || S.shownOffline) { S.stale = false; S.shownOffline = false; if (!S.sheet && document.activeElement?.id !== "in") render(); }
  } catch (e) { if (String(e.message) !== "unauthorized" && !S.shownOffline) { S.online = false; S.shownOffline = true; render(); } } finally { S.syncing = false; updateSync(); }
}
// Model, effort, permission and thinking follow you between devices (same rule as SettingsSync on the Mac).
function settingValue(name) {
  if (name === "model") return { provider: S.model.provider, id: S.model.id, name: S.model.name };
  if (name === "effort") return S.effort;
  if (name === "permission") return S.perm ?? S.syncedPerm;
  if (name === "think") { const v = thinkingValue(); return typeof v === "boolean" ? v : undefined; }
}
function applySetting(name, v) {
  if (name === "model") { const M = S.models; const m = M && [...M.claude, ...M.codex, ...M.ollama, ...M.openrouter].find(x => x.provider === v.provider && x.id === v.id); if (m) S.model = m; }
  else if (name === "effort") S.effort = v;
  else if (name === "permission") { if (v !== "full") S.syncedPerm = v; }          // full access is only switched on where you are
  else if (name === "think" && thinkingValues().includes(v)) { S.thinkingByModel[S.model.id] = v; LS.set("mc.thinkingByModel", S.thinkingByModel); }
}
const asText = v => v === undefined ? undefined : JSON.stringify(v, v && typeof v === "object" ? Object.keys(v).sort() : undefined);
async function syncPrefs() {
  if (!S.token || !S.models) return;
  if (LS.get("mc.prefsDirty", false)) { await savePrefs(); if (LS.get("mc.prefsDirty", false)) return; }
  const got = await jget("/api/prefs"), server = got.settings || {}, base = LS.get("mc.baseSettings", {}), push = {};
  let changed = false;
  for (const k of ["enabled", "favorites", "folders", "prompts", "projects"]) if (got[k] && JSON.stringify(got[k]) !== JSON.stringify(S.prefs[k])) { S.prefs[k] = got[k]; changed = true; }
  for (const name of ["model", "effort", "permission", "think"]) {
    const mine = asText(settingValue(name)), theirs = asText(server[name]);
    const changedHere = theirs === undefined || (base[name] !== undefined && mine !== undefined && mine !== base[name]);
    if (changedHere) { if (mine !== theirs && mine !== undefined) push[name] = settingValue(name); }
    else if (theirs !== undefined && theirs !== mine) { applySetting(name, server[name]); changed = true; }
    const now = asText(settingValue(name)); if (now !== undefined) base[name] = now;
  }
  if (Object.keys(push).length) await api("/api/prefs", { method: "PUT", body: JSON.stringify({ settings: push }) });
  LS.set("mc.baseSettings", base);
  // Redrawing while you type in a sheet would throw the words away.
  if (changed) { persist(); if (!S.sheet && document.activeElement?.id !== "in") render(); }
}
async function loadMeta() {
  try {
    S.prefs = await jget("/api/prefs"); S.models = await jget("/api/models"); S.usage = await jget("/api/usage");
    S.slash = await jget("/api/slash" + (S.folder ? "?folder=" + encodeURIComponent(S.folder) : ""));
    if (!S.folder) S.folder = (S.prefs.folders || [])[0] || "";
    if (S.models.away && S.model.provider !== "ollama" && S.models.ollama[0]) S.model = S.models.ollama[0];  // only local models work away from home
    S.online = true; persist(); render(); loadAccounts().then(updateUsage); loadCredits().then(updateUsage);
  } catch { }
}
function touch(s) { s.updated = Date.now(); if (!s.incognito) { S.dirty[s.id] = 1; } persist(); }

// ---------- markdown ----------
function inline(t) {
  t = esc(t);
  t = t.replace(PICTURE, (_, alt, name) => pictureHtml(alt, name));
  t = t.replace(/`([^`]+)`/g, "<code>$1</code>").replace(/\*\*([^*]+)\*\*/g, "<b>$1</b>").replace(/(^|[^*])\*([^*\n]+)\*/g, "$1<i>$2</i>");
  return t.replace(/\[([^\]]+)\]\((https?:[^)\s]+)\)/g, '<a href="$2" target="_blank" rel="noopener" style="color:var(--cloud)">$1</a>');
}
// Fences only open at a line boundary; longer fences can contain shorter ones.
function codeFence(line) {
  const m = line.match(/^ {0,3}(`{3,}|~{3,})(.*)$/);
  return m && !(m[1][0] === "`" && m[2].includes("`")) ? { marker: m[1][0], size: m[1].length, lang: m[2].trim() } : null;
}
function closesFence(line, fence) {
  const m = line.match(/^ {0,3}(`+|~+)\s*$/);
  return m && m[1][0] === fence.marker && m[1].length >= fence.size;
}
function md(src) {
  const lines = String(src).replace(/\r/g, "").split("\n"); let out = "", i = 0;
  const cells = l => l.trim().replace(/^\||\|$/g, "").split("|").map(c => c.trim());
  while (i < lines.length) {
    const l = lines[i];
    if (codeFence(l)) { const fence = codeFence(l); let code = []; i++; while (i < lines.length && !closesFence(lines[i], fence)) code.push(lines[i++]); i++; out += '<div class="code"><button class="copy-text" data-act="copycode">Copy code</button><pre><code>' + esc(code.join("\n")) + "</code></pre></div>"; continue; }
    if (/^\s*\|.*\|\s*$/.test(l) && i + 1 < lines.length && /^\s*\|?[\s:|-]+\|?\s*$/.test(lines[i + 1]) && lines[i + 1].includes("-")) {
      const head = cells(l); i += 2; let rows = [];
      while (i < lines.length && /^\s*\|.*\|\s*$/.test(lines[i])) rows.push(cells(lines[i++]));
      out += "<table><thead><tr>" + head.map(h => "<th>" + inline(h) + "</th>").join("") + "</tr></thead><tbody>" + rows.map(r => "<tr>" + r.map(c => "<td>" + inline(c) + "</td>").join("") + "</tr>").join("") + "</tbody></table>"; continue;
    }
    let m;
    if ((m = l.match(/^(#{1,3})\s+(.*)/))) { out += `<h${m[1].length}>${inline(m[2])}</h${m[1].length}>`; i++; continue; }
    if (/^\s*([-*_])\1\1+\s*$/.test(l)) { out += "<hr>"; i++; continue; }
    if (/^>\s?/.test(l)) { let q = []; while (i < lines.length && /^>\s?/.test(lines[i])) q.push(lines[i++].replace(/^>\s?/, "")); out += "<blockquote>" + inline(q.join(" ")) + "</blockquote>"; continue; }
    if (/^\s*([-*+]|\d+[.)])\s+/.test(l)) {
      const ord = /^\s*\d/.test(l); let items = [];
      while (i < lines.length && /^\s*([-*+]|\d+[.)])\s+/.test(lines[i])) items.push(lines[i++].replace(/^\s*([-*+]|\d+[.)])\s+/, ""));
      out += (ord ? "<ol>" : "<ul>") + items.map(x => "<li>" + inline(x) + "</li>").join("") + (ord ? "</ol>" : "</ul>"); continue;
    }
    if (!l.trim()) { i++; continue; }
    let p = []; while (i < lines.length && lines[i].trim() && !codeFence(lines[i]) && !/^(#{1,3}\s|>|\s*([-*+]|\d+[.)])\s)/.test(lines[i]) && !/^\s*\|.*\|\s*$/.test(lines[i])) p.push(lines[i++]);
    if (!p.length) { p = [lines[i++]]; }
    out += "<p>" + inline(p.join("\n")).replace(/\n/g, "<br>") + "</p>";
  }
  return out;
}

// ---------- helpers ----------
const efforts = () => { const p = S.model.provider; return p === "claude" ? ["low", "medium", "high", "xhigh", "max"] : p === "codex" ? ((S.models?.codex?.find(m => m.id === S.model.id)?.reasoningEfforts ||
    S.models?.codexLevels || ["low", "medium", "high", "xhigh"]).filter(level => level !== "persistent")) : p === "openrouter" ? ["low", "medium", "high"] : []; };
function thinkingValues(model = S.model) {
  if (model?.provider !== "ollama") return [];
  return (S.models?.ollama?.find(item => item.id === model.id) || model).thinkingValues || [];
}
function thinkingValue(model = S.model) {
  const values = thinkingValues(model), saved = S.thinkingByModel[model?.id];
  const preferred = (S.models?.ollama?.find(item => item.id === model?.id) || model)?.thinkingDefault;
  return values.includes(saved) ? saved : values.includes(preferred) ? preferred : values[0];
}
const thinkingLabel = value => value === true ? "Thinking on" : value === false ? "Thinking off" : `Thinking: ${EFFORT_NAMES[value] || value}`;
const ageStr = ms => { const s = (Date.now() - ms) / 1000 | 0; return s < 60 ? "now" : s < 3600 ? (s / 60 | 0) + "m" : s < 86400 ? (s / 3600 | 0) + "h" : (s / 86400 | 0) + "d"; };
const compact = n => (n || "").replace(/^[^/]+\//, "").replace(/:free$/, "");
const price = v => v <= 0 ? "free" : v >= 10 ? "$" + v.toFixed(0) : v >= 0.1 ? "$" + v.toFixed(2) : "$" + v.toFixed(3);
const fmtLeft = ms => { const s = (ms - Date.now()) / 1000 | 0; if (s <= 0) return "reset"; const m = s / 60 | 0, h = m / 60 | 0, d = h / 24 | 0; return d ? `${d}d ${h % 24}h` : h ? `${h}h ${m % 60}m` : m ? `${m}m` : "<1m"; };
// Only cloud models are ticked one by one; Claude, Codex and local models are always listed (same as the Mac and the iPhone).
const isEnabled = m => m.provider !== "openrouter" || S.prefs.enabled.includes(keyOf(m));
const isFav = m => S.prefs.favorites.includes(keyOf(m));
async function savePrefs() {
  persist(); LS.set("mc.prefsDirty", true);
  const { enabled, favorites, folders, prompts, projects } = S.prefs;
  try { const r = await api("/api/prefs", { method: "PUT", body: JSON.stringify({ enabled, favorites, folders, prompts, projects }) }); if (r.ok) LS.set("mc.prefsDirty", false); } catch { }
}
function toggle(list, k) { const a = S.prefs[list]; const i = a.indexOf(k); i < 0 ? a.push(k) : a.splice(i, 1); savePrefs(); render(); }

// ---------- projects: each project is one lead chat that hands work to workers ----------
// A project is {id,name,instructions,folder,leadChat,created,updated,deleted}. Old folder-style projects (no leadChat) are ignored.
const liveProjects = () => (S.prefs.projects || []).filter(p => !p.deleted && p.leadChat);
const projectOf = id => liveProjects().find(p => p.id === id);
const leadProject = s => { const p = s && !s.incognito && s.projectId ? projectOf(s.projectId) : null; return p && String(p.leadChat).toLowerCase() === String(s.id).toLowerCase() ? p : null; };
const isLead = s => !!leadProject(s);
function makeLead(p) {
  const lead = { id: uid(), title: p.name, folder: p.folder || S.folder, model: S.model, created: Date.now(), updated: Date.now(), messages: [], projectId: p.id };
  S.sessions[lead.id] = lead; p.leadChat = lead.id.toLowerCase(); p.updated = Date.now(); return lead;
}
async function newProject() {
  const now = Date.now(), n = liveProjects().length + 1;
  const p = { id: uid(), name: "Project " + n, instructions: "", folder: S.folder, leadChat: "", created: now, updated: now };
  (S.prefs.projects ||= []).push(p);
  const lead = makeLead(p);
  S.sel = lead.id; S.drawer = false; dropBlank(lead.id); persist(); render(); await savePrefs(); sync();
}
async function openProject(id) {
  const p = projectOf(id); if (!p) return;
  let lead = Object.values(S.sessions).find(x => x.id.toLowerCase() === String(p.leadChat).toLowerCase()), made = false;
  if (!lead) { lead = makeLead(p); made = true; }
  S.sel = lead.id; S.drawer = false; dropBlank(lead.id); persist(); render();
  if (made) { await savePrefs(); sync(); }
}
async function editProject(id, name, notes) {
  const p = projectOf(id); if (!p) return;
  if (name.trim()) p.name = name.trim(); p.instructions = notes; p.updated = Date.now();
  const lead = S.sessions[p.leadChat] || Object.values(S.sessions).find(x => x.id.toLowerCase() === p.leadChat);
  if (lead && name.trim()) { lead.title = p.name; touch(lead); }
  await savePrefs();
}
async function removeProject(id) {
  const p = projectOf(id); if (!p) return;
  p.deleted = true; p.updated = Date.now();
  for (const c of Object.values(S.sessions)) if (c.projectId === id) { delete c.projectId; touch(c); }
  await savePrefs(); sync();
}
// ---------- workers: what a lead chat has handed out (read from the session JSON; absent on older servers) ----------
const mmss = ms => { const t = Math.max(0, Math.floor(ms / 1000)); return String(Math.floor(t / 60)).padStart(2, "0") + ":" + String(t % 60).padStart(2, "0"); };
const startedMs = w => { const v = Number(w.started); return !v ? 0 : v < 1e12 ? v * 1000 : v; };
function workersHtml(s) {
  const list = isLead(s) && Array.isArray(s.workers) ? s.workers : [];
  if (!list.length) return "";
  const live = list.some(w => w.state === "running");
  return `<div class="workers" style="border:1px solid var(--line,#333);border-radius:10px;margin:0 0 8px;padding:6px 8px;font-size:12px"><div style="display:flex;align-items:center"><b style="flex:1">Workers</b>${live ? '<button class="btn" data-act="stopworkers" style="padding:2px 10px;flex:none">Stop all workers</button>' : ""}</div>${list.map(w => {
    const st = startedMs(w), end = w.state === "running" ? Date.now() : Number(w.ended) || 0, open = S.openWorker === w.id;
    return `<div data-worker="${esc(w.id)}" style="padding:4px 0"><button class="item" data-act="workertoggle:${esc(w.id)}" style="width:100%;text-align:left;display:block"><span>${esc(w.name || w.worker || "Worker")}</span> <span class="sub">${esc(w.state || "")}${st && end ? " · " + mmss(end - st) : ""}</span>${w.state === "running" && w.action ? `<div class="sub">${esc(w.action)}</div>` : ""}</button>${open ? `<div class="sub" style="white-space:pre-wrap;padding:4px 10px">Brief\n${esc(typeof w.brief === "string" ? w.brief : JSON.stringify(w.brief || ""))}\n\nReport\n${esc(w.output || "")}</div>` : ""}</div>`;
  }).join("")}</div>`;
}
function updateWorkers() { const el = $("#workers"); if (el) { const h = workersHtml(cur()); if (el.innerHTML !== h) el.innerHTML = h; } }
setInterval(async () => {
  const s = cur(); if (!S.token || !isLead(s)) return;
  try { const full = await jget("/api/sessions/" + s.id); if (full && Array.isArray(full.workers) && cur() === s && JSON.stringify(full.workers) !== JSON.stringify(s.workers)) s.workers = full.workers; } catch { }
  updateWorkers();
}, 2000);
setInterval(updateWorkers, 1000);
const titleFrom = text => text.replace(PICTURE, "").trim().slice(0, 48) || "Picture";

// Incognito uses the abliterated Qwen3 8B when your server has it (same as the Mac); leaving incognito brings the old model back.
function incognitoModel(incognito) {
  const leaving = S.incognito[S.sel];
  if (incognito) {
    const m = (S.models?.ollama || []).find(x => /qwen3/i.test(x.id) && /8b/i.test(x.id) && /ablit/i.test(x.id));
    if (m) { if (!leaving) { S.before = S.model; LS.set("mc.before", S.before); } S.model = m; }
  } else if (leaving && S.before) { S.model = S.before; S.before = null; LS.set("mc.before", null); }
}
function newChat(incognito) {
  incognitoModel(!!incognito);
  const s = { id: uid(), title: "New session", folder: S.folder, model: S.model, created: Date.now(), updated: Date.now(), messages: [], incognito: !!incognito };
  // reuse a blank chat instead of piling up empties
  const blank = Object.values(all()).find(x => !x.messages.length && !!x.incognito === !!incognito && !isLead(x));
  if (blank) { S.sel = blank.id; blank.model = S.model; blank.folder = S.folder; delete blank.projectId; }
  else if (incognito) { S.incognito[s.id] = s; S.sel = s.id; } else { S.sessions[s.id] = s; S.sel = s.id; }
  S.drawer = false; persist(); render();
}
function dropBlank(keep) { for (const [id, s] of Object.entries(S.sessions)) if (!s.messages.length && id !== keep && !isLead(s)) { delete S.sessions[id]; delete S.dirty[id]; } for (const [id, s] of Object.entries(S.incognito)) if (!s.messages.length && id !== keep) delete S.incognito[id]; }

// ---------- sending ----------
async function send() {
  const typed = S.text.trim(), pictures = draftPictures.items.length; let s = cur();
  if ((!typed && !pictures) || draftPictures.pending) return;
  if (!S.token) return toast("Sign in under Settings to send");     // the words stay in the box
  const text = [typed, ...draftPictures.take()].filter(Boolean).join("\n\n");
  if (!pictures && /^\/btw(\s|$)/.test(typed)) { const q = typed.slice(4).trim(); if (!q) { S.text = "/btw "; render(); return; } S.text = ""; S.slashOpen = false; startBtw(q); return; }
  if (!pictures && APPCMDS.some(([name]) => text === "/" + name)) { S.text = ""; S.slashOpen = false; runApp(text.slice(1)); return; }
  if (s && persistentOn(s.id) && /^\W*(\/?finish(ed)?|((i['’]?m|i am|im|we['’]?re)\s+)?(all\s+)?done|that['’]?s all|stop|enough)(\s*(thanks|thank you|now|for now|here))?\W*$/i.test(typed) && !pictures) { S.text = ""; S.slashOpen = false; setPersistent(s.id, false); return; }
  if (!s) { newChat(false); s = cur(); }
  if (S.stopped) delete S.stopped[s.id];
  S.text = ""; S.slashOpen = false;
  if (S.running[s.id]) { queueMessage(s, text); return; }
  start(s, text);
}
// A message typed while a reply runs: offered to that reply (it reads it after its current tool call), otherwise sent when it ends.
function queueMessage(s, text) {
  const q = S.queue[s.id] ||= []; q.push(text); render();
  if (q.length === 1) steerQueued(s, text);
}
// Offer the oldest queued message to the running reply. Claude reads it straight away: once it says ok it is handed over and cannot be taken back (as on the Mac).
async function steerQueued(s, text) {
  try {
    const r = await api("/api/steer", { method: "POST", body: JSON.stringify({ sessionId: s.id, text, model: s.model, permission: permFor(s) }) });
    const ok = r.ok && (await r.json().catch(() => ({}))).ok;
    if (ok && s.model?.provider === "claude" && S.queue[s.id]?.includes(text)) {
      (S.handed[s.id] ||= []).push(text);
      if (S.sel === s.id) { const el = $("#message-queue"); if (el) el.innerHTML = queueHtml(s); }
    }
  } catch { }
}
async function unqueue(i) {
  const s = cur(), q = s && S.queue[s.id], text = q?.[i]; if (text == null) return;
  if (S.handed[s.id]?.includes(text)) return toast("Already sent to the agent");
  let ok = false;
  try { const r = await api("/api/steer/cancel", { method: "POST", body: JSON.stringify({ sessionId: s.id, text }) }); ok = r.ok && (await r.json().catch(() => ({}))).ok === true; } catch { }
  if (!ok) { (S.handed[s.id] ||= []).push(text); const el = $("#message-queue"); if (el && S.sel === s.id) el.innerHTML = queueHtml(s); return toast("Already sent to the agent"); }
  const at = q.indexOf(text); if (at >= 0) q.splice(at, 1);
  if (S.sel === s.id) { const el = $("#message-queue"); if (el) el.innerHTML = queueHtml(s); }
  if (at === 0 && q.length && S.running[s.id]) steerQueued(s, q[0]);
}
function sendNext(s) { const q = S.queue[s.id]; if (q?.length && !S.running[s.id]) start(s, q.shift()); }
function start(s, text) {
  s.model = S.model; s.folder = s.folder || S.folder;
  const placeholder = { id: uid(), role: "agent", text: "", activities: [], created: Date.now(), done: false };
  s.messages.push({ id: uid(), role: "user", text, created: Date.now(), done: true }, placeholder);
  if (s.messages.length === 2) s.title = titleFrom(text);
  S.running[s.id] = true; touch(s); stick = true; render(); follow();
  const lead = isLead(s);
  const body = { sessionId: s.id, prompt: text, model: s.model, folder: s.folder, title: s.title, effort: S.effort, think: thinkingValue(s.model), permission: permFor(s), planMode: planning(), incognito: !!s.incognito, projectId: s.incognito ? null : (s.projectId || null) };
  if (s.model.provider === "ollama") body.options = LocalOptions.request(S.localOptions);
  if (!lead && canSearch() && S.webSearch !== null) body.webSearch = S.webSearch;
  if (onPhone) body.client = "phone";                        // the server then asks for screenshots of the work
  body.canApprove = true;
  if (lead) body.autoroute = true;                           // the server routes project lead chats only
  if (s.incognito) body.session = { ...s, messages: s.messages.slice(0, -2) };
  return stream("/api/chat", { method: "POST", body: JSON.stringify(body) }, s, placeholder, 0);
}
async function stream(path, opt, s, msg, from, continuing = false) {
  let n = from, finished = false;
  try {
    const r = await api(path, opt);
    if (!r.ok) {
      const error = (await r.json().catch(() => ({}))).error || "Server error " + r.status;
      if (continuing) { S.running[s.id] = false; toast(error); await sync(); return; }
      msg.text = error; throw new Error("http");
    }
    const rd = r.body.getReader(), dec = new TextDecoder(); let buf = "";
    for (;;) {
      const { value, done } = await rd.read(); if (done) break;
      buf += dec.decode(value, { stream: true }); let k;
      while ((k = buf.indexOf("\n\n")) >= 0) {
        const chunk = buf.slice(0, k); buf = buf.slice(k + 2);
        if (!chunk.startsWith("data:")) continue;
        const ev = JSON.parse(chunk.slice(5)); n++;
        if (ev.t === "text") { msg.text += ev.v; S.note[s.id] = ""; }
        else if (ev.t === "replace") msg.text = ev.v;
        else if (ev.t === "think") { msg.thinking = (msg.thinking || "") + ev.v; S.note[s.id] = ""; }
        else if (ev.t === "status") S.note[s.id] = ev.v || "";
        else if (ev.t === "route") { msg.route = ev.v; if (ev.model) s.model = ev.model; }
        else if (ev.t === "credits") { S.credits = ev.v; updateUsage(); }
        else if (ev.t === "ask") msg.ask = ev.v;
        else if (ev.t === "approve") {
          S.approvals[s.id] = { id: ev.id, path: ev.path, content: ev.content, title: ev.title };
          if (S.sel === s.id) drawWriteApproval(s);
        }
        else if (ev.t === "approved" || ev.t === "done") {
          if (ev.t === "done") { msg.done = true; finished = true; }
          if (ev.t === "done" || S.approvals[s.id]?.id === ev.id) {
            delete S.approvals[s.id];
            if (S.sel === s.id) drawWriteApproval(s);
          }
        }
        else if (ev.t === "delivered") {
          // A queued message was read by the running reply: close this reply and start the next one in place.
          const q = S.queue[s.id] || [], at = q.indexOf(ev.v); if (at >= 0) q.splice(at, 1); const hd = S.handed[s.id]; if (hd) { const hi = hd.indexOf(ev.v); if (hi >= 0) hd.splice(hi, 1); }
          if (S.sel === s.id) { const queue = $("#message-queue"); if (queue) queue.innerHTML = queueHtml(s); }
          const n = s.messages.length;
          if (n >= 2 && s.messages[n - 2].role === "user" && s.messages[n - 2].text === ev.v) { Object.assign(msg, { text: "", thinking: "", activities: [] }); }
          else { msg.done = true; msg = { id: uid(), role: "agent", text: "", activities: [], created: Date.now(), done: false }; s.messages.push({ id: uid(), role: "user", text: ev.v, created: Date.now(), done: true }, msg); renderMsgs(); }
        }
        else if (ev.t === "prompt") { const u = s.messages.findLast(m => m.role === "user"); if (u) u.systemPrompt = ev.v; renderMsgs(); }
        else if (ev.t === "background") msg.background = ev.v;
        else if (ev.t === "act") { const i = (msg.activities ||= []).findIndex(a => a.id === ev.a.id); i < 0 ? msg.activities.push(ev.a) : msg.activities[i] = ev.a; }
        else if (ev.t === "stats") msg.stats = ev.v;
        else if (ev.t === "capability") {
          msg.capability = ev.v;
          if (S.sel === s.id) {
            const chip = $('[data-act="perm"]');
            if (chip) {
              chip.setAttribute("aria-label", ev.v);
              chip.innerHTML = ICON.readOnly;
            }
          }
        }
        else if (ev.t === "usage") { S.usage[ev.provider] = ev.v; }
        if (S.sel === s.id) { renderLast(); follow(); }
      }
    }
    if (!finished) { msg.done = false; throw new Error("dropped"); }               // the stream ended without a done event: interrupted, not complete
  } catch (e) {
    if (String(e.message) === "http") { msg.done = true; }
    else if (String(e.message) === "unauthorized") { S.running[s.id] = false; S.note[s.id] = ""; persist(); if (!settingsBusy()) render(); return; }   // signed out: no retry loop; the card offers Reconnect
    else { // connection lost (phone slept?): reattach if the server is still running it
      s._n = n; S.running[s.id] = false; if (S.sel === s.id) render(); if (!s.incognito) { setTimeout(() => reattach(s, msg), 1500); return; } if (!msg.text.endsWith("Connection lost.")) msg.text += "\n\nConnection lost.";   // stays unfinished: the Reply interrupted card offers Reconnect
    }
  }
  S.running[s.id] = false; S.note[s.id] = ""; delete S.approvals[s.id]; S.handed[s.id] = [];
  await new Promise(r => setTimeout(r, FADE));                // let the last words finish fading in
  if (!s.incognito) { try { const full = await jget("/api/sessions/" + s.id); if (full?.id) { S.sessions[s.id] = full; delete S.dirty[s.id]; } } catch { } try { S.usage = await jget("/api/usage"); } catch { } }
  persist(); render();
  if (!curContinuation(S.sessions[s.id] || s)) { const next = S.sessions[s.id] || s; sendNext(next); if (!S.running[next.id]) persistentContinue(next.id); }
}
// Persistent mode (same as desktop web): after each finished reply send a follow-up turn until the user taps Finish or types finish.
const PERSISTENT_PROMPT = "Keep going on the original request. Check your work, continue with the next unfinished step, and only if nothing remains, reply with just \"I'm done\" so persistent mode stops. Do not stop to ask for permission unless a decision is truly needed.";
const PERSISTENT_CAP = 50;
function setPersistent(id, on, quiet) {
  const was = persistentOn(id), lead = isLead(S.sessions[id]);
  if (on) { S.persistent[id] = true; S.autoTurns[id] = 0; } else { if (lead) S.persistent[id] = false; else delete S.persistent[id]; delete S.autoTurns[id]; }
  LS.set("mc.leadPersistent", Object.fromEntries(Object.entries(S.persistent).filter(([k]) => isLead(S.sessions[k]))));
  if (was !== !!on && !quiet) toast(on ? "Persistent mode on" : "Persistent mode off");
  render();
}
function togglePersistent() {
  const s = cur();
  if (!s) { newChat(false); }
  const t = cur();
  if (t.incognito) return toast("Persistent mode is not available in incognito chats.");
  setPersistent(t.id, !persistentOn(t.id));
}
function persistentContinue(id) {
  if (!persistentOn(id)) return;
  const c = S.sessions[id];
  if (S.stopped?.[id] || !c || c.incognito) { delete S.stopped?.[id]; return setPersistent(id, false, true); }
  if ((S.queue[id] || []).length || openAsk(c) || c.working || curContinuation(c)) return;
  { const last = c.messages.at(-1); if (last?.role === "agent" && /idle and waiting|nothing (else )?(remains|is left|left to do)|^\W*i['’]m done\W*$/im.test(last.text || "")) { delete S.autoTurns[id]; return; } }   // the agent said it is done: wait for the user
  if ((S.autoTurns[id] || 0) >= PERSISTENT_CAP) { setPersistent(id, false); c.messages.push({ id: uid(), role: "agent", text: `Persistent mode turned off after ${PERSISTENT_CAP} automatic turns.`, done: true, created: Date.now() }); touch(c); render(); return; }
  setTimeout(() => {
    const now = S.sessions[id];
    if (!persistentOn(id) || !now || S.running[id] || (S.queue[id] || []).length || openAsk(now) || now.working) return;
    S.autoTurns[id] = (S.autoTurns[id] || 0) + 1; start(now, PERSISTENT_PROMPT);
  }, 2000);
}
function curContinuation(s) {
  const last = s?.messages?.at(-1);
  return s && !S.running[s.id] && !s.working && last?.done ? last.continuation : null;
}
async function keepGoing() {
  const s = cur(); if (!curContinuation(s)) return;
  S.running[s.id] = true; render();
  const msg = s.messages.at(-1);
  if (msg.continuation?.model) { s.model = msg.continuation.model; persist(); }
  const body = { sessionId: s.id, continueReply: msg.id, effort: S.effort, permission: permFor(s), planMode: planning(), canApprove: true, client: "phone" };
  await stream("/api/chat", { method: "POST", body: JSON.stringify(body) }, s, msg, 0, true);
}
async function reattach(s, msg) {
  try {
    const m = (await jget("/api/sessions?since=0")).sessions.find(x => x.id === s.id);
    if (m && !m.working) { const full = await jget("/api/sessions/" + s.id); S.sessions[s.id] = full; persist(); render(); return; }
    S.running[s.id] = true; msg.text = ""; msg.thinking = ""; msg.activities = []; await stream("/api/jobs/" + s.id + "/stream?from=0", {}, s, msg, 0);
  } catch (e) { S.running[s.id] = false; if (String(e.message) === "unauthorized" || !S.token) { if (!settingsBusy()) render(); return; } setTimeout(() => reattach(s, msg), 4000); }
}
async function reconnect() { const s = cur(), msg = s?.messages.at(-1); if (!s || !msg || S.running[s.id]) return; if (!S.token) return toast("Sign in under Settings to send"); toast("Reconnecting…"); await reattach(s, msg); }
async function stop() { const s = cur(); if (s) { (S.stopped ||= {})[s.id] = true; try { await api("/api/stop", { method: "POST", body: JSON.stringify({ sessionId: s.id }) }); } catch { } } }

// ---------- questions from the model (same rules as AskUser.swift on the Mac) ----------
function stripAsk(text) {
  if (!text || !text.includes("<")) return text || "";
  let out = text.replace(/<ask>[\s\S]*?<\/ask>/g, "");
  const open = out.indexOf("<ask>"); if (open >= 0) out = out.slice(0, open);
  for (let n = 4; n > 0; n--) if (out.endsWith("<ask>".slice(0, n))) { out = out.slice(0, -n); break; }
  return out.trim();
}
// The question still waiting: the newest message is a finished reply that ends with one nobody skipped.
function openAsk(s) {
  const last = s?.messages?.at(-1);
  return s && !S.running[s.id] && !s.working && last && last.role !== "user" && last.done && last.ask && !last.ask.closed ? last.ask : null;
}
function askHtml(s) {
  const q = openAsk(s); if (!q) return "";
  return `<div class="ask"><div class="ask-head">${ICON.ask}<b>${esc(q.question)}</b><button data-act="skipask" aria-label="Skip question">×</button></div>${(q.options || []).map((o, i) => `<button class="ask-opt" data-act="answer:${i}"><span>${i + 1}</span>${esc(o)}</button>`).join("")}<div class="ask-other"><input id="askother" placeholder="${q.options?.length ? "Something else" : "Your answer"}" enterkeyhint="send"><button data-act="answerother" aria-label="Send answer">↑</button></div></div>`;
}
function queueHtml(chat) {
  const queue = chat && S.queue[chat.id];
  return queue?.length ? `<div class="queue">${queue.map((text, i) =>
    `<div class="queued"><span>⏱</span><span class="grow">${esc(text.replace(PICTURE, "[picture]"))}</span>${S.handed[chat.id]?.includes(text) ? "" : `<button data-act="unqueue:${i}" aria-label="Remove queued message">×</button>`}</div>`
  ).join("")}</div>` : "";
}
function writeApprovalHtml(chat) {
  const review = S.approvals[chat?.id];
  if (!review) return "";
  return `<div class="ask"><b>${esc(review.title || "Review proposed file")}</b><div class="sub">${esc(review.path)}</div>
    <details><summary>${review.title ? "Action details" : "Proposed contents"}</summary><pre class="write-preview">${esc(review.content)}</pre></details>
    <div class="row"><button class="btn" data-act="writeapproval:no" ${review.sending ? "disabled" : ""}>Decline</button>
    <button class="btn pri" data-act="writeapproval:yes" ${review.sending ? "disabled" : ""}>Approve</button></div></div>`;
}
function drawWriteApproval(chat) {
  const el = $("#write-approval");
  if (el) el.innerHTML = writeApprovalHtml(chat);
}
async function answerWriteApproval(approved) {
  const chat = cur(), review = S.approvals[chat?.id];
  if (!review || review.sending) return;
  review.sending = true;
  drawWriteApproval(chat);
  try {
    const result = await api("/api/desktop/approve", {
      method: "POST", body: JSON.stringify({ id: review.id, ok: approved }),
    });
    if (result.status === 409) {
      if (S.approvals[chat.id] === review) delete S.approvals[chat.id];
      toast("This approval has already been answered or expired.");
    } else if (!result.ok) throw new Error("Approval could not be sent.");
    if (S.approvals[chat.id] === review) delete S.approvals[chat.id];
  } catch (error) {
    review.sending = false;
    toast(error.message);
  }
  if (S.sel === chat.id) drawWriteApproval(chat);
}
function answerAsk(answer) {
  const s = cur(); if (!s) return;
  if (answer && answer.trim()) { S.text = answer.trim(); send(); return; }
  const last = s.messages.at(-1); if (last?.ask) { last.ask.closed = true; touch(s); sync(); }
  render();
}
const WORDS = ["Thinking", "Pondering", "Noodling", "Cogitating", "Percolating", "Ruminating", "Mulling", "Simmering", "Brewing", "Tinkering", "Musing", "Whirring"];

// ---------- /btw: a side question answered from the chat so far, never added to it (same as the Mac) ----------
function btwPrompt(question, history) {
  const recent = history.slice(-10).map(m => (m.role === "user" ? "User" : "Assistant") + ": " + m.text.slice(0, 1200)).join("\n\n");
  return "This is a quick side question, asked while another chat goes on. Answer it briefly from what you know and from the chat below. Do not use tools, run commands or change any files.\n\nRecent chat:\n" + (recent || "(empty)") + "\n\nSide question: " + question;
}
async function startBtw(question) {
  endBtw();
  const from = cur(), model = from?.model || S.model;
  const side = { id: uid(), title: "btw", folder: from?.folder || S.folder, model, created: Date.now(), updated: Date.now(), messages: [], incognito: true };
  const ask = new AbortController();
  S.btw = { question, from: from?.id || null, id: side.id, answer: "", done: false, abort: ask }; render();
  try {
    const r = await api("/api/chat", { method: "POST", signal: ask.signal, body: JSON.stringify({ sessionId: side.id, prompt: btwPrompt(question, (from?.messages || []).filter(m => m.text)), model, folder: side.folder, title: "btw", effort: S.effort, think: thinkingValue(model), permission: "readOnly", incognito: true, session: side }) });
    if (!r.ok) throw new Error((await r.json().catch(() => ({}))).error || "Server error " + r.status);
    const rd = r.body.getReader(), dec = new TextDecoder(); let buf = "";
    for (;;) {
      const { value, done } = await rd.read(); if (done) break;
      buf += dec.decode(value, { stream: true }); let k;
      while ((k = buf.indexOf("\n\n")) >= 0) {
        const chunk = buf.slice(0, k); buf = buf.slice(k + 2);
        if (!chunk.startsWith("data:") || S.btw?.id !== side.id) continue;
        const ev = JSON.parse(chunk.slice(5));
        if (ev.t === "text") S.btw.answer += ev.v; else if (ev.t === "replace") S.btw.answer = ev.v;
        drawBtw();
      }
    }
  } catch (e) { if (S.btw?.id === side.id && e.name !== "AbortError") S.btw.answer ||= e.message; }
  if (S.btw?.id === side.id) { S.btw.done = true; drawBtw(); }
}
function endBtw() {
  const b = S.btw; if (!b) return;
  S.btw = null; b.abort.abort();
  if (!b.done) api("/api/stop", { method: "POST", body: JSON.stringify({ sessionId: b.id }) }).catch(() => { });
}
function btwHtml() {
  const b = S.btw; if (!b || b.from !== (cur()?.id || null)) return "";
  return `<div class="btw"><div class="ask-head"><span class="btw-tag">btw</span><b>${esc(b.question)}</b><button data-act="endbtw" aria-label="Close side answer">×</button></div><div class="btw-answer">${b.answer ? md(stripAsk(b.answer)) : '<span class="sub">Answering…</span>'}</div><div class="sub">Not added to the chat. Closing this deletes it.</div></div>`;
}
function drawBtw() { const old = $(".btw"), h = btwHtml(); if (old) { if (h) old.outerHTML = h; else old.remove(); } else if (h) $("#cards")?.insertAdjacentHTML("afterbegin", h); }

// ---------- render ----------
// Follow a reply only while you are at the bottom. Touching the list lets go; scrolling back down picks it up again.
let stick = true, touching = false;
function follow() { const m = $("#msgs"); if (m && stick && !touching) m.scrollTop = m.scrollHeight; }
function watchScroll(el) {
  const atEnd = () => el.scrollHeight - el.scrollTop - el.clientHeight < 40;
  // The words under your finger may be redrawn mid-swipe, and then the lift is only reported to the old piece.
  el.addEventListener("touchstart", e => {
    touching = true; stick = false;
    const lifted = () => { touching = false; stick = atEnd(); };
    e.target.addEventListener("touchend", lifted, { once: true, passive: true });
    e.target.addEventListener("touchcancel", lifted, { once: true, passive: true });
  }, { passive: true });
  el.addEventListener("wheel", e => { if (e.deltaY < 0) stick = false; }, { passive: true });
  el.addEventListener("scroll", () => { if (!touching && atEnd()) stick = true; }, { passive: true });
}
// A reply in the order it happened. `at` counts characters written before a tool call; old chats have none.
// Keep disclosures open while streaming replaces a reply's DOM.
const openCommandDetails = new Set();
function rememberDisclosure(el) {
  const key = el.dataset?.commandKey;
  if (!key || !el.isConnected) return;
  if (el.open) openCommandDetails.add(key); else openCommandDetails.delete(key);
}
document.addEventListener("toggle", event => rememberDisclosure(event.target), true);
function commandDisclosure(key) {
  return `data-command-key="${esc(key)}"${openCommandDetails.has(key) ? " open" : ""}`;
}
// Group only adjacent commands, preserving the text written between groups.
function commandParts(text, calls) {
  return replyParts(text, calls);
}
function commandHTML(calls, key) {
  key += ":tools:" + calls[0].id;
  const rows = calls.map(a => `<details class="command ${esc(a.status)}" ${commandDisclosure(key + ":" + a.id)}><summary>${esc(a.title)} · ${esc(a.status)}</summary><pre>${esc(a.detail || a.status)}</pre></details>`).join("");
  const status = calls.some(a => a.status === "running") ? " · running" : "";
  const failed = calls.some(a => a.status === "failed") ? " · failed" : "";
  return calls.length > 1 ? `<details class="command-group" ${commandDisclosure(key + ":group")}><summary>${calls.length} commands${status}${failed}</summary>${rows}</details>` : rows;
}
function replyParts(text, acts) {
  const chars = [...(text || "")], parts = [];
  let from = 0, calls = [];
  const words = end => chars.slice(from, end).join("").replace(/^\n+|\n+$/g, "");
  for (const a of acts || []) {
    let cut = Math.min(a.at || 0, chars.length);
    while (cut > 0 && cut < chars.length && chars[cut - 1] !== "\n" && chars[cut] !== "\n") cut++;  // never break a line
    if (cut > from) {
      const w = words(cut); from = cut;
      if (w) { if (calls.length) parts.push({ calls }); calls = []; parts.push({ words: w }); }
    }
    calls.push(a);
  }
  const rest = words(chars.length);
  if (calls.length) parts.push({ calls });
  if (rest) parts.push({ words: rest });
  return parts;
}
function userHtml(text) {
  const names = [...text.matchAll(PICTURE)].map(x => x[2]), words = text.replace(PICTURE, "").trim();
  return (names.length ? `<div class="userpics">${names.map(n => pictureHtml("picture", n)).join("")}</div>` : "") + (words ? `<div class="msg user">${esc(words)}</div>` : "");
}
function msgHtml(m) {
  const key = m.id || "reply";
  if (m.role === "user") return userHtml(m.text);
  const thinking = m.thinking ? `<details class="think" ${commandDisclosure(key + ":thinking")}><summary>${!m.done && !m.text ? "Thinking" : "Thought for a while"} · ${Math.ceil(new TextEncoder().encode(m.thinking).length / 4)} tokens</summary><div>${esc(m.thinking)}</div></details>` : "";
  // A question block is the box's, not part of the words (also while it is still arriving).
  const body = commandParts(stripAsk(m.text), m.activities).map(p => p.calls ? commandHTML(p.calls, m.id || "reply") : `<div class="said">${md(p.words)}</div>`).join("");
  const s = cur(), since = Math.max(0, (Date.now() - (m.created || Date.now())) / 1000);
  const status = m.background ? `<div class="stats">Done · ${m.background} command${m.background === 1 ? "" : "s"} still running</div>`
    : s && !S.running[s.id] && !s.working ? ""                 // interrupted: the card below offers Reconnect, no spinner
    : `<div class="thinking-status"><span class="thinking-star" style="color:${SRC[s?.model?.provider] || SRC.claude};animation-delay:-${Date.now() % 4000}ms">✳</span><span>${esc((s && S.note[s.id]) || WORDS[Math.floor(since / 3.2) % WORDS.length] + "…")}</span><span>${elapsedText(since)}</span></div>`;
  return `<div class="msg agent">${m.activities?.some(a => a.title === "Context compacted") ? '<div class="stats">Context compacted · system instructions retained</div>' : ""}${m.capability ? `<div class="stats" role="status">${esc(m.capability)}</div>` : ""}${m.route ? `<div class="stats">${esc(m.route)}</div>` : ""}${thinking}${body}${m.ask ? `<div class="stats ask-note">${ICON.ask}${esc(m.ask.question)}${m.ask.options?.length ? "  [" + m.ask.options.map(esc).join(" / ") + "]" : ""}</div>` : ""}${!m.done ? status : m.text ? `<button class="copy-text" data-act="copyreply:${esc(key)}">Copy reply</button>` : ""}${m.stats ? `<div class="stats">${esc(m.stats)}</div>` : ""}</div>`;
}
// New words fade in. `fadeMarks` remembers how long the reply was a moment ago.
const FADE = 350;
let fadeMarks = [], fadeId = "";
function fadeNew(box, id) {
  const now = performance.now(), length = box.textContent.length;
  if (fadeId !== id) { fadeId = id; fadeMarks = [{ n: 0, at: -1e9 }]; }
  if (length > fadeMarks.at(-1).n) fadeMarks.push({ n: length, at: now });
  while (fadeMarks.length > 1 && now - fadeMarks[1].at > FADE) fadeMarks.shift();
  const walker = document.createTreeWalker(box, NodeFilter.SHOW_TEXT), nodes = [];
  while (walker.nextNode()) nodes.push(walker.currentNode);
  let at = 0;
  for (const node of nodes) {
    let text = node, from = at; at += node.length;
    for (let i = 1; i < fadeMarks.length && text; i++) {
      const lo = Math.max(from, fadeMarks[i - 1].n), hi = Math.min(at, fadeMarks[i].n);
      if (hi <= lo) continue;
      if (lo > from) { text = text.splitText(lo - from); from = lo; }
      const rest = hi < at ? text.splitText(hi - from) : null;
      const span = document.createElement("span"); span.className = "fresh"; span.style.animationDelay = (fadeMarks[i].at - now) + "ms";
      text.replaceWith(span); span.appendChild(text);
      text = rest; from = hi;
    }
  }
}
function renderMsgs() {
  const s = cur(), el = $("#msgs"); if (!el) return;
  el.querySelectorAll("[data-command-key]").forEach(rememberDisclosure);
  const blank = !s || !s.messages.length; el.classList.toggle("blank", blank);
  if (blank) {
    const note = homeStatus();
    el.innerHTML = s?.incognito ? `<div class="empty inc"><div class="incl">${ICO.eyeslash}<span>Incognito</span></div><h2>Not saved. Gone when you close the app.</h2></div>`
      : `<div class="empty ${S.text ? "typing" : ""}"><h2>What should we work on today?</h2>${note ? `<div class="sub">${esc(note)}</div>` : ""}</div>`;
    return;
  }
  transcriptPage.render(s, el, el, (m,i) => `<div data-message data-m="${i}">${msgHtml(m)}</div>`, renderMsgs);
  const last = s.messages.at(-1);
  const turn = el.querySelector(".latest-turn");
  if (!S.running[s.id] && !s.working && last.role !== "user" && !last.done) (turn || el).insertAdjacentHTML("beforeend", `<div class="card interrupted glass"><span>Reply interrupted</span><button class="lnk" data-act="reconnect">Reconnect</button></div>`); if (turn) turn.style.minHeight = Math.max(0, el.clientHeight - 22) + "px";
  loadPictures();
}
// While a reply streams only its own block is redrawn, so the rest stays put under your finger.
function renderLast() {
  const s = cur(), el = $("#msgs"); if (!el || !s) return;
  const m = s.messages.at(-1), old = el.querySelector(`[data-m="${s.messages.length-1}"]`);
  if (!m || Number(el.dataset.total) !== s.messages.length || !old) return renderMsgs();
  old.querySelectorAll("[data-command-key]").forEach(rememberDisclosure);
  old.innerHTML = msgHtml(m);
  const said = [...old.querySelectorAll(".said")].at(-1);  // only the newest words fade in
  if (said && m.text) fadeNew(said, m.id + ":" + old.querySelectorAll(".said").length);
  loadPictures();
}
// ---------- usage: three rings (5-hour outside, weekly inside) and the balance, like the iPhone ----------
const RING = { claude: "#e87345", dad: "#f55ca3", codex: "#40adff" };
const pctOf = w => !w ? null : w.resetsAt <= Date.now() ? 0 : Math.min(100, w.percent);
function usageRings() {
  const dad = (S.accounts || []).find(a => /dad|father/i.test(a.label || "")) || (S.accounts || [])[0];
  const u = S.usage || {};
  return [
    { id: "claude", name: "Jonathan's Claude", color: RING.claude, five: u.claude?.["5h"], week: u.claude?.week },
    { id: "dad", name: "Dad's Claude", color: RING.dad, five: dad?.["5h"], week: dad?.week },
    { id: "codex", name: "Codex", color: RING.codex, five: u.codex?.["5h"], week: u.codex?.week },
  ].map(r => ({ ...r, fivePct: pctOf(r.five), weekPct: pctOf(r.week) }));
}
function ringSvg(r) {
  const arc = (rad, w, pct, color, op) => `<circle cx="23" cy="23" r="${rad}" fill="none" stroke="${color}" stroke-opacity="${op * .2}" stroke-width="${w}"/>` +
    (pct ? `<circle cx="23" cy="23" r="${rad}" fill="none" stroke="${color}" stroke-opacity="${op}" stroke-width="${w}" stroke-linecap="round" pathLength="100" stroke-dasharray="${Math.max(pct, 3)} 100" transform="rotate(-90 23 23)"/>` : "");
  return `<span class="ring46"><svg viewBox="0 0 46 46" width="46" height="46" aria-hidden="true">${arc(19, 4, r.fivePct, r.color, 1)}${arc(13.5, 3, r.weekPct, r.color, .75)}</svg><b>${r.fivePct == null ? "-" : Math.round(r.fivePct)}</b></span>`;
}
const spokenRing = r => `${r.name}: 5 hour window ${r.fivePct == null ? "unknown" : Math.round(r.fivePct) + " percent"}, weekly window ${r.weekPct == null ? "unknown" : Math.round(r.weekPct) + " percent"}`;
function ringsHtml() {
  const c = S.credits && S.credits.left != null ? Number(S.credits.left) : null, parts = c == null ? null : c.toFixed(2).split(".");
  return usageRings().map(r => `<span role="img" aria-label="${esc(spokenRing(r))}">${ringSvg(r)}</span>`).join("") +
    (parts ? `<span class="bal ${c < 2 ? "low" : ""}" aria-label="OpenRouter balance $${c.toFixed(2)}"><span>$${parts[0]}</span><small>.${parts[1]}</small></span>` : "");
}
function updateUsage() { const r = $(".rings"); if (r) r.innerHTML = ringsHtml(); }
function leftString(ms) { const s = (ms - Date.now()) / 1000 | 0; if (s <= 0) return "now"; const m = s / 60 | 0, h = m / 60 | 0, d = h / 24 | 0; return d ? `${d}d ${h % 24}h` : h ? `${h}h ${m % 60}m` : `${Math.max(1, m)}m`; }
async function loadAccounts() { try { S.accounts = (await jget("/api/usage/accounts")).accounts || []; } catch { } }
async function loadCredits() { try { const c = await jget("/api/credits"); if (c && c.left != null) S.credits = c; } catch { } }
async function refreshUsageAll() {
  if (S.usageBusy) return;
  S.usageBusy = true; S.usageNote = "Rechecking usage…"; render();
  let ok = true;
  for (const which of ["claude", "codex"]) { try { S.usage = await jget("/api/usage?refresh=" + which); } catch { ok = false; } }
  await loadAccounts(); await loadCredits();
  S.usageBusy = false; S.usageNote = ok ? "Usage updated." : "Could not refresh. Showing the last known values."; render();
}
function usageSheet() {
  if (S.sheet.history) return hdr("Usage history", `<button class="back" data-act="usageback">${ICO.back}Back</button>`, doneBtn) + `<div class="body pad">${UsageHistoryUI.page()}</div>`;
  const line = (title, pct, w) => `<div class="uline"><span>${title}</span><b>${pct == null ? "No reading" : Math.round(pct) + "% used"}</b>${w && pct != null ? `<small>resets in ${leftString(w.resetsAt)}</small>` : ""}</div>`;
  return hdr("Usage", "", doneBtn) + `<div class="body pad">
    ${usageRings().map(r => `<div class="card"><div class="uname"><i style="background:${r.color}"></i>${esc(r.name)}</div>${line("5 hour window", r.fivePct, r.five)}${line("Weekly window", r.weekPct, r.week)}</div>`).join("")}
    ${S.credits && S.credits.left != null ? `<div class="sub">OpenRouter balance $${Number(S.credits.left).toFixed(2)} of $${Number(S.credits.total || 0).toFixed(2)}</div>` : ""}
    <button class="btn wide" data-act="usagerefresh" ${S.usageBusy ? "disabled" : ""}>${ICO.refresh} ${S.usageBusy ? "Checking…" : "Refresh usage"}</button>
    ${S.usageNote ? `<div class="sub" role="status">${esc(S.usageNote)}</div>` : ""}
    ${window.UsageHistoryUI ? `<button class="btn wide" data-act="usagehistory">${ICO.chart} Usage history</button>` : ""}</div>`;
}

// ---------- the pixel robot: paces sideways in the free space right of the rings, only while a reply runs ----------
const BOT = { body: ["....##....", "..######..", "..#.##.#..", "..######..", ".########.", ".#.####.#."], legsA: ["...#..#...", "..##..##.."], legsB: ["...#..#...", "...##.##.."], stand: ["...#..#...", "...#..#..."] };
let botFrame = 0;
function drawBot() {
  botFrame = 0;
  const c = $(".mascot canvas"); if (!c) return;
  const dpr = Math.min(2, devicePixelRatio || 1), W = c.parentElement.clientWidth, H = 46;
  if (c.width !== Math.round(W * dpr) || c.height !== Math.round(H * dpr)) { c.width = Math.round(W * dpr); c.height = Math.round(H * dpr); c.style.width = W + "px"; c.style.height = H + "px"; }
  const g = c.getContext("2d"); g.setTransform(dpr, 0, 0, dpr, 0, 0); g.clearRect(0, 0, W, H);
  if (!S.running[S.sel]) return;
  const t = performance.now() / 1000, still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const w = 16, speed = 38, pause = .9, travel = Math.max(1, W - w - 8), leg = travel / speed, p = t % (2 * (leg + pause));
  let d, right, moving;
  if (still) [d, right, moving] = [0, true, false];
  else if (p < leg) [d, right, moving] = [p * speed, true, true];
  else if (p < leg + pause) [d, right, moving] = [travel, true, false];
  else if (p < 2 * leg + pause) [d, right, moving] = [travel - (p - leg - pause) * speed, false, true];
  else [d, right, moving] = [0, false, false];
  const rows = BOT.body.concat(!moving ? BOT.stand : Math.floor(t * 6) % 2 === 0 ? BOT.legsA : BOT.legsB), cell = w / rows.length;
  g.fillStyle = "rgba(255,255,255,.13)"; g.fillRect(4, H - 1, W - 8, 1);              // the baseline the feet stand on
  g.fillStyle = "#e87345";
  g.save(); g.translate(4 + Math.round(d) + (right ? 0 : w), H - 1 - w); if (!right) g.scale(-1, 1);
  rows.forEach((row, y) => [...row].forEach((ch, x) => { if (ch !== ".") g.fillRect(x * cell, y * cell, cell + .2, cell + .2); }));
  g.restore();
  botFrame = requestAnimationFrame(drawBot);
}
function wakeBot() { if (!botFrame && S.running[S.sel]) botFrame = requestAnimationFrame(drawBot); else if (!S.running[S.sel]) drawBot(); }

// ---------- top bar, composer and the three-dots menu ----------
const ICO = {
  sidebar: line('<rect x="3" y="4" width="18" height="16" rx="3"/><path d="M9 4v16"/>'), plus: line('<path d="M12 5v14M5 12h14"/>'),
  dots: `<svg class="ic" viewBox="0 0 24 24" fill="currentColor"><circle cx="5" cy="12" r="1.9"/><circle cx="12" cy="12" r="1.9"/><circle cx="19" cy="12" r="1.9"/></svg>`,
  eyeslash: line('<path d="M3 3l18 18M10.6 6.1A9.6 9.6 0 0 1 12 6c5 0 8.5 4 9.5 6a14 14 0 0 1-2.6 3.4M6.6 7.6A14 14 0 0 0 2.5 12c1 2 4.5 6 9.5 6 1.5 0 2.8-.4 4-1M9.9 9.9a3 3 0 0 0 4.2 4.2"/>'),
  up: `<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M12 19V5M5 12l7-7 7 7"/></svg>`,
  stop: `<svg class="ic" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="6" width="12" height="12" rx="2.5"/></svg>`,
  chevron: line('<path d="m6 9 6 6 6-6"/>'), next: line('<path d="m9 6 6 6-6 6"/>'), back: line('<path d="m15 6-6 6 6 6"/>'),
  bars: line('<path d="M5 20v-5M12 20V9M19 20V4"/>'), clip: line('<rect x="6" y="4" width="12" height="17" rx="2"/><path d="M9 4h6v3H9zM9 12h6M9 16h4"/>'),
  sliders: line('<path d="M4 7h10M18 7h2M4 17h2M10 17h10"/><circle cx="16" cy="7" r="2"/><circle cx="8" cy="17" r="2"/>'),
  check: line('<path d="m5 12 5 5 9-10"/>'), clock: line('<circle cx="12" cy="12" r="8"/><path d="M12 8v4l3 2"/>'),
  refresh: line('<path d="M20 11a8 8 0 1 0-2.3 5.7M20 5v6h-6"/>'), chart: line('<path d="M5 20V10M12 20V4M19 20v-7"/>'),
  duet: line('<circle cx="9" cy="8" r="3"/><path d="M3 20c0-3.3 2.7-6 6-6s6 2.7 6 6M16 5a3 3 0 0 1 0 6M18 14c2 .8 3 3 3 6"/>'),
  newchat: line('<rect x="4" y="4" width="16" height="16" rx="3"/><path d="M12 9v6M9 12h6"/>'),
  newproj: line('<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path d="M12 10v5M9.5 12.5h5"/>'),
  gear: line('<circle cx="12" cy="12" r="3"/><path d="M12 3v3M12 18v3M3 12h3M18 12h3M5.6 5.6l2.1 2.1M16.3 16.3l2.1 2.1M18.4 5.6l-2.1 2.1M7.7 16.3l-2.1 2.1"/>'),
  cpu: line('<rect x="6" y="6" width="12" height="12" rx="2"/><path d="M9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4"/>'),
  text: line('<path d="M4 6h16M4 12h16M4 18h10"/>'), archive: line('<rect x="3" y="4" width="18" height="5" rx="1.5"/><path d="M5 9v9a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V9M10 13h4"/>'),
  size: line('<path d="M3 19 8 6l5 13M5 15h6M15 19l3-7 3 7M16 17h4"/>'), bell: line('<path d="M6 17V11a6 6 0 0 1 12 0v6l2 2H4zM10 21h4"/>'),
  infinity: line('<path d="M12 12c-2-3-3-4-5-4a4 4 0 1 0 0 8c2 0 3-1 5-4s3-4 5-4a4 4 0 1 1 0 8c-2 0-3-1-5-4z"/>'),
  person: line('<circle cx="12" cy="8" r="4"/><path d="M4 21c0-4 3.6-7 8-7s8 3 8 7"/>'), plug: line('<path d="M9 3v5M15 3v5M6 8h12v3a6 6 0 0 1-12 0zM12 17v4"/>'),
};
const syncState = () => !S.online ? "Offline" : S.syncing ? "Syncing" : "Synced";
function updateSync() { const e = $(".sync"); if (e) { const st = syncState(); e.className = "sync " + st.toLowerCase(); e.querySelector("b").textContent = st; e.setAttribute("aria-label", st); } }
const folderName = s => { const f = (s && s.folder) || S.folder; return f ? (f.split("/").filter(Boolean).at(-1) || f) : "none"; };
function topHtml(s, lead) {
  const prov = (lead ? s?.model?.provider : null) || S.model.provider, st = syncState();
  const center = lead ? `<div class="topc"><div class="leadt">${mark(prov)}<span class="ell">${esc(s?.title || "New session")}</span></div></div>`
    : `<div class="topc"><button class="glass pillc" data-act="model" aria-label="Model: ${esc(compact(S.model.name))}">${s?.incognito ? `<span class="dim">${ICO.eyeslash}</span>` : ""}${mark(S.model.provider)}<span class="ell">${esc(compact(S.model.name).replace(/^Claude /, ""))}</span><span class="chev">${ICO.chevron}</span></button></div>`;
  return `<div class="top"><button class="ib" data-act="drawer" aria-label="Open chats">${ICO.sidebar}</button><span class="grow"></span><span class="sync ${st.toLowerCase()}" aria-label="${st}"><i></i><b>${st}</b></span><button class="ib" data-act="new" aria-label="New session">${ICO.plus}</button>${center}</div>` +
    (!lead && s?.messages?.length ? `<div class="subtitle" title="${esc(s.title)}">${esc(s.title)}</div>` : "");
}
function menuHtml(s, lead) {
  const eff = efforts(), thinking = thinkingValues(), running = s && S.running[s.id];
  const row = (act, icon, name, value, extra = "") => `<button class="mrow" data-act="mm:${act}" ${extra}><span class="mi">${icon}</span><span class="mn">${name}</span>${value ? `<em>${esc(value)}</em>` : ""}</button>`;
  let out = row("photo", ICON.photo, "Photo Library", "", draftPictures.items.length + draftPictures.pending >= 4 ? "disabled" : "");
  out += '<hr>';
  out += row("perm", ICON.readOnly, "Permissions", (effectiveRestriction() || "").split(" · ")[0] || PERMS.find(p => p[0] === chosenPermission())?.[1] || "Auto");
  if (thinking.length) out += row("think", ICON.brain, "Thinking", thinking.length > 1 ? thinkingLabel(thinkingValue()).replace(/^Thinking: ?/, "") : "Always");
  else if (eff.length) out += row("effort", ICO.bars, "Effort", EFFORT_NAMES[S.effort] || S.effort);
  if (S.models?.planMode) out += row("plan", ICO.clip, "Plan mode", "", `aria-pressed="${planning()}" ${running ? "disabled" : ""}`).replace("</button>", `${planning() ? `<span class="mc">${ICO.check}</span>` : ""}</button>`);
  out += '<hr>';
  out += row("persistent", ICO.infinity, "Persistent mode", "", `aria-pressed="${persistentOn(s?.id)}"`).replace("</button>", `${persistentOn(s?.id) ? `<span class="mc">${ICO.check}</span>` : ""}</button>`);
  if (S.model.provider === "ollama") out += row("local", ICO.sliders, "Local model settings");
  if (!lead) out += row("folder", ICON.folder, "Working folder", folderName(s));
  return `<div class="menu-bg" data-act="closemenu"></div><div class="menu glass" role="menu">${out}</div>`;
}
const homeStatus = () => !S.token ? "Sign in under Settings to connect to your server." : !S.online && !S.models ? "Not connected to your server yet. Your sessions are kept on this device." : "";
function render() {
  chatHistory.visit(S.sel);
  if (!S.text) S.tall = false;                               // an empty box is always the one-line layout
  const app = $("#app"), s = cur(), lead = isLead(s), running = s && S.running[s.id], typed = !!S.text.trim() || draftPictures.items.length > 0;
  const continuation = curContinuation(s), blank = !s || !s.messages.length;
  const before = $("#msgs"), keepAt = before ? before.scrollTop : 0, same = before?.dataset.chat === String(S.sel);
  before?.querySelectorAll("[data-command-key]").forEach(rememberDisclosure);
  app.className = "ts-" + S.textSize;
  const kept = [...document.querySelectorAll(".sheet input[id], .sheet textarea[id]")].filter(f => f.type !== "checkbox" && f.type !== "radio" && f.type !== "range").map(f => ({ id: f.id, value: f.value, focus: f === document.activeElement, at: f.selectionStart }));
  app.innerHTML = `${topHtml(s, lead)}
  <div id="msgs" data-chat="${S.sel}"></div>
  <div class="composer">
    <div id="cards">${btwHtml()}${askHtml(s)}<div id="write-approval">${writeApprovalHtml(s)}</div>
    ${continuation ? `<div class="ask glass"><button class="btn pri" data-act="continue">Keep going with ${esc(continuation.label || (continuation.provider === "codex" ? "Codex" : "Claude"))}${continuation.model ? " (" + esc(continuation.model.name || continuation.model.id) + ")" : ""}</button></div>` : ""}
    <div id="workers">${workersHtml(s)}</div>
    <div id="message-queue">${queueHtml(s)}</div></div>
    ${S.slashOpen ? slashHtml() : ""}
    <div class="usage"><button class="rings" data-act="usagesheet" aria-label="Show usage details">${ringsHtml()}</button><div class="mascot" aria-hidden="true"><canvas></canvas></div></div>
    <div class="boxwrap">${S.menu ? menuHtml(s, lead) : ""}
    <div class="box glass">${draftPictures.items.length || draftPictures.pending ? `<div class="strip">${draftPictures.items.map(p => `<span class="th"><img src="${p.url}" alt=""><button data-act="rmpic:${p.name}" aria-label="Remove picture">×</button></span>`).join("")}${draftPictures.pending ? '<span class="th wait">…</span>' : ""}</div>` : ""}
      <div class="crow ${S.tall ? "tall" : ""}">
        <div class="lb"><button class="circ glass" data-act="menu" aria-label="More options" aria-expanded="${S.menu}" data-testid="more-button">${ICO.dots}</button>${persistentOn(s?.id) ? `<button class="pill-finish glass" data-act="finishpersistent" aria-label="Finish Persistent mode" data-testid="finish-button">Finish</button>` : ""}${!lead && blank ? `<button class="circ glass ${s?.incognito ? "on" : ""}" data-act="incogtoggle" aria-label="${s?.incognito ? "Incognito, on. Tap to leave" : "Start incognito session"}" data-testid="incognito-button">${ICO.eyeslash}</button>` : ""}</div>
        <textarea id="in" rows="1" placeholder="${s?.incognito ? "Incognito, not saved" : "Message"}">${esc(S.text)}</textarea>
        ${sendButton(running, typed)}
      </div></div></div>
  </div>
  ${S.drawer ? drawerHtml() : ""}${S.sheet ? sheetHtml() : ""}${S.toast ? `<div class="toast">${esc(S.toast)}</div>` : ""}`;
  renderMsgs(); watchScroll($("#msgs")); sizeInput(); wakeBot();
  if (same && !stick) $("#msgs").scrollTop = keepAt; else { stick = true; follow(); }
  const ta = $("#in"); if (ta) { ta.addEventListener("input", onInput); ta.addEventListener("keydown", e => { if (e.key === "Enter" && !e.shiftKey && !/iPhone|iPad|Android/.test(navigator.userAgent)) { e.preventDefault(); send(); } }); }
  for (const k of kept) { const f = document.getElementById(k.id); if (!f || !k.value || f.value) continue; f.value = k.value; if (k.focus) { f.focus(); try { f.setSelectionRange(k.at, k.at); } catch { } } }   // pasted text survives any redraw
  const sl = $(".sheet .body"); if (sl && S._sheetScroll) sl.scrollTop = S._sheetScroll;
}
// Dim until there is something to send; blue with words; Stop while a reply runs and the box is empty.
function sendButton(running, typed) {
  const stopping = running && !typed;
  return `<button class="send circ glass ${stopping ? "stop" : typed ? "ready" : ""}" data-act="${stopping ? "stop" : "send"}" aria-label="${stopping ? "Stop" : "Send"}" ${draftPictures.pending && !stopping || !running && !typed ? "disabled" : ""}>${stopping ? ICO.stop : ICO.up}</button>`;
}
function sizeInput() { const t = $("#in"); if (t) { t.style.height = "auto"; t.style.height = Math.min(t.scrollHeight, window.innerHeight * .3) + "px"; } }
// One line sits between the buttons; once the words wrap they move above, and come back down when the box is empty or fits again.
function fitsOneRow(ta, text) {
  if (text.includes("\n")) return false;
  const row = $(".crow"), lb = $(".lb"), send = $(".send"); if (!row || !lb || !send) return true;
  const g = (fitsOneRow.c ||= document.createElement("canvas")).getContext("2d"); g.font = getComputedStyle(ta).font;
  return g.measureText(text).width < row.clientWidth - lb.offsetWidth - send.offsetWidth - 12 - 16;
}
function onInput(e) {
  const ta = e.target; S.text = ta.value; sizeInput();
  const was = S.tall;
  if (!S.text) S.tall = false;
  else if (S.tall) { if (fitsOneRow(ta, S.text)) S.tall = false; }
  else if (S.text.includes("\n") || ta.scrollHeight > 48) S.tall = true;
  if (S.tall !== was) { $(".crow")?.classList.toggle("tall", S.tall); sizeInput(); }
  const open = /^\/\S*$/.test(S.text); const wasOpen = S.slashOpen; S.slashOpen = open;
  const old = $(".send"); if (old) old.outerHTML = sendButton(!!S.running[S.sel], !!S.text.trim() || draftPictures.items.length > 0);
  $(".empty")?.classList.toggle("typing", !!S.text);
  if (open || wasOpen) { const c = $(".composer"), oldSlash = $(".slash"); const h = open ? slashHtml() : ""; if (oldSlash) oldSlash.remove(); if (h) c.insertAdjacentHTML("afterbegin", h); }
}
const APPCMDS = [["btw", "Ask a side question that stays out of this chat"], ["new", "Start a new chat"], ["incognito", "Start an incognito chat"], ["model", "Choose model"], ["thinking", "Set effort"], ["permissions", "Set permissions"], ["workspace", "Files and changes"], ["notes", "Workspace notes"], ["plan", "Toggle Plan mode"], ["web", "Toggle web search"], ["stop", "Stop the running reply"], ["settings", "Open settings"], ["models", "Manage model list"]];
function slashHtml() {
  const q = S.text.slice(1).toLowerCase();
  const items = [...APPCMDS.map(([n, d]) => ({ n, d, app: n !== "btw" })), ...S.slash.filter(x => (x.provider || "claude") === S.model.provider).map(x => ({ n: x.name, d: x.description }))].filter(x => x.n.toLowerCase().includes(q));
  if (!items.length) return "";
  return `<div class="slash">${items.map(x => `<button class="item" style="width:100%;text-align:left" data-act="slash:${x.app ? "app:" : "skill:"}${esc(x.n)}"><div class="grow"><div>/${esc(x.n)}</div><div class="sub">${esc(x.d)}</div></div></button>`).join("")}</div>`;
}
function chatItem(x) {
  const hit = S.chatQuery.trim() && S.textHits?.[x.id] && !x.title.toLowerCase().includes(S.chatQuery.trim().toLowerCase());
  const sub = hit ? esc(S.textHits[x.id].speaker + ": " + S.textHits[x.id].snippet) : esc((x.model?.name || "").replace(/^Claude /, "") + " · " + ageStr(x.updated));
  return `<button class="item chat ${x.id === S.sel ? "sel" : ""}" data-act="open:${x.id}"><div class="grow"><div>${x.incognito ? `<span class="inc">${ICO.eyeslash}</span> ` : ""}${esc(x.title)}</div><div class="sub">${sub}</div></div><span class="more" data-act="chatmenu:${x.id}" role="button" aria-label="Chat options">⋯</span></button>`;
}
function chatMatches(x, leads) {
  const query = S.chatQuery.trim().toLowerCase();
  if (!x.messages?.length || !!x.archived !== (S.chatFilter === "archived") || leads.has(x.id.toLowerCase())) return false;
  if (S.chatFilter === "folder" && x.folder !== S.folder) return false;
  if (S.chatFilter === "working" && !x.working && !S.running[x.id]) return false;
  const words = query.split(/\s+/).filter(Boolean);
  return !words.length || words.every(w => [x.title, x.folder].some(value => value?.toLowerCase().includes(w))) || !!(S.textHits && S.textHits[x.id]);
}
function drawerChatRows() {
  const leads = new Set(liveProjects().map(p => String(p.leadChat).toLowerCase()));
  return Object.values(all()).filter(x => chatMatches(x, leads)).sort((a, b) => b.updated - a.updated)
    .map(x => chatItem(x)).join("") || '<div class="sub" style="padding:14px">No matching chats.</div>';
}
function openDuet() {
  // Claude Duet's own app answers aibo://; if nothing does, the website opens instead.
  let left = false; const gone = () => { if (document.hidden) left = true; };
  document.addEventListener("visibilitychange", gone, { once: true });
  location.href = "aibo://";
  setTimeout(() => { document.removeEventListener("visibilitychange", gone); if (!left && !document.hidden) window.open("https://claude.ai", "_blank", "noopener"); }, 900);
}
function drawerHtml() {
  const filters = [["all", "All sessions"], ["folder", "This folder"], ["working", "Working"], ["archived", "Archived"]];
  const nav = (act, icon, label) => `<button class="navrow" data-act="${act}">${icon}<span>${label}</span></button>`;
  const projects = liveProjects();
  return `<div class="drawer-bg" data-act="closeDrawer"></div><div class="drawer open">
    <button class="duet glass" data-act="duet">${ICO.duet}<span>Claude Duet</span><small>↗</small></button>
    ${chatHistory.controls("navrow")}
    ${nav("new", ICO.newchat, "New")}${nav("newproject", ICO.newproj, "New project")}
    <div class="chat-search"><input id="chat-search" type="search" aria-label="Search chats" placeholder="Search titles and what was said" value="${esc(S.chatQuery)}"></div>
    <div class="list">${projects.length ? `<h3>Projects</h3>${projects.map(p => `<button class="item" data-act="openproject:${p.id}" data-project="${esc(p.id)}"><span class="pj">∞</span><div class="grow"><div>${esc(p.name)}</div></div><span class="more" data-act="projectmenu:${p.id}" role="button" aria-label="Project options">⋯</span></button>`).join("")}` : ""}
      <h3 class="chats-h"><span>${S.chatFilter === "all" ? "Chats" : filters.find(f => f[0] === S.chatFilter)[1]}</span><select id="chat-filter" aria-label="Chat filter">${filters.map(([k, label]) => `<option value="${k}" ${S.chatFilter === k ? "selected" : ""}>${label}</option>`).join("")}</select></h3>
      <div id="drawer-chats">${drawerChatRows()}</div></div>
    <div class="foot">${nav("incog", ICO.eyeslash, "New incognito session")}${nav("settings", ICO.gear, "Settings")}</div></div>`;
}
const hdr = (title, left = "", right = "") => `<header><span class="hl">${left}</span><span class="ht">${title}</span><span class="hr">${right}</span></header>`;
const doneBtn = '<button class="done" data-act="closeSheet">Done</button>';
function sheetHtml() {
  const sh = S.sheet; let inner = "", cls = "";
  if (sh.t === "perm") inner = hdr("Permissions", "", doneBtn) + `<div class="body">
    ${effectiveRestriction() ? `<div class="stats" role="status">${esc(effectiveRestriction())}</div>` : ""}
    ${S.models?.planMode ? `<button class="item" data-act="plan" aria-pressed="${planning()}" ${S.running[S.sel] ? "disabled" : ""}>Plan mode ${planning() ? "on" : "off"}</button>` : ""}
    ${canSearch() ? `<button class="item" data-act="web" aria-pressed="${S.webSearch ?? (S.model.provider === "ollama")}">Web search ${(S.webSearch ?? (S.model.provider === "ollama")) ? "on" : "off"}</button>` : ""}
    ${PERMS.map(([id, n, d]) => `<button class="item" style="width:100%;text-align:left" data-act="setperm:${id}"><div class="grow"><div>${n}</div><div class="sub">${d}</div></div>${chosenPermission() === id ? "✓" : ""}</button>`).join("")}</div>`;
  else if (sh.t === "think") {
    inner = hdr("Thinking", "", doneBtn) + `<div class="body">${thinkingValues().map((value, index) => `<button class="item" style="width:100%;text-align:left" data-act="setthink:${index}"><span class="grow">${esc(thinkingLabel(value))}</span>${thinkingValue() === value ? "✓" : ""}</button>`).join("")}</div>`;
  } else if (sh.t === "effort") {
    const e = efforts(), i = Math.max(0, e.indexOf(S.effort)), pct = e.length > 1 ? i / (e.length - 1) * 100 : 0;
    inner = `<header>${esc(compact(S.model.name))}<span style="color:var(--dim);font-weight:400">${EFFORT_NAMES[S.effort] || S.effort}</span></header><div class="slider"><div class="track" id="trk"><div class="rail"></div><div class="fill" style="width:${pct}%"></div>${e.map((_, k) => `<div class="dot" style="left:${e.length > 1 ? k / (e.length - 1) * 100 : 0}%"></div>`).join("")}<div class="knob" style="left:${pct}%"></div></div></div>`;
  } else if (sh.t === "model") { cls = "tall"; inner = modelSheet(); }
  else if (sh.t === "folders") inner = hdr("Working folder", "", doneBtn) + `<div class="body">${(S.prefs.folders || []).map(f => `<button class="item" style="width:100%;text-align:left" data-act="setfolder:${esc(f)}"><div class="grow"><div>${esc(f.split("/").pop() || f)}</div><div class="sub">${esc(f)}</div></div>${S.folder === f ? "✓" : ""}</button>`).join("") || '<div class="sub" style="padding:14px">Add folders in Settings.</div>'}</div>`;
  else if (sh.t === "settings") { cls = "tall"; inner = settingsSheet(); }
  else if (sh.t === "workspace") { cls = "tall"; inner = workspaceHtml(sh); }
  else if (sh.t === "project") { const p = projectOf(sh.id); inner = hdr("Rename or edit notes", "", doneBtn) + `<div class="body"><div class="field"><label>Name</label><input id="p-name" value="${esc(p?.name || "")}"></div><div class="field"><label>Notes for the lead</label><textarea id="p-ins" placeholder="Goals, rules and how to check the work.">${esc(p?.instructions || "")}</textarea></div><div style="display:flex;gap:8px;padding:6px 14px"><button class="btn pri" data-act="saveproject:${p ? p.id : ""}">Save</button></div></div>`; }
  else if (sh.t === "projectmenu") inner = hdr(esc(projectOf(sh.id)?.name || ""), "", doneBtn) + `<div class="body"><button class="item" style="width:100%" data-act="editproject:${sh.id}">Rename or edit notes</button><button class="item" style="width:100%;color:var(--del)" data-act="delproject:${sh.id}">Remove project</button></div>`;
  else if (sh.t === "local") inner = hdr("Local model settings", "", doneBtn) + `<div class="body pad"><div class="card">${LocalOptions.html(S.localOptions)}</div><div class="sub">Empty means the model's own default.</div></div>`;
  else if (sh.t === "usage") { cls = "tall"; inner = usageSheet(); }
  else if (sh.t === "chatmenu") inner = hdr(esc(all()[sh.id]?.title || ""), "", doneBtn) + `<div class="body"><button class="item" style="width:100%" data-act="rename:${sh.id}">Rename</button>${all()[sh.id]?.archived ? `<button class="item" style="width:100%" data-act="unarchive:${sh.id}">Restore</button>` : `<button class="item" style="width:100%" data-act="archive:${sh.id}">Archive</button>`}<button class="item" style="width:100%;color:var(--del)" data-act="delete:${sh.id}">Delete</button></div>`;
  return `<div class="sheet-bg" data-act="closeSheet"><div class="sheet ${cls}">${inner}</div></div>`;
}
function workspaceHtml(sheet) {
  const tabs = ["Files", "Changes", "Notes"];
  const header = `<header>Workspace<button data-act="closeSheet">Done</button></header>
    <div class="tabs">${tabs.map(tab => `<button class="tab ${sheet.tab === tab ? "on" : ""}" data-act="worktab:${tab}">${tab}</button>`).join("")}</div>`;
  if (sheet.tab === "Notes") {
    const notes = LS.get("mc.workspace.notes." + sheet.folder, "");
    const name = sheet.folder.split("/").filter(Boolean).at(-1) || "this workspace";
    return header + `<div class="body"><div class="field"><label for="workspace-notes">Notes for ${esc(name)}</label>
      <textarea id="workspace-notes" rows="12">${esc(notes)}</textarea></div></div>`;
  }
  const back = sheet.file ? '<button class="btn back" data-act="workback">Back</button>' : "";
  const tools = sheet.file ? back + `<span class="sub">${esc(sheet.file)}</span>`
    : sheet.tab === "Files" ? `${sheet.directory ? '<button class="btn" data-act="workup">Up</button>' : ""}
      <span class="grow sub">${esc(sheet.directory || "/")}</span><button class="btn" data-act="workhidden" aria-pressed="${sheet.hidden}">Hidden files</button>`
    : `<button class="btn" data-act="workgit:false" aria-pressed="${!sheet.git}">This chat</button><button class="btn" data-act="workgit:true" aria-pressed="${sheet.git}">Git</button>`;
  let content;
  if (sheet.loading) content = '<div class="field" role="status">Loading…</div>';
  else if (sheet.error) content = `<div class="field" role="alert">${esc(sheet.error)}<button class="btn" data-act="workrefresh">Retry</button></div>`;
  else if (sheet.file) content = `<pre class="workspace-preview">${esc(sheet.preview ?? "No preview available.")}</pre>`;
  else content = sheet.entries.map(entry => {
    const path = sheet.tab === "Files" ? [sheet.directory, entry.name].filter(Boolean).join("/") : entry.path;
    return `<button class="item workspace-row" data-act="${entry.dir ? "workdir" : "workfile"}" data-path="${esc(path)}">
      ${entry.dir ? ICON.folder : ""}<span class="grow">${esc(entry.name || entry.path)}</span>${entry.kind ? `<span class="sub">${esc(entry.kind)}</span>` : ""}</button>`;
  }).join("") || `<div class="field">${sheet.tab === "Files" ? "This folder is empty." : "No changes to show."}</div>`;
  return header + `<div class="workspace-tools">${tools}<button class="btn" data-act="workrefresh" aria-label="Refresh workspace">Refresh</button></div><div class="body">${content}</div>`;
}
function openWorkspace(tab = "Files") {
  S.drawer = false;
  S.sheet = { t: "workspace", tab, folder: cur()?.folder || S.folder, session: S.sel, directory: "", file: null, hidden: false, git: false, entries: [] };
  return loadWorkspace();
}
async function loadWorkspace() {
  const sheet = S.sheet;
  if (sheet?.t !== "workspace") return;
  if (sheet.tab === "Notes") { render(); return; }
  const request = sheet.load = Symbol();
  sheet.error = null;
  sheet.loading = true;
  render();
  const place = sheet.tab === "Files";
  const endpoint = sheet.file ? (place ? "file" : sheet.git ? "gitdiff" : "diff")
    : place ? "files" : sheet.git ? "git" : "changes";
  try {
    const query = { folder: sheet.folder, session: sheet.session || "", path: sheet.file || sheet.directory, hidden: sheet.hidden ? "1" : "0" };
    const encoded = Object.entries(query).map(([key, value]) => key + "=" + encodeURIComponent(value)).join("&");
    const response = await api("/api/desktop/" + endpoint + "?" + encoded);
    const data = await response.json();
    if (!response.ok || data.error) throw new Error(data.error || "Could not load the workspace.");
    if (S.sheet !== sheet || sheet.load !== request) return;
    if (sheet.file) sheet.preview = data.text ?? data.diff ?? data.why;
    else sheet.entries = place ? data : data.files;
  } catch (error) {
    if (S.sheet !== sheet || sheet.load !== request) return;
    sheet.error = error.message || "Could not load the workspace.";
  }
  sheet.loading = false;
  render();
}

function modelSheet() {
  const M = S.models || { claude: [], codex: [], ollama: [], openrouter: [] };
  const everything = [...M.claude, ...M.codex, ...M.ollama, ...M.openrouter];
  const { tab, q, manage } = S.pick;
  let list = everything.filter(m => manage ? true : isEnabled(m));
  if (tab === "fav") list = list.filter(isFav); else list = list.filter(m => m.provider === tab);
  if (manage && tab === "fav") list = everything.filter(isFav);
  if (q) list = list.filter(m => (m.name + m.id).toLowerCase().includes(q.toLowerCase()));
  list = list.slice(0, 250);
  const tabs = [["fav", "Favorites"], ["claude", "Claude"], ["codex", "Codex"], ["ollama", "Local"], ["openrouter", "Cloud"]];
  return `<header>Models<button style="color:${manage ? "var(--accent)" : "var(--dim)"};font-size:14px" data-act="manage">${manage ? "Done" : "Add / remove"}</button></header>
  <div class="tabs">${tabs.map(([k, l]) => `<button class="tab ${tab === k ? "on" : ""}" data-act="ptab:${k}">${l}</button>`).join("")}</div>
  <input class="search" id="msearch" placeholder="Search" value="${esc(q)}"><div class="body">${list.map(m => `<div class="item"><button class="grow" style="text-align:left" data-act="pick:${esc(keyOf(m))}"><div style="display:flex;gap:8px;align-items:center"><span class="bar" style="background:${SRC[m.provider]}"></span><span style="overflow:hidden;text-overflow:ellipsis">${esc(m.name)}</span></div>${m.provider === "openrouter" ? `<div class="pr">in ${price(m.inPrice)} · out ${price(m.outPrice)} per 1M</div>` : ""}</button>
    ${manage && m.provider === "openrouter" ? `<button class="star ${isEnabled(m) ? "on" : ""}" data-act="tick:${esc(keyOf(m))}">${isEnabled(m) ? "☑" : "☐"}</button>` : ""}<button class="star ${isFav(m) ? "on" : ""}" data-act="fav:${esc(keyOf(m))}">${isFav(m) ? "★" : "☆"}</button>${keyOf(m) === keyOf(S.model) ? "✓" : ""}</div>`).join("") || `<div class="sub" style="padding:14px">${tab === "fav" ? "Star a model to keep it here." : tab === "openrouter" ? 'Nothing ticked. Tap "Add / remove" to choose.' : tab === "ollama" ? "No local models found on your server." : "No models."}</div>`}</div>`;
}
// ---------- Settings: a short list of rows, each opening its own page (same list as the iPhone) ----------
// Typed text is saved when you go Back or tap Done, whichever way you leave.
async function saveSettingsPage() {
  const f = $("#s-folders"), sub = $("#s-sub"), loc = $("#s-local"); if (!f && !sub && !loc) return;
  const p = S.prefs.prompts || {}; let changed = false;
  if (f) {
    const folders = f.value.split("\n").map(x => x.trim()).filter(Boolean);
    if (JSON.stringify(folders) !== JSON.stringify(S.prefs.folders || [])) { S.prefs.folders = folders; if (!S.folder) S.folder = folders[0] || ""; changed = true; }
  }
  if (sub && sub.value !== (p.subscription || "")) { S.prefs.prompts = { ...S.prefs.prompts, subscription: sub.value, cloud: sub.value }; changed = true; }
  if (loc && loc.value !== (S.prefs.prompts?.local || "")) { S.prefs.prompts = { ...S.prefs.prompts, local: loc.value }; changed = true; }
  if (changed) { await savePrefs(); S.savedNote = true; }
}
const TEXT_SIZES = [["s", "Small"], ["m", "Medium"], ["l", "Large"]];
const archivedChats = () => Object.values(S.sessions).filter(x => x.archived && x.messages?.length).sort((a, b) => b.updated - a.updated);
function settingsRows() {
  const cloud = (S.prefs.enabled || []).filter(k => k.startsWith("openrouter:")).length, changed = Object.keys(S.localOptions).length;
  return [
    ["connection", ICO.plug, "Connection", S.online ? "Connected to your server" : S.token ? "Offline, changes sync later" : "Not signed in"],
    ["models", ICO.cpu, "Models", `${cloud} cloud models chosen, ${S.models?.ollama?.length || 0} local`],
    ["local", ICO.sliders, "Local model settings", changed ? `${changed} changed from default` : "Context, thinking limit and more, all default"],
    ["projects", ICON.folder, "Working folders", `${(S.prefs.folders || []).length} favorite folders`],
    ["prompts", ICO.text, "System prompts", "Paid subscriptions and cloud, plus local models"],
    ["workspace", ICON.folder, "Workspace", "Files, changes and notes for the working folder"],
    ["archived", ICO.archive, "Archived chats", `${archivedChats().length} archived`],
    ["usage", ICO.chart, "Usage History", "Tokens by provider and model"],
    ["textsize", ICO.size, "Text size", TEXT_SIZES.find(t => t[0] === S.textSize)[1]],
    ["notifications", ICO.bell, "Notifications", "Reply and question alerts"],
    ["account", ICO.person, "Account", "Sign out of this device"],
  ];
}
function settingsPage(pg) {
  const card = (label, inner) => `<div class="card"><div class="clabel">${label}</div>${inner}</div>`;
  if (pg === "connection") return card("Server", `<div class="srv"><i class="${S.online ? "ok" : "bad"}"></i>${S.online ? "Connected to your server" : S.token ? "Offline, changes sync later" : "Not signed in"}</div>
    <input id="s-token" class="fld" type="password" placeholder="${S.token ? "Token saved, paste to replace" : "Access token"}" autocapitalize="off" autocorrect="off" autocomplete="off">
    <button class="btn wide" data-act="saveconn">Save connection</button>${S.connNote ? `<div class="sub" role="status">${esc(S.connNote)}</div>` : ""}`);
  if (pg === "models") return card("Cloud models", `<div class="sub">${S.models?.openrouterKey ? "OpenRouter key is set on your server." : "No OpenRouter key on your server yet. Cloud models need it saved at ~/.monoclone-server/openrouter.key."}</div><button class="btn wide" data-act="choosecloud">Choose cloud models</button>`)
    + card("In your list", `<div class="sub">${(S.prefs.enabled || []).filter(k => k.startsWith("openrouter:")).length} cloud, ${S.models?.ollama?.length || 0} local on your server, ${(S.prefs.favorites || []).length} starred.</div><div class="sub">Star models in the model picker to show only those. Local models are found on your server automatically.</div>`);
  if (pg === "local") return card("Local models", LocalOptions.html(S.localOptions)) + '<div class="sub">Empty means the model\'s own default.</div>';
  if (pg === "projects") return card("Favorite folders on your server, one per line", `<textarea id="s-folders" class="fld" rows="6">${esc((S.prefs.folders || []).join("\n"))}</textarea>`);
  if (pg === "prompts") return card("Paid subscriptions and cloud", `<textarea id="s-sub" class="fld" rows="7">${esc(S.prefs.prompts?.subscription ?? "")}</textarea>`) + card("Local models", `<textarea id="s-local" class="fld" rows="6">${esc(S.prefs.prompts?.local ?? "")}</textarea>`);
  if (pg === "archived") return archivedChats().map(x => `<div class="card row"><div class="grow"><div>${esc(x.title)}</div><div class="sub">${ageStr(x.updated)}</div></div><button class="btn" data-act="unarchive:${x.id}">Restore</button></div>`).join("") || '<div class="sub">Nothing archived. Use the ⋯ on a chat in the list to archive it.</div>';
  if (pg === "usage") return window.UsageHistoryUI ? UsageHistoryUI.page() : "";
  if (pg === "textsize") return card("Message text", `<div class="seg">${TEXT_SIZES.map(([k, l]) => `<button class="${S.textSize === k ? "on" : ""}" data-act="textsize:${k}">${l}</button>`).join("")}</div><div class="sub">Applies to replies and your messages in chats.</div>`);
  if (pg === "notifications") return card("Reply alerts", '<div class="sub">Reply and question alerts come from the iPhone app. This web page cannot send them.</div>');
  if (pg === "account") return card("This device", `<div class="sub">MonoClone web, served from your server.</div><div class="sub">Signing out removes the token from this device. Your chats stay on your server.</div><button class="btn wide" data-act="signout">Sign out</button>`);
  return "";
}
function settingsSheet() {
  const pg = S.sheet.page;
  if (!pg) return hdr("Settings", "", doneBtn) + `<div class="body pad">${settingsRows().map(([k, icon, title, detail]) =>
    `<button class="srow glass" data-act="${k === "workspace" ? "openworkspace" : "setpage:" + k}"><span class="mi">${icon}</span><span class="grow"><b>${title}</b><small>${esc(detail)}</small></span><span class="cv">${ICO.next}</span></button>`).join("")}</div>`;
  const title = settingsRows().find(r => r[0] === pg)[2];
  return hdr(title, `<button class="back" data-act="setback">${ICO.back}Back</button>`, doneBtn) + `<div class="body pad">${settingsPage(pg)}</div>`;
}

// ---------- events ----------
// Words said inside chats are searched on the server, a moment after typing stops.
let textHitTimer = 0, textHitSeq = 0;
function askTextHits() {
  clearTimeout(textHitTimer);
  const q = S.chatQuery.trim();
  if (!q) { S.textHits = null; return updateDrawerRows(); }
  const mine = ++textHitSeq;
  textHitTimer = setTimeout(async () => {
    try {
      const r = await jget("/api/search?q=" + encodeURIComponent(q));
      if (mine !== textHitSeq) return;
      S.textHits = Object.fromEntries((r.hits || []).map(h => [h.id, h])); updateDrawerRows();
    } catch {}
  }, 200);
}
function updateDrawerRows() {
  const list = $("#drawer-chats");
  if (list) list.innerHTML = drawerChatRows();
}
document.addEventListener("input", event => {
  if (event.target.id === "workspace-notes" && S.sheet?.t === "workspace") LS.set("mc.workspace.notes." + S.sheet.folder, event.target.value);
  if (event.target.id === "chat-search") { S.chatQuery = event.target.value; updateDrawerRows(); askTextHits(); }
});
document.addEventListener("change", event => {
  if (event.target.id === "chat-filter") { S.chatFilter = event.target.value; updateDrawerRows(); }
  if (LocalOptions.update(S.localOptions, event.target)) LS.set("mc.localOptions", S.localOptions);
});
async function copyText(text) {
  if (!text) return;
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
    } else {
      const field = Object.assign(document.createElement("textarea"), { value: text, readOnly: true });
      field.style.cssText = "position:fixed;opacity:0;pointer-events:none";
      document.body.append(field);
      try { field.select(); if (!document.execCommand("copy")) throw new Error("Copy unavailable."); }
      finally { field.remove(); }
    }
    toast("Copied.");
  } catch { toast("Could not copy. Select the text to copy it."); }
}
let longFired = false, pressTimer = 0;
const openProjectMenu = row => { S.sheet = { t: "projectmenu", id: row.dataset.project }; render(); };
document.addEventListener("contextmenu", e => { const row = e.target.closest("[data-project]"); if (row) { e.preventDefault(); openProjectMenu(row); } });
document.addEventListener("touchstart", e => { const row = e.target.closest("[data-project]"); if (!row) return; clearTimeout(pressTimer); pressTimer = setTimeout(() => { longFired = true; setTimeout(() => { longFired = false; }, 800); openProjectMenu(row); }, 500); }, { passive: true });
for (const type of ["touchend", "touchmove", "touchcancel"]) document.addEventListener(type, () => clearTimeout(pressTimer), { passive: true });
document.addEventListener("click", async e => {
  if (longFired) { longFired = false; e.stopPropagation(); e.preventDefault(); return; }
  const t = e.target.closest("[data-act]"); if (!t) return;
  let [act, ...rest] = t.dataset.act.split(":"), arg = rest.join(":");
  if (act === "back" || act === "forward") {
    arg = chatHistory.move(act === "back" ? -1 : 1);
    if (!arg) return;
    act = "open";
  }
  if (act === "closeSheet" && e.target !== t) return;
  e.stopPropagation();
  switch (act) {
    case "drawer": S.drawer = true; render(); break;
    case "closeDrawer": S.drawer = false; render(); break;
    case "pickpic": draftPictures.pick(); break;
    case "rmpic": draftPictures.remove(arg); break;
    case "copyreply": await copyText(stripAsk(cur()?.messages.find(message => message.id === arg)?.text || "")); break;
    case "copycode": await copyText(t.closest(".code")?.querySelector("code")?.textContent); break;
    case "newproject": await newProject(); break;
    case "openproject": await openProject(arg); break;
    case "projectmenu": S.sheet = { t: "projectmenu", id: arg }; render(); break;
    case "editproject": S.sheet = { t: "project", id: arg }; render(); break;
    case "saveproject": { const id = arg; const name = $("#p-name").value, notes = $("#p-ins").value; S.sheet = null; render(); await editProject(id, name, notes); render(); break; }
    case "delproject": { S.sheet = null; await removeProject(arg); render(); break; }
    case "workertoggle": S.openWorker = S.openWorker === arg ? null : arg; updateWorkers(); break;
    case "stopworkers": { const s = cur(); if (s) { try { await api("/api/workers/stop", { method: "POST", body: JSON.stringify({ sessionId: s.id }) }); } catch { toast("Could not stop the workers."); } } break; }
    case "new": newChat(false); dropBlank(S.sel); break;
    case "incog": newChat(true); dropBlank(S.sel); break;
    case "open": { S.sel = arg; S.drawer = false; dropBlank(arg); const c = cur(); if (c?.messages.length && c.model) { S.model = c.model; if (!efforts().includes(S.effort)) S.effort = efforts().includes("medium") ? "medium" : efforts()[0] || "medium"; } persist(); render(); break; }
    case "send": send(); break;
    case "endbtw": endBtw(); render(); break;
    case "continue": await keepGoing(); break;
    case "writeapproval": await answerWriteApproval(arg === "yes"); break;
    case "plan": togglePlan(); break;
    case "web": toggleWebSearch(); break;
    case "unqueue": await unqueue(Number(arg)); break;
    case "answer": answerAsk(openAsk(cur())?.options?.[Number(arg)]); break;
    case "answerother": answerAsk($("#askother")?.value || ""); break;
    case "skipask": answerAsk(null); break;
    case "stop": stop(); break;
    case "perm": S.sheet = { t: "perm" }; render(); break;
    case "think": if (thinkingValues().length > 1) { S.sheet = { t: "think" }; render(); } break;
    case "setthink": {
      const value = thinkingValues()[Number(arg)];
      if (value === undefined) break;
      S.thinkingByModel[S.model.id] = value; LS.set("mc.thinkingByModel", S.thinkingByModel);
      S.sheet = null; render(); break;
    }
    case "effort": S.sheet = { t: "effort" }; render(); wireSlider(); break;
    case "model": S.sheet = { t: "model" }; S.pick = { tab: "fav", q: "", manage: false }; if (!Object.values(S.prefs.favorites).length) S.pick.tab = S.model.provider; render(); break;
    case "folders": S.sheet = { t: "folders" }; render(); break;
    case "workspace": await openWorkspace(); break;
    case "worktab": S.sheet.tab = arg; S.sheet.file = null; await loadWorkspace(); break;
    case "workback": S.sheet.file = null; await loadWorkspace(); break;
    case "workup": S.sheet.directory = S.sheet.directory.split("/").slice(0, -1).join("/"); await loadWorkspace(); break;
    case "workfile": S.sheet.file = t.dataset.path; await loadWorkspace(); break;
    case "workdir": S.sheet.directory = t.dataset.path; await loadWorkspace(); break;
    case "workhidden": S.sheet.hidden = !S.sheet.hidden; await loadWorkspace(); break;
    case "workgit": S.sheet.git = arg === "true"; await loadWorkspace(); break;
    case "workrefresh": await loadWorkspace(); break;
    case "settings": S.drawer = false; S.menu = false; S.sheet = { t: "settings", page: null }; render(); break;
    case "closeSheet": if (S.sheet?.t === "settings") await saveSettingsPage(); S.sheet = null; render(); if (S.savedNote) { S.savedNote = false; toast("Saved"); } break;
    case "setperm": if (isLead(cur())) cur().leadPerm = arg; else S.perm = arg; S.sheet = null; persist(); render(); break;
    case "setfolder": S.folder = arg; const c = cur(); if (c && !c.messages.length) c.folder = arg; S.sheet = null; persist(); render(); break;
    case "ptab": S.pick.tab = arg; render(); break;
    case "manage": S.pick.manage = !S.pick.manage; render(); break;
    case "pick": { const M = S.models; const m = [...M.claude, ...M.codex, ...M.ollama, ...M.openrouter].find(x => keyOf(x) === arg); if (m) { S.model = m; const c = cur(); if (c && !c.messages.length) c.model = m; if (!efforts().includes(S.effort)) S.effort = efforts().includes("medium") ? "medium" : efforts()[0] || "medium"; S.sheet = null; persist(); render(); } break; }
    case "fav": toggle("favorites", arg); break;
    case "tick": toggle("enabled", arg); break;
    case "slash": { const [kind, name] = arg.split(/:(.*)/s); S.slashOpen = false; if (kind === "skill") { S.text = "/" + name + " "; render(); $("#in")?.focus(); break; } S.text = ""; runApp(name); break; }
    case "chatmenu": S.sheet = { t: "chatmenu", id: arg }; render(); break;
    case "rename": { const s = all()[arg], n = prompt("Rename chat", s.title); if (n) { s.title = n; touch(s); } S.sheet = null; render(); break; }
    case "archive": { const s = all()[arg]; s.archived = true; touch(s); if (S.sel === arg) S.sel = null; S.sheet = null; render(); sync(); break; }
    case "delete": { if (confirm((all()[arg]?.title || "This chat") + " will be removed from this device and your server.")) { delete S.sessions[arg]; delete S.incognito[arg]; S.dirty[arg] = 1; if (S.sel === arg) S.sel = null; persist(); sync(); } S.sheet = null; render(); break; }
    case "setpage": S.sheet.page = arg; S.connNote = ""; render(); break;
    case "setback": await saveSettingsPage(); S.sheet = { t: "settings", page: null }; render(); if (S.savedNote) { S.savedNote = false; toast("Saved"); } break;
    case "openworkspace": await openWorkspace(); break;
    case "choosecloud": S.sheet = { t: "model" }; S.pick = { tab: "openrouter", q: "", manage: true }; render(); break;
    case "textsize": S.textSize = arg; LS.set("mc.textSize", arg); render(); break;
    case "saveconn": {
      const v = ($("#s-token")?.value || "").trim(); if (!v) { S.connNote = "Paste the access token first."; render(); break; }
      S.connNote = "Checking…"; render();
      try {
        const r = await fetch("/api/ping", { headers: { Authorization: "Bearer " + v } });
        if (!(await r.json()).authed) S.connNote = "Could not connect. Check the token.";
        else { S.token = v; LS.set("mc.token", v); S.connNote = "Connected."; await loadMeta(); await sync(); }
      } catch { S.connNote = "Could not reach your server. Check the connection."; }
      render(); break;
    }
    case "finishpersistent": setPersistent(S.sel, false); break;
    case "menu": S.menu = !S.menu; render(); break;
    case "closemenu": S.menu = false; render(); break;
    case "mm": {
      S.menu = false;
      if (arg === "photo") { render(); draftPictures.pick(); }
      else if (arg === "perm") { S.sheet = { t: "perm" }; render(); }
      else if (arg === "think") { if (thinkingValues().length > 1) { S.sheet = { t: "think" }; render(); } else { render(); toast("This model cannot stop thinking. Pick another for quick answers."); } }
      else if (arg === "effort") { S.sheet = { t: "effort" }; render(); wireSlider(); }
      else if (arg === "plan") togglePlan();
      else if (arg === "persistent") { render(); togglePersistent(); }
      else if (arg === "local") { S.sheet = { t: "local" }; render(); }
      else if (arg === "folder") { S.sheet = { t: "folders" }; render(); }
      break;
    }
    case "incogtoggle": newChat(!cur()?.incognito); dropBlank(S.sel); break;
    case "usagesheet": S.sheet = { t: "usage" }; S.usageNote = ""; render(); loadAccounts().then(updateUsage); break;
    case "usagehistory": S.sheet = { t: "usage", history: true }; render(); break;
    case "usageback": S.sheet = { t: "usage" }; render(); break;
    case "usagerefresh": await refreshUsageAll(); break;
    case "duet": S.drawer = false; render(); openDuet(); break;
    case "reconnect": await reconnect(); break;
    case "unarchive": { const x = S.sessions[arg]; if (x) { x.archived = false; touch(x); sync(); } if (S.sheet?.t === "chatmenu") S.sheet = null; render(); break; }
    case "signout": S.token = ""; LS.set("mc.token", ""); S.sheet = null; render(); break;
  }
});
// Keep the software keyboard and selection in place when a clipboard upload redraws the composer.
function redrawPictureDraft() {
  const field = $("#in");
  const selection = document.activeElement === field && field ? [field.selectionStart, field.selectionEnd] : null;
  render();
  if (selection) {
    const next = $("#in");
    next?.focus({ preventScroll: true });
    next?.setSelectionRange(...selection);
  }
}
const draftPictures = window.pictureDraft({
  root: "#msgs, .composer",
  blocked: () => !S.token || S.sheet || S.drawer,
  chat: () => S.sel,
  upload: async (name, blob) => {
    const response = await api("/api/images/file/" + name, { method: "PUT", body: blob, headers: { "Content-Type": "application/octet-stream" } });
    if (!response.ok) throw new Error(response.status === 413 ? "That picture is too large." : "Picture upload failed (" + response.status + ").");
  },
  changed: redrawPictureDraft,
  report: toast,
});
function togglePlan() {
  if (!S.models?.planMode) return toast("Plan mode requires the updated server.");
  if (S.running[S.sel]) return toast("Wait for this reply before changing Plan mode.");
  S.planMode = !S.planMode;
  LS.set("mc.planMode", S.planMode);
  render();
}
function toggleWebSearch() {
  if (!canSearch()) return toast("Web search is available for local and cloud models on the updated server.");
  S.webSearch = !(S.webSearch ?? (S.model.provider === "ollama"));
  LS.set("mc.webSearch", S.webSearch);
  render();
}
function runApp(n) {
  S.slashOpen = false;
  if (n === "plan") return togglePlan();
  if (n === "web") return toggleWebSearch();
  if (n === "workspace" || n === "notes") return openWorkspace(n === "notes" ? "Notes" : "Files");
  if (n === "new") newChat(false); else if (n === "incognito") newChat(true); else if (n === "model") { S.sheet = { t: "model" }; S.pick = { tab: S.model.provider, q: "", manage: false }; }
  else if (n === "thinking") { if (thinkingValues().length > 1) S.sheet = { t: "think" }; else if (efforts().length) S.sheet = { t: "effort" }; } else if (n === "permissions") S.sheet = { t: "perm" }; else if (n === "stop") stop();
  else if (n === "settings") S.sheet = { t: "settings", page: null }; else if (n === "models") { S.sheet = { t: "model" }; S.pick = { tab: "openrouter", q: "", manage: true }; }
  render(); if (n === "thinking") wireSlider();
}
function wireSlider() {
  const trk = $("#trk"); if (!trk) return; const e = efforts();
  const set = x => { const r = trk.getBoundingClientRect(), f = Math.min(1, Math.max(0, (x - r.left) / r.width)), i = Math.round(f * (e.length - 1)); if (e[i] !== S.effort) { S.effort = e[i]; persist(); } paint(f); };
  const paint = f => { const i = Math.round(f * (e.length - 1)), p = e.length > 1 ? i / (e.length - 1) * 100 : 0; $(".fill", trk).style.width = p + "%"; $(".knob", trk).style.left = p + "%"; $(".sheet header span").textContent = EFFORT_NAMES[S.effort] || S.effort; };
  let down = false; trk.addEventListener("pointerdown", ev => { down = true; trk.setPointerCapture(ev.pointerId); set(ev.clientX); });
  trk.addEventListener("pointermove", ev => down && set(ev.clientX)); trk.addEventListener("pointerup", () => { down = false; render(); S.sheet = null; render(); });
}
document.addEventListener("keydown", e => { if (e.target.id === "askother" && e.key === "Enter") { e.preventDefault(); answerAsk(e.target.value); } });
document.addEventListener("load", e => { if (e.target.classList?.contains("pic")) follow(); }, true);
document.addEventListener("input", e => { if (e.target.id === "msearch") { S.pick.q = e.target.value; const sc = $(".sheet .body"); const body = modelSheet(); const tmp = document.createElement("div"); tmp.innerHTML = body; const nb = $(".body", tmp); if (sc && nb) sc.innerHTML = nb.innerHTML; } });
document.addEventListener("visibilitychange", () => { if (!document.hidden && S.token) { sync(); loadMeta(); } });
window.addEventListener("online", sync);
setInterval(() => { if (!document.hidden && S.token && !Object.values(S.running).some(Boolean)) { sync(); syncPrefs().catch(() => { }); } }, 4000);
setInterval(async () => { if (document.hidden || !S.token) return; try { S.usage = await jget("/api/usage"); } catch { } await loadAccounts(); await loadCredits(); updateUsage(); }, 45000);
const hm = location.hash.match(/[#&]t=([^&]+)/); if (hm) { S.token = decodeURIComponent(hm[1]); LS.set("mc.token", S.token); history.replaceState(null, "", location.pathname); }
if (window.UsageHistoryUI) UsageHistoryUI.init(async path => {
  const response = await api(path);
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || "Usage History is unavailable.");
  return data;
});

render(); if (S.token) { loadMeta(); sync(); }

setInterval(() => { if (!document.hidden && S.running[S.sel]) renderLast(); }, 1000);
