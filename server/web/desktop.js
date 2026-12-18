"use strict";
const elapsedText = seconds => { const total = Math.max(0, Math.floor(seconds)); return total < 60 ? `${total}s` : `${Math.floor(total / 60)}m ${total % 60}s`; };
// MonoClone desktop screen for your server. Same layout as the Mac app; talks only to the local server.
const $ = s => document.querySelector(s);
for (const old of ["mcd.jev", "mcd.autoroute"]) localStorage.removeItem(old);   // routing flags from older builds have no meaning now
const LS = { get: (k, d) => { try { const v = localStorage.getItem(k); return v == null ? d : JSON.parse(v); } catch { return d; } }, set: (k, v) => localStorage.setItem(k, JSON.stringify(v)) };
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const uid = () => crypto.randomUUID ? crypto.randomUUID() : "10000000-1000-4000-8000-100000000000".replace(/[018]/g, c => (c ^ crypto.getRandomValues(new Uint8Array(1))[0] & 15 >> c / 4).toString(16));
const COLOR = { claude: "var(--claude)", codex: "var(--codex)", ollama: "var(--local)", openrouter: "var(--cloud)" };
const PROV = { claude: "Claude", codex: "Codex", ollama: "Local", openrouter: "Cloud" };
const GLYPH = { claude: "✳", codex: "⬢", ollama: "▣", openrouter: "☁" };
const PERMS = [["readOnly", "Read-only", "Inspect without changing files."], ["supervised", "Deny unapproved tools", "Claude and Codex refuse gated tools. Local and cloud models ask before each file write."], ["autoEdits", "Auto-accept edits", "Auto-approve edits in the project. Claude refuses other gated actions."], ["auto", "Auto", "Edits without prompts and can deploy with scripts/queue-update.sh. Local and cloud models can also open pages and files."], ["full", "Full access", "Anything without prompts, including commands. Local and cloud models can do all your account can."]];
const EFFORT = { low: "Low", medium: "Medium", high: "High", xhigh: "Extra high", max: "Max", ultra: "Ultra", persistent: "waste tokens" };
const KINDS = ["Thinking", "Sees images", "Makes images", "Hears audio", "Watches video", "Uses tools", "MoE", "Dense"];
const ICONS = {
  plus: "M12 5v14M5 12h14", search: "M11 4a7 7 0 1 0 0 14a7 7 0 0 0 0-14M20 20l-4-4", panel: "M3 5h18v14H3zM15 5v14", gear: "M12 9a3 3 0 1 0 0 6a3 3 0 0 0 0-6M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2",
  eyeoff: "M3 3l18 18M10 6a9 6 0 0 1 11 6a12 12 0 0 1-3 4M6 8a12 12 0 0 0-3 4c2 4 5 6 9 6a9 9 0 0 0 3-.5", send: "M12 19V5M6 11l6-6l6 6", stop: "M7 7h10v10H7z", copy: "M9 9h11v11H9zM5 15V5h10", wave: "M4 10v4M8 6v12M12 3v18M16 7v10M20 10v4",
  folder: "M3 6h6l2 2h10v10H3z", star: "M12 3l3 6l6 .9l-4.5 4.4l1 6.7L12 18l-5.5 3l1-6.7L3 9.9L9 9z", info: "M12 3a9 9 0 1 0 0 18a9 9 0 0 0 0-18M12 11v6M12 7v.5", chevron: "M7 10l5 5l5-5", down: "M12 4v12M7 12l5 5l5-5M5 20h14", term: "M5 7l5 5l-5 5M12 17h7", brain: "M9 4a3 3 0 0 0-3 3a3 3 0 0 0-1 6a3 3 0 0 0 4 5V4zM15 4a3 3 0 0 1 3 3a3 3 0 0 1 1 6a3 3 0 0 1-4 5V4z",
};
ICONS.ask = "M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.6A8 8 0 1 1 21 12zM9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.6.3-1 .8-1 1.5v.2M12 16.5v.01";
const icon = n => `<svg class="i ic-${n}" viewBox="0 0 24 24"><path d="${ICONS[n]}"/></svg>`;
Object.assign(ICONS, { infinity: "M12 12c-2-3-3-4-5-4a4 4 0 1 0 0 8c2 0 3-1 5-4s3-4 5-4a4 4 0 1 1 0 8c-2 0-3-1-5-4z", dots: "M5 12h.01M12 12h.01M19 12h.01", shield: "M12 3l8 3v6c0 5-3.5 8-8 9c-4.5-1-8-4-8-9V6z", bolt: "M13 2L4 14h7l-1 8l9-12h-7z", list: "M9 6h11M9 12h11M9 18h11M4 6h.01M4 12h.01M4 18h.01", paperclip: "M21 11l-9 9a5 5 0 0 1-7-7l9-9a3.5 3.5 0 0 1 5 5l-9 9a2 2 0 0 1-3-3l8-8", sliders: "M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M16 4v4M8 10v4M14 16v4", check: "M5 12l5 5l9-10", archive: "M3 5h18v4H3zM5 9v10h14V9M10 13h4", pencil: "M4 20l4-1L19 8l-3-3L5 16z", trash: "M5 7h14M10 7V4h4v3M7 7l1 13h8l1-13" });

const S = {
  persistent: LS.get("mcd.leadPersistent", {}), autoTurns: {}, handed: {}, usageAccounts: [], mascot: LS.get("mcd.mascot", 0), logo: LS.get("mcd.logo", 9), textSize: LS.get("mcd.textSize", "M"), msgWidth: LS.get("mcd.msgWidth", "wide"),
  token: LS.get("mcd.token", ""), list: [], chats: {}, incognito: {}, tabs: [], sel: null, running: {}, queue: {}, note: {},
  models: null, prefs: { enabled: [], favorites: [], folders: [], prompts: {} }, usage: {}, credits: null, slash: [], info: {},
  model: LS.get("mcd.model", null), effort: LS.get("mcd.effort", "medium"), perm: LS.get("mcd.perm", null), folder: LS.get("mcd.folder", ""),
  think: LS.get("mcd.think", false), thinkingByModel: LS.get("mcd.thinkingByModel", {}), hide: LS.get("mcd.hide", false), width: LS.get("mcd.width", 290), panel: LS.get("mcd.panel", false), ptab: LS.get("mcd.ptab", "changes"),
  changesFrom: "chat", fileOpen: {}, filePreview: null, showHidden: false, diff: null, team: [], teamState: {}, teamOpen: null, teamGoal: "",
  look: { wrap: false, ...LS.get("mcd.look", {}) }, attach: [],
  picker: { tab: "all", q: "", sort: LS.get("mcd.sort", "smart"), group: LS.get("mcd.group", "none"), sub: "All", info: null }, pop: null, before: null,
};
const keyOf = m => m.provider + ":" + m.id;
const chat = id => S.chats[id] || S.incognito[id];
const cur = () => chat(S.sel);
const transcriptPage = new TranscriptPage();
const chatHistory = new ChatHistory(id => S.chats[id]);
// Projects: each project is one lead chat that hands work to workers. Kept in the server's prefs, same list as the Mac and phone.
// {id,name,instructions,folder,leadChat,created,updated,deleted}. Old folder-style projects (no leadChat) are ignored.
const liveProjects = () => (S.prefs.projects || []).filter(p => !p.deleted && p.leadChat);
const projectOf = id => liveProjects().find(p => p.id === id);
const leadProject = c => { const p = c && S.incognito[c.id] === undefined && c.projectId ? projectOf(c.projectId) : null; return p && String(p.leadChat).toLowerCase() === String(c.id).toLowerCase() ? p : null; };
const isLead = c => !!leadProject(c);
async function newProject() {
  const now = Date.now(), p = { id: uid(), name: "Project " + (liveProjects().length + 1), instructions: "", folder: chatFolder(), leadChat: "", created: now, updated: now };
  (S.prefs.projects ||= []).push(p);
  startLead(p);
  await savePrefs(); draw();
}
function startLead(p, id) {
  const lead = { id: id || uid(), title: p.name, messages: [], created: Date.now(), updated: Date.now(), model: S.model, folder: p.folder || chatFolder(), projectId: p.id };
  p.leadChat = lead.id.toLowerCase(); p.updated = Date.now();
  S.chats[lead.id] = lead; if (!S.tabs.includes(lead.id)) S.tabs.push(lead.id);
  S.sel = lead.id; draw(); return lead;
}
async function openProject(id) {
  const p = projectOf(id); if (!p) return;
  const known = S.list.find(m => m.id.toLowerCase() === String(p.leadChat).toLowerCase()) || S.chats[p.leadChat];
  if (known) return openChat(known.id);
  startLead(p, p.leadChat); // the lead went missing or was never saved: make it again under the same id
}
function editProject(id) {
  const p = projectOf(id); if (!p) return;
  modal(`<h2>Rename or edit notes</h2><label class="small dim" for="pj-name">Name</label><input id="pj-name" class="field" value="${esc(p.name)}"><label class="small dim" for="pj-notes">Notes for the lead</label><textarea id="pj-notes" class="field" rows="6" placeholder="Goals, rules and how to check the work.">${esc(p.instructions || "")}</textarea><div class="row"><span class="grow"></span><button class="btn" data-act="closemodal">Cancel</button><button class="btn" data-act="saveproject" data-id="${esc(p.id)}">Save</button></div>`);
}
async function saveProjectEdit(id) {
  const p = projectOf(id); if (!p) return;
  const name = $("#pj-name").value.trim(), notes = $("#pj-notes").value; closeModal();
  if (name) p.name = name; p.instructions = notes; p.updated = Date.now();
  const lead = S.chats[p.leadChat] || Object.values(S.chats).find(c => c.id.toLowerCase() === p.leadChat);
  if (lead && name) lead.title = name;
  const known = lead || S.list.find(m => m.id.toLowerCase() === String(p.leadChat).toLowerCase());
  if (known && name && lead?.messages?.length) await saveChat(lead.id, c => c.title = name).catch(() => {});
  await savePrefs(); await refreshList(); draw();
}
async function removeProject(id) {
  const p = projectOf(id); if (!p) return;
  p.deleted = true; p.updated = Date.now();
  const leadId = (S.list.find(m => m.id.toLowerCase() === String(p.leadChat).toLowerCase()) || S.chats[p.leadChat] || {}).id;
  if (S.chats[p.leadChat]) delete S.chats[p.leadChat].projectId;
  if (leadId) await saveChat(leadId, c => { delete c.projectId; }).catch(() => {});
  await savePrefs(); await refreshList(); draw();
}
// Workers a lead chat has handed out: read from the session JSON (absent on older servers).
const mmss = ms => { const t = Math.max(0, Math.floor(ms / 1000)); return String(Math.floor(t / 60)).padStart(2, "0") + ":" + String(t % 60).padStart(2, "0"); };
const startedMs = w => { const v = Number(w.started); return !v ? 0 : v < 1e12 ? v * 1000 : v; };
function workersHtml(c) {
  const list = isLead(c) && Array.isArray(c.workers) ? c.workers : [];
  if (!list.length) return "";
  const live = list.some(w => w.state === "running");
  return `<div class="row"><b class="grow small">Workers</b>${live ? '<button class="btn" data-act="stopworkers">Stop all workers</button>' : ""}</div>${list.map(w => {
    const st = startedMs(w), end = w.state === "running" ? Date.now() : Number(w.ended) || 0, open = S.openWorker === w.id;
    return `<div data-worker="${esc(w.id)}"><button class="item" data-act="workertoggle" data-id="${esc(w.id)}" style="width:100%;text-align:left"><span class="grow"><span>${esc(w.name || w.worker || "Worker")}</span> <span class="small faint">${esc(w.state || "")}${st && end ? " · " + mmss(end - st) : ""}</span>${w.state === "running" && w.action ? `<div class="small faint ell">${esc(w.action)}</div>` : ""}</span></button>${open ? `<div class="small faint" style="white-space:pre-wrap;padding:4px 12px">Brief\n${esc(typeof w.brief === "string" ? w.brief : JSON.stringify(w.brief || ""))}\n\nReport\n${esc(w.output || "")}</div>` : ""}</div>`;
  }).join("")}`;
}
function drawWorkers() { const el = $("#workers"); if (!el) return; const c = cur(), h = workersHtml(c); el.hidden = !h; if (el.innerHTML !== h) el.innerHTML = h; }
setInterval(async () => {
  const c = cur(); if (!S.token || !isLead(c)) return;
  try { const full = await api("/api/sessions/" + c.id); if (Array.isArray(full.workers) && cur() === c && JSON.stringify(full.workers) !== JSON.stringify(c.workers)) c.workers = full.workers; } catch { }
  drawWorkers();
}, 2000);
setInterval(drawWorkers, 1000);
S.planMode = LS.get("mcd.planMode", false);
S.webSearch = LS.get("mcd.webSearch", null);
S.localOptions = LS.get("mcd.localOptions", {});
const planning = () => S.models?.planMode === true && S.planMode;
const chosenPermission = (model = S.model) => (isLead(cur()) ? cur().leadPerm || "full" : null) || S.perm || (model?.provider === "openrouter" ? "full" : S.syncedPerm || "auto");
const requestPermission = model => planning() ? "readOnly" : chosenPermission(model);
const permFor = c => planning() ? "readOnly" : isLead(c) ? c.leadPerm || "full" : requestPermission(c?.model);   // a lead sends its own stored choice; new leads default to full
const persistentOn = id => isLead(S.chats[id]) ? S.persistent[id] !== false : !!S.persistent[id];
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

const short = m => m.provider === "claude" ? m.name.replace("Claude ", "") : m.provider === "ollama" ? m.name.split("/").pop().replace(/:latest$/, "").replace(/^berry-/, "") : m.name;
const folderName = f => (f || "").split("/").filter(Boolean).pop() || "your project";
// "just now", "5m", "3h", "2d": how long ago a chat was last written in (sidebar rows)
const ago = t => { if (!t) return ""; const s = Math.max(0, (Date.now() - (t || 0)) / 1000); return s < 60 ? "just now" : s < 3600 ? Math.floor(s / 60) + "m ago" : s < 86400 ? Math.floor(s / 3600) + "h ago" : Math.floor(s / 86400) + "d ago"; };

