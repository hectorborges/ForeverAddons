/* Forever Addons - shared front-end helpers (no build step, no dependencies). */

const App = (() => {
  "use strict";

  // ---------------------------------------------------------------- icons

  const ICONS = {
    box: '<path d="M21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z"/><polyline points="3.27 6.96 12 12.01 20.73 6.96"/><line x1="12" y1="22.08" x2="12" y2="12"/>',
    upload: '<polyline points="16 16 12 12 8 16"/><line x1="12" y1="12" x2="12" y2="21"/><path d="M20.39 18.39A5 5 0 0 0 18 9h-1.26A8 8 0 1 0 3 16.3"/>',
    clock: '<circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/>',
    settings: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"/>',
    refresh: '<polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/>',
    folder: '<path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"/>',
    download: '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/>',
    trash: '<polyline points="3 6 5 6 21 6"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>',
    check: '<polyline points="20 6 9 17 4 12"/>',
    x: '<line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/>',
    alert: '<circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/>',
    search: '<circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/>',
    plus: '<line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/>',
    edit: '<path d="M11 4H4a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7"/><path d="M18.5 2.5a2.121 2.121 0 0 1 3 3L12 15l-4 1 1-4 9.5-9.5z"/>',
    power: '<path d="M18.36 6.64a9 9 0 1 1-12.73 0"/><line x1="12" y1="2" x2="12" y2="12"/>',
    cloud: '<path d="M18 10h-1.26A8 8 0 1 0 9 20h9a5 5 0 0 0 0-10z"/>',
    shield: '<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>',
    save: '<path d="M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2z"/><polyline points="17 21 17 13 7 13 7 21"/><polyline points="7 3 7 8 15 8"/>',
    external: '<path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/>',
    git: '<line x1="6" y1="3" x2="6" y2="15"/><circle cx="18" cy="6" r="3"/><circle cx="6" cy="18" r="3"/><path d="M18 9a9 9 0 0 1-9 9"/>',
    play: '<polygon points="5 3 19 12 5 21 5 3"/>',
    layers: '<polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 17 12 22 22 17"/><polyline points="2 12 12 17 22 12"/>',
    arrowUp: '<line x1="12" y1="19" x2="12" y2="5"/><polyline points="5 12 12 5 19 12"/>',
    eye: '<path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/>',
    eyeOff: '<path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19m-6.72-1.07a3 3 0 1 1-4.24-4.24"/><line x1="1" y1="1" x2="23" y2="23"/>',
    info: '<circle cx="12" cy="12" r="10"/><line x1="12" y1="16" x2="12" y2="12"/><line x1="12" y1="8" x2="12.01" y2="8"/>',
  };

  function icon(name, cls = "") {
    return `<svg class="icon ${cls}" viewBox="0 0 24 24" aria-hidden="true">${ICONS[name] || ""}</svg>`;
  }

  // ---------------------------------------------------------------- dom

  const qs = (sel, root = document) => root.querySelector(sel);
  const qsa = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  function esc(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function el(tag, attrs = {}, html = "") {
    const node = document.createElement(tag);
    Object.entries(attrs).forEach(([key, value]) => {
      if (key === "class") node.className = value;
      else if (key === "dataset") Object.assign(node.dataset, value);
      else if (key.startsWith("on") && typeof value === "function") node.addEventListener(key.slice(2), value);
      else if (value !== null && value !== undefined) node.setAttribute(key, value);
    });
    if (html) node.innerHTML = html;
    return node;
  }

  // ---------------------------------------------------------------- format

  function fmtSize(bytes) {
    if (bytes == null) return "-";
    const units = ["B", "KB", "MB", "GB"];
    let value = Number(bytes);
    let index = 0;
    while (value >= 1024 && index < units.length - 1) {
      value /= 1024;
      index += 1;
    }
    return `${index === 0 ? Math.round(value) : value.toFixed(1)} ${units[index]}`;
  }

  function fmtDate(iso) {
    if (!iso) return "never";
    const date = new Date(iso);
    if (Number.isNaN(date.getTime())) return iso;
    return date.toLocaleString(undefined, {
      year: "numeric", month: "short", day: "numeric", hour: "2-digit", minute: "2-digit",
    });
  }

  function timeAgo(iso) {
    if (!iso) return "never";
    const then = new Date(iso).getTime();
    if (Number.isNaN(then)) return "never";
    const seconds = Math.round((Date.now() - then) / 1000);
    if (seconds < 45) return "just now";
    const minutes = Math.round(seconds / 60);
    if (minutes < 60) return `${minutes} min ago`;
    const hours = Math.round(minutes / 60);
    if (hours < 24) return `${hours} h ago`;
    const days = Math.round(hours / 24);
    if (days < 30) return `${days} d ago`;
    return fmtDate(iso).split(",")[0];
  }

  const PALETTE = [
    ["#7b6cff", "#4f8bff"],
    ["#ff6b9d", "#ff8a5c"],
    ["#3ddc97", "#2bb5a0"],
    ["#ffb454", "#ff7a45"],
    ["#5aa9ff", "#3d6bff"],
    ["#c77dff", "#7b6cff"],
    ["#ff8fab", "#c77dff"],
    ["#4dd6c1", "#4f8bff"],
  ];

  function gradientFor(seed) {
    let hash = 0;
    const text = String(seed || "");
    for (let i = 0; i < text.length; i += 1) {
      hash = (hash * 31 + text.charCodeAt(i)) >>> 0;
    }
    const [a, b] = PALETTE[hash % PALETTE.length];
    return `linear-gradient(140deg, ${a}, ${b})`;
  }

  function initials(title, id) {
    const source = String(title || id || "?").replace(/[^A-Za-z0-9 ]/g, " ").trim();
    const words = source.split(/\s+/).filter(Boolean);
    if (words.length >= 2) return (words[0][0] + words[1][0]).toUpperCase();
    return (source.slice(0, 2) || "?").toUpperCase();
  }

  // ---------------------------------------------------------------- http

  async function api(path, options = {}) {
    const method = options.method || "GET";
    const init = { method, headers: {} };
    if (options.body !== undefined) {
      init.headers["Content-Type"] = "application/json";
      init.body = JSON.stringify(options.body);
    }
    const response = await fetch(path, init);
    const text = await response.text();
    let data = null;
    if (text) {
      try { data = JSON.parse(text); } catch { data = { error: text }; }
    }
    if (!response.ok) {
      const error = new Error((data && (data.error || data.detail)) || `Request failed (${response.status})`);
      error.status = response.status;
      error.payload = data;
      throw error;
    }
    return data;
  }

  // ---------------------------------------------------------------- toasts

  function toastLayer() {
    let layer = qs("#toasts");
    if (!layer) {
      layer = el("div", { id: "toasts", class: "toasts" });
      document.body.appendChild(layer);
    }
    return layer;
  }

  function toast(message, kind = "info", title = "") {
    const layer = toastLayer();
    const node = el("div", { class: `toast ${kind}` });
    node.innerHTML = `
      <div>${icon(kind === "success" ? "check" : kind === "error" ? "alert" : "info")}</div>
      <div style="flex:1;min-width:0">
        ${title ? `<div class="title">${esc(title)}</div>` : ""}
        <div class="${title ? "detail" : "title"}">${esc(message)}</div>
      </div>`;
    layer.appendChild(node);
    const life = kind === "error" ? 8000 : 4200;
    setTimeout(() => {
      node.classList.add("out");
      setTimeout(() => node.remove(), 220);
    }, life);
    return node;
  }

  // ---------------------------------------------------------------- modal

  function closeModal() {
    const wrap = qs("#modal-root");
    if (!wrap) return;
    wrap.classList.remove("show");
    setTimeout(() => wrap.remove(), 160);
  }

  function modal({ title, body = "", actions = [], width = "" }) {
    closeModal();
    const wrap = el("div", { id: "modal-root", class: "modal-wrap" });
    const box = el("div", { class: "modal" });
    if (width) box.style.width = width;
    box.innerHTML = `
      <div class="modal-head">${esc(title)}</div>
      <div class="modal-body">${body}</div>
      <div class="modal-foot"></div>`;
    const foot = qs(".modal-foot", box);
    return new Promise((resolve) => {
      const finish = (value) => { closeModal(); resolve(value); };
      actions.forEach((action) => {
        const button = el("button", {
          class: `btn ${action.class || ""}`.trim(),
          type: "button",
        }, action.label);
        button.addEventListener("click", async () => {
          if (action.onClick) {
            const keep = await action.onClick({ box, close: finish });
            if (keep === false) return;
          }
          finish(action.value === undefined ? true : action.value);
        });
        foot.appendChild(button);
      });
      wrap.appendChild(box);
      wrap.addEventListener("click", (event) => {
        if (event.target === wrap) finish(false);
      });
      document.body.appendChild(wrap);
      requestAnimationFrame(() => wrap.classList.add("show"));
      document.addEventListener("keydown", function onKey(event) {
        if (event.key === "Escape") { document.removeEventListener("keydown", onKey); finish(false); }
      });
    });
  }

  function confirm({ title, message, okLabel = "Confirm", danger = false, cancelLabel = "Cancel" }) {
    return modal({
      title,
      body: `<div style="font-size:13.5px;line-height:1.6">${message}</div>`,
      actions: [
        { label: cancelLabel, class: "btn-ghost", value: false },
        { label: okLabel, class: danger ? "btn-danger" : "btn-primary", value: true },
      ],
    });
  }

  // ---------------------------------------------------------------- jobs

  let jobbar = null;

  function ensureJobbar() {
    if (jobbar) return jobbar;
    jobbar = el("div", { id: "jobbar", class: "jobbar" });
    jobbar.innerHTML = `
      <div class="jobbar-head">
        <div class="spinner"></div>
        <div class="title">Working…</div>
        <div class="msg"></div>
        <div class="pct">0%</div>
        <button class="btn btn-ghost btn-sm" data-role="toggle-log">Details</button>
      </div>
      <div class="progress-track"><div class="progress-fill"></div></div>
      <div class="log"></div>`;
    document.body.appendChild(jobbar);
    qs('[data-role="toggle-log"]', jobbar).addEventListener("click", () => {
      jobbar.classList.toggle("expanded");
    });
    return jobbar;
  }

  function updateJobbar(job) {
    const bar = ensureJobbar();
    bar.classList.add("show");
    const spinner = qs(".spinner", bar);
    const titleNode = qs(".title", bar);
    const msgNode = qs(".msg", bar);
    const pctNode = qs(".pct", bar);
    const fill = qs(".progress-fill", bar);
    titleNode.textContent = job.title || "Working…";
    msgNode.textContent = job.message || "";
    const pct = Math.round((job.progress || 0) * 100);
    pctNode.textContent = job.status === "running" ? `${pct}%` : "";
    fill.style.width = `${Math.max(2, pct)}%`;
    fill.classList.toggle("indeterminate", job.status === "running" && pct < 2);
    if (job.status === "error") {
      spinner.style.display = "none";
      titleNode.textContent = "Something went wrong";
      fill.style.background = "var(--red)";
    } else if (job.status === "done") {
      spinner.style.display = "none";
      titleNode.textContent = job.title || "Done";
      fill.style.background = "var(--green)";
    } else {
      spinner.style.display = "";
      fill.style.background = "";
    }
    const log = qs(".log", bar);
    const text = (job.log || []).join("\n");
    if (log.textContent !== text) {
      log.textContent = text;
      log.scrollTop = log.scrollHeight;
    }
    return bar;
  }

  function hideJobbar(delay = 0) {
    setTimeout(() => {
      const bar = ensureJobbar();
      bar.classList.remove("show", "expanded");
      bar.classList.remove("done");
    }, delay);
  }

  const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  let activeJobs = 0;

  async function runJob(jobId, handlers = {}) {
    activeJobs += 1;
    try {
      return await runJobInner(jobId, handlers);
    } finally {
      activeJobs -= 1;
    }
  }

  async function runJobInner(jobId, handlers = {}) {
    const bar = ensureJobbar();
    bar.classList.add("show");
    bar.classList.remove("expanded");
    let job = null;
    for (;;) {
      try {
        job = await api(`/api/jobs?id=${encodeURIComponent(jobId)}`);
      } catch (error) {
        toast(error.message, "error", "Lost track of the job");
        hideJobbar(400);
        if (handlers.onError) handlers.onError(error);
        return null;
      }
      updateJobbar(job);
      if (handlers.onUpdate) {
        try { handlers.onUpdate(job); } catch (error) { console.error(error); }
      }
      if (job.status !== "running") break;
      await sleep(280);
    }
    if (job.status === "done") {
      hideJobbar(1400);
      if (handlers.onDone) handlers.onDone(job);
    } else {
      toast(job.error || "The job failed.", "error", job.title || "Failed");
      hideJobbar(6000);
      if (handlers.onError) handlers.onError(job);
    }
    return job;
  }

  // ---------------------------------------------------------------- folder picker

  function pickFolder({ title = "Choose a folder", initial = "", hint = "" } = {}) {
    return new Promise((resolve) => {
      let current = initial || "";
      const wrap = el("div", { id: "picker-root", class: "modal-wrap show" });
      const box = el("div", { class: "modal" });
      box.style.width = "min(660px, 100%)";
      box.innerHTML = `
        <div class="modal-head">${esc(title)}</div>
        <div class="modal-body" style="padding-top:8px">
          ${hint ? `<div class="hint" style="margin-bottom:10px">${esc(hint)}</div>` : ""}
          <div style="display:flex;gap:8px;margin-bottom:10px">
            <button class="btn btn-sm" data-role="up" title="Parent folder">↑</button>
            <input class="input mono" data-role="path" placeholder="Type a path and press Enter" spellcheck="false">
          </div>
          <div class="list" data-role="list" style="max-height:330px;overflow:auto;min-height:130px"></div>
          <div class="hint" data-role="error" style="color:var(--red);margin-top:8px"></div>
        </div>
        <div class="modal-foot">
          <button class="btn btn-ghost" data-role="cancel">Cancel</button>
          <button class="btn btn-primary" data-role="choose">Use this folder</button>
        </div>`;

      const list = qs('[data-role="list"]', box);
      const pathInput = qs('[data-role="path"]', box);
      const errorNode = qs('[data-role="error"]', box);
      const chooseButton = qs('[data-role="choose"]', box);
      const upButton = qs('[data-role="up"]', box);

      const finish = (value) => {
        wrap.remove();
        document.removeEventListener("keydown", onKey);
        resolve(value);
      };

      const onKey = (event) => {
        if (event.key === "Escape") finish(null);
      };
      document.addEventListener("keydown", onKey);
      wrap.addEventListener("click", (event) => {
        if (event.target === wrap) finish(null);
      });

      function row(label, path, kind) {
        const svg = kind === "drive" ? ICONS.box : ICONS.folder;
        return `<button class="list-row clickable" style="width:100%;text-align:left" data-path="${esc(path)}">
          <span style="color:${kind === "dir" ? "var(--accent)" : "var(--text-faint)"};display:flex"><svg class="icon" viewBox="0 0 24 24">${svg}</svg></span>
          <span class="grow small truncate" style="text-align:left">${esc(label)}</span>
          <span class="faint">›</span>
        </button>`;
      }

      async function go(path) {
        errorNode.textContent = "";
        let data;
        try {
          data = await api(`/api/fs/list?path=${encodeURIComponent(path || "")}`);
        } catch (error) {
          errorNode.textContent = error.message;
          return;
        }
        current = data.path || path || "";
        pathInput.value = current;
        chooseButton.disabled = !current;
        upButton.disabled = !data.parent;
        upButton.dataset.parent = data.parent || "";

        if (!current) {
          const parts = [];
          if ((data.places || []).length) {
            parts.push(`<div class="tiny faint" style="padding:6px 2px;text-transform:uppercase;letter-spacing:.07em">Places</div>`);
            parts.push(...data.places.map((place) => row(place.name, place.path, "place")));
          }
          if ((data.drives || []).length) {
            parts.push(`<div class="tiny faint" style="padding:10px 2px 6px;text-transform:uppercase;letter-spacing:.07em">This PC</div>`);
            parts.push(...data.drives.map((drive) => row(drive.name, drive.path, "drive")));
          }
          list.innerHTML = parts.join("");
        } else {
          const entries = data.entries || [];
          list.innerHTML = entries.length
            ? entries.map((entry) => row(entry.name, entry.path, "dir")).join("")
            : `<div class="empty" style="padding:26px"><h3 style="font-size:13px">No folders here</h3><p class="small">Try going up a level.</p></div>`;
        }
        if (data.error) errorNode.textContent = data.error;
        list.scrollTop = 0;
      }

      list.addEventListener("click", (event) => {
        const button = event.target.closest("[data-path]");
        if (button) go(button.dataset.path);
      });
      upButton.addEventListener("click", () => {
        if (upButton.dataset.parent) go(upButton.dataset.parent);
      });
      pathInput.addEventListener("keydown", (event) => {
        if (event.key === "Enter") go(pathInput.value.trim());
      });
      qs('[data-role="cancel"]', box).addEventListener("click", () => finish(null));
      chooseButton.addEventListener("click", () => finish(current || null));

      wrap.appendChild(box);
      document.body.appendChild(wrap);
      go(initial || "");
    });
  }

  // ---------------------------------------------------------------- misc

  async function busy(button, fn) {
    if (!button) return fn();
    const original = button.innerHTML;
    button.disabled = true;
    button.innerHTML = `<div class="spinner" style="width:13px;height:13px"></div>`;
    try {
      return await fn();
    } finally {
      button.disabled = false;
      button.innerHTML = original;
    }
  }

  function quit() {
    fetch("/api/app/quit", { method: "POST" }).catch(() => {});
    document.body.innerHTML = `<div style="display:grid;place-items:center;height:100vh;color:#9aa4ba;font-family:var(--sans)">Closing…</div>`;
  }

  function debounce(fn, ms = 150) {
    let handle;
    return (...args) => {
      clearTimeout(handle);
      handle = setTimeout(() => fn(...args), ms);
    };
  }

  const STATUS_META = {
    "up-to-date": { pill: "pill-green", label: "Up to date" },
    update: { pill: "pill-amber", label: "Update available" },
    "not-installed": { pill: "pill-grey", label: "Not installed" },
    modified: { pill: "pill-red", label: "Modified locally" },
    external: { pill: "pill-blue", label: "Not managed" },
    "external-match": { pill: "pill-purple", label: "Can be managed" },
    published: { pill: "pill-green", label: "Published" },
    changed: { pill: "pill-amber", label: "Needs publishing" },
    unpublished: { pill: "pill-blue", label: "Never published" },
    "source-changed": { pill: "pill-amber", label: "Changed in your AddOns folder" },
    private: { pill: "pill-grey", label: "Private — only you" },
    error: { pill: "pill-red", label: "Error" },
  };

  function pill(status, label) {
    const meta = STATUS_META[status] || { pill: "pill-grey", label: status };
    return `<span class="pill ${meta.pill}">${esc(label || meta.label)}</span>`;
  }

  document.addEventListener("DOMContentLoaded", () => {
    qsa("[data-quit]").forEach((node) => node.addEventListener("click", quit));
  });

  return {
    icon, esc, el, qs, qsa,
    api, toast, modal, confirm, closeModal, pickFolder,
    runJob, updateJobbar, hideJobbar, busy, isBusy: () => activeJobs > 0,
    fmtSize, fmtDate, timeAgo, gradientFor, initials, pill,
    quit, debounce, sleep,
  };
})();
