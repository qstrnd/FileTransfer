"use strict";
// The page a visitor sees. Everything that came from another person (names,
// messages, file names) is added as text, never as HTML.

const setup = JSON.parse(document.getElementById("setup").textContent);
const app = document.getElementById("app");
const picker = document.getElementById("picker");
const folderPicker = document.getElementById("folder");
const language = document.documentElement.lang;
const isMac = /Mac|iPhone|iPad/.test(navigator.platform);
const isTouch = matchMedia("(pointer: coarse)").matches;
// Only Apple's devices open iPhone photos (HEIC) without help.
let savesAsJPEG = !isMac;
try { savesAsJPEG = (localStorage.getItem("jpeg") || String(savesAsJPEG)) === "true"; } catch { /* no storage in this browser */ }

let host = { emoji: "📲", name: "" }; // known once the visitor is in
let state = null;      // the last answer of /api/state
let screen = "";       // which full page is showing
let hasJoined = false;
let uploads = [];
const drawnDays = new Map();

function t(key, values = {}) {
  const all = { name: host.name, ...values };
  return (setup.strings[key] || key).replace(/\{(\w+)\}/g, (whole, name) => (name in all ? all[name] : whole));
}

// el("button.primary", { onclick }, child, "text", ...)
function el(spec, props, ...children) {
  const [tag, ...classes] = spec.split(".");
  const node = document.createElement(tag);
  if (classes.length) node.className = classes.join(" ");
  for (const [key, value] of Object.entries(props || {})) {
    if (key.startsWith("aria-") || key === "datetime") node.setAttribute(key, value); else node[key] = value;
  }
  node.append(...children.filter((child) => child !== null && child !== undefined));
  return node;
}

const icons = {
  up: "M12 16V4M7 9l5-5 5 5M5 20h14", down: "M12 4v11M7 11l5 5 5-5M5 20h14",
  text: "M4 5h16v11H10l-4 4v-4H4z", file: "M7 3h7l4 4v14H7zM14 3v4h4",
  copy: "M8 10a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-8a2 2 0 0 1-2-2zM16 8V5a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h2",
  pen: "M4 20l1-4L16 5l3 3L8 19z", close: "M6 6l12 12M18 6L6 18", check: "M5 12l5 5 9-10",
  received: "M17 7L7 17M7 9v8h8", sent: "M7 17L17 7M9 7h8v8", play: "M8 5l11 7-11 7z",
  back: "M15 5l-7 7 7 7", forward: "M9 5l7 7-7 7",
};
function icon(name, size = 22, flips = false) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("width", size);
  svg.setAttribute("height", size);
  svg.setAttribute("aria-hidden", "true");
  if (flips) svg.setAttribute("class", "flip");
  const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
  path.setAttribute("d", icons[name]);
  svg.append(path);
  return svg;
}

let toastTimer;
function toast(text) {
  const box = document.getElementById("toast");
  box.textContent = text;
  box.classList.add("shown");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => box.classList.remove("shown"), 2500);
}

// ---- Dates and sizes, in the visitor's language ----

const relative = new Intl.RelativeTimeFormat(language, { numeric: "auto", style: "short" });
const clock = new Intl.DateTimeFormat(language, { hour: "numeric", minute: "2-digit" });
const longDate = new Intl.DateTimeFormat(language, { day: "numeric", month: "long", year: "numeric" });

function startOfDay(time) { const day = new Date(time); day.setHours(0, 0, 0, 0); return day.getTime(); }
function dayTitle(day) {
  const days = Math.round((startOfDay(Date.now()) - day) / 86400000);
  return days <= 1 ? new Intl.RelativeTimeFormat(language, { numeric: "auto" }).format(-days, "day") : longDate.format(day);
}
function timeTitle(time) {
  const minutes = Math.floor((Date.now() - time) / 60000);
  if (minutes < 1) return relative.format(0, "second");
  return minutes < 60 ? relative.format(-minutes, "minute") : clock.format(time);
}
function bytes(count) {
  const units = ["byte", "kilobyte", "megabyte", "gigabyte"];
  let unit = 0;
  while (count >= 1000 && unit < 3) { count /= 1000; unit += 1; }
  return new Intl.NumberFormat(language, {
    style: "unit", unit: units[unit], unitDisplay: "short", maximumFractionDigits: count < 10 && unit > 1 ? 1 : 0,
  }).format(count);
}
function duration(seconds) {
  const isLong = seconds > 90;
  return new Intl.NumberFormat(language, { style: "unit", unit: isLong ? "minute" : "second", unitDisplay: "long" })
    .format(isLong ? Math.ceil(seconds / 60) : seconds);
}