// ---------- server ----------
async function api(path, opts = {}) {
  if (!S.token) throw new Error("Sign in under Settings.");
  const r = await fetch(path, { ...opts, headers: { Authorization: "Bearer " + S.token, ...(opts.headers || {}) } });
  if (r.status === 401) { signedOut(); throw new Error("Sign in under Settings."); }
  if (!r.ok) { let m = "Server answered " + r.status; try { m = (await r.json()).error || m; } catch {} throw Object.assign(new Error(m), { status: r.status }); }
  return (r.headers.get("Content-Type") || "").includes("json") ? r.json() : r.blob();
}
const draftPictures = window.pictureDraft({
  root: "#main",
  blocked: () => !S.token || !$("#modal").hidden,
  chat: () => S.sel,
  upload: (name, blob) => api("/api/images/file/" + name, { method: "PUT", body: blob, headers: { "Content-Type": "application/octet-stream" } }),
  changed: drawComposer,
  report: toast,
});
const send = (path, body, method = "POST") => api(path, { method, body: JSON.stringify(body), headers: { "Content-Type": "application/json" } });
const qs = o => Object.entries(o).map(([k, v]) => k + "=" + encodeURIComponent(v)).join("&");
function toast(t) { const el = $("#toast"); el.textContent = t; el.hidden = false; clearTimeout(toast.t); toast.t = setTimeout(() => el.hidden = true, 3000); }

