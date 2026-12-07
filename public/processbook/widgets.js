// Interactive design system explorers for section D.
// Put <div data-widget="colors"></div>, "decisions" or "components" in a Markdown file to show one.
// Values come from Theme.swift, the asset catalog and Shared/UI (checked against the code, Dec 2026).

(() => {
  const lum = (hex) => {
    const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
      .map((v) => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
  };
  const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((m, n) => n - m); return (x + 0.05) / (y + 0.05); };
  const pass = (r, large) => (r >= 4.5 ? "AA" : r >= 3 ? (large ? "AA" : "AA large and UI") : "Fails");
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));

  const ICON = {
    check: '<path d="M5 12.5l4.5 4.5L19 7.5" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>',
    box: '<path d="M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/>',
    gift: '<path d="M4 10h16v10H4zM3 7h18v3H3zM12 7v13M12 7c-2-4-6-3-5 0M12 7c2-4 6-3 5 0" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round" stroke-linecap="round"/>',
    trash: '<path d="M5 7h14M10 7V5h4v2M7 7l1 13h8l1-13" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>',
    q: '<circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="2"/><path d="M9.5 9.5a2.5 2.5 0 015 0c0 1.8-2.5 2-2.5 4" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><circle cx="12" cy="17" r="1.2" fill="currentColor"/>',
    circle: '<circle cx="12" cy="12" r="8.5" fill="none" stroke="currentColor" stroke-width="2"/>',
    checkFill: '<circle cx="12" cy="12" r="10" fill="currentColor"/><path d="M7.5 12.5l3 3 6-6.5" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/>',
    chev: '<path d="M15 5l-7 7 7 7" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>',
    x: '<path d="M6 6l12 12M18 6L6 18" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"/>',
    plus: '<path d="M12 5v14M5 12h14" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"/>',
    sofa: '<path d="M4 11V8a2 2 0 012-2h12a2 2 0 012 2v3M3 11h18v5H3zM5 16v2M19 16v2" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>',
    info: '<circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="2"/><path d="M12 11v6M12 7.5v.5" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"/>',
    warn: '<path d="M12 4l9 16H3z" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/><path d="M12 10v4M12 17v.5" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"/>',
    people: '<circle cx="9" cy="9" r="3" fill="none" stroke="currentColor" stroke-width="2"/><path d="M3.5 19c.8-3 3-4.5 5.5-4.5s4.7 1.5 5.5 4.5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><circle cx="16.5" cy="8.5" r="2.5" fill="none" stroke="currentColor" stroke-width="2"/><path d="M16 13.5c2.3 0 4 1.3 4.6 4" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
    house: '<path d="M4 11l8-6 8 6v8H4z" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/>',
    list: '<path d="M9 7h11M9 12h11M9 17h11M4.5 7h.01M4.5 12h.01M4.5 17h.01" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"/>',
    cube: '<path d="M12 3l8 4.5v9L12 21l-8-4.5v-9zM4 7.5l8 4.5 8-4.5M12 12v9" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round"/>',
    archive: '<path d="M4 5h16v4H4zM5 9v10h14V9M10 13h4" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>',
    lock: '<rect x="6" y="10" width="12" height="10" rx="2" fill="none" stroke="currentColor" stroke-width="2"/><path d="M9 10V7a3 3 0 016 0v3" fill="none" stroke="currentColor" stroke-width="2"/>',
  };
  const ic = (k, s = 20, c = "currentColor") => `<svg viewBox="0 0 24 24" width="${s}" height="${s}" style="color:${c}" aria-hidden="true">${ICON[k]}</svg>`;

  /* ---------------- Colors ---------------- */
  const PAGE = { light: "#FDFCFA", dark: "#181411" };
  const COLORS = [
    ["Neutrals and text", [
      { n: "White", t: "surface", l: "#FFFFFF", d: "#2B2521", use: "Cards, buttons, chips and sheets." },
      { n: "Mist", t: "surfaceMuted", l: "#F2F2F2", d: "#36302B", use: "Card and chip fill on white; behind photos, plans and the 3D room." },
      { n: "Cloud", t: "track", l: "#EBEBEB", d: "#4A423C", use: "Progress tracks, pressed buttons and chips, the off switch." },
      { n: "Outline", t: "outline", l: "#8A7C71", d: "#9A8D84", use: "1.5pt border on neutral white buttons. Must reach 3:1.", ui: true },
      { n: "Outline strong", t: "outlineStrong", l: "#858585", d: "#988D85", use: "Text field borders and empty tick rings.", ui: true },
      { n: "Ink", t: "textPrimary", l: "#2A221C", d: "#F4EEE8", use: "Main text and the back button chevron.", text: true },
      { n: "Graphite", t: "textSecondary", l: "#555555", d: "#CFC6BE", use: "Secondary text and placeholders. Nothing lighter is ever used for text.", text: true },
    ]],
    ["Brand and accent", [
      { n: "Brown", t: "brand", l: "#7A6352", d: "#7A6352", use: "Brand areas and the logo. Only white text on it.", on: "#FFFFFF" },
      { n: "Deep brown", t: "iconNeutral", l: "#5C4A3D", d: "#DCCCBD", use: "Icons, neutral button labels, unselected tabs, kept furniture outlines.", text: true },
      { n: "Sage", t: "accent", l: "#4E6B53", d: "#9DC2A4", use: "Main accent: primary buttons, the floating button, selected chips and rows, progress, Keep.", on: "#FFFFFF", onD: "#16241A" },
      { n: "Orange", t: "attention", l: "#F0913A", d: "#F0913A", use: "Used sparingly: the \"this one\" pin while checking a photo. Only Ink text on it.", on: "#2A221C" },
    ]],
    ["Decision colors", [
      { n: "Keep (Sage)", t: "keep = accent", l: "#4E6B53", d: "#9DC2A4", use: "Keep. Always with a checkmark and the word.", on: "#FFFFFF", onD: "#16241A" },
      { n: "Send (Slate)", t: "send", l: "#3E5A70", d: "#A3BED3", use: "Send it to me. Always with a box symbol and the word.", on: "#FFFFFF", onD: "#16241A" },
      { n: "Let go (Brick)", t: "letGo", l: "#8E2F2A", d: "#F2A69F", use: "Donate or sell, and Throw out. Also destructive actions like Delete.", on: "#FFFFFF", onD: "#16241A" },
    ]],
    ["Tints", [
      { n: "Tint sage", t: "tintSage", l: "#DCE5D7", d: "#304236", use: "Sage selected states and tags, icon circles, new furniture on the plan.", on: "#3D5642", onD: "#CFE6D4", onName: "Sage tone text" },
      { n: "Tint brown", t: "tintBrown", l: "#FCE9D2", d: "#4B3F36", use: "Brown selected states and tags, avatars and icon circles.", on: "#7A3F0C", onD: "#EEE0D3", onName: "Brown tone text" },
      { n: "Tint slate", t: "tintSlate", l: "#E3EAF0", d: "#2F3C47", use: "Slate selected states and tags, room tiles, windows on the plan.", on: "#3E5A70", onD: "#D2E2EF", onName: "Slate tone text" },
      { n: "Tint brick", t: "tintBrick", l: "#F8DCD8", d: "#4C2C29", use: "Brick selected states and tags, warning notes, let go icon circles.", on: "#8E2F2A", onD: "#FFD2CC", onName: "Brick tone text" },
    ]],
    ["3D room", [
      { n: "Floor", t: "roomFloor", l: "#C9A178", d: "#C9A178", use: "Floor material in the 3D room." },
      { n: "Wall", t: "roomWall", l: "#EFE9DF", d: "#EFE9DF", use: "Wall material in the 3D room." },
      { n: "Window", t: "roomWindow", l: "#B9CCDA", d: "#B9CCDA", use: "Windows in the 3D room." },
      { n: "Door", t: "roomDoor", l: "#F6F2EA", d: "#F6F2EA", use: "Doors in the 3D room." },
    ]],
  ];

  function colors(root) {
    let mode = "light", pick = COLORS[0][1][5];
    const all = COLORS.flatMap(([, list]) => list);
    const render = () => {
      const hex = mode === "light" ? pick.l : pick.d;
      const page = PAGE[mode];
      const rows = [];
      if (pick.text || pick.ui) {
        const r = ratio(hex, page);
        rows.push([`On the page (${page})`, r, pick.ui]);
        rows.push([`On white cards (${mode === "light" ? "#FFFFFF" : "#2B2521"})`, ratio(hex, mode === "light" ? "#FFFFFF" : "#2B2521"), pick.ui]);
      }
      const on = mode === "light" ? pick.on : pick.onD || pick.on;
      if (on) rows.push([`${pick.onName || "Text on it"} (${on})`, ratio(on, hex), false]);
      root.innerHTML = `
        <div class="dsx-bar">
          <span class="dsx-hint">Click a color to see its role and contrast.</span>
          <div class="dsx-seg" role="group" aria-label="Appearance">
            <button aria-pressed="${mode === "light"}" data-m="light">Light</button><button aria-pressed="${mode === "dark"}" data-m="dark">Dark</button>
          </div>
        </div>
        <div class="dsx-colors ${mode}">
          <div class="dsx-groups">${COLORS.map(([g, list]) => `
            <div class="dsx-group"><b>${g}</b><div class="dsx-sw">${list.map((c) => {
              const i = all.indexOf(c);
              return `<button class="sw ${c === pick ? "on" : ""}" data-i="${i}" aria-pressed="${c === pick}" aria-label="${esc(c.n)}, ${mode === "light" ? c.l : c.d}"><i style="background:${mode === "light" ? c.l : c.d}"></i><span>${esc(c.n)}</span></button>`;
            }).join("")}</div></div>`).join("")}
          </div>
          <div class="dsx-detail" aria-live="polite">
            <div class="chip-big" style="background:${hex};color:${on || (lum(hex) > 0.4 ? "#2A221C" : "#FFFFFF")}">${esc(pick.n)}<small>${hex}</small></div>
            <code>${esc(pick.t)}</code>
            <p>${esc(pick.use)}</p>
            <dl><div><dt>Light</dt><dd><i style="background:${pick.l}"></i>${pick.l}</dd></div><div><dt>Dark</dt><dd><i style="background:${pick.d}"></i>${pick.d}</dd></div></dl>
            ${rows.length ? `<table class="dsx-ratio"><tbody>${rows.map(([lbl, r, ui]) => { const v = pass(r, ui); return `<tr><td>${esc(lbl)}</td><td><b>${r.toFixed(1)}:1</b></td><td><span class="dsx-pass ${v === "Fails" ? "no" : ""}">${v === "Fails" ? "✗" : "✓"} ${v}</span></td></tr>`; }).join("")}</tbody></table>` : `<p class="dsx-muted">A fill only. It never carries text on its own.</p>`}
          </div>
        </div>`;
    };
    root.addEventListener("click", (e) => {
      const s = e.target.closest(".sw"); if (s) { pick = all[+s.dataset.i]; render(); root.querySelector(`.sw[data-i="${s.dataset.i}"]`)?.focus(); return; }
      const m = e.target.closest("[data-m]"); if (m) { mode = m.dataset.m; render(); }
    });
    render();
  }

  /* ---------------- Decisions ---------------- */
  const DEC = [
    { k: "keep", full: "Keep it here", short: "Keep here", status: "Staying", extra: "", c: "#4E6B53", tint: "#DCE5D7", txt: "#3D5642", icon: "check", sym: "checkmark" },
    { k: "send", full: "Send it to me", short: "Send to me", status: "Going to Alex", extra: "Packed up and sent to you", c: "#3E5A70", tint: "#E3EAF0", txt: "#3E5A70", icon: "box", sym: "shippingbox" },
    { k: "donate", full: "Donate or sell it", short: "Donate or sell", status: "Donating or selling", extra: "", c: "#8E2F2A", tint: "#F8DCD8", txt: "#8E2F2A", icon: "gift", sym: "gift" },
    { k: "throw", full: "Throw it out", short: "Throw out", status: "Throwing out", extra: "", c: "#8E2F2A", tint: "#F8DCD8", txt: "#8E2F2A", icon: "trash", sym: "trash" },
    { k: "unsure", full: "Not sure", short: "Not sure", status: "Not sure yet", extra: "Saved as undecided", c: "#5C4A3D", tint: "#FCE9D2", txt: "#7A3F0C", icon: "q", sym: "questionmark.circle" },
  ];
  function decisions(root) {
    let pick = 1, view = "color";
    const render = () => {
      const d = DEC[pick];
      root.innerHTML = `
        <div class="dsx-bar">
          <span class="dsx-hint">Pick a decision. Then switch off color to check it still reads.</span>
          <div class="dsx-seg" role="group" aria-label="View">${[["color", "In color"], ["grey", "No color"], ["big", "Large text"]].map(([v, l]) => `<button aria-pressed="${view === v}" data-v="${v}">${l}</button>`).join("")}</div>
        </div>
        <div class="dsx-dec ${view}">
          <div class="dsx-dec-list">${DEC.map((x, i) => {
            const on = i === pick;
            return `<button class="db ${on ? "on" : ""}" data-i="${i}" aria-pressed="${on}" style="${on ? `background:${x.tint};color:${x.txt};border-color:transparent` : ""}">
              <span class="ic" style="background:${on ? "#fff" : x.tint};color:${x.c}">${ic(x.icon, 22)}</span>
              <span class="lbl">${x.full}${x.extra ? `<small>${x.extra}</small>` : ""}</span>
              <span class="end" style="color:${x.txt}">${on ? ic("checkFill", 26) : ""}</span></button>`;
          }).join("")}</div>
          <div class="dsx-detail">
            <b class="dsx-h">${d.full}</b>
            <div class="dsx-row"><span class="mini-dec" style="border-color:#8A7C71">${ic(d.icon, 15, d.c)}${d.short}</span><span class="mini-dec" style="background:${d.tint};color:${d.txt};border-color:transparent">${ic("checkFill", 15, d.txt)}${d.short}</span></div>
            <p class="dsx-muted">Compact buttons in the item list: unselected, then selected. The checkmark replaces the icon, so the button never changes size.</p>
            <div class="dsx-row"><span class="tag" style="background:${d.tint};color:${d.txt}">${ic(d.icon, 15)}${d.status}</span></div>
            <p class="dsx-muted">The tag on the item once it's decided.</p>
            <dl class="dsx-spec"><div><dt>Color</dt><dd>${d.c} on ${d.tint}, text ${d.txt}</dd></div><div><dt>Symbol</dt><dd><code>${d.sym}</code></dd></div><div><dt>Text on tint</dt><dd>${ratio(d.txt, d.tint).toFixed(1)}:1</dd></div></dl>
          </div>
        </div>`;
    };
    root.addEventListener("click", (e) => {
      const b = e.target.closest(".db"); if (b) { pick = +b.dataset.i; render(); root.querySelector(`.db[data-i="${pick}"]`)?.focus(); return; }
      const v = e.target.closest("[data-v]"); if (v) { view = v.dataset.v; render(); }
    });
    render();
  }

  /* ---------------- Components ---------------- */
  const S = (k, v) => [k, v];
  const C = {
    "Action": [
      { n: "Button", code: "AppButtonStyle(role:size:width:selected:)", states: ["Primary", "Neutral", "Destructive", "Compact", "Selected", "Pressed"],
        r: (s) => ({
          Primary: `<span class="x-btn p">Continue</span>`,
          Neutral: `<span class="x-btn n">Not now</span>`,
          Destructive: `<span class="x-btn d">Delete room</span>`,
          Compact: `<span class="x-btn n sm" style="color:#4E6B53">${ic("plus", 16)}Add something</span>`,
          Selected: `<span class="x-btn sel">${ic("check", 16)}Mine</span>`,
          Pressed: `<span class="x-btn n" style="background:#EBEBEB">Not now</span>`,
        })[s],
        spec: [S("Height", "52pt, compact 44pt"), S("Shape", "Capsule"), S("Primary", "Filled Sage, white label"), S("Destructive", "Filled Brick, white label"), S("Neutral and compact", "White, 1.5pt outline, color in the label"), S("Selected", "Flat tint of its tone, no outline"), S("Pressed", "Filled dims; white turns Cloud")] },
      { n: "Icon button", states: ["Plain", "Outlined"], r: (s) => `<span class="x-icon ${s === "Outlined" ? "o" : ""}">${ic("info", 22, "#5C4A3D")}</span>`,
        spec: [S("Tap area", "44 × 44pt"), S("VoiceOver", "Always a spoken label, like \"How this works\"")] },
      { n: "Back button", states: ["Back", "Cancel"], r: (s) => `<span class="x-back">${ic(s === "Back" ? "chev" : "x", 18, "#2A221C")}</span>`,
        spec: [S("Size", "36pt circle in a 44pt tap area"), S("Style", "White, card shadow, no outline, Ink chevron"), S("Cancel", "Same button with an xmark")] },
      { n: "Floating action button", states: ["Default"], r: () => `<span class="x-fab">${ic("plus", 18, "#fff")}New room</span>`,
        spec: [S("Height", "56pt"), S("Style", "Sage capsule, white symbol and label, floating shadow"), S("Position", "Bottom right, 20pt from the edges; lists scroll clear of it")] },
      { n: "Decision button", states: ["Full", "Full, selected", "Compact", "Compact, selected"],
        r: (s) => {
          const sel = s.includes("selected");
          if (s.startsWith("Full")) return `<span class="db x-db ${sel ? "on" : ""}" style="${sel ? "background:#E3EAF0;color:#3E5A70;border-color:transparent" : ""}"><span class="ic" style="background:${sel ? "#fff" : "#E3EAF0"};color:#3E5A70">${ic("box", 22)}</span><span class="lbl">Send it to me<small>Packed up and sent to you</small></span><span class="end">${sel ? ic("checkFill", 26, "#3E5A70") : ""}</span></span>`;
          return `<span class="mini-dec" style="${sel ? "background:#E3EAF0;color:#3E5A70;border-color:transparent" : "border-color:#8A7C71"}">${ic(sel ? "checkFill" : "box", 15, "#3E5A70")}Send to me</span>`;
        },
        spec: [S("Full layout", "One-at-a-time card: icon circle, full label, extra line"), S("Compact layout", "Item list: small capsules that wrap"), S("Selected", "Flat tint, darker text, checkmark, no outline"), S("Code", "DecisionButton(decision:layout:)")] },
    ],
    "Choice and status": [
      { n: "Chip", states: ["Unselected", "Selected"], r: (s) => `<span class="x-chip ${s === "Selected" ? "on" : ""}">For you to decide 4</span>`,
        spec: [S("Height", "44pt"), S("Unselected", "White with a soft shadow, no outline"), S("Selected", "Solid Sage, white text"), S("Used for", "Filters, views, versions and categories")] },
      { n: "Choice row", states: ["Unselected", "Selected"], r: (s) => `<span class="x-pick ${s === "Selected" ? "on" : ""}"><span class="t">${ic("list", 18, s === "Selected" ? "#fff" : "#4E6B53")}</span><span><b>Sort objects</b><small>Decide what stays and what goes.</small></span><span class="tick">${s === "Selected" ? ic("check", 14, "#4E6B53") : ""}</span></span>`,
        spec: [S("Unselected", "White card, Sage icon tile, empty tick ring"), S("Selected", "Solid Sage, white text, white tick with a Sage check"), S("Code", "PickRow")] },
      { n: "Tag", states: ["Sage", "Slate", "Brick", "Brown"], r: (s) => { const t = { Sage: ["#DCE5D7", "#3D5642", "Mine", "check"], Slate: ["#E3EAF0", "#3E5A70", "Going to Alex", "box"], Brick: ["#F8DCD8", "#8E2F2A", "Throwing out", "trash"], Brown: ["#FCE9D2", "#7A3F0C", "Alex's", "people"] }[s]; return `<span class="tag" style="background:${t[0]};color:${t[1]}">${ic(t[3], 15)}${t[2]}</span>`; },
        spec: [S("Height", "32pt"), S("Style", "Flat tint capsule, icon and medium-weight word, no outline"), S("Tappable", "No")] },
      { n: "Switch", states: ["On", "Off"], r: (s) => `<span class="x-sw ${s === "On" ? "on" : ""}"><i></i></span>`,
        spec: [S("Size", "52 × 32pt"), S("On", "Sage track, white knob"), S("Off", "Cloud track, Deep brown outline and knob, so it stays visible")] },
      { n: "Progress bar", states: ["43%"], r: () => `<span class="x-prog"><i style="width:43%"></i></span>`,
        spec: [S("Height", "8pt"), S("Colors", "Sage fill on a Cloud track"), S("VoiceOver", "Read as a percentage")] },
      { n: "Avatar", states: ["Host", "Guest"], r: (s) => `<span class="x-av" style="background:${s === "Host" ? "#DCE5D7;color:#3D5642" : "#FCE9D2;color:#7A3F0C"}">${s === "Host" ? "M" : "A"}<i></i></span>`,
        spec: [S("Size", "36pt"), S("Tone", "Host Sage, guest Brown"), S("Extra", "Optional online dot")] },
      { n: "Text field", states: ["Empty", "Filled"], r: (s) => `<span class="x-field"><label>What is it?</label><span class="box">${s === "Filled" ? "Sewing machine" : ""}<i></i></span></span>`,
        spec: [S("Height", "52pt"), S("Style", "White, 12pt corners, 1.5pt Outline strong border"), S("Label", "Above the field, matching the VoiceOver label")] },
    ],
    "Sorting": [
      { n: "Photo pin", states: ["Undecided", "Decided", "Selected"], r: (s) => `<span class="x-photo"><span class="pin ${s === "Selected" ? "sel" : ""}" style="--ring:${s === "Decided" ? "#4E6B53" : "#5C4A3D"}">1<em>${ic(s === "Decided" ? "check" : "circle", 10, s === "Decided" ? "#4E6B53" : "#5C4A3D")}</em></span>${s === "Selected" ? `<span class="pinlbl">Chair, undecided</span>` : ""}</span>`,
        spec: [S("Size", "30pt badge in a 44pt tap area"), S("Ring", "2pt in the decision's color, symbol badge at the corner"), S("Selected", "Fills Sage, label underneath"), S("Close pins", "Drawn apart on screen; saved positions don't move"), S("VoiceOver", "\"1, Chair, undecided\"")] },
      { n: "Item row", states: ["Closed", "Open"], r: (s) => `<span class="x-row">${s === "Open" ? `<b>Desk chair</b><span class="decs">${["check|#4E6B53|Keep here", "box|#3E5A70|Send to me", "gift|#8E2F2A|Donate or sell"].map((x) => { const [i, c, l] = x.split("|"); return `<span class="mini-dec" style="border-color:#8A7C71">${ic(i, 14, c)}${l}</span>`; }).join("")}</span>` : `<b>Desk chair</b><small>Not decided yet</small>`}</span>`,
        spec: [S("Behavior", "Tap a row to open its decision buttons in place"), S("Delete", "Swipe left"), S("Status", "Decision tag, or \"Not decided yet\"")] },
      { n: "Suggestion label", states: ["Suggested", "Confirmed"], r: (s) => s === "Suggested" ? `<span class="tag" style="background:#DCE5D7;color:#3D5642">Suggested — check this</span>` : `<span class="tag" style="background:#DCE5D7;color:#3D5642">${ic("check", 15)}Confirmed</span>`,
        spec: [S("When", "On things found in a photo, until the person confirms, renames or removes them"), S("Paired with", "A note bar: detection runs on the iPhone and the photo isn't uploaded for it")] },
    ],
    "Rooms": [
      { n: "Room card", states: ["Sorting on", "Large text"], r: (s) => `<span class="x-room ${s === "Large text" ? "big" : ""}"><span class="txt"><b>Alex's old room</b><span>Bedroom to guest room</span><em>3 of 7 decided</em>${s === "Sorting on" ? `<span class="x-prog sm"><i style="width:43%"></i></span>` : ""}</span><span class="tile">${ic("sofa", 28, "#4E6B53")}</span><span class="more">⋯</span></span>`,
        spec: [S("Corners", "28pt"), S("Text", "Name, planned use, one status line"), S("Tile", "88pt, in the room's tint, holding its photo"), S("Large text", "The tile drops below the text"), S("Menu", "⋯ or touch and hold: Archive, Delete")] },
      { n: "Room goals selector", states: ["Both on", "Sort only"], r: (s) => `<span class="x-goals">${[["list", "Sort objects", "Decide what stays and what goes.", true], ["cube", "Plan the room", "Redesign the layout and furniture.", s === "Both on"]].map(([i, t, d, on]) => `<span class="x-pick ${on ? "on" : ""}"><span class="t">${ic(i, 18, on ? "#fff" : "#4E6B53")}</span><span><b>${t}</b><small>${d}</small></span><span class="tick">${on ? ic("check", 14, "#4E6B53") : ""}</span></span>`).join("")}</span>`,
        spec: [S("Rule", "Either or both, never neither"), S("Used in", "New room, and the Room goals sheet")] },
      { n: "Bottom bar", states: ["Two tabs", "Four tabs"], r: (s) => { const tabs = s === "Two tabs" ? [["house", "Room", 1], ["people", "People", 0]] : [["house", "Room", 0], ["list", "Sort", 1], ["cube", "Redesign", 0], ["people", "People", 0]]; return `<span class="x-tabs ${s === "Four tabs" ? "stack" : ""}">${tabs.map(([i, l, on]) => `<span class="${on ? "on" : ""}">${ic(i, 18)}${l}${l === "Sort" ? `<em>4</em>` : ""}</span>`).join("")}</span>`; },
        spec: [S("Style", "White floating capsule; selected tab in the flat Sage tint"), S("Tabs", "Room and People always; Sort and Redesign while their goal is on"), S("Badge", "Sage count of things left to decide"), S("Large text", "Icons only; touch and hold shows the name")] },
      { n: "Archive and Delete menu", states: ["Host", "Guest"], r: (s) => `<span class="x-menu"><span>${ic("archive", 18)}Archive</span><span class="red">${ic(s === "Host" ? "trash" : "x", 18)}${s === "Host" ? "Delete" : "Leave Room"}</span></span>`,
        spec: [S("Delete", "Asks first: \"Delete this room?\""), S("Archive", "No question; an undo banner instead"), S("Guests", "Leave Room in place of Delete")] },
    ],
    "Trust and feedback": [
      { n: "Consent sheet", states: ["Default"], r: () => `<span class="x-sheet"><span class="ci">${ic("people", 22, "#4E6B53")}</span><b>Before you continue</b><small>Who can see the scan, photo and items. Leave people and private things out of view. Who can delete the room.</small><span class="x-btn p sm w">Continue</span><span class="x-btn n sm w">Not now</span></span>`,
        spec: [S("When", "Before the first scan or photo in a room"), S("Reopen", "\"Who can see this?\" compact button"), S("Testing", "P8: \"I really like that. That's very considerate.\"")] },
      { n: "How this works", states: ["Button", "Open"], r: (s) => s === "Button" ? `<span class="x-icon">${ic("info", 22, "#5C4A3D")}</span>` : `<span class="x-alert"><b>How this works</b><small>A short explanation of how things are found in a photo.</small><span>Got it</span></span>`,
        spec: [S("Button", "Small ⓘ with a 44pt tap area, VoiceOver \"How this works\""), S("Opens", "A system alert with \"Got it\"")] },
      { n: "Note bar", states: ["Info", "Warning"], r: (s) => s === "Info" ? `<span class="x-note">${ic("lock", 18, "#4E6B53")}Detection runs on your iPhone. Your photo isn't uploaded for this.</span>` : `<span class="x-note w">${ic("warn", 18, "#8E2F2A")}This piece doesn't fit between the bed and the wall.</span>`,
        spec: [S("Corners", "20pt"), S("Info", "Flat Sage tint"), S("Warning", "Flat Brick tint"), S("Extra", "Optional compact button")] },
      { n: "Undo banner", states: ["Default"], r: () => `<span class="x-banner"><span class="ci sm">${ic("archive", 16, "#4E6B53")}</span>Room archived<span class="x-btn n sm">Undo</span></span>`,
        spec: [S("Where", "Floating white card at the top"), S("Time", "A few seconds; twice as long with VoiceOver on"), S("VoiceOver", "Announced when it appears")] },
    ],
    "Planning": [
      { n: "Floor plan pieces", states: ["Kept", "New", "New with a problem", "Leaving", "Selected"], r: (s) => {
          const st = { Kept: "background:rgba(201,161,120,.38);border:1.5px solid #5C4A3D", New: "background:#DCE5D7;border:2px solid #4E6B53", "New with a problem": "background:#DCE5D7;border:2px dashed #8E2F2A", Leaving: "background:transparent;border:1.5px dashed #3E5A70", Selected: "background:rgba(201,161,120,.38);border:1.5px solid #5C4A3D;outline:3px solid #4E6B53;outline-offset:2px" }[s];
          return `<span class="x-plan"><span class="piece" style="${st}">${s === "Leaving" ? ic("box", 16, "#3E5A70") : ""}</span><span class="win"></span></span>`; },
        spec: [S("Kept", "Its own material color at 38%, 1.5pt Deep brown outline"), S("New", "Sage tint, solid 2pt Sage outline"), S("Problem", "Dashed 2pt Brick"), S("Leaving", "Dashed in the decision's color, hidden by default"), S("Selected", "Extra 3pt Sage"), S("Rule", "Solid means here; dashed means leaving or needs a look")] },
    ],
  };
  const SHEETS = { "Action": "d6-actions", "Choice and status": "d7-choices-status", "Sorting": "d8-sorting", "Rooms": "d9-rooms", "Trust and feedback": "d10-trust", "Planning": "d11-floor-plan" };

  function components(root) {
    let g = "Action", i = 0, st = 0;
    const render = () => {
      const list = C[g], comp = list[i], state = comp.states[st];
      root.innerHTML = `
        <div class="dsx-tabs" role="tablist" aria-label="Component groups">${Object.keys(C).map((k) => `<button role="tab" aria-selected="${k === g}" data-g="${esc(k)}">${k}</button>`).join("")}</div>
        <div class="dsx-comp">
          <div class="dsx-list" role="listbox" aria-label="${esc(g)} components">${list.map((c, k) => `<button role="option" aria-selected="${k === i}" data-i="${k}">${c.n}</button>`).join("")}
            <button class="sheet" data-sheet="${SHEETS[g]}">See the full sheet ↗</button></div>
          <div class="dsx-view">
            <div class="dsx-stage">${comp.r(state)}</div>
            ${comp.states.length > 1 ? `<div class="dsx-seg states" role="group" aria-label="States">${comp.states.map((s, k) => `<button aria-pressed="${k === st}" data-s="${k}">${s}</button>`).join("")}</div>` : ""}
            <b class="dsx-h">${comp.n}</b>
            ${comp.code ? `<code>${esc(comp.code)}</code>` : ""}
            <dl class="dsx-spec">${comp.spec.map(([k, v]) => `<div><dt>${k}</dt><dd>${esc(v)}</dd></div>`).join("")}</dl>
          </div>
        </div>`;
    };
    root.addEventListener("click", (e) => {
      const t = e.target;
      const gb = t.closest("[data-g]"); if (gb) { g = gb.dataset.g; i = 0; st = 0; render(); root.querySelector(`[data-g="${CSS.escape(g)}"]`)?.focus(); return; }
      const ib = t.closest("[data-i]"); if (ib) { i = +ib.dataset.i; st = 0; render(); root.querySelector(`.dsx-list [data-i="${i}"]`)?.focus(); return; }
      const sb = t.closest("[data-s]"); if (sb) { st = +sb.dataset.s; render(); root.querySelector(`[data-s="${st}"]`)?.focus(); return; }
      const sh = t.closest("[data-sheet]"); if (sh) { const img = new Image(); img.src = `assets/${sh.dataset.sheet}.webp`; img.alt = `${g} components, full sheet`; window.openLightbox?.(img); }
    });
    render();
  }

  window.mountWidgets = (scope) => {
    scope.querySelectorAll("[data-widget]").forEach((el) => {
      el.classList.add("dsx");
      ({ colors, decisions, components })[el.dataset.widget]?.(el);
    });
  };
})();
