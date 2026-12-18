"use strict";
// Home-screen pieces shared with desktop.js: usage rings, the dollars-over-cents balance and the walking pixel mascot.
// Ported from Mascot.swift and UsageCluster (Usage.swift) so the web desktop looks like the Mac app.
window.DesktopHome = (() => {
  const MASCOTS = [
    ["Dino", ["......####", "......#.##", "......####", "#....#####", "##########", ".########."], [".##....##.", ".#.....#.."], ["..##.##...", "..#...#..."]],
    ["Invader", ["..#....#..", "...#..#...", "..######..", ".##.##.##.", "##########", "#.######.#"], ["#.#....#.#", "...##.##.."], ["..#....#..", ".#.#..#.#."]],
    ["Cat", ["#.#....#.#", "#######.#.", "#.###.#.#.", "#######.#.", "..#######.", "..#######."], ["..##...##.", "..#....#.."], ["...##.##..", "...#...#.."]],
    ["Ghost", ["...####...", "..######..", ".##.##.##.", ".########.", ".########.", ".########."], [".#.##.##.#", ".#..#..#.."], ["..##.##.#.", "..#..#..#."]],
    ["Robot", ["....##....", "..######..", "..##.#.#..", "..######..", ".########.", ".#.####.#."], ["...#..#...", "..##..##.."], ["...#..#...", "...##.##.."]],
    ["Bunny", ["..#...#...", "..#...#...", "..#####...", "..#.#.#...", "#########.", ".########."], ["..##..##..", "..#....#.."], ["...##.##..", "...#...#.."]],
    ["Bird", ["....###...", "...#.###..", "...#####>.", "#.#####...", "########..", ".######..."], ["..#..#....", "..##.##..."], ["...#.#....", "...##.#..."]],
    ["Alien", [".########.", "##########", "##.####.##", "##########", "..#.##.#..", ".#..##..#."], ["#........#", ".#......#."], [".#......#.", "#........#"]],
    ["Skull", [".########.", "##########", "##..##..##", "##########", "..#.##.#..", "..######.."], ["..#.##.#..", "...#..#..."], ["..#.##.#..", "..#....#.."]],
    ["Crab", ["#........#", ".#..##..#.", "..######..", ".##.##.##.", "##########", "#.######.#"], ["#.#....#.#", ".#......#."], ["..#....#..", "#........#"]],
  ].map(([name, body, a, b], id) => ({ id, name, body, legsA: a, legsB: b }));
  const LOGO_COLORS = ["#e87345", "#ed5959", "#ed9e33", "#e6cc4d", "#59cc80", "#40bfbf", "#5999f2", "#8073f2", "#cc73e6", "#d9d9d9"];
  const CLAUDE = "#e87345", FATHER = "#f55ca3", CODEX = "#40adff";
  const rowsOf = (m, frame) => m.body.concat(frame === 0 ? m.legsA : m.legsB);
  const clampIndex = (i, n) => Math.min(Math.max(Number.isFinite(+i) ? +i : 0, 0), n - 1);

  // Where the mascot stands `seconds` after it started, in a strip `width` px wide (MascotStep in Mascot.swift).
  function step(seconds, width) {
    const sprite = 20, distance = Math.max(0, width - sprite), duration = distance / 60, leg = duration + 0.35;
    const phase = Math.max(0, seconds) % (2 * leg), right = phase < leg, time = right ? phase : phase - leg;
    const offset = Math.min(distance, time * 60);
    return { x: right ? offset : distance - offset, right, frame: time < duration ? Math.floor(time * 7) % 2 : 0 };
  }

  // Small inline SVG of one sprite, used by the Settings picker.
  function spriteSvg(m, color, height = 24) {
    const rows = rowsOf(m, 0), cols = Math.max(...rows.map(r => r.length)), cell = height / rows.length;
    const rects = rows.flatMap((r, y) => [...r].map((ch, x) => ch === "." ? "" : `<rect x="${x * cell}" y="${y * cell}" width="${cell + .2}" height="${cell + .2}"/>`)).join("");
    return `<svg width="${cols * cell}" height="${height}" viewBox="0 0 ${cols * cell} ${height}" fill="${color}" aria-hidden="true">${rects}</svg>`;
  }

  // Walks the sprite along the bottom edge of one canvas, only horizontally, with a pause at each end.
  function walker(canvas, getState) {
    let raf = 0, start = 0;
    const g = canvas.getContext("2d");
    function draw(now) {
      const st = getState();
      if (!st.running || !canvas.isConnected) { raf = 0; g.setTransform(1, 0, 0, 1, 0, 0); g.clearRect(0, 0, canvas.width, canvas.height); return; }
      const dpr = Math.min(2, devicePixelRatio || 1), w = canvas.clientWidth, h = 16;
      if (canvas.width !== Math.round(w * dpr) || canvas.height !== h * dpr) { canvas.width = Math.round(w * dpr); canvas.height = h * dpr; }
      g.setTransform(dpr, 0, 0, dpr, 0, 0); g.clearRect(0, 0, w, h);
      if (w >= 20) {
        const m = MASCOTS[clampIndex(st.mascot, MASCOTS.length)], s = step((now - start) / 1000, w), rows = rowsOf(m, s.frame), cell = h / rows.length;
        const faceRight = s.right === (m.id !== 2);   // the Cat sprite is drawn facing left
        g.fillStyle = LOGO_COLORS[clampIndex(st.color, LOGO_COLORS.length)];
        rows.forEach((row, y) => [...row].forEach((ch, x) => {
          if (ch === ".") return;
          const px = faceRight ? x : 9 - x;
          g.fillRect(Math.round((s.x + px * cell) * dpr) / dpr, y * cell, cell + .2, cell + .2);
        }));
      }
      raf = requestAnimationFrame(draw);
    }
    return { sync() { if (getState().running) { if (!raf) { start = performance.now(); raf = requestAnimationFrame(draw); } } else if (raf) { cancelAnimationFrame(raf); raf = 0; draw(0); } } };
  }

  // Two arcs, as on the Mac: outer is the 5-hour window, inner the weekly one. The number is the 5-hour percent.
  function ring(color, five, week, label) {
    const R1 = 17, R2 = 11, c1 = 2 * Math.PI * R1, c2 = 2 * Math.PI * R2;
    const f = Math.max(0, Math.min(1, (five ?? 0) / 100)), w = Math.max(0, Math.min(1, (week ?? 0) / 100));
    const arc = (r, c, v, op, sw) => `<circle cx="22" cy="22" r="${r}" fill="none" stroke="${color}" stroke-opacity="${op}" stroke-width="${sw}" stroke-linecap="round" stroke-dasharray="${(c * v).toFixed(1)} ${c.toFixed(1)}" transform="rotate(-90 22 22)"${v === 0 ? ' visibility="hidden"' : ""}/>`;
    const track = (r, op, sw) => `<circle cx="22" cy="22" r="${r}" fill="none" stroke="${color}" stroke-opacity="${op}" stroke-width="${sw}"/>`;
    return `<span class="ring" title="${label}"><svg viewBox="0 0 44 44" width="40" height="40">${track(R1, .2, 4)}${arc(R1, c1, five > 0 ? Math.max(.03, f) : 0, 1, 4)}${track(R2, .14, 3)}${arc(R2, c2, w, .75, 3)}</svg><b>${five == null ? "-" : Math.round(five)}</b></span>`;
  }

  // "$24" over ".78"
  function balance(left) {
    const [d, c] = ("$" + Number(left).toFixed(2)).split(".");
    return `<span class="bal${left < 2 ? " low" : ""}" title="OpenRouter prepaid balance"><b>${d}</b><i>.${c}</i></span>`;
  }

  return { MASCOTS, LOGO_COLORS, CLAUDE, FATHER, CODEX, step, spriteSvg, walker, ring, balance, clampIndex };
})();
