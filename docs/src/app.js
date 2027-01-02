"use strict";
const $ = (query, from = document) => from.querySelector(query);
const $$ = (query, from = document) => [...from.querySelectorAll(query)];
const still = matchMedia("(prefers-reduced-motion: reduce)");

// The characters that a terminal draws itself, so that they join without gaps ---------------------------

const CW = 9, CH = 20, FG = "#d9dceb", BG = "#07080d";
const BASE16 = ["#1b1e2b", "#ff5c6a", "#5ee08a", "#ffd166", "#5c9dff", "#d77aff", "#4fe0f0", "#c9cde0",
  "#6b7192", "#ff8790", "#8df0ac", "#ffe199", "#8fbcff", "#e6a8ff", "#8defff", "#ffffff"];
function color(packed, normal) {
  const kind = packed >>> 24, value = packed & 0xffffff;
  if (!kind) return normal;
  if (kind & 2) return "#" + value.toString(16).padStart(6, "0");
  const index = value & 255;
  if (index < 16) return BASE16[index];
  if (index > 231) { const v = 8 + (index - 232) * 10; return `rgb(${v},${v},${v})`; }
  const i = index - 16, step = n => n ? 55 + n * 40 : 0;
  return `rgb(${step(Math.floor(i / 36))},${step(Math.floor(i / 6) % 6)},${step(i % 6)})`;
}

// Lines: up, right, down, left; 1 is light, 2 heavy and 3 double.
const LINES = {};
for (const part of ("─0101 │1010 ┌0110 ┐0011 └1100 ┘1001 ├1110 ┤1011 ┬0111 ┴1101 ┼1111 ╭0110 ╮0011 ╰1100 ╯1001 "
  + "━0202 ┃2020 ┏0220 ┓0022 ┗2200 ┛2002 ┣2220 ┫2022 ┳0222 ┻2202 ╋2222 ═0303 ║3030 ╔0330 ╗0033 ╚3300 ╝3003 "
  + "╠3330 ╣3033 ╦0333 ╩3303 ╬3333 ╴0001 ╵1000 ╶0100 ╷0010 ╸0002 ╹2000 ╺0200 ╻0020 ┠2120 ┨2021 ┝1210 ┥1012 "
  + "╞1310 ╡1013 ╟3130 ╢3031 ┄0101 ┆1010 ┈0101 ┊1010").split(" ")) LINES[part[0]] = part.slice(1);
const DASHED = { "┄": 3, "┆": 3, "┈": 4, "┊": 4 };
const QUADRANTS = { "▘": 1, "▝": 2, "▀": 3, "▖": 4, "▌": 5, "▞": 6, "▛": 7, "▗": 8, "▚": 9, "▐": 10, "▜": 11, "▄": 12, "▙": 13, "▟": 14, "█": 15 };
const octants = new Map();

function grid(c, x, y, mask, rows) {
  for (let row = 0; row < rows; row++) {
    const bits = mask >> row * 2 & 3;
    if (!bits) continue;
    const top = y + CH * row / rows;
    c.rect(x + (bits === 2 ? CW / 2 : 0), top, bits === 3 ? CW : CW / 2, CH / rows);
  }
}