// ---- Talking to the device ----

async function request(path, options = {}, seconds = 25) {
  const stop = new AbortController();
  const timer = setTimeout(() => stop.abort(), seconds * 1000);
  try {
    return await fetch(path, { cache: "no-store", ...options, signal: stop.signal });
  } finally {
    clearTimeout(timer);
  }
}
const post = (path, body) => request(path, { method: "POST", body: JSON.stringify(body || {}) });
const pause = (ms) => new Promise((done) => setTimeout(done, ms));

async function join(secret) {
  const answer = await post("/api/join", { ...secret, touch: navigator.maxTouchPoints > 1 });
  if (answer.ok) return null;
  return answer.json().catch(() => ({ error: "code" }));
}

async function follow() {
  let failures = 0;
  while (true) {
    try {
      const since = state ? "?since=" + encodeURIComponent(state.version) : "";
      const answer = await request("/api/state" + since);
      if (answer.status === 401) {
        const { ended } = await answer.json().catch(() => ({}));
        return ended || hasJoined ? showEnded() : showCode();
      }
      if (!answer.ok) throw new Error("status " + answer.status);
      const isNew = !hasJoined || screen !== "home";
      state = await answer.json();
      hasJoined = true;
      failures = 0;
      host = state.host;
      if (isNew) showHome();
      announce();
      drawEntries();
    } catch (error) {
      failures += 1;
      // One lost request is nothing; a page that never loaded shows right away.
      if (failures > 1 || !hasJoined) showAway();
      await pause(failures > 1 ? 2000 : 500);
      // Whatever changed meanwhile is worth fetching at once.
      if (state) state.version = "";
    }
  }
}

// New things while the page is in the background count up in its title.
let seen = null;
function announce() {
  const received = state.entries.filter((entry) => entry.isReceived).map((entry) => entry.id);
  if (!seen || !document.hidden) seen = new Set(received);
  const news = received.filter((id) => !seen.has(id)).length;
  document.title = (news ? `(${news}) ` : "") + `${host.emoji} ${host.name}`;
}
document.addEventListener("visibilitychange", () => { if (!document.hidden && state) announce(); });

addEventListener("pagehide", () => { if (hasJoined) navigator.sendBeacon("/api/leave"); });

// ---- Full pages ----

function showMessage(name, ...children) {
  if (screen === name) return;
  screen = name;
  app.replaceChildren(el("section.message." + name, null, ...children));
}

function showCode() {
  const error = el("p.error", { role: "alert" });
  const input = el("input.code", {
    type: "text", inputMode: "numeric", autocomplete: "one-time-code", maxLength: 4, "aria-label": t("enterCode"),
  });
  input.oninput = async () => {
    // Digits typed on an Arabic or Persian keyboard count too.
    input.value = input.value.replace(/[٠-٩]/g, (d) => d.charCodeAt(0) - 0x660).replace(/[۰-۹]/g, (d) => d.charCodeAt(0) - 0x6f0).replace(/\D/g, "");
    if (input.value.length < 4) return;
    input.disabled = true;
    try {
      const refusal = await join({ code: input.value });
      if (!refusal) return follow();
      error.textContent = refusal.error === "locked" ? t("locked", { time: duration(refusal.seconds) }) : t("wrongCode");
    } catch { error.textContent = t("reconnecting"); }
    input.disabled = false;
    input.value = "";
    input.focus();
  };
  showMessage("enter", el("div.avatar.big", null, host.emoji), el("h1", null, t("enterCode")), el("p", null, t("codeHint")), input, error);
  input.focus();
}