async function readEvents(response, onEvent) {
  const reader = response.body.getReader(), dec = new TextDecoder(); let buf = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) return;
    buf += dec.decode(value, { stream: true });
    let i;
    while ((i = buf.indexOf("\n\n")) >= 0) {
      const line = buf.slice(0, i); buf = buf.slice(i + 2);
      if (line.startsWith("data:")) { try { onEvent(JSON.parse(line.slice(5))); } catch (e) { console.error(e); } }
    }
  }
}
function reply(c) { return c.messages[c.messages.length - 1]; }
function handle(id, ev) {
  const c = chat(id); if (!c) return;
  const m = reply(c); if (!m) return;
  if (ev.t === "text") { m.text += ev.v; S.note[id] = ""; }
  else if (ev.t === "replace") m.text = ev.v;
  else if (ev.t === "prompt") { const u = c.messages.findLast(m => m.role === "user"); if (u) u.systemPrompt = ev.v; drawLog(); }
  else if (ev.t === "think") { m.thinking = (m.thinking || "") + ev.v; S.note[id] = ""; }
  else if (ev.t === "act") { m.activities = m.activities || []; const i = m.activities.findIndex(a => a.id === ev.a.id); if (i < 0) m.activities.push(ev.a); else m.activities[i] = { ...ev.a, detail: ev.a.detail || m.activities[i].detail }; }
  else if (ev.t === "status") S.note[id] = ev.v;
  else if (ev.t === "route") { m.route = ev.v; if (ev.model) c.model = ev.model; }
  else if (ev.t === "ask") m.ask = ev.v;
  else if (ev.t === "delivered") {
    // A queued message was read by the running reply: close this reply and start the next one in place.
    const q = S.queue[id] || [], at = q.indexOf(ev.v); if (at >= 0) q.splice(at, 1);
    S.handed[id]?.delete(ev.v);
    const n = c.messages.length;
    if (n >= 2 && c.messages[n - 2].role === "user" && c.messages[n - 2].text === ev.v) Object.assign(m, { text: "", thinking: "", activities: [] });
    else { m.done = true; c.messages.push({ role: "user", text: ev.v, done: true, created: Date.now() }, { role: "agent", text: "", activities: [], done: false, created: Date.now() }); }
    if (id === S.sel) { drawLog(); drawComposer(); }
  }
  else if (ev.t === "stats") m.stats = ev.v;
  else if (ev.t === "capability") {
    m.capability = ev.v;
    if (id === S.sel) drawComposer();
  }
  else if (ev.t === "usage") { S.usage[ev.provider] = ev.v; drawBottom(); }
  else if (ev.t === "credits") { S.credits = ev.v; drawBottom(); }
  else if (ev.t === "team") {
    const t = S.teamState[ev.id] = S.teamState[ev.id] || { output: "" };
    if (ev.state) { t.state = ev.state; if (ev.state === "working") t.output = ""; }
    if (ev.add) t.output += ev.add;
    if (ev.action) t.action = ev.action;
    if (ev.task) t.task = ev.task;
    if (S.panel && S.ptab === "agents") drawPanelSoon();
  }
  else if (ev.t === "approve") askApproval(ev);
  else if (ev.t === "approved") { if ($("#modal").dataset.approve === ev.id) closeModal(); }
  else if (ev.t === "done") { m.done = true; S.running[id] = false; c.working = false; }
  if (id === S.sel) drawReplySoon();
}
async function follow(id, response) {
  S.running[id] = true; draw();
  let finished = false;
  try { await readEvents(response, ev => { if (ev.t === "done") finished = true; handle(id, ev); }); }
  catch (e) { console.warn(e); }
  S.running[id] = false;
  let fresh = false;
  if (S.chats[id]) { try { S.chats[id] = await api("/api/sessions/" + id); fresh = true; } catch {} }
  const c = chat(id);
  if (c && !finished && c.working) return attach(id);
  if (c && c.messages.length) {
    const last = reply(c);
    if (finished) last.done = true;
    else if (!(fresh && last.done)) {
      // The stream dropped and the server does not say the reply finished: keep it open and offer Reconnect.
      last.done = false; draw(); drawInterrupted(); return;
    }
  }
  await refreshList(); draw(); if (S.panel) drawPanel();
  if (c && reply(c)?.continuation) return;
  const next = (S.queue[id] || []).shift();
  if (next) { S.handed[id]?.delete(next); return start(id, next); }
  persistentContinue(id);
}
async function attach(id) {
  if (S.running[id]) return;
  try {
    const r = await fetch("/api/jobs/" + id + "/stream?from=0", { headers: { Authorization: "Bearer " + S.token } });
    if (!r.ok) { toast("Nothing to reconnect to."); return drawInterrupted(); }
    const c = chat(id), m = reply(c);
    if (m && m.role !== "user") { m.text = ""; m.thinking = ""; m.activities = []; m.done = false; }
    follow(id, r);
  } catch { toast("Could not reconnect. Try again."); drawInterrupted(); }
}
// A reply whose stream dropped and is not known to be finished: say so, with a way back in.
function drawInterrupted() {
  const log = $("#log"); if (!log) return;
  const had = !!log.querySelector(".interrupted"), c = cur(), last = c?.messages?.at(-1);
  const show = c && last && last.role !== "user" && last.done === false && !S.running[c.id] && !c.working;
  if (had && show) return;
  log.querySelector(".interrupted")?.remove();
  if (show) { log.insertAdjacentHTML("beforeend", `<div class="card interrupted glass"><span>Reply interrupted</span><button class="lnk" data-act="reconnect">Reconnect</button></div>`); toBottom(); }
}
async function start(id, text) {
  const c = chat(id); if (!c) return;
  const incognito = !!S.incognito[id];
  const lead = isLead(c); delete c.autoRoute;
  const body = { sessionId: id, prompt: text, folder: c.folder, title: c.title, model: c.model, effort: S.effort, permission: permFor(c), planMode: planning(), incognito, think: thinkingValue(c.model), canApprove: true, projectId: incognito ? null : (c.projectId || null) };
  if (c.model.provider === "ollama") body.options = LocalOptions.request(S.localOptions);
  if (!lead && canSearch() && S.webSearch !== null) body.webSearch = S.webSearch;
  if (lead) body.autoroute = true;   // project leads keep their server-side routing
  if (incognito) body.session = { ...c, messages: c.messages.slice() };
  c.messages.push({ role: "user", text, done: true, created: Date.now() }, { role: "agent", text: "", activities: [], done: false, created: Date.now() });
  if (c.messages.length === 2 && !incognito) c.title = text.slice(0, 48);
  S.running[id] = true; draw(); toBottom();
  try {
    const r = await fetch("/api/chat", { method: "POST", headers: { Authorization: "Bearer " + S.token, "Content-Type": "application/json" }, body: JSON.stringify(body) });
    if (r.status === 401) {   // the token was rejected: take the turn back and keep the words in the box
      c.messages.splice(-2, 2); S.running[id] = false; signedOut();
      const box = $("#text"); if (box && !box.value) { box.value = text; grow(); }
      draw(); return;
    }
    if (!r.ok) throw new Error(r.status === 409 ? "This chat is already running." : "Server answered " + r.status);
    await follow(id, r);
  } catch (e) { reply(c).text += "\n" + e.message; reply(c).done = true; S.running[id] = false; draw(); }
}
function submit() {
  const box = $("#text"); let text = box.value.trim();
  if (draftPictures.pending) return;
  if (!text && !draftPictures.items.length) { if (S.running[S.sel]) stop(); return; }
  if (!S.token) return toast("Sign in under Settings to send");   // the words stay in the box
  const command = text.match(/^\/([a-z]+)$/i);
  if (command && command[1] !== "btw" && APPCMDS.some(a => a[0] === command[1].toLowerCase())) { box.value = ""; grow(); drawSlash(); return ACTIONS.slash({ name: command[1].toLowerCase(), app: "1" }); }
  if (persistentOn(S.sel) && /^\W*(\/?finish(ed)?|((i['’]?m|i am|im|we['’]?re)\s+)?(all\s+)?done|that['’]?s all|stop|enough)(\s*(thanks|thank you|now|for now|here))?\W*$/i.test(text)) { box.value = ""; grow(); drawSlash(); setPersistent(S.sel, false); return toast("Persistent mode is off."); }
  if (S.stopped) delete S.stopped[S.sel];
  if (!draftPictures.items.length && /^\/btw(\s|$)/.test(text)) { const q = text.slice(4).trim(); if (!q) return; box.value = ""; grow(); drawSlash(); return startBtw(q); }
  text = [text, ...draftPictures.take()].filter(Boolean).join("\n\n");
  if (!S.sel) newChat();
  const id = S.sel;
  box.value = ""; grow(); drawSlash();
  if (S.running[id]) {
    // Offered to the running reply, which reads it after its current tool call; otherwise it waits its turn.
    const q = S.queue[id] = S.queue[id] || []; q.push(text); drawComposer();
    if (q.length === 1) send("/api/steer", { sessionId: id, text, model: chat(id).model, permission: permFor(chat(id)) })
      .then(r => { if (r?.ok) { (S.handed[id] ||= new Set()).add(text); if (id === S.sel) drawComposer(); } }).catch(() => {});
    return;
  }
  const c = chat(id); c.model = S.model; c.folder = c.folder || S.folder;
  start(id, text);
}
function stop() { S.stopped = S.stopped || {}; S.stopped[S.sel] = true; send("/api/stop", { sessionId: S.sel }).catch(e => toast(e.message)); }
// Persistent mode (Persistent.swift): after each finished reply, send a follow-up turn until the user types finish.
const PERSISTENT_PROMPT = "Keep going on the original request. Check your work, continue with the next unfinished step, and only if nothing remains, reply with just \"I'm done\" so persistent mode stops. Do not stop to ask for permission unless a decision is truly needed.";
const PERSISTENT_CAP = 50;
function setPersistent(id, on, quiet) {
  const was = persistentOn(id), c = chat(id), lead = isLead(c);
  if (on) { S.persistent[id] = true; S.autoTurns[id] = 0; } else { if (lead) S.persistent[id] = false; else delete S.persistent[id]; delete S.autoTurns[id]; }
  LS.set("mcd.leadPersistent", Object.fromEntries(Object.entries(S.persistent).filter(([k]) => isLead(S.chats[k]))));
  if (c && c.messages.length && !S.incognito[id]) saveChat(id, x => { if (on) x.persistent = true; else delete x.persistent; }).catch(() => {});
  if (was !== !!on && !quiet) toast(on ? "Persistent mode on" : "Persistent mode off");
  drawComposer();
}
function togglePersistent() {
  closePop();
  if (!S.sel) newChat();
  if (S.incognito[S.sel]) return toast("Persistent mode is not available in incognito chats.");
  setPersistent(S.sel, !persistentOn(S.sel));
}
function persistentContinue(id) {
  if (!persistentOn(id)) return;
  const c = chat(id);
  if (S.stopped?.[id] || !c || S.incognito[id]) { S.stopped && delete S.stopped[id]; return setPersistent(id, false); }
  if ((S.queue[id] || []).length || openAsk(c) || c.working) return;
  { const last = c.messages.at(-1); if (last?.role === "agent" && /idle and waiting|nothing (else )?(remains|is left|left to do)|^\W*i['’]m done\W*$/im.test(last.text || "")) { delete S.autoTurns[id]; return; } }   // the agent said it is done: wait for the user
  if ((S.autoTurns[id] || 0) >= PERSISTENT_CAP) { setPersistent(id, false); c.messages.push({ role: "agent", text: `Persistent mode turned off after ${PERSISTENT_CAP} automatic turns.`, done: true, created: Date.now() }); draw(); return; }
  setTimeout(() => {
    const now = chat(id);
    if (!persistentOn(id) || !now || S.running[id] || (S.queue[id] || []).length || openAsk(now) || now.working) return;
    S.autoTurns[id] = (S.autoTurns[id] || 0) + 1;
    now.model = S.model; start(id, PERSISTENT_PROMPT);
  }, 2000);
}

// ---------- chats ----------
async function refreshList() {
  const r = await api("/api/sessions?since=0");
  S.list = r.sessions.filter(s => !s.deleted && s.count > 0).sort((a, b) => b.updated - a.updated);
}
function newChat(incognito = false) {
  const leaving = S.sel && S.incognito[S.sel];
  if (incognito) {
    if (!leaving) S.before = S.model;
    // The abliterated Qwen3 8B, when this computer has it.
    const m = (S.models?.ollama || []).find(x => /qwen3/i.test(x.id) && /8b/i.test(x.id) && /ablit/i.test(x.id));
    if (m) S.model = m;
  } else if (leaving && S.before) S.model = S.before;
  const c = S.tabs.map(chat).find(c => c && !c.messages.length && !!S.incognito[c.id] === incognito && !isLead(c))
    || { id: uid(), title: incognito ? "Incognito" : "New session", messages: [], created: Date.now() };
  c.model = S.model; c.folder = S.folder;
  delete c.projectId;
  (incognito ? S.incognito : S.chats)[c.id] = c;
  if (!S.tabs.includes(c.id)) S.tabs.push(c.id);
  S.sel = c.id; draw(); $("#text").focus();
}
function toggleIncognito() {
  const c = cur();
  if (!c || !S.incognito[c.id]) return newChat(true);
  const before = S.before;
  if (!c.messages.length && !S.running[c.id]) closeTab(c.id);
  newChat();
  if (before) { S.model = before; const now = cur(); if (now && !now.messages.length) now.model = before; draw(); }
}
async function navigateChats(step) {
  const previous = chatHistory.index;
  const id = chatHistory.move(step);
  if (!id) return;
  await openChat(id);
  if (S.sel !== id && chatHistory.ids[chatHistory.index] === id) chatHistory.index = previous;
}
async function openChat(id) {
  const existing = chat(id);
  if (!existing || (!S.running[id] && S.list.some(meta => meta.id === id && meta.updated > (existing.updated || 0)))) {
    try { S.chats[id] = await api("/api/sessions/" + id); } catch (e) { return toast(e.message); }
  }
  if (!S.tabs.includes(id)) S.tabs.push(id);
  S.sel = id; const c = chat(id);
  c.messages = c.messages || [];
  if (c.persistent && S.persistent[id] === undefined) S.persistent[id] = true;
  if (c.model) S.model = c.model;
  S.folder = c.folder || S.folder; S.filePreview = null; S.diff = null;
  draw(); toBottom(); if (S.panel) drawPanel();
  if (c.working) attach(id);
}
function closeTab(id) {
  const c = chat(id);
  S.tabs = S.tabs.filter(t => t !== id);
  if (c && !S.running[id] && (!c.messages.length || S.incognito[id])) { delete S.incognito[id]; if (!c.messages.length) delete S.chats[id]; }
  if (S.sel === id) { S.sel = S.tabs[S.tabs.length - 1] || null; if (cur()) S.model = cur().model || S.model; }
  draw();
}
async function removeChat(id) {
  if (!confirm("Delete this chat? This removes it from every device.")) return;
  await api("/api/sessions/" + id, { method: "DELETE" });
  closeTab(id); delete S.chats[id]; await refreshList(); draw();
}
async function saveChat(id, change) {
  const c = await api("/api/sessions/" + id); change(c); c.updated = Date.now();
  await send("/api/sessions/" + id, c, "PUT");
  if (S.chats[id]) change(S.chats[id]);
  await refreshList(); draw();
}
// Model, effort, permission and thinking follow you between devices (same rule as SettingsSync on the Mac):
// each one is merged on its own against what both sides last agreed on; a change made here wins.
function settingValue(name) {
  if (name === "model") return S.model ? { provider: S.model.provider, id: S.model.id, name: S.model.name } : undefined;
  if (name === "effort") return S.effort;
  if (name === "permission") return S.perm ?? S.syncedPerm;
  if (name === "think") { const v = S.model ? thinkingValue(S.model) : undefined; return typeof v === "boolean" ? v : S.think; }
}
function applyShared(name, v) {
  if (name === "model") { const m = byKey(v.provider + ":" + v.id); if (m) { S.model = m; LS.set("mcd.model", m); } }
  else if (name === "effort" && typeof v === "string") { S.effort = v; LS.set("mcd.effort", v); }
  else if (name === "permission" && typeof v === "string" && v !== "full") { S.syncedPerm = v; }   // full access is only switched on where you are
  else if (name === "think" && typeof v === "boolean") { S.think = v; LS.set("mcd.think", v); if (S.model) { delete S.thinkingByModel[S.model.id]; LS.set("mcd.thinkingByModel", S.thinkingByModel); } }
}
const asText = v => v === undefined ? undefined : JSON.stringify(v, v && typeof v === "object" ? Object.keys(v).sort() : undefined);
async function syncSettings() {
  if (!S.models) return;
  const got = await api("/api/prefs"), server = got.settings || {}, base = LS.get("mcd.baseSettings", {}), push = {};
  let changed = false;
  for (const k of ["enabled", "favorites", "folders", "prompts", "projects"]) if (got[k] && JSON.stringify(got[k]) !== JSON.stringify(S.prefs[k])) { S.prefs[k] = got[k]; changed = true; }
  for (const name of ["model", "effort", "permission", "think"]) {
    const mine = asText(settingValue(name)), theirs = asText(server[name]);
    const changedHere = theirs === undefined || (base[name] !== undefined && mine !== undefined && mine !== base[name]);
    if (changedHere) { if (mine !== theirs && mine !== undefined) push[name] = settingValue(name); }
    else if (theirs !== undefined && theirs !== mine) { applyShared(name, server[name]); changed = true; }
    const now = asText(settingValue(name)); if (now !== undefined) base[name] = now;
  }
  if (Object.keys(push).length) await send("/api/prefs", { settings: push }, "PUT");
  LS.set("mcd.baseSettings", base);
  // Not while a menu or a sheet is open, or while typing.
  if (changed && !S.pop && $("#modal").hidden) { drawSide(); drawComposer(); }
}
async function poll() {
  try {
    syncSettings().catch(() => {});
    await refreshList();
    const c = cur();
    if (c && S.chats[c.id] && !S.running[c.id]) {
      const meta = S.list.find(s => s.id === c.id);
      if (meta && meta.updated > (c.updated || 0)) {
        S.chats[c.id] = await api("/api/sessions/" + c.id);
        if (S.sel === c.id) { drawLog(); drawAsk(); if (S.chats[c.id].working) attach(c.id); }
      }
    }
    drawSide(); drawTabs();
  } catch {}
}

// ---------- markdown (everything is escaped first) ----------
function inline(s) {
  const kept = [];
  const keep = h => "\u0000" + (kept.push(h) - 1) + "\u0000";
  s = s.replace(/`([^`\n]+)`/g, (_, c) => keep("<code>" + esc(c) + "</code>"));
  s = s.replace(/!\[([^\]]*)\]\(mc-image:([0-9a-f]{32}\.(?:png|jpg|webp|gif))\)/g, (_, alt, name) => keep(`<span class="pic"><img data-pic="${name}" tabindex="0" alt="${esc(alt)}"><button data-act="download" data-name="${name}">⭳ Download</button></span>`));
  s = s.replace(/\[([^\]\n]+)\]\((https?:\/\/[^)\s]+)\)/g, (_, t, u) => keep(`<a href="${esc(u)}" target="_blank" rel="noopener noreferrer">${esc(t)}</a>`));
  s = s.replace(/https?:\/\/[^\s<>()\u0000]+[^\s<>().,;:!?\u0000]/g, u => keep(`<a href="${esc(u)}" target="_blank" rel="noopener noreferrer">${esc(u)}</a>`));
  s = esc(s).replace(/\*\*([^*\n]+)\*\*/g, "<b>$1</b>").replace(/(^|[^*])\*([^*\n]+)\*/g, "$1<i>$2</i>");
  return s.replace(/\u0000(\d+)\u0000/g, (_, i) => kept[i]);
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
function markdown(text) {
  const lines = String(text).replace(/\u0000/g, "").replace(/\r\n/g, "\n").split("\n"), out = [];
  let i = 0;
  const item = l => l.match(/^(\s*)([-*]|\d+\.)\s+(.*)$/);
  while (i < lines.length) {
    const l = lines[i];
    if (codeFence(l)) {
      const fence = codeFence(l), lang = fence.lang; const code = []; i++;
      while (i < lines.length && !closesFence(lines[i], fence)) code.push(lines[i++]);
      i++;
      out.push(`<div class="code"><div class="head"><span>${esc(lang || "Code")}</span><button class="btn code-copy" data-act="copycode">${icon("copy")}<span>Copy</span></button></div><pre><code>${esc(code.join("\n"))}</code></pre></div>`);
      continue;
    }
    if (!l.trim()) { i++; continue; }
    const h = l.match(/^(#{1,3})\s+(.*)$/);
    if (h) { out.push(`<h${h[1].length}>${inline(h[2])}</h${h[1].length}>`); i++; continue; }
    if (/^\s*([-*_])\1{2,}\s*$/.test(l)) { out.push("<hr>"); i++; continue; }
    if (l.includes("|") && /^\s*\|?[\s:|-]+\|?\s*$/.test(lines[i + 1] || "") && (lines[i + 1] || "").includes("-")) {
      const cells = r => r.trim().replace(/^\||\|$/g, "").split("|").map(c => c.trim());
      const head = cells(l); i += 2; const rows = [];
      while (i < lines.length && lines[i].includes("|") && lines[i].trim()) rows.push(cells(lines[i++]));
      out.push(`<table><tr>${head.map(c => "<th>" + inline(c) + "</th>").join("")}</tr>${rows.map(r => "<tr>" + r.map(c => "<td>" + inline(c) + "</td>").join("") + "</tr>").join("")}</table>`);
      continue;
    }
    if (l.startsWith(">")) { const q = []; while (i < lines.length && lines[i].startsWith(">")) q.push(lines[i++].slice(1).trim()); out.push("<blockquote>" + inline(q.join(" ")) + "</blockquote>"); continue; }
    if (item(l)) {
      const ordered = /\d/.test(item(l)[2]), first = parseInt(item(l)[2], 10) || 1; const items = [];
      while (i < lines.length && item(lines[i])) { const m = item(lines[i++]); items.push(`<li${m[1].length > 1 ? ' style="margin-left:18px"' : ""}>${inline(m[3])}</li>`); }
      out.push(ordered ? `<ol start="${first}">${items.join("")}</ol>` : `<ul>${items.join("")}</ul>`); continue;
    }
    const p = [];
    while (i < lines.length && lines[i].trim() && !codeFence(lines[i]) && !/^#{1,3}\s/.test(lines[i]) && !item(lines[i]) && !lines[i].startsWith(">")) p.push(lines[i++]);
    if (!p.length) p.push(lines[i++]);
    out.push("<p>" + p.map(inline).join("<br>") + "</p>");
  }
  return out.join("");
}
const pictures = {};
async function loadPictures(root) {
  for (const img of root.querySelectorAll("img[data-pic]:not([src])")) {
    const name = img.dataset.pic;
    try { pictures[name] = pictures[name] || URL.createObjectURL(await api("/api/images/file/" + name)); img.src = pictures[name]; }
    catch { img.alt = "Picture not here yet."; }
  }
}

// ---------- questions from the model (same rules as AskUser.swift on the Mac) ----------
function stripAsk(text) {
  if (!text || !text.includes("<")) return text || "";
  let out = text.replace(/<ask>[\s\S]*?<\/ask>/g, "");
  const open = out.indexOf("<ask>"); if (open >= 0) out = out.slice(0, open);
  for (let n = 4; n > 0; n--) if (out.endsWith("<ask>".slice(0, n))) { out = out.slice(0, -n); break; }
  return out.trim();
}
function openAsk(c) {
  const last = c?.messages?.[c.messages.length - 1];
  return c && !S.running[c.id] && !c.working && last && last.role !== "user" && last.done && last.ask && !last.ask.closed ? last.ask : null;
}
function drawAsk() {
  const q = openAsk(cur()), el = $("#ask"); if (!el) return;
  if (!q) {
    delete el.dataset.q;
    const c = cur(), next = c && !S.running[c.id] && !c.working && reply(c)?.continuation;
    el.innerHTML = next ? `<div class="ask"><button class="btn pri" data-act="continue">Keep going with ${next.provider === "codex" ? "Codex" : "Claude"}</button></div>` : "";
    return;
  }
  const key = JSON.stringify([cur().id, reply(cur()).id, q.question, q.options]);
  if (el.dataset.q === key && el.innerHTML) return;   // keep what is typed in the answer line
  el.dataset.q = key;
  el.innerHTML = `<div class="ask"><div class="row">${icon("ask")}<b class="grow">${esc(q.question)}</b><button class="icon" data-act="skipask" title="Skip this question">✕</button></div>${(q.options || []).map((o, i) => `<button class="ask-opt" data-act="answer" data-i="${i}"><span>${i + 1}</span>${esc(o)}</button>`).join("")}<div class="ask-other"><input id="askother" class="plain grow" placeholder="${q.options?.length ? "Something else" : "Your answer"}"><button class="btn pri" data-act="answerother">Send</button></div></div>`;
}
async function continueReply() {
  const c = cur(), last = c && reply(c);
  if (!last?.continuation || S.running[c.id]) return;
  S.running[c.id] = true; drawComposer();
  try {
    const r = await fetch("/api/chat", { method: "POST", headers: { Authorization: "Bearer " + S.token, "Content-Type": "application/json" },
      body: JSON.stringify({ sessionId: c.id, continueReply: last.id, effort: S.effort, permission: requestPermission(c.model), planMode: planning() }) });
    if (!r.ok) throw new Error((await r.json()).error || "Could not continue the reply.");
    await follow(c.id, r);
  } catch (e) { S.running[c.id] = false; drawComposer(); toast(e.message); }
}
async function answerAsk(answer) {
  const c = cur(); if (!c) return;
  $("#ask").innerHTML = ""; delete $("#ask").dataset.q;
  if (answer && answer.trim()) { c.model = S.model; return start(c.id, answer.trim()); }
  const last = reply(c); if (last?.ask) last.ask.closed = true;
  if (S.chats[c.id]) await saveChat(c.id, s => { const m = s.messages?.[s.messages.length - 1]; if (m?.ask) m.ask.closed = true; });
  drawAsk();
}

// ---------- /btw: a side question answered from the chat so far, never added to it (same as the Mac) ----------
function btwPrompt(question, history) {
  const recent = history.slice(-10).map(m => (m.role === "user" ? "User" : "Assistant") + ": " + m.text.slice(0, 1200)).join("\n\n");
  return "This is a quick side question, asked while another chat goes on. Answer it briefly from what you know and from the chat below. Do not use tools, run commands or change any files.\n\nRecent chat:\n" + (recent || "(empty)") + "\n\nSide question: " + question;
}
async function startBtw(question) {
  endBtw();
  const from = cur(), model = (from && from.model) || S.model;
  const side = { id: uid(), title: "btw", folder: (from && from.folder) || S.folder, model, messages: [], created: Date.now() };
  const abort = new AbortController();
  S.btw = { question, from: from ? from.id : null, id: side.id, answer: "", done: false, abort }; drawBtw();
  try {
    const r = await fetch("/api/chat", { method: "POST", signal: abort.signal, headers: { Authorization: "Bearer " + S.token, "Content-Type": "application/json" }, body: JSON.stringify({ sessionId: side.id, prompt: btwPrompt(question, ((from && from.messages) || []).filter(m => m.text)), model, folder: side.folder, title: "btw", effort: S.effort, think: thinkingValue(model), permission: "readOnly", incognito: true, session: side }) });
    if (!r.ok) throw new Error("Server answered " + r.status);
    await readEvents(r, ev => { if (S.btw?.id !== side.id) return; if (ev.t === "text") S.btw.answer += ev.v; else if (ev.t === "replace") S.btw.answer = ev.v; drawBtw(); });
  } catch (e) { if (S.btw?.id === side.id && e.name !== "AbortError") S.btw.answer ||= e.message; }
  if (S.btw?.id === side.id) { S.btw.done = true; drawBtw(); }
}
function endBtw() {
  const b = S.btw; if (!b) return;
  S.btw = null; b.abort.abort(); drawBtw();
  if (!b.done) send("/api/stop", { sessionId: b.id }).catch(() => {});
}
function drawBtw() {
  const el = $("#btw"); if (!el) return;
  const b = S.btw;
  el.innerHTML = !b || b.from !== (S.sel || null) ? "" : `<div class="ask"><div class="row"><span class="btw-tag">btw</span><b class="grow">${esc(b.question)}</b><button class="icon" data-act="endbtw" title="Close side answer">✕</button></div><div class="md btw-answer">${b.answer ? markdown(stripAsk(b.answer)) : '<span class="dim">Answering…</span>'}</div><div class="small faint">Not added to the chat. Closing this deletes it.</div></div>`;
}

// ---------- drawing ----------
const badge = p => `<span class="badge" style="background:${COLOR[p]}">${GLYPH[p]}</span>`;
function draw() {
  chatHistory.visit(S.sel);
  document.documentElement.style.setProperty("--sidew", S.width + "px"); applyAppearance();
  $("#side").hidden = S.hide; $("#panel").hidden = !S.panel; $("#app").classList.toggle("wrap", S.look.wrap);
  drawSide(); drawTabs(); drawLog(); drawComposer(); drawWorkers(); drawBottom();
}
function drawSide() {
  const filter = S.recentsFilter || "all";
  const filters = [["all", "All sessions"], ["folder", "This folder"], ["working", "Working"], ["archived", "Archived"]];
  const day = 86400000, today = new Date().setHours(0, 0, 0, 0);
  let html = `${chatHistory.controls("new")}<button class="new" data-act="new">${icon("plus")}<span class="grow" style="text-align:left">New</span><span class="faint small">Alt+T</span></button><button class="new" data-act="newproject">${icon("infinity")}<span class="grow" style="text-align:left">New project</span></button>`;
  html += `<div class="group row">Projects</div>${liveProjects().map(p => `<button class="item ${String(S.sel).toLowerCase() === String(p.leadChat).toLowerCase() ? "on" : ""}" data-act="openproject" data-id="${esc(p.id)}" data-menu="project"><span class="small faint">∞</span><span class="grow ell" style="text-align:left">${esc(p.name)}</span></button>`).join("") || ""}`;
  html += `<div class="group row"><label for="recents-filter">Chats</label><span class="grow"></span><select class="field" id="recents-filter">${filters.map(([key, name]) => `<option value="${key}" ${filter === key ? "selected" : ""}>${name}</option>`).join("")}</select></div><div id="list">`;
  let last = "";
  const leads = new Set(liveProjects().map(p => String(p.leadChat).toLowerCase()));
  for (const s of S.list.filter(s => !!s.archived === (filter === "archived")
    && !leads.has(s.id.toLowerCase())
    && (filter !== "folder" || s.folder === chatFolder())
    && (filter !== "working" || s.working || S.running[s.id]))) {
    const g = s.updated >= today ? "Today" : s.updated >= today - day ? "Yesterday" : "Earlier";
    if (g !== last) { html += `<div class="group">${g}</div>`; last = g; }
    const m = s.model || { provider: "claude", name: "" };
    html += `<button class="sess ${s.id === S.sel ? "on" : ""}" data-act="open" data-id="${esc(s.id)}" data-menu="chat"><span class="bar" style="background:${COLOR[m.provider]}"></span><span class="grow"><div class="row"><b class="grow ell">${esc(s.title || "New session")}</b>${S.running[s.id] || s.working ? '<span class="spin">✳</span>' : ""}</div><div class="row small faint"><span class="grow ell">${esc(ago(s.updated))}${s.folder && s.folder !== S.folder ? " · " + esc(folderName(s.folder)) : ""}</span><span class="ell">${esc(short(m))}</span></div></span></button>`;
  }
  html += "</div>";
  const list = $("#list"), top = list ? list.scrollTop : 0;
  $("#side").innerHTML = html; $("#list").scrollTop = top;
}
function drawTabs() {
  const tabs = S.tabs.map(id => { const c = chat(id); return c?.messages?.length ? `<div class="tab ${id === S.sel ? "on" : ""}" data-act="open" data-id="${id}">${S.running[id] ? '<span class="spin">✳</span>' : badge(c.model?.provider || "claude")}${S.incognito[id] ? icon("eyeoff") : ""}<span class="grow ell">${esc(c.title)}</span><button class="icon" data-act="close" data-id="${id}">✕</button></div>` : ""; }).join("");
  const m = S.model;
  const pill = m ? `<button id="modelpill" data-act="models" title="Choose the model" aria-label="Model: ${esc(short(m))}"><span class="pi" style="background:${COLOR[m.provider]}">${GLYPH[m.provider]}</span><span class="nm">${esc(short(m))}</span>${icon("chevron")}</button>` : "";
  $("#tabs").innerHTML = `${S.hide ? `<button class="icon" data-act="sidebar" title="Show sidebar">${icon("panel")}</button>` : ""}<div id="tablist">${tabs}</div><button class="icon" data-act="new" title="New session">${icon("plus")}</button>${pill}<span class="grow"></span><button class="tbtn" data-act="search" title="Search sessions">${icon("search")}<span class="lbl">Search</span></button><button class="tbtn" data-act="panel" title="Changes, files and agents">${icon("panel")}<span class="lbl">Changes</span></button><button class="tbtn" data-act="settings" title="Settings">${icon("gear")}<span class="lbl">Settings</span></button>`;
}
const WORDS = ["Thinking", "Dilly-dallying", "Pondering", "Noodling", "Cogitating", "Percolating", "Ruminating", "Mulling", "Simmering", "Brewing", "Tinkering", "Musing"];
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
function messageHTML(c, m, i) {
  const key = m.id || c.id + ":" + i;
  if (m.role === "user") return `<div class="user">${esc(m.text)}</div>`;
  const live = !m.done && S.running[c.id] && i === c.messages.length - 1;
  const links = [...new Set((m.text.match(/https?:\/\/[^\s<>()`]+[^\s<>().,;:!?`]/g) || []))].slice(0, 4);
  const since = Math.max(0, Math.round((Date.now() - (m.created || Date.now())) / 1000));
  return `<div class="agent">${m.activities?.some(a => a.title === "Context compacted") ? '<div class="small dim">Context compacted · system instructions retained</div>' : ""}<div class="row">${badge(c.model?.provider || "claude")}<span class="dim">${esc(short(c.model || S.model))} ${live ? "working" : "worked"}</span></div>
    ${m.thinking ? `<details class="think" ${commandDisclosure(key + ":thinking")}><summary>${live && !m.text ? "Thinking" : "Thought for a while"} <span class="faint">${Math.ceil(new TextEncoder().encode(m.thinking).length / 4)} tokens</span></summary><div>${esc(m.thinking)}</div></details>` : ""}
    ${m.route ? `<div class="small faint">${esc(m.route)}</div>` : ""}
    ${commandParts(stripAsk(m.text), m.activities).map(p => p.calls ? commandHTML(p.calls, key) : `<div class="md">${markdown(p.words)}</div>`).join("")}
    ${m.ask ? `<div class="row small dim">${icon("ask")}${esc(m.ask.question)}${m.ask.options?.length ? "  [" + m.ask.options.map(esc).join(" / ") + "]" : ""}</div>` : ""}
    ${!live ? links.map(u => `<a class="link" href="${esc(u)}" target="_blank" rel="noopener noreferrer">↗ <span class="ell">${esc(u.replace(/^https?:\/\//, ""))}</span></a>`).join("") : ""}
    ${live ? `<div class="status"><span class="spin" style="color:${COLOR[c.model?.provider || "claude"]}">✳</span>${esc(S.note[c.id] || WORDS[Math.floor(since / 3) % WORDS.length] + "…")}<span class="faint small">${elapsedText(since)}</span></div>` : ""}
    ${m.capability ? `<div class="small faint" role="status">${esc(m.capability)}</div>` : ""}
    ${!live && m.text ? `<div class="row small faint"><button class="icon" data-act="copy" data-i="${i}" title="Copy response">${icon("copy")}</button>${esc(m.stats || "")}</div>` : ""}</div>`;
}
// Home greeting: only on an empty, non-incognito chat with nothing typed (HomeGreeting in App.swift).
function drawHero() {
  const c = cur(), hero = $("#hero"), show = (!c || !c.messages.length) && !(c && S.incognito[c.id]) && !$("#text").value;
  hero.textContent = show ? "What should we work on today?" : ""; hero.hidden = !show;
}
function drawLog() {
  const c = cur(), log = $("#log"), empty = !c || !c.messages.length;
  log.querySelectorAll("[data-command-key]").forEach(rememberDisclosure);
  $("#main").classList.toggle("empty", empty);
  drawHero();
  if (empty) log.innerHTML = "";
  else transcriptPage.render(c, log, $("#scroll"), (m,i) => `<div data-m="${i}">${messageHTML(c,m,i)}</div>`, drawLog);
  const turn = log.querySelector(".latest-turn"); if (turn) turn.style.minHeight = Math.max(0, $("#scroll").clientHeight - 40) + "px";
  loadPictures(log); drawInterrupted();
}
let replyTimer = null;
function drawReplySoon() { if (!replyTimer) replyTimer = setTimeout(() => { replyTimer = null; drawReply(); }, 60); }
function drawReply() {
  const c = cur(); if (!c || !c.messages.length) return;
  const i = c.messages.length - 1, el = $(`#log [data-m="${i}"]`);
  if (!el) return drawLog();
  const scroll = $("#scroll"), near = scroll.scrollHeight - scroll.scrollTop - scroll.clientHeight < 80;
  el.querySelectorAll("[data-command-key]").forEach(rememberDisclosure);
  el.innerHTML = messageHTML(c, c.messages[i], i);
  loadPictures(el); drawInterrupted();
  if (near) toBottom();
}
const toBottom = () => {
  const el = $("#scroll"); el.scrollTop = el.scrollHeight;
  requestAnimationFrame(() => { el.scrollTop = el.scrollHeight; });
};
const levels = () => !S.model ? [] : S.model.provider === "claude" ? ["low", "medium", "high", "xhigh", "max"] : S.model.provider === "codex" ? ((S.models?.codex?.find(m => m.id === S.model.id)?.reasoningEfforts ||
    S.models?.codexLevels || ["low", "medium", "high", "xhigh"]).filter(level => level !== "persistent")) : S.model.provider === "openrouter" && S.model.thinking ? ["low", "medium", "high"] : [];
function thinkingValues(model) {
  return model?.provider === "ollama" ? (byKey(keyOf(model)) || model).thinkingValues || [] : [];
}
function thinkingValue(model) {
  const values = thinkingValues(model);
  const saved = S.thinkingByModel[model?.id] ?? S.think;
  const preferred = model ? (byKey(keyOf(model)) || model).thinkingDefault : undefined;
  return values.includes(saved) ? saved : values.includes(preferred) ? preferred : values[0];
}
const thinkingLabel = value => value === true ? "Thinking on" : value === false ? "Thinking off" : `Thinking: ${EFFORT[value] || value}`;
function drawComposer() {
  if (!S.model) return;
  const m = S.model, c = cur(), running = !!S.running[S.sel], typed = !!$("#text").value.trim() || draftPictures.items.length > 0;
  const strip = $("#picture-draft");
  strip.hidden = !draftPictures.items.length && !draftPictures.pending;
  strip.innerHTML = draftPictures.items.map(({ name, url }) => `<span class="th"><img src="${url}" alt="Attached picture"><button data-act="rmpic" data-name="${name}" aria-label="Remove picture">×</button></span>`).join("")
    + (draftPictures.pending ? '<small role="status">Uploading picture…</small>' : "");
  const lead = isLead(c), inc = !!(c && S.incognito[c.id]), fresh = !c || !c.messages.length;
  // The incognito circle only exists on a chat with no messages yet.
  $("#lbtns").innerHTML = `<button class="circ" id="dotsbtn" data-act="options" aria-label="More options" title="Options">${icon("dots")}</button>${fresh && !lead ? `<button class="circ ${inc ? "on" : ""}" data-act="incognito" aria-label="${inc ? "Turn incognito off" : "Make this session incognito"}" title="${inc ? "Incognito is on: nothing is saved. Click to leave it." : "Start this session incognito: never saved"}">${icon("eyeoff")}</button>` : ""}`;
  const stopping = running && !typed;
  $("#sbtn").innerHTML = `<button class="send ${stopping ? "stop" : typed ? "go" : ""}" data-act="submit" ${draftPictures.pending ? "disabled" : ""} aria-label="${stopping ? "Stop" : "Send"}">${icon(stopping ? "stop" : "send")}</button>`;
  $("#text").placeholder = inc ? "Incognito: nothing is saved" : "What's on your mind?";
  const restriction = effectiveRestriction();
  $("#under").innerHTML = `<button class="row" data-act="folder">${icon("folder")}${esc(folderName((c && c.folder) || S.folder))}</button>${inc ? '<span class="accent">Incognito · not saved</span>' : ""}${planning() ? "<span>Plan mode</span>" : ""}${persistentOn(S.sel) ? '<span class="accent" title="Keeps sending follow-up turns. Type finish to end it.">Persistent mode on · type finish to end</span>' : ""}${restriction ? `<span class="ell" role="status">${esc(restriction)}</span>` : ""}<span class="grow"></span><button data-act="terminal" class="row">${icon("term")}Terminal</button>`;
  drawAsk(); drawBtw(); drawHero();
  $("#queue").innerHTML = (S.queue[S.sel] || []).map((q, i) => `<div class="queued"><span class="grow ell">Queued: ${esc(q)}</span>${S.handed[S.sel]?.has(q) ? "" : `<button data-act="unqueue" data-i="${i}" aria-label="Remove queued message">✕</button>`}</div>`).join("");
  if (S.pop === "options") $("#pop").innerHTML = optionsHTML();
  walk.sync();
}
// The three-dots menu: one popover, icon + short name. No Paste picture, Workspace notes, Incognito or text size.
function optionsHTML() {
  const m = S.model, lead = isLead(cur());
  const row = (act, ic, name, checked, note) => `<button class="item" data-act="${act}"${note ? ` disabled title="${esc(note)}"` : ""}>${icon(ic)}<span class="grow">${name}${note ? `<small class="note">${esc(note)}</small>` : ""}</span>${checked ? `<span class="ck">${icon("check")}</span>` : ""}</button>`;
  const values = thinkingValues(m), local = m.provider === "ollama" && !levels().length && values.length;
  let html = row("addfile", "paperclip", "Add photo") + "<hr>";
  html += row("perms", "shield", "Permissions", false);
  if (local) html += row("togglethink", "brain", "Thinking", values.length === 1 || thinkingValue(m) !== false);
  else if (levels().length) html += row("effort", "bolt", "Effort");
  html += row("plan", "list", "Plan mode", planning());
  html += "<hr>";
  html += row("persistent", "infinity", "Persistent mode", persistentOn(S.sel));
  if (m.provider === "ollama") html += row("localsettings", "sliders", "Local model settings");
  return html;
}
const walk = DesktopHome.walker($("#walker"), () => ({ running: !!S.running[S.sel], mascot: S.mascot, color: S.logo }));
const msOf = t => !t ? 0 : t < 1e12 ? t * 1000 : t;
// A window read from the server, shown as 0 once its reset time has passed.
const shown = w => w ? (msOf(w.resetsAt) && msOf(w.resetsAt) < Date.now() ? 0 : Number(w.percent)) : null;
// Three rings, same as the phone and the Mac: Jonathan's Claude, the father's Claude, Codex. /api/usage/accounts lists only
// the Mac's extra logins, so Jonathan's own reading always comes from /api/usage.
function usageRings() {
  const accounts = S.usageAccounts || [], dad = accounts.find(a => /dad|father/i.test(a.label || "")) || accounts[0], u = S.usage || {};
  return [
    { label: "Jonathan's Claude", color: DesktopHome.CLAUDE, five: u.claude?.["5h"], week: u.claude?.week },
    { label: "Dad's Claude", color: DesktopHome.FATHER, five: dad?.["5h"], week: dad?.week },
    { label: "Codex", color: DesktopHome.CODEX, five: u.codex?.["5h"], week: u.codex?.week },
  ];
}
function drawBottom() {
  const rings = usageRings(), left = S.credits && S.credits.left != null ? Number(S.credits.left) : null;
  const html = `<button class="ringbtn" data-act="usage" aria-label="Usage details" title="Usage: orange is Claude, pink is your father's Claude, blue is Codex. Click for details.">${rings.map(r => DesktopHome.ring(r.color, shown(r.five), shown(r.week), esc(r.label))).join("")}${left != null ? DesktopHome.balance(left) : ""}</button>`;
  const el = $("#meters"); if (el.innerHTML !== html) el.innerHTML = html;
  walk.sync();
}
function usageDetails() {
  const left = w => { if (!w) return "--"; const ms = msOf(w.resetsAt) - Date.now(); if (ms <= 0) return "0% reset"; const mins = Math.round(ms / 60000); return Math.round(w.percent) + "% · " + (mins >= 1440 ? Math.floor(mins / 1440) + "d " + Math.floor(mins % 1440 / 60) + "h" : mins >= 60 ? Math.floor(mins / 60) + "h " + mins % 60 + "m" : mins + "m"); };
  return `<div class="col" style="padding:8px;gap:10px;width:300px">${usageRings().map(r => `<div class="row"><span style="width:8px;height:8px;border-radius:50%;background:${r.color}"></span><span class="grow"><div style="font-weight:500">${esc(r.label)}</div><div class="small dim">5h ${left(r.five)}  ·  wk ${left(r.week)}</div></span></div>`).join("")}${S.credits && S.credits.left != null ? `<div class="small ${S.credits.left < 2 ? "" : "dim"}" style="${S.credits.left < 2 ? "color:var(--del)" : ""}">OpenRouter prepaid balance: $${Number(S.credits.left).toFixed(2)} left</div>` : ""}<hr style="border:0;border-top:1px solid var(--line)"><button class="row" data-act="usagehistory">${icon("down")}Usage history</button></div>`;
}
function refreshUsage() {
  api("/api/usage").then(u => { S.usage = u; drawBottom(); }).catch(() => {});
  api("/api/usage/accounts").then(a => { S.usageAccounts = a.accounts || []; drawBottom(); }).catch(() => {});
  api("/api/credits").then(c => { S.credits = c; drawBottom(); }).catch(() => {});
}
const APPCMDS = [["btw", "Ask a side question that stays out of this chat"], ["new", "Start a new session"], ["incognito", "Turn incognito on or off"], ["model", "Choose model"], ["permissions", "Permission level"], ["plan", "Toggle Plan mode"], ["web", "Toggle web search"], ["thinking", "Thinking or effort"], ["terminal", "Command panel"], ["notes", "Notes"], ["settings", "Settings"], ["stop", "Stop the reply"]];
function drawSlash() {
  const v = $("#text").value, el = $("#slash"), m = v.match(/^\/([^\s]*)$/);
  if (!m) { el.hidden = true; return; }
  const app = APPCMDS;
  const items = [...app.map(a => ({ name: a[0], d: a[1], app: true })), ...S.slash.filter(x => (x.provider || "claude") === S.model.provider).map(s => ({ name: s.name, d: s.description }))].filter(x => x.name.toLowerCase().includes(m[1].toLowerCase())).slice(0, 40);
  el.hidden = !items.length;
  el.innerHTML = items.map(x => `<button class="item" data-act="slash" data-name="${esc(x.name)}" data-app="${x.app ? 1 : ""}"><span>/${esc(x.name)}</span><span class="grow ell small faint">${esc(x.d)}</span></button>`).join("");
}
// One line sits between the buttons. When the text wraps the text takes the full width and the buttons drop below it;
// it goes back to one line only when the box is empty again.
function grow() {
  const t = $("#text"), box = $("#box");
  if (!t.value) box.classList.remove("multi");
  t.style.height = "auto";
  if (!box.classList.contains("multi") && (t.scrollHeight > 44 || t.value.includes("\n"))) { box.classList.add("multi"); t.style.height = "auto"; }
  t.style.height = Math.min(220, t.scrollHeight) + "px";
}

// ---------- model picker ----------
const allModels = () => S.models ? ["claude", "codex", "ollama", "openrouter"].flatMap(p => (S.models[p] || []).filter(m => p !== "openrouter" || S.prefs.enabled.includes(keyOf(m)))) : [];
const sizeB = m => { const t = (m.params || (m.id.toLowerCase().match(/(?:^|[^a-z0-9.])(\d+(?:\.\d+)?)b(?![a-z])/) || [])[1] || "").toString(); const n = parseFloat(t); return n ? (/t/i.test(t) ? n * 1000 : n) : null; };
const moe = m => !!(m.activeParams && m.activeParams !== m.params) || /-a\d+(\.\d+)?b/i.test(m.id) || /moe/i.test(m.family || "");
const makes = m => (m.outputs || []).includes("image");
function kinds(m) {
  const has = [m.thinking, m.vision, makes(m), (m.inputs || []).includes("audio"), (m.inputs || []).includes("video"), m.tools || m.provider === "claude" || m.provider === "codex", moe(m), !moe(m) && sizeB(m) != null];
  return KINDS.filter((k, i) => has[i]);
}
const maker = m => m.provider === "claude" ? "Anthropic" : m.provider === "codex" ? "OpenAI" : m.provider === "openrouter" ? m.id.split("/")[0] : (["qwen", "gemma", "llama", "mistral", "phi", "deepseek"].find(k => m.id.toLowerCase().includes(k)) || "other");
const inTab = (m, group, sub) => sub === "All" || (group === "kind" ? kinds(m).includes(sub) : group === "maker" ? maker(m) === sub : sizeClass(m) === sub);
const sizeClass = m => { const b = sizeB(m); return b == null ? "Not listed" : b < 10 ? "Under 10B" : b < 40 ? "10B to 40B" : b < 150 ? "40B to 150B" : "Over 150B"; };
const SORTS = { smart: "Smartest first", name: "Name", params: "Largest first", price: "Cheapest first", context: "Longest context", newest: "Newest first" };
function sorted(list) {
  const key = { name: m => m.name.toLowerCase(), params: m => -(sizeB(m) || 0), price: m => (m.inPrice || 0) + (m.outPrice || 0), context: m => -(m.ctx || m.ctxMax || 0), newest: m => -(m.created || 0) }[S.picker.sort];
  return key ? [...list].sort((a, b) => key(a) < key(b) ? -1 : key(a) > key(b) ? 1 : 0) : list;
}
const tags = m => [[m.vision, "Vision", "#73bfff"], [m.thinking, "Thinking", "#f2c759"], [makes(m), "Makes images", "#f55ca3"], [(m.inputs || []).includes("audio"), "Audio", "#52c79e"]].filter(t => t[0]).map(t => `<span class="tag" style="color:${t[2]};background:${t[2]}22">${t[1]}</span>`).join("");
const facts = m => [m.params ? m.params + (m.activeParams ? " · " + m.activeParams + " active" : "") : "", m.quant, m.ctx || m.ctxFit ? Math.round((m.ctxFit || m.ctx) / 1024) + "K ctx" : "", m.provider === "ollama" && (m.tpsMeasured || m.tpsEst) ? Math.round(m.tpsMeasured || m.tpsEst) + " tok/s" : "", m.provider === "openrouter" && m.inPrice != null ? `$${+m.inPrice.toFixed(3)} / $${+m.outPrice.toFixed(3)}` : ""].filter(Boolean).join("  ·  ");
function pickerHTML() {
  const p = S.picker;
  const rail = [["all", "▦", "All models"], ["fav", "★", "Starred"], ...["claude", "codex", "ollama", "openrouter"].map(k => [k, GLYPH[k], PROV[k]])]
    .map(r => `<button class="${p.tab === r[0] ? "on" : ""}" data-act="ptab" data-v="${r[0]}" title="${r[2]}" style="color:${COLOR[r[0]] || ""}">${r[1]}</button>`).join("");
  if (p.info) {
    const m = p.info, d = S.info[keyOf(m)] || {};
    const rows = [["Maker", maker(m)], ["Runs on", m.provider === "ollama" ? "your server, free" : m.provider === "openrouter" ? "OpenRouter, pay per use" : "your subscription"], ["Parameters", m.params || (sizeB(m) ? sizeB(m) + "B" : "Not published")], ["Quantization", d.quant || m.quant || "Not published"], ["Context", m.ctx || m.ctxMax ? Math.round((m.ctx || m.ctxMax) / 1024) + "K tokens" : ""], ["Reads images", m.vision ? "Yes" : "No"], ["Thinking", m.thinking ? "Yes" : "No"], ["Model ID", m.id]].filter(r => r[1]);
    return `<div class="rail">${rail}</div><div class="pmain"><div class="row" style="padding:8px 12px;border-bottom:1px solid var(--line)"><button class="accent back" data-act="pback">‹ Back</button><span class="grow"></span>${m.provider === "openrouter" ? `<button class="dim" data-act="untick" data-key="${esc(keyOf(m))}">Remove from list</button>` : ""}<button class="btn" data-act="choose" data-key="${esc(keyOf(m))}">Use this model</button></div>
      <div class="plist" style="padding:14px"><h3>${esc(short(m))}</h3><div class="md">${markdown(d.description || d.desc || m.desc || (m.provider === "ollama" ? "A local model running on your server." : "A coding model on your subscription."))}</div>${rows.map(r => `<div class="setting"><span style="width:120px">${r[0]}</span><b class="grow" style="font-weight:400;user-select:text">${esc(r[1])}</b></div>`).join("")}</div></div>`;
  }
  const q = p.q.toLowerCase();
  const base = allModels().filter(m => (p.tab === "all" || (p.tab === "fav" ? S.prefs.favorites.includes(keyOf(m)) : m.provider === p.tab)) && (!q || (m.name + " " + m.id + " " + maker(m)).toLowerCase().includes(q)));
  let subs = [];
  if (p.group === "kind") subs = KINDS.filter(k => base.some(m => kinds(m).includes(k)));
  else if (p.group === "maker") subs = [...new Set(base.map(maker))].sort();
  else if (p.group === "size") subs = ["Under 10B", "10B to 40B", "40B to 150B", "Over 150B", "Not listed"].filter(k => base.some(m => sizeClass(m) === k));
  const sub = subs.includes(p.sub) ? p.sub : "All";
  const shown = base.filter(m => inTab(m, p.group, sub));
  const row = m => `<div class="item ${keyOf(m) === keyOf(S.model) ? "on" : ""}"><span class="bar" style="background:${COLOR[m.provider]}"></span><button class="grow" style="text-align:left" data-act="choose" data-key="${esc(keyOf(m))}"><div>${esc(short(m))}${tags(m)}</div><div class="small faint ell">${esc(facts(m))}</div></button><button class="icon" data-act="pinfo" data-key="${esc(keyOf(m))}">${icon("info")}</button><button class="icon" data-act="fav" data-key="${esc(keyOf(m))}" style="color:${S.prefs.favorites.includes(keyOf(m)) ? "var(--text)" : "var(--faint)"}">${icon("star")}</button></div>`;
  const groups = ["claude", "codex", "ollama", "openrouter"].map(k => [PROV[k], sorted(shown.filter(m => m.provider === k))]).filter(g => g[1].length);
  return `<div class="rail">${rail}</div><div class="pmain"><div class="row" style="padding:7px 10px">${icon("search")}<input id="pq" class="plain grow" placeholder="Search models" value="${esc(p.q)}"><select class="field" id="psort" style="width:130px">${Object.entries(SORTS).map(([k, v]) => `<option value="${k}" ${p.sort === k ? "selected" : ""}>${v}</option>`).join("")}</select><select class="field" id="pgroup" style="width:116px">${[["none", "No subtabs"], ["kind", "Kind"], ["maker", "Maker"], ["size", "Size"]].map(([k, v]) => `<option value="${k}" ${p.group === k ? "selected" : ""}>${v}</option>`).join("")}</select></div>
    ${subs.length ? `<div class="subtabs">${["All", ...subs].map(x => `<button class="sub ${x === sub ? "on" : ""}" data-act="psub" data-v="${esc(x)}">${esc(x)}</button>`).join("")}</div>` : ""}
    <div class="plist">${groups.map(g => `<div class="group">${g[0]}</div>${g[1].map(row).join("")}`).join("") || `<div class="dim" style="padding:12px">No matching models.</div>`}
    ${p.tab === "openrouter" || p.tab === "all" ? `<button class="btn" style="width:100%;margin-top:8px;color:var(--cloud)" data-act="chooser">+ Choose more models</button>` : ""}</div></div>`;
}
const byKey = k => ["claude", "codex", "ollama", "openrouter"].flatMap(p => S.models?.[p] || []).find(m => keyOf(m) === k);
function drawPicker(focus) {
  const pop = $("#pop"); if (S.pop !== "models") return;
  const list = pop.querySelector(".plist"), top = list ? list.scrollTop : 0;
  pop.innerHTML = pickerHTML();
  const after = pop.querySelector(".plist"); if (after) after.scrollTop = top;
  if (focus) { const q = $("#pq"); if (q) { q.focus(); q.setSelectionRange(q.value.length, q.value.length); } }
}
function chooserHTML(query, free) {
  const list = (S.models?.openrouter || []).filter(m => (!query || (m.name + " " + m.id).toLowerCase().includes(query.toLowerCase())) && (!free || (m.inPrice === 0 && m.outPrice === 0)));
  list.sort((a, b) => S.prefs.enabled.includes(keyOf(b)) - S.prefs.enabled.includes(keyOf(a)) || a.name.localeCompare(b.name));
  return list.slice(0, 300).map(m => `<button class="item" data-act="tick" data-key="${esc(keyOf(m))}"><span style="color:var(--cloud)">${S.prefs.enabled.includes(keyOf(m)) ? "☑" : "☐"}</span><span class="grow"><div>${esc(m.name)}${tags(m)}</div><div class="small faint ell">${esc([facts(m), m.id].filter(Boolean).join("  ·  "))}</div></span></button>`).join("") + (list.length > 300 ? `<div class="faint small" style="padding:8px">Search to see the other ${list.length - 300}.</div>` : "");
}
// Only the lists: the shared settings inside prefs go through syncSettings, so an old copy never overwrites a newer choice.
const savePrefs = () => { const { enabled, favorites, folders, prompts, projects } = S.prefs; return send("/api/prefs", { enabled, favorites, folders, prompts, projects }, "PUT").then(p => S.prefs = p).catch(e => toast(e.message)); };

// ---------- popups ----------
function popup(name, anchor, html, cls = "", below = false) {
  S.pop = name; const pop = $("#pop"); pop.className = "menu " + cls; pop.innerHTML = html; pop.hidden = false;
  const r = anchor.getBoundingClientRect(), w = pop.offsetWidth, h = pop.offsetHeight;
  const left = below ? r.left + r.width / 2 - w / 2 : r.left;
  pop.style.left = Math.max(8, Math.min(innerWidth - w - 8, left)) + "px";
  pop.style.top = (below ? Math.min(innerHeight - h - 8, r.bottom + 8) : Math.max(8, r.top - h - 8 >= 8 ? r.top - h - 8 : Math.min(innerHeight - h - 8, r.bottom + 6))) + "px";
}
function closePop() { S.pop = null; $("#pop").hidden = true; }
function modal(html, cls = "") { const m = $("#modal"); m.innerHTML = `<div class="sheet ${cls}">${html}</div>`; m.hidden = false; delete m.dataset.approve; }
function closeModal() { $("#modal").hidden = true; $("#modal").innerHTML = ""; }
function askApproval(ev) {
  modal(`<h2>${esc(ev.title || "Review proposed file")}</h2><div class="accent mono">${esc(ev.path)}</div>${ev.title ? "" : '<div class="dim small">Existing content is backed up first.</div>'}<pre>${esc(ev.content)}</pre><div class="row"><button class="btn" data-act="approve" data-id="${ev.id}" data-ok="">Decline</button><span class="grow"></span><button class="btn pri" data-act="approve" data-id="${ev.id}" data-ok="1">Approve</button></div>`);
  $("#modal").dataset.approve = ev.id;
}
function searchSheet() {
  modal(`<input id="sq" class="field" placeholder="Search titles and everything said in chats"><div id="sresults" class="col"></div>`);
  let hits = {}, seq = 0, timer = 0;
  const projectName = () => "";
  const row = (s, h) => `<button class="item" data-act="found" data-id="${esc(s.id)}"><span class="grow" style="min-width:0;text-align:left"><div class="ell">${esc(s.title)}</div>${h ? `<div class="small dim ell">${esc(h.speaker)}: ${esc(h.snippet)}</div>` : ""}</span><span class="small faint">${esc(projectName(s) || folderName(s.folder))}</span></button>`;
  const show = () => {
    const words = $("#sq").value.toLowerCase().split(/\s+/).filter(Boolean);
    const byTitle = S.list.filter(s => !words.length || words.every(w => (s.title + " " + s.folder + " " + projectName(s)).toLowerCase().includes(w)));
    const titled = new Set(byTitle.map(s => s.id));
    const byText = words.length ? S.list.filter(s => !titled.has(s.id) && hits[s.id]) : [];
    $("#sresults").innerHTML = [...byTitle.map(s => row(s)), ...byText.map(s => row(s, hits[s.id]))].slice(0, 14).join("") || `<div class="faint">No sessions match.</div>`;
  };
  // Words said inside chats live on the server; ask it a moment after typing stops.
  const ask = () => {
    clearTimeout(timer);
    const q = $("#sq").value.trim(); if (!q) { hits = {}; return show(); }
    const mine = ++seq;
    timer = setTimeout(async () => {
      try { const r = await api("/api/search?q=" + encodeURIComponent(q)); if (mine !== seq || !$("#sq")) return; hits = Object.fromEntries(r.hits.map(h => [h.id, h])); show(); } catch {}
    }, 200);
  };
  $("#sq").oninput = () => { show(); ask(); }; show(); $("#sq").focus();
}
async function folderSheet(path) {
  const info = await api("/api/folders"), home = info.home;
  const rel = path && path.startsWith(home) ? path.slice(home.length + 1) : "";
  const entries = (await api("/api/desktop/files?" + qs({ folder: home, path: rel }))).filter(e => e.dir);
  const here = rel ? home + "/" + rel : home;
  modal(`<h2>Choose the working folder</h2><div class="mono dim">${esc(here)}</div><div class="row"><button class="btn" data-act="dir" data-path="${esc(rel ? here.split("/").slice(0, -1).join("/") : home)}">Up</button><button class="btn pri" data-act="usefolder" data-path="${esc(here)}">Use this folder</button></div>
    <div class="col" style="gap:0;overflow:auto">${info.mirrors.length && !rel ? `<div class="group">Copied from your Mac</div>${info.mirrors.map(m => `<button class="item" data-act="usefolder" data-path="${esc(m.root)}">${icon("folder")}<span class="grow">${esc(m.name)}</span><span class="faint small ell">${esc(m.root)}</span></button>`).join("")}<div class="group">On your server</div>` : ""}${entries.map(e => `<button class="item" data-act="dir" data-path="${esc(here + "/" + e.name)}">${icon("folder")}${esc(e.name)}</button>`).join("")}</div>`);
}
const SETTINGS = [
  ["Connection", "App", "shield", "Sign in to the MonoClone server."],
  ["General", "App", "sliders", "The working folder and code blocks."],
  ["Appearance", "App", "gear", "Chat text size, message width and mascot."],
  ["Keybindings", "App", "term", "Keyboard shortcuts in this version. They are fixed for now."],
  ["Chat", "Agents", "ask", "What new chats start with."],
  ["System prompts", "Agents", "list", "Standing instructions shared by paid subscriptions and cloud models, plus a separate local prompt."],
  ["Accounts", "Agents", "info", "Your Claude and Codex sign-ins and how much of each limit is used."],
  ["Local models", "Agents", "star", "Options sent with every local model request."],
  ["Cloud models", "Agents", "down", "Use prepaid credit with OpenRouter."],
  ["Models", "Agents", "folder", "Choose which cloud models are in your list."],
];
const segmented = (act, options, value) => `<div class="seg2">${options.map(([v, label]) => `<button class="${v === value ? "on" : ""}" data-act="${act}" data-v="${esc(v)}" aria-pressed="${v === value}">${esc(label)}</button>`).join("")}</div>`;
function settingsSheet(page = S.token ? "General" : "Connection") {
  if (!SETTINGS.some(p => p[0] === page)) page = "General";
  const select = (id, options, value) => `<select class="field" id="${id}" style="max-width:260px">${options.map(o => `<option value="${esc(o[0])}" ${o[0] === String(value) ? "selected" : ""}>${esc(o[1])}</option>`).join("")}</select>`;
  let body = "";
  if (page === "Connection") body = `<div class="scard"><div class="setting"><span>Status</span><b class="grow" style="font-weight:400">${S.token ? "Signed in" : "Signed out"}</b></div><div class="col"><label class="small dim" for="s-token">Access token</label><input class="field" id="s-token" type="password" placeholder="Paste the access token" autocomplete="off"></div><button class="btn pri" data-act="connect" style="align-self:flex-start">Connect</button><div class="small faint">Opening MonoClone from the desktop icon signs in by itself.</div></div>`;
  if (page === "General") body = `<div class="scard"><div class="setting"><span>Working folder</span><b class="grow mono" style="font-weight:400">${esc(S.folder)}</b><button class="btn" data-act="folder">Change</button></div><div class="setting"><span>Wrap code</span>${select("set-wrap", [["false", "No"], ["true", "Yes"]], S.look.wrap)}</div></div>`;
  if (page === "Appearance") body = `<div class="scard"><h3>Chat text</h3><div class="col"><span class="small dim">Text size</span>${segmented("setsize", [["S", "S"], ["M", "M"], ["L", "L"]], S.textSize)}</div><div class="col"><span class="small dim">Message width</span>${segmented("setwidth", [["narrow", "Narrow"], ["wide", "Wide"]], S.msgWidth)}</div><button class="small dim" style="align-self:flex-start" data-act="resetchat">Reset</button></div>
    <div class="scard"><h3>Mascot</h3><div class="col"><span class="small dim">Colour</span><div class="swatches">${DesktopHome.LOGO_COLORS.map((c, i) => `<button class="sw ${i === S.logo ? "on" : ""}" style="background:${c}" data-act="setlogo" data-v="${i}" aria-label="Colour ${i + 1}" aria-pressed="${i === S.logo}"></button>`).join("")}</div></div><div class="col"><span class="small dim">Mascot</span><div class="mgrid">${DesktopHome.MASCOTS.map(m => `<button class="mcell ${m.id === S.mascot ? "on" : ""}" data-act="setmascot" data-v="${m.id}" aria-pressed="${m.id === S.mascot}">${DesktopHome.spriteSvg(m, DesktopHome.LOGO_COLORS[S.logo])}<span>${m.name}</span></button>`).join("")}</div></div><div class="small faint">The mascot walks beside the usage rings while a reply is running.</div></div>`;
  if (page === "Keybindings") body = `<div class="scard">${[["New session", "Alt+T"], ["Hide or show the sidebar", "Ctrl+B"], ["Search sessions", "Ctrl+P"], ["Settings", "Ctrl+,"], ["Terminal", "Ctrl+J"], ["Send", "Enter"], ["New line", "Shift+Enter"], ["Paste a picture into the box", "Ctrl+V"], ["Close a menu or sheet", "Esc"]].map(([n, k]) => `<div class="setting"><span class="grow" style="width:auto;color:var(--text)">${n}</span><span class="kbd">${k}</span></div>`).join("")}</div>`;
  if (page === "Chat") body = `<div class="scard"><div class="setting"><span>Permission for new chats</span>${select("set-perm", PERMS.map(p => [p[0], p[1]]), chosenPermission())}</div><div class="setting"><span>Effort</span>${select("set-effort", Object.entries(EFFORT).filter(([level]) => level !== "persistent" || levels().includes(level)), S.effort)}</div><div class="setting"><span>Local models think first</span>${select("set-think", [["false", "Off (quick)"], ["true", "On"]], S.think)}</div></div>`;
  if (page === "System prompts") body = `<div class="scard">${[["subscription", "Paid subscriptions and cloud"], ["local", "Local models"]].map(k => `<div class="col"><span class="dim">${k[1]}</span><textarea class="field" rows="5" data-prompt="${k[0]}">${esc(S.prefs.prompts?.[k[0]] || "")}</textarea></div>`).join("")}<button class="btn pri" data-act="saveprompts" style="align-self:flex-start">Save</button></div>`;
  if (page === "Accounts") body = `<div class="scard">${usageRings().map(r => `<div class="row"><span style="width:10px;height:10px;border-radius:50%;background:${r.color}"></span><span class="grow"><div>${esc(r.label)}</div><div class="small dim">5h ${r.five ? Math.round(shown(r.five)) + "%" : "--"}  ·  wk ${r.week ? Math.round(shown(r.week)) + "%" : "--"}</div></span></div>`).join("")}<div class="small faint">Sign in and out of Claude and Codex on the Mac. This page only shows what the server last read.</div><button class="btn" data-act="usagehistory" style="align-self:flex-start">Usage history</button></div>`;
  if (page === "Models") body = `<div class="scard"><div class="row"><input id="cq" class="field grow" placeholder="Search cloud models"><label class="row small"><input type="checkbox" id="cfree"> Free only</label></div><div class="dim small">Ticked cloud models appear in the model list, on every device. Claude, Codex and local models are always listed.</div><div id="chooser" style="overflow:auto;max-height:46vh">${chooserHTML("", false)}</div></div>`;
  if (page === "Local models") body = `<div class="scard">${LocalOptions.html(S.localOptions)}</div>`;
  if (page === "Cloud models") body = `<div class="scard"><div class="setting"><span>Prepaid balance</span><b class="grow" style="font-weight:400">${S.credits && S.credits.left != null ? "$" + Number(S.credits.left).toFixed(2) + " left" : "No OpenRouter key on the server"}</b></div><div class="small faint">The OpenRouter key lives on the server. Pick which cloud models are listed on the Models page.</div><button class="btn" data-act="spage" data-v="Models" style="align-self:flex-start">Choose models</button></div>`;
  const info = SETTINGS.find(p => p[0] === page);
  const nav = ["App", "Agents"].map(g => `<div class="grp">${g}</div>` + SETTINGS.filter(p => p[1] === g).map(p => `<button class="${p[0] === page ? "on" : ""}" data-act="spage" data-v="${p[0]}">${icon(p[2])}${p[0]}</button>`).join("")).join("");
  modal(`<nav class="snav" aria-label="Settings pages">${nav}</nav><div class="sbody"><div class="row"><h2 class="grow">${page}</h2><button class="btn" data-act="closemodal">Done</button></div><div class="ssub">${esc(info[3])}</div>${body}</div>`, "settings");
  if (page === "Models") { const redo = () => $("#chooser").innerHTML = chooserHTML($("#cq").value, $("#cfree").checked); $("#cq").oninput = redo; $("#cfree").onchange = redo; }
}
function usageHistorySheet() {
  modal(`<div class="row"><h2 class="grow">Usage history</h2><button class="btn" data-act="closemodal">Done</button></div>${window.UsageHistoryUI ? UsageHistoryUI.html() : '<div class="faint">Not available.</div>'}`, "full");
}
const applyAppearance = () => { const r = document.documentElement.style; r.setProperty("--chat-size", { S: "12.5px", L: "16px" }[S.textSize] || "14px"); r.setProperty("--chat-width", S.msgWidth === "narrow" ? "620px" : "800px"); };
function applySetting(el) {
  const v = el.value;
  if (el.id === "set-perm") { S.perm = v; LS.set("mcd.perm", v); }
  if (el.id === "set-effort") { S.effort = v; LS.set("mcd.effort", v); }
  if (el.id === "set-think") { S.think = v === "true"; LS.set("mcd.think", S.think); }
  if (el.id === "set-wrap") S.look.wrap = v === "true";
  LS.set("mcd.look", S.look); draw();
}

// ---------- right panel ----------
let panelTimer = null;
function drawPanelSoon() { if (!panelTimer) panelTimer = setTimeout(() => { panelTimer = null; drawPanel(); }, 250); }
const diffHTML = text => text.split("\n").map(l => `<div class="${l.startsWith("+") ? "p" : l.startsWith("-") ? "m" : ""}">${esc(l) || " "}</div>`).join("");
const chatFolder = () => (cur() && cur().folder) || S.folder;
async function drawPanel() {
  const panel = $("#panel"); if (!S.panel) return;
  const head = `<div class="phead">${[["changes", "Changes"], ["files", "Files"], ["agents", "Agents"]].map(t => `<button class="ptab ${S.ptab === t[0] ? "on" : ""}" data-act="tabp" data-v="${t[0]}">${t[1]}</button>`).join("")}<span class="grow"></span><button class="icon" data-act="prefresh" title="Refresh">⟳</button><button class="icon" data-act="panel" title="Hide">✕</button></div>`;
  const want = S.ptab, folder = chatFolder();
  let body = "";
  try {
    if (want === "changes") {
      body = `<div class="seg"><button class="${S.changesFrom === "chat" ? "on" : ""}" data-act="cfrom" data-v="chat">This chat</button><button class="${S.changesFrom === "git" ? "on" : ""}" data-act="cfrom" data-v="git">Git</button></div>`;
      let files = [], note = "";
      if (S.changesFrom === "git") { const g = await api("/api/desktop/git?" + qs({ folder })); files = g.files || []; note = g.error || (files.length ? "" : "Working tree is clean."); }
      else { const r = S.sel ? await api("/api/desktop/changes?" + qs({ session: S.sel })) : { files: null }; files = r.files || []; note = r.files === null ? "Send a message and anything that changes in the folder shows here. The home folder is too big to compare." : files.length ? "" : "Nothing has changed since this chat started here."; }
      body += (note ? `<div class="dim small" style="padding:4px 12px">${esc(note)}</div>` : "") + `<div style="overflow:auto;max-height:40%">${files.map(f => `<button class="frow ${S.diff?.path === f.path ? "on" : ""}" data-act="diff" data-path="${esc(f.path)}"><span class="grow ell">${esc(f.path)}</span><b style="color:${f.kind === "D" ? "var(--del)" : f.kind === "A" || f.kind === "U" ? "var(--add)" : "var(--accent)"}">${f.kind}</b></button>`).join("")}</div>`;
      if (S.diff) body += `<div class="preview">${diffHTML(S.diff.text)}</div>`;
    } else if (want === "files") {
      const rows = [];
      const walk = async (rel, depth) => {
        const entries = await api("/api/desktop/files?" + qs({ folder, path: rel, hidden: S.showHidden ? 1 : 0 }));
        for (const e of entries) {
          const p = rel ? rel + "/" + e.name : e.name, open = S.fileOpen[p];
          rows.push(`<button class="frow ${S.filePreview?.path === p ? "on" : ""}" data-act="${e.dir ? "toggledir" : "file"}" data-path="${esc(p)}" style="padding-left:${8 + depth * 14}px">${e.dir ? (open ? "▾" : "▸") + " " + icon("folder") : "&nbsp;&nbsp;"}<span class="grow ell">${esc(e.name)}</span></button>`);
          if (e.dir && open && rows.length < 1500) await walk(p, depth + 1);
        }
      };
      await walk("", 0);
      body = `<div class="row" style="padding:4px 10px"><span class="grow ell small dim">${esc(folder)}</span><button class="small faint" data-act="hidden">${S.showHidden ? "Hide" : "Show"} hidden</button></div><div style="overflow:auto;flex:1">${rows.join("") || '<div class="faint" style="padding:12px">This folder is empty.</div>'}</div>`;
      if (S.filePreview) body += `<div class="preview">${esc(S.filePreview.text)}</div>`;
    } else {
      if (!S.team.length) body = `<div class="col" style="padding:24px;align-items:center;text-align:center"><b>No team yet</b><span class="faint small">An orchestrator splits your goal, workers do the parts, a checker reviews.</span><button class="btn pri" data-act="maketeam">Create a team</button></div>`;
      else {
        const running = !!S.running[S.sel];
        const card = (m, depth) => {
          const t = S.teamState[m.id] || {}, open = S.teamOpen === m.id, state = t.state || "idle";
          return `<div class="card ${state === "working" ? "working" : ""}" data-depth="${depth}"><button class="row" style="width:100%;text-align:left" data-act="member" data-id="${m.id}"><span class="grow"><div><b>${esc(m.name)}</b></div><div class="small faint ell">${esc(short(m.model))}</div></span>${state === "working" ? '<span class="spin">✳</span>' : ""}<span class="small" style="color:${state === "done" ? "var(--add)" : state === "failed" ? "var(--del)" : state === "working" ? "var(--accent)" : "var(--dim)"}">${state[0].toUpperCase() + state.slice(1)}</span></button>
            ${state === "working" && t.action ? `<div class="small mono dim ell">${esc(t.action)}</div>` : ""}
            ${open ? `<div class="col" style="margin-top:8px"><select class="field" data-member="${m.id}" data-field="model">${allModels().map(x => `<option value="${esc(keyOf(x))}" ${keyOf(x) === keyOf(m.model) ? "selected" : ""}>${esc(PROV[x.provider] + " · " + short(x))}</option>`).join("")}</select><textarea class="field" rows="2" placeholder="What should this one do?" data-member="${m.id}" data-field="job">${esc(m.job)}</textarea>${t.task ? `<div class="small dim">Task: ${esc(t.task)}</div>` : ""}${t.output ? `<pre>${esc(t.output)}</pre>` : ""}${m.role !== "orchestrator" ? `<button class="btn" data-act="dropmember" data-id="${m.id}">Remove</button>` : ""}</div>` : ""}</div>`;
        };
        body = `<div style="flex:1;overflow:auto">${["orchestrator", "worker", "checker"].map((role, d) => S.team.filter(m => m.role === role).map(m => card(m, d)).join("")).join("")}<div class="row" style="padding:10px"><button class="btn" data-act="addmember" data-v="worker">Add worker</button><button class="btn" data-act="addmember" data-v="checker">Add checker</button></div></div>
          <div class="col" style="padding:10px;border-top:1px solid var(--line)"><textarea class="field" id="goal" rows="2" placeholder="Goal for the team">${esc(S.teamGoal)}</textarea><div class="row"><span class="grow small faint">Workers use your ${planning() ? "Plan mode" : esc(PERMS.find(p => p[0] === chosenPermission())[1])} permission.</span>${running ? '<button class="btn" data-act="stopteam">Stop</button>' : '<button class="btn pri" data-act="runteam">Run team</button>'}</div></div>`;
      }
    }
  } catch (e) { body = `<div class="dim" style="padding:14px">${esc(e.message)}</div>`; }
  if (S.ptab !== want || !S.panel) return;
  if (document.activeElement && panel.contains(document.activeElement) && ["TEXTAREA", "SELECT"].includes(document.activeElement.tagName)) return;
  panel.innerHTML = head + `<div id="pbody">${body}</div>`;
}
const saveTeam = () => send("/api/desktop/team", { members: S.team }, "PUT").catch(e => toast(e.message));
async function runTeam() {
  const goal = ($("#goal")?.value || "").trim(); if (!goal) return toast("Type the goal first.");
  if (!S.sel) newChat();
  const id = S.sel, c = chat(id), incognito = !!S.incognito[id];
  await saveTeam();
  S.teamState = {}; S.teamGoal = goal;
  document.activeElement?.blur();   // or the tree would not redraw while the goal box has the cursor
  const body = { sessionId: id, goal, folder: c.folder || S.folder, model: S.model, effort: S.effort, permission: requestPermission(c.model), think: thinkingValue(S.model), incognito, canApprove: true };
  if (incognito) body.session = { ...c, messages: c.messages.slice() };
  c.messages.push({ role: "user", text: "Team goal: " + goal, done: true }, { role: "agent", text: "", activities: [], done: false, created: Date.now() });
  S.running[id] = true; draw(); drawPanel(); toBottom();
  const r = await fetch("/api/desktop/team/run", { method: "POST", headers: { Authorization: "Bearer " + S.token, "Content-Type": "application/json" }, body: JSON.stringify(body) });
  if (!r.ok) { let m = "Could not start the team."; try { m = (await r.json()).error || m; } catch {} reply(c).text = m; reply(c).done = true; S.running[id] = false; return draw(); }
  await follow(id, r);
}

// ---------- terminal and notes ----------
async function runCommand() {
  const input = $("#termin"), command = input.value.trim(); if (!command) return;
  input.value = ""; const out = $("#termout"); out.textContent += "$ " + command + "\n";
  try { out.textContent += (await send("/api/desktop/terminal", { command, folder: chatFolder() })).output + "\n"; }
  catch (e) { out.textContent += e.message + "\n"; }
  out.scrollTop = out.scrollHeight;
}

// ---------- clicks and keys ----------
const ACTIONS = {
  newproject: () => newProject(), openproject: d => openProject(d.id), editproject: d => { closePop(); editProject(d.id); }, saveproject: d => saveProjectEdit(d.id), removeproject: d => { closePop(); return removeProject(d.id); },
  workertoggle: d => { S.openWorker = S.openWorker === d.id ? null : d.id; drawWorkers(); },
  stopworkers: () => send("/api/workers/stop", { sessionId: S.sel }).catch(e => toast(e.message)),
  back: () => navigateChats(-1), forward: () => navigateChats(1),
  new: () => newChat(), open: d => openChat(d.id), close: d => closeTab(d.id), incognito: toggleIncognito,
  sidebar: () => { S.hide = !S.hide; LS.set("mcd.hide", S.hide); draw(); },
  panel: () => { S.panel = !S.panel; LS.set("mcd.panel", S.panel); draw(); drawPanel(); },
  tabp: d => { S.ptab = d.v; LS.set("mcd.ptab", d.v); drawPanel(); }, prefresh: () => drawPanel(),
  cfrom: d => { S.changesFrom = d.v; S.diff = null; drawPanel(); },
  diff: async d => { const r = await api("/api/desktop/" + (S.changesFrom === "git" ? "gitdiff?" + qs({ folder: chatFolder(), path: d.path }) : "diff?" + qs({ session: S.sel, path: d.path }))); S.diff = { path: d.path, text: r.diff }; drawPanel(); },
  toggledir: d => { S.fileOpen[d.path] = !S.fileOpen[d.path]; drawPanel(); },
  file: async d => { const r = await api("/api/desktop/file?" + qs({ folder: chatFolder(), path: d.path })); S.filePreview = { path: d.path, text: r.text ?? r.why }; drawPanel(); },
  hidden: () => { S.showHidden = !S.showHidden; drawPanel(); },
  maketeam: () => { const model = S.model; S.team = [["Orchestrator", "orchestrator", "Split the goal into parts and give each worker one."], ["Worker 1", "worker", "Do the main part of the work."], ["Worker 2", "worker", "Do the remaining part: tests, docs or polish."], ["Checker", "checker", "Review the work and list real problems."]].map(r => ({ id: uid(), name: r[0], role: r[1], job: r[2], model })); saveTeam(); drawPanel(); },
  member: d => { S.teamOpen = S.teamOpen === d.id ? null : d.id; document.activeElement?.blur(); drawPanel(); },
  addmember: d => { const n = S.team.filter(m => m.role === d.v).length + 1; S.team.push({ id: uid(), name: (d.v === "worker" ? "Worker " : "Checker ") + n, role: d.v, job: "", model: S.model }); saveTeam(); drawPanel(); },
  dropmember: d => { S.team = S.team.filter(m => m.id !== d.id); saveTeam(); drawPanel(); },
  runteam: runTeam, stopteam: stop,
  endbtw: () => endBtw(),
  continue: continueReply,
  answer: d => answerAsk(openAsk(cur())?.options?.[+d.i]), answerother: () => answerAsk($("#askother")?.value || ""), skipask: () => answerAsk(null),
  submit, models: (d, el) => { if (S.pop === "models") return closePop(); S.picker.info = null; popup("models", el, pickerHTML(), "picker", true); drawPicker(true); },
  ptab: d => { S.picker.tab = d.v; S.picker.sub = "All"; S.picker.info = null; drawPicker(true); }, psub: d => { S.picker.sub = d.v; drawPicker(); }, pback: () => { S.picker.info = null; drawPicker(); },
  choose: d => { const m = byKey(d.key); if (!m) return; S.model = m; LS.set("mcd.model", m); const c = cur(); if (c) c.model = m; closePop(); draw(); },
  pinfo: async d => { const m = byKey(d.key); S.picker.info = m; drawPicker(); if (m.provider === "ollama" || m.provider === "openrouter") { try { S.info[d.key] = await api("/api/modelinfo?" + qs({ provider: m.provider, id: m.id })); drawPicker(); } catch {} } },
  fav: d => { const f = S.prefs.favorites; const i = f.indexOf(d.key); if (i < 0) f.push(d.key); else f.splice(i, 1); savePrefs(); drawPicker(); },
  untick: d => { S.prefs.enabled = S.prefs.enabled.filter(k => k !== d.key); savePrefs(); S.picker.info = null; drawPicker(); },
  tick: d => { const e = S.prefs.enabled; const i = e.indexOf(d.key); if (i < 0) e.push(d.key); else e.splice(i, 1); savePrefs(); const box = $("#chooser"), top = box.scrollTop; box.innerHTML = chooserHTML($("#cq").value, $("#cfree").checked); box.scrollTop = top; },
  chooser: () => { closePop(); settingsSheet("Models"); },
  plan: () => {
    if (!S.models?.planMode) return toast("Plan mode requires the updated server.");
    if (S.running[S.sel]) return toast("Wait for this reply before changing Plan mode.");
    S.planMode = !S.planMode; LS.set("mcd.planMode", S.planMode); drawComposer();
  },
  web: () => {
    if (!canSearch()) return toast("Web search is available for local and cloud models on the updated server.");
    S.webSearch = !(S.webSearch ?? (S.model.provider === "ollama"));
    LS.set("mcd.webSearch", S.webSearch); closePop(); drawComposer();
  },
  perms: (d, el) => popup("perms", $("#dotsbtn") || el,
    (effectiveRestriction() ? `<div class="small dim" role="status">${esc(effectiveRestriction())}</div>` : "")
    + (canSearch() ? `<button class="item" data-act="web" aria-pressed="${S.webSearch ?? (S.model.provider === "ollama")}">Web search ${(S.webSearch ?? (S.model.provider === "ollama")) ? "on" : "off"}</button>` : "")
    + PERMS.map(p => `<button class="item ${chosenPermission() === p[0] ? "on" : ""}" data-act="perm" data-v="${p[0]}"><span class="grow"><div>${p[1]}</div><div class="small faint">${p[2]}</div></span></button>`).join("")),
  perm: d => { if (isLead(cur())) cur().leadPerm = d.v; else { S.perm = d.v; LS.set("mcd.perm", d.v); } closePop(); drawComposer(); },
  effort: (d, el) => popup("effort", $("#dotsbtn") || el, levels().map(l => `<button class="item ${S.effort === l ? "on" : ""}" data-act="seteffort" data-v="${esc(l)}">${esc(EFFORT[l] || l)}</button>`).join("")),
  seteffort: d => { S.effort = d.v; LS.set("mcd.effort", d.v); closePop(); drawComposer(); },
  think: (d, el) => {
    const values = thinkingValues(S.model);
    if (values.length < 2) return;
    popup("think", $("#dotsbtn") || el, values.map((value, index) => `<button class="item ${thinkingValue(S.model) === value ? "on" : ""}" data-act="setthink" data-i="${index}">${esc(thinkingLabel(value))}</button>`).join(""));
  },
  setthink: d => {
    const value = thinkingValues(S.model)[Number(d.i)];
    if (value === undefined) return;
    S.thinkingByModel[S.model.id] = value;
    LS.set("mcd.thinkingByModel", S.thinkingByModel);
    closePop(); drawComposer();
  },
  options: (d, el) => { if (S.pop === "options") return closePop(); popup("options", el, optionsHTML(), "optmenu"); },
  addfile: () => { closePop(); draftPictures.pick(); },
  togglethink: () => {
    const m = S.model, values = thinkingValues(m);
    if (values.length === 1) return;
    if (values.includes(true) && values.includes(false) && values.length === 2) { S.thinkingByModel[m.id] = thinkingValue(m) === false; LS.set("mcd.thinkingByModel", S.thinkingByModel); return drawComposer(); }
    ACTIONS.think({}, $("#dotsbtn"));
  },
  localsettings: () => { closePop(); settingsSheet("Local models"); },
  persistent: () => togglePersistent(),
  usage: (d, el) => { if (S.pop === "usage") return closePop(); popup("usage", el, usageDetails(), "ring-pop"); },
  usagehistory: () => { closePop(); usageHistorySheet(); },
  setsize: d => { S.textSize = d.v; LS.set("mcd.textSize", d.v); applyAppearance(); settingsSheet("Appearance"); },
  setwidth: d => { S.msgWidth = d.v; LS.set("mcd.msgWidth", d.v); applyAppearance(); settingsSheet("Appearance"); },
  resetchat: () => { S.textSize = "M"; S.msgWidth = "wide"; LS.set("mcd.textSize", "M"); LS.set("mcd.msgWidth", "wide"); applyAppearance(); settingsSheet("Appearance"); },
  setlogo: d => { S.logo = +d.v; LS.set("mcd.logo", S.logo); settingsSheet("Appearance"); },
  setmascot: d => { S.mascot = +d.v; LS.set("mcd.mascot", S.mascot); settingsSheet("Appearance"); },
  connect: () => { const t = ($("#s-token")?.value || "").trim(); if (!t) return toast("Paste the access token first."); S.token = t; LS.set("mcd.token", t); location.reload(); },
  rmpic: d => draftPictures.remove(d.name),
  unqueue: async d => {
    const id = S.sel, words = (S.queue[id] || [])[+d.i]; if (words == null) return;
    if (S.handed[id]?.has(words)) return toast("Already sent to the agent");
    let r = null; try { r = await send("/api/steer/cancel", { sessionId: id, text: words }); } catch {}
    const q = S.queue[id] || [], at = q.indexOf(words);
    if (!r || r.ok === false) { (S.handed[id] ||= new Set()).add(words); drawComposer(); return toast("Already sent to the agent"); }
    if (at >= 0) q.splice(at, 1);
    if (id === S.sel) drawComposer();
  },
  reconnect: () => { const id = S.sel; if (id && !S.running[id]) { toast("Reconnecting…"); return attach(id); } },
  folder: () => folderSheet((cur() && cur().folder) || S.folder), dir: d => folderSheet(d.path),
  usefolder: d => { S.folder = d.path; LS.set("mcd.folder", d.path); const c = cur(); if (c && !c.messages.length) c.folder = d.path; closeModal(); draw(); drawPanel(); loadSlash(); },
  terminal: () => { const t = $("#terminal"); t.hidden = !t.hidden; if (!t.hidden) $("#termin").focus(); },
  notes: () => { modal(`<div class="row"><h2 class="grow">Workspace notes</h2><button class="btn" data-act="closemodal">Done</button></div><textarea class="field" id="notes" rows="16">${esc(LS.get("mcd.notes", ""))}</textarea>`); $("#notes").oninput = e => LS.set("mcd.notes", e.target.value); },
  search: searchSheet, found: d => { closeModal(); openChat(d.id); }, settings: () => settingsSheet(), spage: d => settingsSheet(d.v), closemodal: closeModal,
  saveprompts: () => { S.prefs.prompts = S.prefs.prompts || {}; document.querySelectorAll("[data-prompt]").forEach(t => S.prefs.prompts[t.dataset.prompt] = t.value); S.prefs.prompts.cloud = S.prefs.prompts.subscription; savePrefs(); toast("Saved."); },
  unarchive: async d => { await saveChat(d.id, c => c.archived = false); },
  approve: async (d, button) => {
    button.disabled = true;
    try {
      await send("/api/desktop/approve", { id: d.id, ok: !!d.ok });
      if ($("#modal").dataset.approve === d.id) closeModal();
    } catch (error) {
      if (error.status === 409 && $("#modal").dataset.approve === d.id) closeModal();
      toast(error.status === 409 ? error.message : "Approval could not be sent. Try again.");
    }
    finally { button.disabled = false; }
  },
  copy: d => { navigator.clipboard.writeText(cur().messages[+d.i].text); toast("Copied."); },
  copycode: (d, el) => { navigator.clipboard.writeText(el.closest(".code").querySelector("code").textContent); toast("Copied."); },
  download: d => { const a = document.createElement("a"); a.href = pictures[d.name]; a.download = "picture." + d.name.split(".").pop(); a.click(); },
  expand: (d, el) => el.classList.toggle("open"),
  slash: d => {
    const box = $("#text");
    if (!d.app || d.name === "btw") { box.value = "/" + d.name + " "; box.focus(); return drawSlash(); }
    box.value = ""; drawSlash();
    const run = { new: () => newChat(), incognito: toggleIncognito, model: () => ACTIONS.models({}, $("#modelpill")), permissions: () => ACTIONS.perms({}, $("#dotsbtn")), plan: ACTIONS.plan, web: ACTIONS.web, thinking: () => { if (levels().length) ACTIONS.effort({}, $("#dotsbtn")); else if (thinkingValues(S.model).length > 1) ACTIONS.think({}, $("#dotsbtn")); else toast("This model has no adjustable thinking setting."); }, terminal: ACTIONS.terminal, notes: ACTIONS.notes, settings: () => settingsSheet(), stop }[d.name];
    if (run) setTimeout(run, 0);
  },
};
document.addEventListener("change", event => {
  if (event.target.id === "recents-filter") { S.recentsFilter = event.target.value; drawSide(); $("#recents-filter").focus(); }
});
document.addEventListener("click", e => {
  const el = e.target.closest("[data-act]");
  if (S.pop && !e.target.closest("#pop") && !(el && ["models", "options", "usage"].includes(el.dataset.act))) closePop();
  if (e.target.id === "modal" && !$("#modal").dataset.approve) closeModal();
  if (!el) return;
  e.stopPropagation();
  const run = ACTIONS[el.dataset.act];
  if (run) Promise.resolve(run(el.dataset, el)).catch(err => toast(err.message));
}, true);
document.addEventListener("contextmenu", e => {
  const prow = e.target.closest('[data-menu="project"]');
  if (prow) { e.preventDefault(); popup("project", prow, `<button class="item" data-act="editproject" data-id="${esc(prow.dataset.id)}">Rename or edit notes</button><button class="item accent" data-act="removeproject" data-id="${esc(prow.dataset.id)}">Remove project</button>`); return; }
  const row = e.target.closest('[data-menu="chat"]'); if (!row) return;
  e.preventDefault();
  const id = row.dataset.id;
  const archived = !!S.list.find(s => s.id === id)?.archived;
  popup("chat", row, `<button class="item" id="m-open">${icon("down")}Open</button><button class="item" id="m-rename">${icon("pencil")}Rename…</button><button class="item" id="m-archive">${icon("archive")}${archived ? "Restore session" : "Archive session"}</button><button class="item accent" id="m-delete">${icon("trash")}Delete</button>`);
  $("#m-open").onclick = () => { closePop(); openChat(id); };
  $("#m-rename").onclick = () => { closePop(); const t = prompt("Name", S.list.find(s => s.id === id)?.title); if (t) saveChat(id, c => c.title = t).catch(err => toast(err.message)); };
  $("#m-archive").onclick = () => { closePop(); if (!archived) closeTab(id); saveChat(id, c => c.archived = !archived).catch(err => toast(err.message)); };
  $("#m-delete").onclick = () => { closePop(); removeChat(id).catch(err => toast(err.message)); };
});
document.addEventListener("input", e => {
  if (e.target.id === "text") { grow(); drawSlash(); drawComposer(); }
  if (e.target.id === "pq") { S.picker.q = e.target.value; drawPicker(true); }
  if (e.target.id === "goal") S.teamGoal = e.target.value;
});
document.addEventListener("change", e => {
  const t = e.target;
  if (LocalOptions.update(S.localOptions, t)) LS.set("mcd.localOptions", S.localOptions);
  if (t.id === "psort") { S.picker.sort = t.value; LS.set("mcd.sort", t.value); drawPicker(); }
  if (t.id === "pgroup") { S.picker.group = t.value; S.picker.sub = "All"; LS.set("mcd.group", t.value); drawPicker(); }
  if (t.id.startsWith("set-")) applySetting(t);
  if (t.dataset.member) { const m = S.team.find(x => x.id === t.dataset.member); if (!m) return; if (t.dataset.field === "model") m.model = byKey(t.value) || m.model; else m.job = t.value; saveTeam(); t.blur(); drawPanel(); }
});
document.addEventListener("keydown", e => {
  if (e.key === "Escape") { closePop(); if (!$("#modal").dataset.approve) closeModal(); }
  if (e.target.id === "text" && e.key === "Enter" && !e.shiftKey) { e.preventDefault(); const first = $("#slash button"); if (!$("#slash").hidden && first) first.click(); else if ($("#text").value.trim() || draftPictures.items.length) submit(); }
  if (e.target.id === "termin" && e.key === "Enter") runCommand();
  if (e.target.id === "askother" && e.key === "Enter") { e.preventDefault(); answerAsk(e.target.value); }
  const mod = e.altKey || e.ctrlKey;
  if (e.altKey && e.key === "t") { e.preventDefault(); newChat(); }
  if (mod && e.key === "b") { e.preventDefault(); ACTIONS.sidebar(); }
  if (mod && e.key === "p") { e.preventDefault(); searchSheet(); }
  if (mod && e.key === ",") { e.preventDefault(); settingsSheet(); }
  if (mod && e.key === "j") { e.preventDefault(); ACTIONS.terminal(); }
});
$("#edge").addEventListener("pointerdown", e => {
  e.preventDefault();
  const move = ev => { if (ev.clientX < 150) S.hide = true; else { S.hide = false; S.width = Math.max(230, Math.min(420, ev.clientX)); } LS.set("mcd.hide", S.hide); LS.set("mcd.width", S.width); document.documentElement.style.setProperty("--sidew", S.width + "px"); $("#side").hidden = S.hide; };
  const up = () => { removeEventListener("pointermove", move); removeEventListener("pointerup", up); drawTabs(); };
  addEventListener("pointermove", move); addEventListener("pointerup", up);
});

// ---------- start ----------
// Signed out: the app stays usable. Sending keeps the words in the box and points at Settings > Connection.
function signedOut() {
  S.token = ""; LS.set("mcd.token", "");
  toast("Sign in under Settings to send");
}
const loadSlash = () => api("/api/slash?" + qs({ folder: S.folder })).then(s => S.slash = Array.isArray(s) ? s : []).catch(() => {});
async function loadModels() {
  S.models = await api("/api/models");
  if (!S.model || !byKey(keyOf(S.model))) S.model = (S.models.claude || []).find(m => m.id.includes("sonnet")) || S.models.claude[0];
  else S.model = byKey(keyOf(S.model));
}
async function boot() {
  const ticket = new URLSearchParams(location.hash.slice(1)).get("ticket");
  if (ticket) {
    history.replaceState(null, "", location.pathname);
    try { const r = await fetch("/api/desktop/login", { method: "POST", body: JSON.stringify({ ticket }) }); if (r.ok) { S.token = (await r.json()).token; LS.set("mcd.token", S.token); } } catch {}
  }
  if (window.UsageHistoryUI) UsageHistoryUI.init(api);
  applyAppearance();
  if (!S.token) {
    S.model ||= { provider: "claude", id: "", name: "Claude" };
    draw(); drawPanel(); $("#text").focus(); toast("Sign in under Settings to send"); return;
  }
  try {
    S.prefs = await api("/api/prefs");
    const info = await api("/api/desktop/info");
    if (!S.folder) S.folder = S.prefs.folders?.[0] || info.home;
    await Promise.all([loadModels(), refreshList()]);
    S.team = await api("/api/desktop/team");
  } catch (e) { return toast(e.message); }
  draw(); drawPanel(); loadSlash(); $("#text").focus();
  refreshUsage();
  setInterval(poll, 6000);
  setInterval(() => { if (S.running[S.sel]) drawReply(); }, 1000);
  setInterval(refreshUsage, 120000);
  setInterval(() => { if (S.panel && S.ptab === "changes" && S.running[S.sel]) drawPanel(); }, 5000);
}
boot();