// Draws the character if it is one of those. The color is already set.
function shape(c, glyph, x, y) {
  const code = glyph.codePointAt(0);
  const mx = x + CW / 2, my = y + CH / 2;
  if (code >= 0x2500 && code < 0x2580) {
    const line = LINES[glyph];
    if (!line) return false;
    c.beginPath();
    if (code >= 0x256d && code <= 0x2570) {
      const [up, right, , ] = line, vy = +up ? y : y + CH, hx = +right ? x + CW : x;
      c.moveTo(mx, vy); c.lineTo(mx, my + (+up ? -5 : 5));
      c.quadraticCurveTo(mx, my, hx, my);
      c.lineWidth = 1.2; c.strokeStyle = c.fillStyle; c.stroke();
      return true;
    }
    if (DASHED[glyph]) {
      const n = DASHED[glyph], tall = line[0] === "1", size = (tall ? CH : CW) / n;
      for (let i = 0; i < n; i++) tall ? c.rect(mx - .6, y + (i + .2) * size, 1.2, size * .6) : c.rect(x + (i + .2) * size, my - .6, size * .6, 1.2);
      c.fill();
      return true;
    }
    const thick = { 1: 1.2, 2: 2.6, 3: 1.1 };
    for (let side = 0; side < 4; side++) {
      const kind = +line[side];
      if (!kind) continue;
      const w = thick[kind];
      for (const off of kind === 3 ? [-1.8, 1.8] : [0]) {
        // Double lines stop where they meet the inner corner of the other pair.
        const cross = side % 2 ? [+line[0], +line[2]] : [+line[3], +line[1]];
        const inner = kind === 3 && cross.some(k => k === 3) ? (cross[off < 0 ? 0 : 1] === 3 ? 1.8 : cross[off < 0 ? 1 : 0] === 3 ? -1.8 : 0) : 0;
        const near = inner - w / 2;
        if (side === 0) c.rect(mx + off - w / 2, y, w, CH / 2 - near);
        if (side === 2) c.rect(mx + off - w / 2, my + near, w, CH / 2 - near);
        if (side === 1) c.rect(mx + near, my + off - w / 2, CW / 2 - near, w);
        if (side === 3) c.rect(x, my + off - w / 2, CW / 2 - near, w);
      }
    }
    c.fill();
    return true;
  }
  if (code >= 0x2580 && code < 0x25a0) {
    c.beginPath();
    if (QUADRANTS[glyph]) grid(c, x, y, QUADRANTS[glyph], 2);
    else if (code >= 0x2581 && code <= 0x2588) { const h = CH * (code - 0x2580) / 8; c.rect(x, y + CH - h, CW, h); }
    else if (code >= 0x2589 && code <= 0x258f) c.rect(x, y, CW * (0x2590 - code) / 8, CH);
    else if (code >= 0x2591 && code <= 0x2593) { const a = c.globalAlpha; c.globalAlpha = a * (code - 0x2590) / 4; c.fillRect(x, y, CW, CH); c.globalAlpha = a; return true; }
    else if (code === 0x2594) c.rect(x, y, CW, CH / 8);
    else c.rect(x + CW * 7 / 8, y, CW / 8, CH);
    c.fill();
    return true;
  }
  if (code > 0x2800 && code < 0x2900) {
    const bits = code - 0x2800;
    c.beginPath();
    for (const [bit, col, row] of [[1, 0, 0], [2, 0, 1], [4, 0, 2], [8, 1, 0], [16, 1, 1], [32, 1, 2], [64, 0, 3], [128, 1, 3]]) {
      if (!(bits & bit)) continue;
      const dx = x + CW * (.25 + col / 2), dy = y + CH * (.125 + row / 4);
      c.moveTo(dx + 1.45, dy); c.arc(dx, dy, 1.45, 0, 7);
    }
    c.fill();
    return true;
  }
  if (code >= 0x1fb00 && code <= 0x1fb3b) {
    let mask = code - 0x1fb00 + 1;
    if (mask > 20) mask++;
    if (mask > 41) mask++;
    c.beginPath(); grid(c, x, y, mask, 3); c.fill();
    return true;
  }
  const mask = octants.get(glyph);
  if (mask !== undefined) { c.beginPath(); grid(c, x, y, mask, 4); c.fill(); return true; }
  return false;
}

const wide = text => /[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe6f\uff00-\uff60\uffe0-\uffe6\u{1f300}-\u{1faff}\u{20000}-\u{3fffd}]/u.test(text);
const segments = window.Intl && Intl.Segmenter ? new Intl.Segmenter() : null;
const letters = text => /^[\x20-\x7e]*$/.test(text) || !segments ? [...text] : [...segments.segment(text)].map(s => s.segment);