function showAway() {
  showMessage("away", el("div.avatar.big", null, host.emoji), el("h1", null, t(hasJoined ? "away" : "awayUnnamed")), el("p", null, t("awayHint")), el("p.note", null, t("reconnecting")));
}

function showEnded() {
  hasJoined = false;
  for (const upload of uploads) upload.cancel();
  document.querySelectorAll("dialog").forEach((dialog) => dialog.close());
  showMessage("ended", el("div.avatar.big.check", null, icon("check", 52)), el("h1", null, t("ended")), el("p", null, t("endedHint")));
}

// ---- The history ----

function showHome() {
  screen = "home";
  drawnDays.clear();
  const send = el("section.send", null,
    el("div", { id: "uploads" }),
    el("div.zone", null,
      el("div.wide", null, icon("up", 48), el("b", null, t("drop")), el("span", null, t("paste", { keys: isMac ? "⌘V" : "Ctrl+V" }))),
      el("div.buttons", null,
        el("button.button.primary", { onclick: () => picker.click() }, icon("up", 20), t("sendFiles")),
        el("button.button", { onclick: writeText }, icon("text", 20), t("text"))),
      isTouch ? null : el("button.link", { onclick: () => folderPicker.click() }, t("sendFolder"))));
  app.replaceChildren(
    el("header", null,
      el("div.avatar", null, host.emoji),
      el("div.who", null, el("h1", { id: "host" }, host.name), el("div.state", null, t("connected"))),
      el("button.me", { id: "me", onclick: editName, "aria-label": t("yourName") })),
    el("div.columns", null, el("section.history", { id: "history" }), send));
  drawUploads();
}

function drawEntries() {
  document.getElementById("host").textContent = host.name;
  document.getElementById("me").replaceChildren(el("span.emoji", null, state.me.emoji), el("span.name", null, state.me.name), icon("pen", 15));
  const history = document.getElementById("history");
  if (!state.entries.length) {
    drawnDays.clear();
    history.className = "empty";
    history.replaceChildren(icon("down", 36), el("p", null, t("empty")), el("p.network", null, t("network")));
    return;
  }
  history.className = "history";
  // Rows that haven't changed stay in place, so pictures don't flicker and
  // the scroll position holds.
  const days = new Map();
  for (const entry of state.entries) {
    const day = startOfDay(entry.date);
    if (!days.has(day)) days.set(day, []);
    days.get(day).push(entry);
  }
  const cards = [...days].map(([day, entries]) => {
    const card = drawnDays.get(day) || { node: el("section.day"), rows: new Map() };
    const rows = new Map(entries.map((entry) => [entry.id, card.rows.get(entry.id) || row(entry)]));
    card.rows = rows;
    drawnDays.set(day, card);
    const wanted = [...rows.values()];
    const shown = [...card.node.querySelectorAll(":scope > .row")];
    if (wanted.length !== shown.length || wanted.some((node, index) => node !== shown[index])) {
      card.node.replaceChildren(el("h2", null, dayTitle(day)), ...wanted);
    }
    return card.node;
  });
  for (const day of drawnDays.keys()) if (!days.has(day)) drawnDays.delete(day);
  if (cards.length !== history.children.length || cards.some((node, index) => node !== history.children[index])) history.replaceChildren(...cards);
  drawTimes();
}

function drawTimes() {
  document.querySelectorAll("time").forEach((node) => { node.textContent = timeTitle(Number(node.dataset.time)); });
}
setInterval(drawTimes, 30000);

function row(entry) {
  const time = el("time", { datetime: new Date(entry.date).toISOString() });
  time.dataset.time = entry.date;
  const content = { text: said, photos: photos, files: files }[entry.kind](entry);
  return el("article.row", null,
    el("div.avatar.small", null, entry.emoji),
    el("div.content", null,
      el("div.top", null,
        el(entry.isReceived ? "span.pill" : "span.pill.sent", null, icon(entry.isReceived ? "received" : "sent", 14), t(entry.isReceived ? "received" : "sent")),
        time),
      ...content));
}

