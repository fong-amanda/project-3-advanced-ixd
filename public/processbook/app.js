// Builds the process book from the Markdown files in content/.
// To change the text, edit those files. You don't need to touch this file.

// Order of the sections on the page. Add or remove file names here.
const SECTIONS = ["a", "b", "c", "d", "e", "f", "g", "h", "video", "ai"];

const $ = (id) => document.getElementById(id);

// Splits "---\nkey: value\n---\nbody" into {meta, body}.
function parse(text) {
  const m = text.match(/^---\s*\n([\s\S]*?)\n---\s*\n?([\s\S]*)$/);
  const meta = {};
  if (!m) return { meta, body: text };
  for (const line of m[1].split("\n")) {
    const i = line.indexOf(":");
    if (i > 0) meta[line.slice(0, i).trim()] = line.slice(i + 1).trim();
  }
  return { meta, body: m[2] };
}

async function load(name) {
  const res = await fetch(`content/${name}.md`, { cache: "no-cache" });
  if (!res.ok) throw new Error(`Couldn't load content/${name}.md`);
  return parse(await res.text());
}

const slug = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");

// Turns rendered Markdown into the page's patterns: wrapped tables, captioned figures, quotes.
function enhance(el, prefix, letter) {
  // Group each ### heading and everything under it into a numbered part.
  const prose = el.querySelector(".prose");
  if (prose) {
    let part = null, n = 0;
    for (const node of [...prose.childNodes]) {
      if (node.nodeName === "H3") {
        part = document.createElement("div");
        part.className = "part";
        prose.insertBefore(part, node);
        n += 1;
        if (letter && letter.length === 1) {
          const no = document.createElement("span");
          no.className = "part-no";
          no.textContent = `${letter}.${n}`;
          part.appendChild(no);
        }
      }
      if (part) part.appendChild(node);
    }
  }

  el.querySelectorAll("h3").forEach((h) => { h.id = `${prefix}-${slug(h.textContent)}`; });

  // Bullet lists where every item starts with a bold "Label:" become a two-column list.
  el.querySelectorAll(".prose ul").forEach((ul) => {
    const items = [...ul.children];
    if (items.length && items.every((li) => li.firstElementChild?.tagName === "STRONG" && li.firstChild === li.firstElementChild && /:\s*$/.test(li.firstElementChild.textContent))) {
      ul.classList.add("defs");
      items.forEach((li) => {
        const m = li.firstElementChild.textContent.match(/^(blocker|major|minor):/i);
        if (m) li.firstElementChild.className = `tag sev-${m[1].toLowerCase()}`;
        // Keep everything after the label in one cell, so inline code and tags don't split into rows.
        const body = document.createElement("span");
        body.className = "dd";
        while (li.firstElementChild.nextSibling) body.appendChild(li.firstElementChild.nextSibling);
        li.appendChild(body);
      });
    }
  });

  el.querySelectorAll("table").forEach((t) => {
    const w = document.createElement("div");
    w.className = "tablewrap";
    t.replaceWith(w);
    w.appendChild(t);
    // Columns that only hold an arrow (like the system diagram) stay narrow.
    [...t.querySelectorAll("thead th")].forEach((th, i) => {
      if (/^[\s←→↔⟷<>-]+$/.test(th.textContent)) {
        t.querySelectorAll(`tr > :nth-child(${i + 1})`).forEach((c) => c.classList.add("arrowcol"));
      }
    });
  });

  // ![Caption](path "wide") becomes a figure. A path of # shows a placeholder slot.
  el.querySelectorAll("p > img:only-child").forEach((img) => {
    const p = img.parentElement;
    const fig = document.createElement("figure");
    if (img.title === "wide") fig.classList.add("wide");
    const src = img.getAttribute("src");
    if (!src || src === "#") {
      const s = document.createElement("div");
      s.className = "slot";
      s.textContent = "Image placeholder";
      fig.appendChild(s);
    } else {
      img.loading = "lazy";
      img.tabIndex = 0;
      img.setAttribute("role", "button");
      img.addEventListener("keydown", (ev) => { if (ev.key === "Enter" || ev.key === " ") { ev.preventDefault(); img.click(); } });
      img.removeAttribute("title");
      fig.appendChild(img);
    }
    if (img.alt) {
      const cap = document.createElement("figcaption");
      cap.textContent = img.alt;
      fig.appendChild(cap);
    }
    p.replaceWith(fig);
  });

  // Participant IDs (P1 to P12) become small tags, like the app's owner tags.
  const walker = document.createTreeWalker(el.querySelector(".prose") || el, NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => n.parentElement.closest("code, a, h3, .pid, .tag") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
  });
  const texts = [];
  while (walker.nextNode()) if (/\bP(1[0-2]|[1-9])\b(?!\.\d)/.test(walker.currentNode.nodeValue)) texts.push(walker.currentNode);
  for (const t of texts) {
    const span = document.createElement("span");
    span.innerHTML = t.nodeValue.replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" }[c]))
      .replace(/\bP(1[0-2]|[1-9])\b(?!\.\d)/g, '<span class="pid">P$1</span>');
    t.replaceWith(...span.childNodes);
  }

  // Severity words in table cells become colored tags: Blocker (Brick), Major (Brown), Minor (Slate).
  el.querySelectorAll(".prose td").forEach((td) => {
    const m = td.textContent.trim().match(/^(blocker|major|minor)\b/i);
    if (m && td.children.length === 0) {
      const rest = td.textContent.trim().slice(m[0].length);
      td.innerHTML = `<span class="tag sev-${m[1].toLowerCase()}">${m[1][0].toUpperCase() + m[1].slice(1).toLowerCase()}</span>${rest ? `<span class="sev-rest">${rest.replace(/^[,:;\s]+/, "")}</span>` : ""}`;
    }
  });

  // "> **Note:** ..." and "> **Limitation:** ..." become note bars, like the app's NoteBar.
  el.querySelectorAll(".prose blockquote").forEach((q) => {
    const lead = q.querySelector("p > strong:first-child");
    const m = lead && lead.textContent.match(/^(note|faked|disclosure|limitation|warning|open|still open)\b/i);
    if (m) q.classList.add("callout", /limitation|warning|open/i.test(m[1]) ? "warn" : "info");
  });

  // A blockquote that ends with a "— P10" line is a participant quote.
  el.querySelectorAll("blockquote").forEach((q) => {
    if (/[—–]\s*P\d+/.test(q.textContent)) {
      q.classList.add("quote");
      const para = q.querySelector("p:last-child");
      const k = para.innerHTML.lastIndexOf("—");
      if (k > -1) para.innerHTML = `${para.innerHTML.slice(0, k).trim()}<cite>${para.innerHTML.slice(k + 1).trim()}</cite>`;
    }
  });
}