function drawLine(c, demo, line, y) {
  const top = y * CH;
  c.fillStyle = BG;
  c.fillRect(0, top, demo.cols * CW, CH);
  const runs = [];
  let col = 0;
  for (let i = 0; i < line.length; i += 2) {
    const [fg, bg, attrs] = demo.styles[line[i]], glyphs = letters(line[i + 1]);
    const width = glyphs.reduce((n, g) => n + (wide(g) ? 2 : 1), 0);
    let front = color(fg, FG), back = color(bg, "");
    if (attrs & 32) [front, back] = [back || BG, front];
    if (back) { c.fillStyle = back; c.fillRect(col * CW, top, width * CW, CH); }
    runs.push([glyphs, col, front, attrs, width]);
    col += width;
  }
  for (const [glyphs, from, front, attrs, width] of runs) {
    c.fillStyle = front;
    c.globalAlpha = attrs & 2 ? .6 : 1;
    c.font = `${attrs & 4 ? "italic " : ""}${attrs & 1 ? 700 : 400} 15px JetBrains, monospace`;
    let x = from * CW;
    for (const glyph of glyphs) {
      if (glyph !== " " && !shape(c, glyph, x, top)) c.fillText(glyph, x, top + 15);
      x += wide(glyph) ? 2 * CW : CW;
    }
    if (attrs & 8) c.fillRect(from * CW, top + 17.5, width * CW, 1);
    if (attrs & 64) c.fillRect(from * CW, top + 10, width * CW, 1);
    c.globalAlpha = 1;
  }
}

// A terminal on the page ----------------------------------------------------------------------------

let data = null;
const terms = new Map();
const NAMES = { up: "↑", down: "↓", left: "←", right: "→", escape: "Esc", enter: "Enter", tab: "Tab", space: "Space", backspace: "Backspace", delete: "Delete", home: "Home", end: "End", pageup: "Page Up", pagedown: "Page Down", insert: "Insert", mouse: "mouse moves", wheel: "wheel" };
const keyName = key => key.startsWith('"') ? key.slice(1, -1) : key.split(/\+(?=.)/).map(k => NAMES[k] || k[0].toUpperCase() + k.slice(1)).join("+");
const KEYS = { ArrowUp: "up", ArrowDown: "down", ArrowLeft: "left", ArrowRight: "right", Escape: "escape", Enter: "enter", Tab: "tab", " ": "space", Backspace: "backspace", Delete: "delete", Home: "home", End: "end", PageUp: "pageup", PageDown: "pagedown", Insert: "insert" };

class Term {
  constructor(element) {
    this.element = element;
    this.demo = data.demos[element.dataset.demo];
    this.canvas = $("canvas", element);
    this.frame = 0;
    this.time = 0;
    this.tile = !!element.closest(".tile");
    this.playing = !still.matches;
    if (!this.tile && this.demo.inputs) this.explore();
    else if (!this.tile && this.demo.frames.length > 1) this.player();
    const at = +element.dataset.at;
    if (this.tile && !this.demo.inputs) this.time = at || (this.demo.length || 0) * .6;
    else if (at) this.frame = at;
    if (!this.playing && !this.tile && !this.demo.inputs) this.time = this.demo.length || 0;
  }