function said(entry) {
  const text = entry.text;
  const isLink = /^https?:\/\/\S+$/i.test(text);
  return [el("div.said", null,
    el("p", null, isLink ? el("a", { href: text, target: "_blank", rel: "noopener noreferrer" }, text) : text),
    el("button.icon-button", { onclick: () => copy(text), "aria-label": t("copy") }, icon("copy", 20)))];
}

function copy(text) {
  // navigator.clipboard needs https, which a local page can't have.
  const field = el("textarea", { value: text, readOnly: true });
  field.style.position = "fixed";
  field.style.opacity = "0";
  document.body.append(field);
  field.select();
  field.setSelectionRange(0, text.length);
  const isCopied = document.execCommand("copy");
  field.remove();
  if (isCopied) toast(t("copied"));
}

const address = (kind, entry, index) => `/api/${kind}/${entry.id}` + (index === undefined ? "" : `/${index}`);
const isViewable = (file) => file.isVideo || /\.(hei[cf]|jpe?g|png|gif|webp|tiff?)$/i.test(file.name);
const isHEIC = (file) => /\.hei[cf]$/i.test(file.name);
// Where a file is saved from, and how large it is, if known before converting.
function source(entry, index) {
  const files = index === undefined ? entry.files : [entry.files[index]];
  const converts = savesAsJPEG && files.some(isHEIC);
  return {
    href: address(index === undefined ? "zip" : "file", entry, index) + (converts ? "?as=jpeg" : ""),
    size: converts ? "" : `, ${bytes(files.reduce((sum, file) => sum + file.size, 0))}`,
  };
}
function chooseFormat(entry) {
  if (!entry.isReceived || !entry.files.some(isHEIC)) return null;
  const box = el("input", { type: "checkbox", checked: savesAsJPEG });
  box.onchange = () => {
    savesAsJPEG = box.checked;
    try { localStorage.setItem("jpeg", savesAsJPEG); } catch { /* lasts until the page closes */ }
    // Every button leads to the other format now.
    drawnDays.clear();
    drawEntries();
  };
  return el("label.format", null, box, t("asJPEG"));
}
function downloadAll(entry) {
  const { href, size } = source(entry, entry.files.length === 1 ? 0 : undefined);
  // What this visitor sent is there for reference; it already has the files.
  return el(entry.isReceived ? "a.button.primary.small" : "a.button.small", { href, download: "" }, icon("down", 20), t(entry.files.length === 1 ? "download" : "downloadAll") + size);
}

function photos(entry) {
  const shown = entry.files.slice(0, 4);
  const hidden = entry.files.length - shown.length;
  const layout = { 2: ".two", 3: ".three" }[entry.files.length] || "";
  return [
    el("div.photos" + layout, null, ...shown.map((file, index) => {
      const isLast = index === 3 && hidden > 0;
      const image = el("img", { src: address("thumb", entry, index), alt: "", loading: "lazy" });
      image.onerror = () => image.remove();
      return el("button.photo", { onclick: () => view(entry, index), "aria-label": file.name }, image,
        isLast ? el("span.over", null, `+${hidden}`) : file.isVideo ? el("span.over", null, icon("play", 36)) : null);
    })),
    downloadAll(entry),
    chooseFormat(entry),
  ].filter(Boolean);
}

function files(entry) {
  const list = entry.files.map((file, index) => el("div.file", null, icon("file", 28),
    el(isViewable(file) ? "button.name" : "div", isViewable(file) ? { onclick: () => view(entry, index) } : null,
      el("b", null, file.name), el("span", null, bytes(file.size))),
    el("a.icon-button", { href: source(entry, index).href, download: "", "aria-label": `${t("download")} ${file.name}` }, icon("down"))));
  if (list.length > 10) {
    const rest = list.splice(8);
    const more = el("button.button.small", null, `+${rest.length}`);
    more.onclick = () => more.replaceWith(...rest);
    list.push(more);
  }
  if (entry.files.length > 1) list.push(downloadAll(entry));
  return [...list, chooseFormat(entry)].filter(Boolean);
}