function videoEmbed(url, poster) {
  if (!url) return `<div class="slot">Demo video placeholder</div>`;
  const yt = url.match(/(?:youtu\.be\/|v=)([\w-]{11})/);
  if (yt) return `<iframe src="https://www.youtube-nocookie.com/embed/${yt[1]}" title="Shared Space demo video" allowfullscreen></iframe>`;
  const vm = url.match(/vimeo\.com\/(\d+)/);
  if (vm) return `<iframe src="https://player.vimeo.com/video/${vm[1]}" title="Shared Space demo video" allowfullscreen></iframe>`;
  const gd = url.match(/drive\.google\.com\/file\/d\/([\w-]+)/);
  if (gd) return `<iframe src="https://drive.google.com/file/d/${gd[1]}/preview" title="Shared Space demo video" allow="autoplay" allowfullscreen></iframe>`;
  return `<video src="${url}" controls playsinline preload="metadata"${poster ? ` poster="${poster}"` : ""} title="Shared Space demo video"></video>`;
}

async function build() {
  const overview = (await load("overview")).meta;

  // Hero
  document.querySelectorAll("[data-o]").forEach((n) => { n.textContent = overview[n.dataset.o] || ""; });
  document.title = `${overview.title || "Shared Space"} Process Book`;
  for (const id of ["docBanner", "sideDoc"]) $(id).href = overview.doc || "#";
  $("tfLink").href = overview.testflight || "#";
  $("repoLink").href = overview.repo || "#";
  // Swap the illustrated phones for a real image by setting hero_image in overview.md.
  if (overview.hero_image) {
    $("heroVis").querySelector(".stage").outerHTML = `<img src="${overview.hero_image}" alt="${overview.hero_alt || ""}">`;
  }
  $("stats").innerHTML = ["stat1", "stat2", "stat3", "stat4"]
    .filter((k) => overview[k])
    .map((k) => { const [n, label] = overview[k].split("|").map((s) => s.trim()); return `<div class="stat"><b>${n}</b><span>${label || ""}</span></div>`; })
    .join("");
  if (!$("stats").innerHTML) $("stats").remove();

  // Sections
  const parts = await Promise.all(SECTIONS.map(load));
  const holder = $("sections");
  holder.innerHTML = "";
  const nav = [];
  parts.forEach(({ meta, body }, i) => {
    const id = SECTIONS[i];
    const sec = document.createElement("section");
    sec.className = "sec";
    sec.id = id;
    sec.innerHTML = `<div class="lab"><b>${meta.letter || ""}</b>${meta.title || ""}</div>` +
      (meta.headline ? `<h2 class="hl">${meta.headline}</h2>` : "") +
      (id === "video" ? `<div class="video">${videoEmbed(overview.video, overview.video_poster)}</div>` : "") +
      `<div class="prose">${marked.parse(body)}</div>`;
    enhance(sec, id, meta.letter);
    window.mountWidgets?.(sec);
    holder.appendChild(sec);
    nav.push({ id, letter: meta.letter, short: meta.short || meta.title, subs: [...sec.querySelectorAll(".prose h3")] });
  });

  // Closing
  const closing = await load("closing");
  const foot = $("closing");
  foot.innerHTML = closing.body.split(/\n(?=### )/).filter((s) => s.trim())
    .map((chunk) => `<div class="endcard">${marked.parse(chunk)}</div>`).join("");

  // Sidebar index
  $("idx").innerHTML = nav.map((n) =>
    `<li data-sec="${n.id}"><a href="#${n.id}"><b>${n.letter}</b><span>${n.short}</span></a>` +
    (n.subs.length ? `<ol class="subs">${n.subs.map((h) => `<li><a href="#${h.id}">${h.textContent}</a></li>`).join("")}</ol>` : "") +
    `</li>`).join("");

  spy();
  if (location.hash) document.getElementById(location.hash.slice(1))?.scrollIntoView();
}

// Highlights the section and part you're reading, and fills the progress bar.
function spy() {
  const items = [...document.querySelectorAll(".idx > li")];
  const subLinks = [...document.querySelectorAll(".subs a")];
  const secObs = new IntersectionObserver((es) => {
    for (const e of es) if (e.isIntersecting) items.forEach((li) => li.classList.toggle("on", li.dataset.sec === e.target.id));
  }, { rootMargin: "-30% 0px -65% 0px" });
  document.querySelectorAll(".sec").forEach((s) => secObs.observe(s));
  const subObs = new IntersectionObserver((es) => {
    for (const e of es) if (e.isIntersecting) subLinks.forEach((a) => a.classList.toggle("on", a.getAttribute("href") === "#" + e.target.id));
  }, { rootMargin: "-20% 0px -75% 0px" });
  document.querySelectorAll(".prose h3").forEach((h) => subObs.observe(h));

  const prog = () => {
    const d = document.documentElement, m = d.scrollHeight - d.clientHeight;
    const p = m > 0 ? Math.round((d.scrollTop / m) * 100) : 0;
    $("meter").style.width = p + "%";
    $("meterTxt").textContent = p + "% read";
  };
  addEventListener("scroll", () => requestAnimationFrame(prog), { passive: true });
  prog();
}

// Full-size view for figures and design system sheets.
window.openLightbox = (img) => {
  const opener = document.activeElement;
  const box = document.createElement("div");
  box.className = "lightbox" + (/\.svg(\?|$)/i.test(img.src) ? " lb-wide" : "");
  box.setAttribute("role", "dialog");
  box.setAttribute("aria-modal", "true");
  box.setAttribute("aria-label", img.alt || "Figure");
  box.innerHTML = `<button class="lb-close" aria-label="Close">×</button><div class="lb-scroll"><img src="${img.src}" alt="${(img.alt || "").replace(/"/g, "&quot;")}"></div>`;
  const onKey = (ev) => { if (ev.key === "Escape") close(); };
  const close = () => { box.remove(); document.body.style.overflow = ""; document.removeEventListener("keydown", onKey); opener?.focus?.(); };
  box.addEventListener("click", (ev) => { if (ev.target === box || ev.target.closest(".lb-close")) close(); });
  document.addEventListener("keydown", onKey);
  document.body.appendChild(box);
  document.body.style.overflow = "hidden";
  box.querySelector(".lb-close").focus();
};
document.addEventListener("click", (e) => {
  const img = e.target.closest(".prose figure img, .prose img.cellshot, .prose img.chg-img");
  if (img) window.openLightbox(img);
});

build().catch((err) => {
  $("sections").innerHTML = `<p class="loading">${err.message}. If you opened index.html straight from your computer, run it through a local server instead (see README).</p>`;
  console.error(err);
});


// Hide or show the side menu on wide screens. The choice is remembered in this browser.
(() => {
  const KEY = "pb-side-hidden";
  const body = document.body;
  const btnHide = document.getElementById("sideHide");
  const btnShow = document.getElementById("sideShow");
  const set = (hidden, focus) => {
    body.classList.toggle("side-off", hidden);
    btnHide.setAttribute("aria-expanded", String(!hidden));
    btnShow.setAttribute("aria-expanded", String(!hidden));
    try { localStorage.setItem(KEY, hidden ? "1" : "0"); } catch (e) {}
    if (focus) (hidden ? btnShow : btnHide).focus();
  };
  let start = false;
  try { start = localStorage.getItem(KEY) === "1"; } catch (e) {}
  set(start, false);
  btnHide.addEventListener("click", () => set(true, true));
  btnShow.addEventListener("click", () => set(false, true));
})();

// Back-to-top button: shows once you've scrolled past the hero.
(() => {
  const btn = document.getElementById("toTop");
  if (!btn) return;
  const update = () => btn.classList.toggle("on", window.scrollY > window.innerHeight * 0.9);
  window.addEventListener("scroll", update, { passive: true });
  update();
  btn.addEventListener("click", (e) => {
    e.preventDefault();
    window.quickScroll(0);
    document.getElementById("top")?.focus?.({ preventScroll: true });
    history.replaceState(null, "", location.pathname + location.search);
  });
})();

// Chapter links (#t=seconds) jump the demo video to that moment.
document.addEventListener("click", (e) => {
  const link = e.target.closest('a[href^="#t="]');
  if (!link) return;
  e.preventDefault();
  const v = document.querySelector("#video video");
  if (!v) return;
  const t = parseFloat(link.getAttribute("href").slice(3)) || 0;
  const go = () => { v.currentTime = t; v.play().catch(() => {}); };
  if (v.readyState >= 1) go(); else { v.addEventListener("loadedmetadata", go, { once: true }); v.load(); }
  v.scrollIntoView({ block: "center" });
});

// Faster in-page scrolling than the browser's built-in smooth scroll (about 0.4s instead of ~1s).
window.quickScroll = (target) => {
  // target: a number, or a function that returns the current destination (so late-loading images can't throw it off)
  const goal = typeof target === "function" ? target : () => target;
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const start = window.scrollY;
  if (reduce || Math.abs(goal() - start) < 4) { window.scrollTo(0, goal()); return; }
  const dur = Math.min(450, 260 + Math.abs(goal() - start) / 40);
  const t0 = performance.now();
  const ease = (t) => 1 - Math.pow(1 - t, 3);
  const step = (now) => {
    const t = Math.min(1, (now - t0) / dur);
    window.scrollTo(0, start + (goal() - start) * ease(t));
    if (t < 1) requestAnimationFrame(step);
    else setTimeout(() => { if (Math.abs(goal() - window.scrollY) > 2) window.scrollTo(0, goal()); }, 120);
  };
  requestAnimationFrame(step);
};
document.addEventListener("click", (e) => {
  const a = e.target.closest('a[href^="#"]');
  if (!a || a.id === "toTop" || a.getAttribute("href").startsWith("#t=") || e.defaultPrevented) return;
  const id = decodeURIComponent(a.getAttribute("href").slice(1));
  const el = id && document.getElementById(id);
  if (!el) return;
  e.preventDefault();
  const pad = parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop) || 0;
  window.quickScroll(() => el.getBoundingClientRect().top + window.scrollY - pad);
  history.replaceState(null, "", "#" + id);
  if (el.matches("h2, h3, section, header")) { el.setAttribute("tabindex", "-1"); el.focus({ preventScroll: true }); }
});