  show(frame) {
    if (!this.context) {
      const scale = Math.min(3, Math.max(2, Math.ceil(window.devicePixelRatio || 1)));
      this.canvas.width = this.demo.cols * CW * scale;
      this.canvas.height = this.demo.rows * CH * scale;
      this.context = this.canvas.getContext("2d");
      this.context.scale(scale, scale);
      this.drawn = [];
    }
    const [, lines, images] = this.demo.frames[frame];
    const old = this.drawn;
    for (let y = 0; y < lines.length; y++) {
      if (images || this.hadImages || old[y] !== lines[y]) drawLine(this.context, this.demo, this.demo.lines[lines[y]], y);
    }
    this.hadImages = !!images;
    for (const [x, y, cols, rows, index] of images || []) {
      const image = this.image(index, frame);
      if (image) this.context.drawImage(image, (x - 1) * CW, (y - 1) * CH, cols * CW, rows * CH);
    }
    this.drawn = lines;
    this.frame = frame;
    if (!this.tile && (this.demo.inputs || !this.described)) {
      this.described = true;
      const text = lines.map(l => this.demo.lines[l].filter((_, i) => i % 2).join("").replace(/[^\p{L}\p{N}\p{P}\p{Z}$+<=>^`|~]/gu, " ").trim()).filter(Boolean).join("\n");
      this.canvas.setAttribute("aria-label", "Terminal: " + (text || "a picture"));
    }
  }

  image(index, frame) {
    this.images ||= [];
    if (!this.images[index]) {
      const image = this.images[index] = new Image();
      image.onload = () => { image.ready = true; if (this.frame === frame) this.show(frame); };
      image.src = this.demo.pixels[index];
    }
    return this.images[index].ready && this.images[index];
  }

  release() { // pages that are not open need no pictures in memory
    if (this.context) { this.canvas.width = this.canvas.height = 0; this.context = null; }
  }

  controls(html) {
    const pad = document.createElement("div");
    pad.className = "pad";
    pad.innerHTML = html;
    this.element.append(pad);
    return pad;
  }

  player() {
    const pad = this.controls('<button type="button"></button><input class="seek" type="range" min="0" max="1000" aria-label="Time">' + (this.demo.labels ? '<span class="now"></span>' : ""));
    this.button = $("button", pad); this.seek = $("input", pad); this.now = $(".now", pad);
    const name = () => { this.button.textContent = this.playing ? "Pause" : "Play"; };
    name();
    this.button.onclick = () => { this.playing = !this.playing; if (this.playing && this.time >= this.demo.length) this.time = 0; name(); };
    this.seek.oninput = () => { this.playing = false; name(); this.time = this.seek.value / 1000 * this.demo.length; this.at(); };
  }

  at() {
    const frames = this.demo.frames;
    let i = this.frame < frames.length && frames[this.frame][0] <= this.time ? this.frame : 0;
    while (i + 1 < frames.length && frames[i + 1][0] <= this.time) i++;
    if (i !== this.frame || !this.context) this.show(i);
    if (this.seek) this.seek.value = this.time / this.demo.length * 1000;
    if (this.now) {
      let last = null;
      for (const label of this.demo.labels) if (label[0] <= this.time && this.time < label[0] + .9) last = label[1];
      if (last !== this.label) {
        this.label = last;
        this.now.classList.toggle("on", !!last);
        if (last) this.now.textContent = keyName(last);
      }
    }
  }

  tick(dt) {
    if (!this.playing || this.demo.inputs || this.demo.frames.length < 2) return;
    this.time += dt;
    if (this.time > this.demo.length) this.time = 0;
    this.at();
  }

  explore() {
    const inputs = this.demo.inputs, keys = inputs.filter(i => !i.startsWith("click("));
    const clicks = keys.length < inputs.length;
    const used = key => { const n = inputs.indexOf(key); return this.demo.edges.some((e, i) => e[n] !== i); };
    const pad = this.controls(`<span class="row">${keys.filter(used).map(k => `<button type="button" data-key="${k.replace(/"/g, "&quot;")}">${keyName(k)}</button>`).join("")}<span class="hint">${clicks ? (keys.length ? "or click the picture" : "Click the picture") : ""}</span></span><button type="button" data-key="">Reset</button>`);
    pad.onclick = e => { const b = e.target.closest("button"); if (b) b.dataset.key ? this.press(b.dataset.key) : this.show(0); };
    this.pad = pad;
    this.element.tabIndex = 0;
    this.element.setAttribute("role", "group");
    this.element.setAttribute("aria-label", "An example that you can use");
    this.regions = inputs.map(i => i.match(/^click\((\d+),(\d+),(\d+),(\d+)\)/)).map(m => m && m.slice(1).map(Number));
    this.element.onkeydown = e => {
      if (e.target !== this.element || e.metaKey) return;
      let key = KEYS[e.key] || e.key;
      if (e.altKey) key = "alt+" + key;
      if (e.shiftKey && key.length > 1) key = "shift+" + key;
      if (e.ctrlKey) key = "ctrl+" + key.toLowerCase();
      if (!inputs.includes(key)) key = `"${e.key}"`;
      if (!inputs.includes(key)) return;
      if (/tab$/.test(key) && !this.clicked) return; // Tab leaves, unless the mouse chose the example
      e.preventDefault(); e.stopPropagation();
      this.press(key);
    };
    this.element.onpointerdown = e => { if (!e.target.closest("button")) this.clicked = true; };
    this.element.onblur = () => { this.clicked = false; };
    this.canvas.onmousemove = e => { this.canvas.style.cursor = this.region(e) >= 0 ? "pointer" : ""; };
    this.canvas.onclick = e => {
      const n = this.region(e);
      if (n >= 0) this.follow(n);
    };
  }

  region(e) {
    const box = this.canvas.getBoundingClientRect();
    const x = Math.floor((e.clientX - box.left) / box.width * this.demo.cols) + 1, y = Math.floor((e.clientY - box.top) / box.height * this.demo.rows) + 1;
    const fits = this.regions.map((r, n) => r && x >= r[0] && x < r[0] + r[2] && y >= r[1] && y < r[1] + r[3] ? n : -1).filter(n => n >= 0);
    const leads = fits.find(n => this.demo.edges[this.frame][n] !== this.frame);
    return leads !== undefined ? leads : fits.length ? fits[0] : -1;
  }

  press(key) {
    const button = $$("button", this.pad).find(b => b.dataset.key === key);
    if (button) { button.classList.add("hit"); setTimeout(() => button.classList.remove("hit"), 130); }
    this.follow(this.demo.inputs.indexOf(key));
  }

  follow(n) { this.show(this.demo.edges[this.frame][n]); }
}

const seen = new Set();
const watcher = new IntersectionObserver(entries => {
  for (const { target, isIntersecting } of entries) {
    let term = terms.get(target);
    if (!isIntersecting) { seen.delete(term); continue; }
    if (!term) terms.set(target, term = new Term(target));
    seen.add(term);
    if (!term.context) term.demo.inputs ? term.show(term.frame) : term.at();
  }
  run();
}, { rootMargin: "120px" });

let running = false, last = 0;
function run() {
  if (running || ![...seen].some(t => t.demo.frames.length > 1 && !t.demo.inputs)) return;
  running = true;
  last = performance.now();
  requestAnimationFrame(function step(now) {
    const dt = Math.min(.1, (now - last) / 1000);
    last = now;
    for (const term of seen) term.tick(dt);
    running = [...seen].some(t => t.demo.frames.length > 1 && !t.demo.inputs);
    if (running) requestAnimationFrame(step);
  });
}

// Pages ----------------------------------------------------------------------------------------------

let page = null;
const navLinks = new Map($$("#nav a").map(a => [a.hash.slice(1), a]));

function open() {
  const hash = decodeURIComponent(location.hash.slice(1)) || "welcome";
  if (hash === "main") return;
  const target = document.getElementById(hash) || document.getElementById(hash.split("/")[0]) || document.getElementById("welcome");
  const article = target.closest("article");
  const fresh = article !== page;
  if (fresh) {
    if (page) {
      page.classList.remove("on");
      for (const el of $$(".term", page)) { watcher.unobserve(el); const t = terms.get(el); if (t) { seen.delete(t); t.release(); } }
    }
    page = article;
    page.classList.add("on");
    document.title = page.id === "welcome" ? "Cursed" : page.dataset.title + " · Cursed";
    for (const [id, link] of navLinks) {
      if (id === page.id) {
        link.setAttribute("aria-current", "page");
        link.closest("details").open = true;
        const nav = $("#nav"), box = link.getBoundingClientRect(), frame = nav.getBoundingClientRect();
        if (box.top < frame.top || box.bottom > frame.bottom) nav.scrollTop += box.top - frame.top - frame.height / 2;
      } else link.removeAttribute("aria-current");
    }
    if (data) watch();
  }
  closeNav();
  for (let d = target.closest("details"); d; d = d.parentElement.closest("details")) d.open = true;
  if (target === article) scrollTo(0, 0);
  else target.scrollIntoView();
  if (fresh) $("#main").focus({ preventScroll: true });
  spy();
}
function watch() { for (const el of $$(".term", page)) watcher.observe(el); }

function spy() {
  const links = $$(".toc a", page);
  if (!links.length) return;
  let here = links[0];
  for (const link of links) {
    const heading = document.getElementById(link.hash.slice(1));
    if (heading && heading.getBoundingClientRect().top < 140) here = link;
  }
  for (const link of links) link.classList.toggle("here", link === here);
}
addEventListener("scroll", spy, { passive: true });
addEventListener("hashchange", open);

const menu = $(".menu");
function closeNav() { document.body.classList.remove("nav-open"); menu.setAttribute("aria-expanded", "false"); }
menu.onclick = () => menu.setAttribute("aria-expanded", document.body.classList.toggle("nav-open"));
$(".shade").onclick = closeNav;
$("#nav").onclick = e => { if (e.target.closest("a")) closeNav(); };

$(".theme").onclick = () => {
  const root = document.documentElement;
  const dark = root.dataset.theme ? root.dataset.theme === "dark" : !matchMedia("(prefers-color-scheme: light)").matches;
  root.dataset.theme = dark ? "light" : "dark";
  try { localStorage.setItem("cursed-theme", root.dataset.theme); } catch (e) { /* private window */ }
};

// Copying, tabs, long code ----------------------------------------------------------------------------

function indent(code) { return code.split("\n").map(line => line && "  " + line).join("\n"); }
async function copy(text, button) {
  let ok = true;
  try { await navigator.clipboard.writeText(text); } catch (e) {
    const area = document.createElement("textarea");
    area.value = text; document.body.append(area); area.select();
    ok = document.execCommand("copy"); area.remove();
  }
  const label = button.textContent;
  $(".say").textContent = ok ? "Copied" : "Could not copy";
  if (!button.dataset.busy) {
    button.dataset.busy = "1";
    button.textContent = ok ? "Copied" : "Select and copy it by hand";
    setTimeout(() => { button.textContent = label; delete button.dataset.busy; }, 1300);
  }
}
document.addEventListener("click", e => {
  const button = e.target.closest("button");
  if (!button) return;
  if (button.classList.contains("copy")) {
    let text = $("code", button.closest(".code")).textContent;
    if (button.dataset.copy === "full") text = `local tui = require("cursed")\n\nfunction tui.draw()\n${indent(text.trimEnd())}\nend\n\nfunction tui.keypressed(key)\n  if key == "escape" then tui.event.quit() end\nend\n\ntui.run()\n`;
    copy(text, button);
  } else if (button.classList.contains("more")) button.closest(".code").classList.add("open");
  else if (button.dataset.name) copy(`"${button.dataset.name}"`, button.appendChild(document.createElement("span")) && button.lastChild);
  else if (button.getAttribute("role") === "tab") {
    const figure = button.closest("figure"), tabs = $$("[role=tab]", figure), panels = $$("[role=tabpanel]", figure);
    tabs.forEach((tab, i) => { tab.setAttribute("aria-selected", tab === button); panels[i].hidden = tab !== button; });
  }
});

// Hints over code ------------------------------------------------------------------------------------

const tip = $(".popover");
function showTip(e) {
  const el = e.target.closest && e.target.closest("[data-api], [data-tip]");
  if (!el || !data) { tip.hidden = true; return; }
  tip.textContent = "";
  const code = document.createElement("code");
  if (el.dataset.tip) { code.textContent = el.dataset.tip; tip.append(code); }
  else {
    const [, signature, text] = data.api[el.dataset.api];
    code.textContent = signature;
    tip.append(code, text);
  }
  tip.hidden = false;
  const box = el.getBoundingClientRect(), size = tip.getBoundingClientRect();
  tip.style.left = Math.max(12, Math.min(box.left, innerWidth - size.width - 12)) + "px";
  tip.style.top = (box.top - size.height - 8 > 62 ? box.top - size.height - 8 : box.bottom + 8) + "px";
}
if (matchMedia("(hover: hover)").matches) document.addEventListener("mouseover", showTip);
document.addEventListener("focusin", showTip);
document.addEventListener("scroll", () => { tip.hidden = true; }, { passive: true, capture: true });

// Search ---------------------------------------------------------------------------------------------

const dialog = $("dialog.search"), field = $("input", dialog), list = $("#results");
let chosen = 0;
function score(entry, words) {
  const name = entry[0].toLowerCase(), short = name.replace(/\(.*$/, ""), bare = short.split(/[.:]/).pop();
  let sum = entry[2] === "API" ? 0 : 3;
  if (entry[1].indexOf("/") < 0) sum += 5;
  if (entry[1].startsWith("raw/")) sum -= 3;
  for (const word of words) {
    if (bare === word || short === word) sum += 40;
    else if (bare.startsWith(word)) sum += 22;
    else if (short.split(/[^a-z0-9]+/).some(w => w.startsWith(word))) sum += 16;
    else if (short.includes(word)) sum += 10;
    else if (entry[3].toLowerCase().includes(word)) sum += 4;
    else if (entry[2].toLowerCase().includes(word)) sum += 2;
    else if (entry[4] && (" " + entry[4]).includes(" " + word)) sum += 1;
    else return 0;
  }
  return sum - name.length / 60;
}
function find() {
  if (!data) return;
  const words = field.value.toLowerCase().trim().split(/\s+/).filter(Boolean);
  const hits = words.length
    ? data.search.map(entry => [score(entry, words), entry]).filter(h => h[0] > 0).sort((a, b) => b[0] - a[0]).slice(0, 40).map(h => h[1])
    : data.search.filter(entry => entry[1].indexOf("/") < 0).slice(0, 14);
  chosen = 0;
  list.textContent = "";
  hits.forEach((entry, i) => {
    const li = document.createElement("li"), a = document.createElement("a"), name = document.createElement("span"), place = document.createElement("small");
    li.setAttribute("role", "option"); li.id = "hit" + i;
    a.href = "#" + entry[1]; a.tabIndex = -1;
    name.textContent = entry[0]; place.textContent = entry[2];
    if (entry[2] === "API") name.className = "sig";
    a.append(name, place);
    if (entry[3]) { const p = document.createElement("p"); p.textContent = entry[3]; a.append(p); }
    li.append(a); list.append(li);
  });
  if (!hits.length) { const li = document.createElement("li"); li.className = "none"; li.textContent = "Nothing has all of these words. Try fewer of them."; list.append(li); }
  mark();
}
function mark() {
  const items = $$("[role=option]", list);
  items.forEach((li, i) => li.setAttribute("aria-selected", i === chosen));
  if (items[chosen]) { items[chosen].scrollIntoView({ block: "nearest" }); field.setAttribute("aria-activedescendant", "hit" + chosen); }
}
function search() { if (dialog.open) return; dialog.showModal(); field.value = ""; find(); }
$(".find").onclick = search;
field.oninput = find;
dialog.onclick = e => { if (e.target === dialog || e.target.closest("a")) dialog.close(); };
field.onkeydown = e => {
  const count = $$("[role=option]", list).length;
  if (e.key === "Escape") { e.preventDefault(); dialog.close(); }
  if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); chosen = (chosen + (e.key === "ArrowDown" ? 1 : count - 1)) % Math.max(count, 1); mark(); }
  else if (e.key === "Enter") { const link = $("[aria-selected=true] a", list); if (link) link.click(); }
};
document.addEventListener("keydown", e => {
  if (e.key === "Escape") closeNav();
  if ((e.key === "k" && (e.ctrlKey || e.metaKey)) || (e.key === "/" && !/^(INPUT|TEXTAREA)$/.test(e.target.tagName))) { e.preventDefault(); search(); }
});

// Start ----------------------------------------------------------------------------------------------

open();
(async () => {
  const packed = Uint8Array.from(atob($("#data").textContent), c => c.charCodeAt(0));
  const stream = new Blob([packed]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
  const loaded = JSON.parse(await new Response(stream).text());
  loaded.octants.forEach((glyph, mask) => octants.set(glyph, mask));
  await Promise.race([Promise.all(["400", "700"].map(w => document.fonts.load(w + " 15px JetBrains"))), new Promise(r => setTimeout(r, 1500))]);
  data = loaded;
  watch();
  if (dialog.open) find();
})().catch(() => {
  for (const el of $$(".term")) el.textContent = "This browser is too old to show the recordings. The code still works.";
});