// The small picture is there at once; the sharp one replaces it when it's loaded.
function picture(entry, index) {
  const image = el("img", { src: address("thumb", entry, index), alt: entry.files[index].name });
  const sharp = new Image();
  sharp.onload = () => { image.src = sharp.src; };
  sharp.src = address("preview", entry, index);
  return image;
}
function video(entry, index) {
  const player = el("video", { controls: true, playsInline: true, autoplay: true, poster: address("thumb", entry, index) });
  // A browser that can't play iPhone videos shows the still; saving works.
  player.onerror = () => player.replaceWith(el("img", { src: address("thumb", entry, index), alt: entry.files[index].name }));
  player.src = address("file", entry, index) + "?play=1";
  return player;
}

function view(entry, first) {
  const dialog = el("dialog.viewer");
  // Among documents, only the pictures.
  const shown = entry.files.map((_, index) => index).filter((index) => entry.kind === "photos" || isViewable(entry.files[index]));
  let position = 0;
  const show = (next) => {
    position = (next + shown.length) % shown.length;
    const index = shown[position];
    const file = entry.files[index];
    dialog.replaceChildren(
      el("header", null,
        el("button.icon-button", { onclick: () => dialog.close(), "aria-label": t("close") }, icon("close")),
        el("b", null, file.name),
        el("a.icon-button", { href: source(entry, index).href, download: "", "aria-label": `${t("download")} ${file.name}` }, icon("down"))),
      file.isVideo ? video(entry, index) : picture(entry, index));
    if (shown.length > 1) {
      dialog.append(el("footer", null,
        el("button.icon-button", { onclick: () => show(position - 1), "aria-label": t("previous") }, icon("back", 22, true)),
        el("span", null, `${position + 1} / ${shown.length}`),
        el("button.icon-button", { onclick: () => show(position + 1), "aria-label": t("next") }, icon("forward", 22, true))));
    }
  };
  dialog.onkeydown = (event) => {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
    if (step) show(position + (document.documentElement.dir === "rtl" ? -step : step));
  };
  show(shown.indexOf(first));
  open(dialog);
}

// ---- Sending ----

function open(dialog) {
  dialog.addEventListener("close", () => dialog.remove());
  document.body.append(dialog);
  dialog.showModal();
}

function ask(title, field, hint, action, send) {
  const dialog = el("dialog");
  const form = el("form", { method: "dialog" },
    el("label", { htmlFor: "field" }, title), field, hint ? el("p", null, hint) : null,
    el("div.buttons", null,
      el("button.button", { type: "button", onclick: () => dialog.close() }, t("cancel")),
      el("button.button.primary", { type: "submit" }, action)));
  field.id = "field";
  form.onsubmit = async (event) => {
    event.preventDefault();
    const value = field.value.trim();
    if (!value) return;
    const isSent = await send(value).then((answer) => answer.ok, () => false);
    if (isSent) dialog.close(); else toast(t("failed", { name: title }));
  };
  dialog.append(form);
  open(dialog);
  field.focus();
}
function writeText() {
  ask(t("text"), el("textarea", { maxLength: 20000 }), null, t("send"), (text) => post("/api/text", { text }));
}
function editName() {
  ask(t("yourName"), el("input", { type: "text", value: state.me.name, maxLength: 24 }), t("nameHint"), t("save"), (name) => post("/api/name", { name }));
}

picker.onchange = () => { sendFiles([...picker.files]); picker.value = ""; };
folderPicker.onchange = () => { sendFiles([...folderPicker.files].filter(isVisible)); folderPicker.value = ""; };

// Folders come with files nobody means to send, like .DS_Store.
const isVisible = (file) => !file.name.startsWith(".") && file.name !== "Thumbs.db" && file.name !== "desktop.ini";
const filesAtOnce = 4;
const filesPerUpload = 5000;

