// Usage History for Settings, shared by the phone page (app.js) and the desktop page (desktop.js).
// The page gives it one function that fetches JSON with its own token; this file never touches credentials.
(() => {
  const state = { open: false, range: "365", from: "", to: "", data: null, error: "", loading: false, seq: 0, load: null };
  const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const num = n => (n || 0).toLocaleString();
  const short = n => n >= 1e9 ? (n / 1e9).toFixed(1) + "B" : n >= 1e6 ? (n / 1e6).toFixed(1) + "M" : n >= 1e4 ? (n / 1e3).toFixed(0) + "k" : num(n);
  const RANGES = [["7", "Last 7 days"], ["30", "Last 30 days"], ["90", "Last 90 days"], ["365", "All time (up to 1 year)"], ["custom", "Custom dates"]];

  function query() {
    if (state.range === "custom") {
      const p = new URLSearchParams();
      if (/^\d{4}-\d{2}-\d{2}$/.test(state.from)) p.set("from", state.from);
      if (/^\d{4}-\d{2}-\d{2}$/.test(state.to)) p.set("to", state.to);
      return p.toString();
    }
    return "days=" + encodeURIComponent(state.range);
  }

  const cells = t => `<td>${short(t.input)}</td><td>${short(t.output)}</td><td>${short(t.cached)}</td>`;
  const table = (rows, first) => rows.length
    ? `<table class="uh-table"><thead><tr><th>${esc(first)}</th><th>Input</th><th>Output</th><th>Cache</th></tr></thead><tbody>${rows.map(r => `<tr><td class="uh-name" title="${esc(r.label)}">${esc(r.label)}</td>${cells(r)}</tr>`).join("")}</tbody></table>`
    : `<div class="uh-dim">No usage in this range.</div>`;

  // Bars: one per day. Heatmap and strip match the Mac sheet: streak, averages, one square per day.
  function bars(days) {
    const max = Math.max(1, ...days.map(d => d.total));
    return `<div class="uh-head">Daily tokens <span class="uh-dim">peak ${short(max)}</span></div><div class="uh-bars${days.length > 90 ? " uh-bars-dense" : ""}" role="img" aria-label="Tokens per day">${days.map(d => `<i title="${esc(d.date)}: ${num(d.total)} tokens" style="height:${Math.max(d.total ? 4 : 1, Math.round(d.total / max * 100))}%"></i>`).join("")}</div>`;
  }

  function heat(days) {
    if (!days.length) return "";
    const total = days.reduce((a, d) => a + d.total, 0), span = days.length, peak = Math.max(0, ...days.map(d => d.total));
    let longest = 0, run = 0;
    for (const d of days) { run = d.total > 0 ? run + 1 : 0; longest = Math.max(longest, run); }
    const lvl = n => n > 0 && peak > 0 ? Math.min(4, Math.max(1, Math.ceil(n / peak * 4))) : 0;
    const lead = new Date(days[0].date + "T12:00:00").getDay();
    const cells = Array(lead).fill('<i class="uh-h uh-h-gap"></i>').concat(days.map(d => `<i class="uh-h uh-h${lvl(d.total)}" title="${num(d.total)} tokens on ${esc(d.date)}"></i>`));
    const strip = [["Longest streak", longest + " day" + (longest === 1 ? "" : "s")], ["Avg / day", num(Math.floor(total / span))], ["Avg / week", num(Math.round(total / span * 7))], ["Total", short(total)]];
    return `<div class="uh-strip">${strip.map(x => `<div><span>${x[0]}</span><b>${x[1]}</b></div>`).join("")}</div>
      <div class="uh-grid">${cells.join("")}</div>
      <div class="uh-legend">Less ${[0, 1, 2, 3, 4].map(n => `<i class="uh-h uh-h${n}"></i>`).join("")} More</div>`;
  }

  function body() {
    if (state.error) return `<div class="uh-dim" role="status">${esc(state.error)}</div><button type="button" data-usage-retry>Retry</button>`;
    const d = state.data;
    if (!d) return `<div class="uh-dim">${state.loading ? "Loading…" : "Open to load."}</div>`;
    const t = d.totals;
    return `<div class="uh-dim">${esc(d.range.from)} to ${esc(d.range.to)} · ${num(t.replies)} replies · input includes cached reads</div>
      <div class="uh-totals"><div><b>${short(t.input)}</b><span>Input</span></div><div><b>${short(t.output)}</b><span>Output</span></div><div><b>${short(t.cached)}</b><span>Cache</span></div></div>
      ${heat(d.daily)}
      ${bars(d.daily)}
      <div class="uh-head">By provider</div>${table(d.providers, "Provider")}
      <div class="uh-head">By model</div>${table(d.models.slice(0, 25), "Model")}${d.models.length > 25 ? `<div class="uh-dim">${d.models.length - 25} smaller models not shown.</div>` : ""}
      <div class="uh-head">Source coverage</div>${d.coverage.map(c => `<div class="uh-src"><b>${esc(c.source)}</b> · ${esc(c.status)}<div class="uh-dim">${esc(c.detail)}</div></div>`).join("")}
      ${(d.notes || []).map(n => `<div class="uh-dim">${esc(n)}</div>`).join("")}`;
  }

  function controls() {
    return `<div class="uh-controls"><select data-usage-range aria-label="Date range">${RANGES.map(r => `<option value="${r[0]}" ${r[0] === state.range ? "selected" : ""}>${r[1]}</option>`).join("")}</select>${state.range === "custom" ? `<input type="date" data-usage-from value="${esc(state.from)}" aria-label="From"><input type="date" data-usage-to value="${esc(state.to)}" aria-label="To">` : ""}</div>`;
  }

  // A full <details> element, so it can sit in any Settings page's markup.
  function html() {
    return `<details class="usage-history" data-usage-history ${state.open ? "open" : ""}><summary>Usage History</summary>${controls()}<div data-usage-body>${body()}</div></details>`;
  }

  function paint() {
    document.querySelectorAll("[data-usage-body]").forEach(el => { el.innerHTML = body(); });
  }

  function paintControls() {
    document.querySelectorAll(".usage-history .uh-controls").forEach(el => { el.outerHTML = controls(); });
  }

  async function load() {
    if (!state.load) return;
    const seq = ++state.seq;
    state.loading = true; state.error = ""; state.data = null; paint();
    try {
      const data = await state.load("/api/usage/history?" + query());
      if (seq !== state.seq) return;
      state.data = data;
    } catch (e) {
      if (seq !== state.seq) return;
      state.data = null; state.error = e && e.message ? e.message : "Usage History is unavailable.";
    }
    state.loading = false; paint();
  }

  function init(fetchReport) {
    if (state.load) return;
    state.load = fetchReport;
    const style = document.createElement("style");
    style.textContent = `.usage-history{margin:10px 14px}.usage-history summary{cursor:pointer;font-weight:600}.uh-controls{display:flex;gap:6px;flex-wrap:wrap;margin:8px 0}.uh-controls select,.uh-controls input{font:inherit;min-width:0}.uh-dim{font-size:12px;opacity:.65;margin:4px 0}.uh-totals{display:flex;gap:8px;margin:8px 0}.uh-totals div{flex:1;min-width:0}.uh-totals b{display:block;font-size:18px}.uh-totals span{font-size:11px;opacity:.65}.uh-bars{display:flex;align-items:flex-end;gap:1px;height:120px;margin:6px 0}.uh-bars.uh-bars-dense{gap:0}.uh-bars i{flex:1;min-width:0;background:currentColor;opacity:.8;color:#d67d54;border-radius:1px}.uh-head{font-size:12px;font-weight:600;margin:10px 0 2px}.uh-table{width:100%;border-collapse:collapse;font-size:12px;table-layout:fixed}.uh-table th{text-align:right;font-weight:500;opacity:.65}.uh-table th:first-child,.uh-table td:first-child{text-align:left;width:46%}.uh-table td{text-align:right;padding:2px 0}.uh-name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.uh-strip{display:flex;gap:6px;margin:10px 0 6px}.uh-strip div{flex:1;min-width:0}.uh-strip span{display:block;font-size:10px;opacity:.65}.uh-strip b{font-size:13px;font-weight:500}.uh-grid{display:grid;grid-template-rows:repeat(7,1fr);grid-auto-flow:column;grid-auto-columns:minmax(5px,11px);justify-content:start;gap:2px;margin:6px 0}.uh-h{display:block;aspect-ratio:1;border-radius:2px;background:rgba(255,255,255,.06)}.uh-h1{background:#12243f}.uh-h2{background:#1c3d78}.uh-h3{background:#295cb8}.uh-h4{background:#3b82ff}.uh-h-gap{background:none}.uh-legend{display:flex;align-items:center;gap:3px;font-size:10px;opacity:.8}.uh-legend .uh-h{width:11px}.uh-src{font-size:12px;margin:4px 0}`;
    document.head.appendChild(style);
    // Capture phase: "toggle" does not bubble, and the Settings DOM is rebuilt whenever the page redraws.
    document.addEventListener("toggle", e => {
      if (!e.target.matches || !e.target.matches("[data-usage-history]") || !e.target.isConnected) return;
      state.open = e.target.open;
      if (state.open && !state.data && !state.loading) load();
    }, true);
    document.addEventListener("click", e => {
      if (e.target.matches?.("[data-usage-retry]")) load();
    });
    document.addEventListener("change", e => {
      const t = e.target;
      if (!t.matches) return;
      if (t.matches("[data-usage-range]")) {
        state.range = t.value;
        if (state.range === "custom") {
          state.from ||= state.data?.range.from || "";
          state.to ||= state.data?.range.to || "";
        }
        paintControls();
        load();
      }
      else if (t.matches("[data-usage-from]")) { state.from = t.value; load(); }
      else if (t.matches("[data-usage-to]")) { state.to = t.value; load(); }
    });
  }

  // The same report as a plain page (no disclosure), for the phone's Settings sub page and Usage sheet.
  function page() {
    state.open = true;
    if (state.load && !state.data && !state.loading) setTimeout(load, 0);
    return `<div class="usage-page">${controls()}<div data-usage-body>${body()}</div></div>`;
  }

  window.UsageHistoryUI = { init, html, page };
})();