function sendFiles(list) {
  if (!list.length || screen !== "home") return;
  for (let start = 0; start < list.length; start += filesPerUpload) begin(list.slice(start, start + filesPerUpload));
}

function begin(list) {
  // Photos and videos can go to the device's photo library.
  // Not every browser knows the type of an iPhone's photos.
  const isMedia = list.every((file) => /^(image|video)\//.test(file.type)
    || (/^$|octet-stream/.test(file.type) && /\.(hei[cf]|jpe?g|png|mov|mp4)$/i.test(file.name)));
  const id = [...crypto.getRandomValues(new Uint8Array(12))].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  const upload = {
    files: list, total: list.reduce((sum, file) => sum + file.size, 0), sent: list.map(() => 0),
    done: new Set(), active: new Set(), requests: new Set(), isWaiting: false, isCancelled: false,
  };
  const stop = () => {
    upload.isCancelled = true;
    for (const each of upload.requests) each.abort();
    uploads = uploads.filter((other) => other !== upload);
    drawUploads();
  };
  upload.cancel = () => {
    stop();
    post("/api/cancel?transfer=" + id).catch(() => {});
  };
  const place = (index) => `transfer=${id}&index=${index}`;

  // What the device has of a file, or null while it can't be reached.
  async function progress(index) {
    const answer = await request("/api/upload?" + place(index), {}, 8).catch(() => null);
    if (answer && answer.status === 401) stop();
    return answer && answer.ok ? answer.json() : null;
  }

  async function sendOne(index) {
    const file = list[index];
    // Not URLSearchParams, which writes a space as "+": the server keeps a
    // plus sign as it is, since file names can have one.
    const query = `${place(index)}&total=${list.length}&photos=${isMedia ? 1 : 0}&name=${encodeURIComponent(file.name)}`;
    let offset = 0;
    let refusals = 0;
    while (!upload.isCancelled) {
      const status = await put(`/api/upload?${query}&offset=${offset}`, file, offset, index, upload);
      if (upload.isCancelled || status === 204) return;
      if (status === 413) { toast(t("tooLarge")); return upload.cancel(); }
      // The connection broke. Continue with what's missing once the device
      // answers again, however long that takes.
      let known = null;
      while (!upload.isCancelled && !(known = await progress(index))) {
        upload.isWaiting = true;
        drawUploads();
        await pause(2000);
      }
      upload.isWaiting = false;
      if (upload.isCancelled || known.isDone) return;
      if (!known.isKnown && upload.done.size) {
        // It has given up on this upload, so its other files are gone too.
        stop();
        return begin(list);
      }
      refusals = known.received > offset ? 0 : refusals + 1;
      if (refusals === 4) { toast(t("failed", { name: file.name })); return upload.cancel(); }
      offset = known.received;
      if (refusals) await pause(1000);
    }
  }

  const waiting = list.keys();
  async function work() {
    for (const index of waiting) {
      if (upload.isCancelled) return;
      upload.active.add(index);
      await sendOne(index);
      upload.active.delete(index);
      if (upload.isCancelled) return;
      upload.done.add(index);
      upload.sent[index] = list[index].size;
      drawUploads();
    }
  }
  uploads.push(upload);
  drawUploads();
  Promise.all(Array.from({ length: filesAtOnce }, work)).then(() => { if (!upload.isCancelled) stop(); });
}

// XMLHttpRequest, since fetch can't report upload progress.
function put(url, file, offset, index, upload) {
  return new Promise((done) => {
    const xhr = new XMLHttpRequest();
    upload.requests.add(xhr);
    xhr.open("PUT", url);
    let quiet;
    const watch = () => {
      // A network that went away isn't always reported.
      clearTimeout(quiet);
      quiet = setTimeout(() => xhr.abort(), 30000);
    };
    xhr.upload.onprogress = (event) => { upload.sent[index] = offset + event.loaded; watch(); drawUploads(); };
    xhr.onloadend = () => { clearTimeout(quiet); upload.requests.delete(xhr); done(xhr.status); };
    watch();
    xhr.send(offset ? file.slice(offset) : file);
  });
}

let nextDraw = 0;
function drawUploads() {
  // Many small files report far more often than anyone can see.
  if (!nextDraw) nextDraw = setTimeout(() => { nextDraw = 0; drawUploadsNow(); }, 50);
}
function drawUploadsNow() {
  const box = document.getElementById("uploads");
  if (!box) return;
  while (box.children.length > uploads.length) box.lastChild.remove();
  uploads.forEach((upload, index) => {
    let node = box.children[index];
    if (!node || node.upload !== upload) {
      const fresh = el("div.upload", { upload },
        el("div", null, el("b"), el("span"), el("button.icon-button", { onclick: upload.cancel, "aria-label": t("cancel") }, icon("close", 18))),
        el("progress", { max: 1 }));
      if (node) node.replaceWith(fresh); else box.append(fresh);
      node = fresh;
    }
    const part = upload.total ? Math.min(1, upload.sent.reduce((sum, size) => sum + size, 0) / upload.total) : 0;
    const position = upload.files.length > 1 ? ` (${Math.min(upload.done.size + 1, upload.files.length)}/${upload.files.length})` : "";
    const [current = 0] = upload.active;
    node.querySelector("b").textContent = upload.isWaiting ? t("reconnecting") : t("sending", { name: upload.files[current].name }) + position;
    node.querySelector("span").textContent = new Intl.NumberFormat(language, { style: "percent" }).format(part);
    node.querySelector("progress").value = part;
  });
}

let dragDepth = 0;
const hasFiles = (event) => [...(event.dataTransfer ? event.dataTransfer.types : [])].includes("Files");
addEventListener("dragenter", (event) => { if (hasFiles(event)) { dragDepth += 1; document.body.classList.add("dropping"); } });
addEventListener("dragleave", (event) => { if (hasFiles(event) && --dragDepth <= 0) { dragDepth = 0; document.body.classList.remove("dropping"); } });
addEventListener("dragover", (event) => { if (hasFiles(event)) event.preventDefault(); });
addEventListener("drop", (event) => {
  if (!hasFiles(event)) return;
  event.preventDefault();
  dragDepth = 0;
  document.body.classList.remove("dropping");
  // The list is empty again once this function returns, so it's read now.
  const dropped = [...event.dataTransfer.items].filter((item) => item.kind === "file").map((item) => {
    const entry = item.webkitGetAsEntry && item.webkitGetAsEntry();
    return entry && entry.isDirectory ? entry : item.getAsFile();
  }).filter(Boolean);
  Promise.all(dropped.map((item) => (item.isDirectory ? filesIn(item) : [item]))).then((lists) => sendFiles(lists.flat()));
});

async function filesIn(folder) {
  const reader = folder.createReader();
  const found = [];
  // It hands over at most 100 at a time.
  for (let some; (some = await new Promise((done) => reader.readEntries(done, () => done([])))).length;) found.push(...some);
  const lists = await Promise.all(found.map((entry) => entry.isDirectory ? filesIn(entry)
    : new Promise((done) => entry.file((file) => done(isVisible(file) ? [file] : []), () => done([])))));
  return lists.flat();
}
addEventListener("paste", (event) => {
  if (screen !== "home" || document.querySelector("dialog")) return;
  const pasted = [...event.clipboardData.files];
  const text = event.clipboardData.getData("text/plain").trim();
  if (pasted.length) return sendFiles(pasted);
  if (text) post("/api/text", { text }).then((answer) => { if (!answer.ok) throw 0; }).catch(() => toast(t("failed", { name: t("text") })));
});

// ---- Start ----

(async () => {
  const link = location.hash.slice(1);
  // Out of the address bar and the browser's history.
  if (link) history.replaceState(null, "", location.pathname);
  if (link) {
    // Someone who is already in keeps their place.
    const known = await request("/api/state").then((answer) => answer.ok, () => false);
    if (!known) {
      const refusal = await join({ link }).catch(() => null);
      if (refusal) return showEnded();
    }
  }
  follow();
})();
