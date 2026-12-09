/* Client app - install and keep Forever Addons up to date. */

(() => {
  "use strict";

  const { icon, esc, qs, qsa, api, toast, modal, confirm, runJob, fmtSize, fmtDate, timeAgo, gradientFor, initials, pill } = App;

  const PAGE_META = {
    addons: { title: "AddOns", sub: "Everything in Forever Addons" },
    backups: { title: "Backups", sub: "Previous versions saved before every change" },
    settings: { title: "Settings", sub: "Where your addons live and how often we check" },
  };

  const state = {
    data: null,
    page: "addons",
    filter: "all",
    search: "",
    detected: null,
    detectedLoaded: false,
    refreshError: null,
  };

  // ------------------------------------------------------------------ boot

  document.addEventListener("DOMContentLoaded", async () => {
    bindChrome();
    await load();
    const wanted = (location.hash || "").replace("#", "");
    if (wanted && PAGE_META[wanted]) go(wanted);
    maybeAutoCheck();
    window.setInterval(periodicCheck, 60000);
  });

  function bindChrome() {
    qsa("#nav .nav-item").forEach((node) => {
      node.addEventListener("click", () => go(node.dataset.page));
    });
    qs("#addon-search").addEventListener(
      "input",
      App.debounce((event) => {
        state.search = event.target.value.trim().toLowerCase();
        renderGrid();
      }, 120)
    );
    qsa("#addon-filters .chip").forEach((chip) => {
      chip.addEventListener("click", () => {
        state.filter = chip.dataset.filter;
        qsa("#addon-filters .chip").forEach((node) => node.classList.toggle("active", node === chip));
        renderGrid();
      });
    });
  }

  async function load() {
    try {
      state.data = await api("/api/state");
    } catch (error) {
      toast(error.message, "error", "Could not read the app state");
      return;
    }
    render();
  }

  function go(page) {
    state.page = page;
    if (location.hash !== `#${page}`) history.replaceState(null, "", `#${page}`);
    qsa("#nav .nav-item").forEach((node) => node.classList.toggle("active", node.dataset.page === page));
    qsa(".page").forEach((node) => node.classList.toggle("active", node.id === `page-${page}`));
    renderTopbar();
    if (page === "backups") renderBackups();
    if (page === "settings") renderSettings();
    if (page === "addons") renderAddonsPage();
  }

  // ------------------------------------------------------------------ render

  function render() {
    if (!state.data) return;
    renderMeta();
    renderTopbar();
    renderAddonsPage();
    renderSettings();
    renderBackups();
  }

  function renderMeta() {
    const data = state.data;
    const counts = data.counts || {};
    const installed = (counts.upToDate || 0) + (counts.updates || 0) + (counts.other || 0);
    qs("#meta-checked").textContent = data.manifestFetchedAt ? timeAgo(data.manifestFetchedAt) : "never";
    qs("#meta-count").textContent = `${installed}/${(data.addons || []).length}`;
    qs("#meta-version").textContent = `v${data.appVersion}`;
    const updates = counts.updates || 0;
    const badge = qs("#badge-updates");
    badge.textContent = updates;
    badge.style.display = updates ? "" : "none";
    badge.style.background = "rgba(255,180,84,.22)";
    badge.style.color = "var(--amber)";
  }

  function renderTopbar() {
    const meta = PAGE_META[state.page] || PAGE_META.addons;
    qs("#page-title").textContent = meta.title;
    const data = state.data || {};
    let sub = meta.sub;
    if (state.page === "addons") {
      sub = data.addonsDir || "Choose your AddOns folder to get started";
    }
    if (state.page === "backups") {
      sub = `${(data.backups || []).length} backup(s) stored locally`;
    }
    qs("#page-sub").textContent = sub;
    qs("#page-sub").title = sub;

    const actions = qs("#topbar-actions");
    actions.innerHTML = "";
    const add = (label, opts, handler) => {
      const button = App.el("button", { class: `btn ${opts.class || ""}`.trim() }, `${opts.icon ? icon(opts.icon) : ""}${label}`);
      button.addEventListener("click", handler);
      actions.appendChild(button);
      return button;
    };

    if (state.page === "addons") {
      add("Check for updates", { icon: "refresh", class: "btn-ghost" }, () => refresh(false));
      const updates = (data.counts || {}).updates || 0;
      const missing = (data.counts || {}).notInstalled || 0;
      if (missing) {
        add(`Install all (${missing})`, { icon: "download", class: updates ? "" : "btn-primary" },
          () => updateAll("missing"));
      }
      if (updates) {
        add(`Update all (${updates})`, { icon: "arrowUp", class: "btn-primary" },
          () => updateAll("updates"));
      }
      if (!updates && !missing) {
        add("Update all", { icon: "download", class: "btn-primary" }, () => updateAll("all")).disabled = true;
      }
    } else if (state.page === "backups") {
      add("Open folder", { icon: "folder", class: "btn-ghost" }, () => openKind("backups"));
      add("Refresh", { icon: "refresh", class: "btn-ghost" }, async () => {
        await load();
        toast("Backups refreshed.", "success");
      });
    }
  }

  // ------------------------------------------------------------------ addons

  function renderAddonsPage() {
    renderSetup();
    renderStats();
    renderGrid();
    renderUnmanaged();
  }

  function isMac() {
    return String((state.data && state.data.platform) || "").startsWith("darwin");
  }

  function addonsExample() {
    return isMac()
      ? "/Applications/World of Warcraft/_retail_/Interface/AddOns"
      : "…\\World of Warcraft\\_retail_\\Interface\\AddOns";
  }

  function renderSetup() {
    const holder = qs("#setup-area");
    const data = state.data;

    if (!data.needsAddonsDir && data.addonsDirExists) {
      holder.innerHTML = "";
      return;
    }

    if (data.needsAddonsDir) {
      holder.innerHTML = `
        <div class="card" style="margin-bottom:18px;text-align:center;padding:32px 22px">
          <div class="brand-mark" style="margin:0 auto 14px;width:52px;height:52px;border-radius:14px;font-size:22px">F</div>
          <h2 style="font-size:18px;margin-bottom:6px">Where is your AddOns folder?</h2>
          <p class="muted small" style="max-width:520px;margin:0 auto 18px">
            We need the folder your game loads addons from. It is usually
            <span class="mono">${esc(addonsExample())}</span>
            ${isMac() ? "" : `— for a private server it may be <span class="mono">…\\Interface\\AddOns</span>.`}
          </p>
          <div style="display:flex;gap:8px;justify-content:center;flex-wrap:wrap">
            <button class="btn btn-primary" id="setup-browse">${icon("folder")} Browse for the folder</button>
            <button class="btn" id="setup-detect">${icon("search")} Find it automatically</button>
          </div>
          <div id="detected-list" style="margin-top:16px;max-width:640px;margin-left:auto;margin-right:auto;text-align:left"></div>
        </div>`;
      qs("#setup-browse").addEventListener("click", browseAddonsDir);
      qs("#setup-detect").addEventListener("click", detectDirs);
      if (state.detected && state.detected.length) renderDetected();
      else if (!state.detectedLoaded) detectDirs();
      return;
    }

    holder.innerHTML = `
      <div class="banner error" style="margin-bottom:16px">
        ${icon("alert")}
        <div class="grow">
          <strong>Your AddOns folder is missing</strong>
          <div class="small" style="margin-top:3px">${esc(data.addonsDir)} does not exist (maybe the game moved).</div>
          <div style="margin-top:10px"><button class="btn btn-sm" id="setup-browse">${icon("folder")} Choose it again</button></div>
        </div>
      </div>`;
    qs("#setup-browse").addEventListener("click", browseAddonsDir);
  }

  function renderDetected() {
    const holder = qs("#detected-list");
    if (!holder) return;
    const list = state.detected || [];
    if (!list.length) {
      holder.innerHTML = `<div class="small faint" style="text-align:center">No game folders found automatically — use “Browse for the folder”.</div>`;
      return;
    }
    holder.innerHTML = `<div class="tiny faint" style="margin-bottom:8px;text-transform:uppercase;letter-spacing:.07em">Found on this PC</div>` +
      list
        .map(
          (item) => `
      <button class="list-row clickable" style="width:100%;text-align:left" data-dir="${esc(item.path)}">
        <span style="color:var(--accent)">${icon("folder")}</span>
        <span class="grow">
          <span class="small mono" style="display:block;overflow:hidden;text-overflow:ellipsis">${esc(item.path)}</span>
          <span class="faint tiny">${item.addonCount} addon folder(s)</span>
        </span>
        <span class="pill pill-purple no-dot">Use</span>
      </button>`
        )
        .join("");
    qsa("[data-dir]", holder).forEach((button) => {
      button.addEventListener("click", () => setAddonsDir(button.dataset.dir));
    });
  }

  function renderStats() {
    const data = state.data;
    const counts = data.counts || {};
    const installed = (counts.upToDate || 0) + (counts.updates || 0) + (counts.other || 0);
    qs("#addon-stats").innerHTML = `
      <div class="stat"><div class="value">${installed}</div><div class="label">Installed</div></div>
      <div class="stat ${counts.updates ? "accent" : ""}"><div class="value">${counts.updates || 0}</div><div class="label">Updates available</div></div>
      <div class="stat"><div class="value">${counts.total || 0}</div><div class="label">Addons in Forever</div></div>
      <div class="stat"><div class="value" style="font-size:15px;font-weight:600;padding-top:6px">${data.manifestFetchedAt ? timeAgo(data.manifestFetchedAt) : "never"}</div><div class="label">Last checked</div></div>`;
  }

  function renderGrid() {
    const grid = qs("#addon-grid");
    const data = state.data;
    if (!data.manifestExists) {
      if (state.refreshError) {
        grid.innerHTML = `
          <div class="empty" style="grid-column:1/-1">
            ${icon("alert")}
            <h3>Could not load the addon list</h3>
            <p>Check your internet connection and try again. If it keeps failing, ask Hector
              whether the addon list has been published yet.</p>
            <button class="btn btn-sm btn-primary" id="retry-refresh">${icon("refresh")} Try again</button>
            <button class="btn btn-sm btn-ghost" id="copy-error">Copy details</button>
            <div class="faint tiny" style="margin-top:14px;max-width:520px;margin-left:auto;margin-right:auto">${esc(state.refreshError)}</div>
          </div>`;
        qs("#retry-refresh").addEventListener("click", () => refresh(false));
        qs("#copy-error").addEventListener("click", async () => {
          const text = `${state.refreshError}\n\n${(state.data.settings || {}).manifestUrl || ""}`;
          try {
            await navigator.clipboard.writeText(text);
            toast("Details copied — paste them to Hector.", "success");
          } catch (error) {
            toast("Could not copy. Select the text above instead.", "warn");
          }
        });
        return;
      }
      grid.innerHTML = `
        <div class="empty" style="grid-column:1/-1">
          <div class="spinner" style="margin:0 auto 10px"></div>
          <h3>Loading the addon list…</h3>
          <p>If this takes long, check your internet connection.</p>
        </div>`;
      return;
    }

    const addons = (data.addons || []).filter((addon) => {
      if (state.filter === "updates") return addon.status === "update";
      if (state.filter === "installed") return addon.status !== "not-installed";
      if (state.filter === "missing") return addon.status === "not-installed";
      if (state.search) {
        const haystack = `${addon.title} ${addon.id} ${addon.author} ${addon.notes}`.toLowerCase();
        if (!haystack.includes(state.search)) return false;
      }
      return true;
    });

    if (!addons.length) {
      grid.innerHTML = `
        <div class="empty" style="grid-column:1/-1">
          ${icon("box")}
          <h3>Nothing here</h3>
          <p>${state.filter === "updates" ? "You are completely up to date." : "Try a different search or filter."}</p>
        </div>`;
      return;
    }

    grid.innerHTML = addons.map(addonCard).join("");
    qsa(".addon-card", grid).forEach((card) => {
      card.addEventListener("click", () => openDetail(card.dataset.id));
      qsa("[data-action]", card).forEach((button) => {
        button.addEventListener("click", (event) => {
          event.stopPropagation();
          const action = button.dataset.action;
          if (action === "install" || action === "update" || action === "reinstall") install([card.dataset.id]);
          if (action === "adopt") adopt([card.dataset.id]);
          if (action === "remove") uninstall([card.dataset.id]);
        });
      });
    });
  }

  function addonCard(addon) {
    const action = (() => {
      switch (addon.status) {
        case "not-installed":
          return `<button class="btn btn-primary btn-sm" data-action="install">${icon("download")} Install</button>`;
        case "update":
          return `<button class="btn btn-primary btn-sm" data-action="update">${icon("arrowUp")} Update</button>`;
        case "modified":
          return `<button class="btn btn-sm" data-action="reinstall">${icon("refresh")} Reinstall</button>`;
        case "external":
          return `<button class="btn btn-sm" data-action="install">${icon("download")} Install</button>`;
        case "external-match":
          return `<button class="btn btn-sm" data-action="adopt">${icon("check")} Manage</button>`;
        default:
          return `<button class="btn btn-ghost btn-sm" data-action="reinstall">Reinstall</button>`;
      }
    })();

    const version = addon.status === "update"
      ? `<span class="addon-version">${esc(addon.localVersion || "?")} → ${esc(addon.version)}</span>`
      : `<span class="addon-version">${esc(addon.version)}</span>`;

    return `
      <div class="addon-card" data-id="${esc(addon.id)}">
        <div class="addon-icon" style="background:${gradientFor(addon.id)}">${esc(initials(addon.title, addon.id))}</div>
        <div class="addon-body">
          <div class="addon-head">
            <span class="addon-title truncate">${esc(addon.title)}</span>
            ${version}
          </div>
          <div class="addon-author truncate">${esc(addon.author || "unknown author")} · ${fmtSize(addon.size)}</div>
          <div class="addon-notes">${esc(addon.notes || "No description provided.")}</div>
          <div class="addon-foot">
            ${pill(addon.status, addon.statusLabel)}
            <span class="spacer"></span>
            ${action}
          </div>
        </div>
      </div>`;
  }

  function renderUnmanaged() {
    const holder = qs("#unmanaged-section");
    const list = (state.data && state.data.unmanaged) || [];
    if (!list.length) {
      holder.innerHTML = "";
      return;
    }
    holder.innerHTML = `
      <div class="section-head">
        <h2>Other addons in your folder</h2>
        <span class="faint small">${list.length} not managed by Forever Addons</span>
      </div>
      <div class="list">
        ${list
          .map(
            (item) => `
          <div class="list-row">
            <span class="faint">${icon("box")}</span>
            <span class="grow">
              <span style="display:block;font-weight:550">${esc(item.title)}</span>
              <span class="faint tiny mono">${esc(item.id)}${item.version ? " · " + esc(item.version) : ""}</span>
            </span>
            <span class="pill pill-grey no-dot">left alone</span>
          </div>`
          )
          .join("")}
      </div>`;
  }

  // ------------------------------------------------------------------ actions

  async function refresh(silent) {
    try {
      const result = await api("/api/refresh", { method: "POST", body: {} });
      const job = await runJob(result.jobId, {
        onDone: async () => {
          state.refreshError = null;
          await load();
          const updates = (state.data.counts || {}).updates || 0;
          if (updates) toast(`${updates} update(s) available.`, "info", "Addon list updated");
          else if (!silent) toast("You are up to date.", "success");
        },
        onError: (failed) => {
          state.refreshError = (failed && failed.error) || "The addon list could not be downloaded.";
          renderGrid();
        },
      });
      return job;
    } catch (error) {
      state.refreshError = error.message;
      renderGrid();
      toast(error.message, "error", "Could not check for updates");
      return null;
    }
  }

  async function maybeAutoCheck() {
    const data = state.data;
    if (!data) return;
    if (!data.manifestExists) {
      refresh(true);
      return;
    }
    const settings = data.settings || {};
    if (settings.autoCheck === false) return;
    if (isCheckDue(data)) refresh(true);
  }

  function isCheckDue(data) {
    const interval = Number((data.settings || {}).checkIntervalMinutes || 15) * 60000;
    const last = data.manifestFetchedAt ? new Date(data.manifestFetchedAt).getTime() : 0;
    return !last || Date.now() - last > interval;
  }

  function periodicCheck() {
    const data = state.data;
    if (!data || !data.manifestExists) return;
    if ((data.settings || {}).autoCheck === false) return;
    if (document.hidden || App.isBusy()) return;
    if (isCheckDue(data)) refresh(true);
  }

  function updateAll(kind = "all") {
    if (!state.data || !state.data.addonsDirExists) {
      toast("Choose your AddOns folder first.", "warn");
      return;
    }
    const isTarget = (addon) => {
      if (kind === "updates") return addon.status === "update";
      if (kind === "missing") return addon.status === "not-installed";
      return addon.status === "update" || addon.status === "not-installed";
    };
    const ids = (state.data.addons || []).filter(isTarget).map((addon) => addon.id);
    if (!ids.length) {
      toast(kind === "missing" ? "Everything is already installed." : "Everything is already up to date.", "success");
      return;
    }
    install(ids);
  }

  async function install(ids, options = {}) {
    if (!state.data || !state.data.addonsDirExists) {
      toast("Choose your AddOns folder first.", "warn");
      return;
    }
    try {
      const result = await api("/api/install", {
        method: "POST",
        body: { ids, adopt: Boolean(options.adopt) },
      });
      await runJob(result.jobId, {
        onDone: async () => {
          await load();
          toast(options.adopt ? "Now managing those addons." : "Done — restart the game to load them.", "success");
        },
      });
    } catch (error) {
      toast(error.message, "error", "Install failed");
    }
  }

  function adopt(ids) {
    api("/api/adopt", { method: "POST", body: { ids } })
      .then((result) =>
        runJob(result.jobId, {
          onDone: async () => {
            await load();
            toast("These addons are now managed by Forever Addons.", "success");
          },
        })
      )
      .catch((error) => toast(error.message, "error"));
  }

  async function uninstall(ids) {
    const name = ids.length === 1 ? ids[0] : `${ids.length} addons`;
    const ok = await confirm({
      title: `Remove ${name}?`,
      message:
        "The folder is deleted from your AddOns directory. A backup is kept in this app, " +
        "so you can restore it from the Backups page.",
      okLabel: "Remove",
      danger: true,
    });
    if (!ok) return;
    try {
      const result = await api("/api/uninstall", { method: "POST", body: { ids } });
      await runJob(result.jobId, {
        onDone: async () => {
          await load();
          toast("Removed.", "success");
        },
      });
    } catch (error) {
      toast(error.message, "error");
    }
  }

  async function openDetail(id) {
    let detail;
    try {
      detail = await api(`/api/addon?id=${encodeURIComponent(id)}`);
    } catch (error) {
      toast(error.message, "error");
      return;
    }
    const addon = detail.addon;
    const status = detail.status;
    const files = detail.files || [];
    const changed = files.filter((file) => file.localState === "different").length;
    const missing = files.filter((file) => file.localState === "missing").length;

    const primary = (() => {
      if (status === "update") return { label: `Update to ${addon.version}`, action: "install" };
      if (status === "not-installed" || status === "external") return { label: "Install", action: "install" };
      if (status === "external-match") return { label: "Manage this addon", action: "adopt" };
      return { label: "Reinstall", action: "install" };
    })();

    const actions = [
      { label: "Close", class: "btn-ghost", value: false },
    ];
    if (status !== "not-installed") {
      actions.push({
        label: "Remove",
        class: "btn-danger",
        onClick: async () => {
          await uninstall([id]);
        },
      });
    }
    actions.push({
      label: primary.label,
      class: "btn-primary",
      onClick: async () => {
        if (primary.action === "adopt") adopt([id]);
        else install([id]);
      },
    });

    const body = `
      <div style="display:flex;gap:13px;align-items:center;margin-bottom:14px">
        <div class="avatar-lg" style="background:${gradientFor(addon.id)}">${esc(initials(addon.title, addon.id))}</div>
        <div style="min-width:0">
          <div style="font-weight:640;font-size:15px">${esc(addon.title)}</div>
          <div class="faint small">${esc(addon.author || "unknown author")} · v${esc(addon.version)} · ${fmtSize(addon.size)}</div>
        </div>
        <div style="margin-left:auto">${pill(status)}</div>
      </div>
      <div style="font-size:13px;line-height:1.6;margin-bottom:16px">${esc(addon.notes || "No description provided.")}</div>
      ${status === "modified" ? `
        <div class="banner" style="margin-bottom:14px">${icon("alert")}
          <div class="grow small">This addon was changed on disk since it was installed. Reinstalling replaces your copy (a backup is kept).</div>
        </div>` : ""}
      ${status === "external" ? `
        <div class="banner" style="margin-bottom:14px">${icon("alert")}
          <div class="grow small">A folder with this name already exists and differs from Forever Addons. Installing replaces it and keeps a backup.</div>
        </div>` : ""}
      <div class="kv" style="margin-bottom:14px">
        <div class="k">Folder</div><div class="v mono">${esc(id)}</div>
        <div class="k">Installed version</div><div class="v">${esc(detail.localVersion || "—")}</div>
        <div class="k">Last installed</div><div class="v">${detail.installedAt ? esc(fmtDate(detail.installedAt)) : "—"}</div>
        <div class="k">Files</div><div class="v">${files.length}${detail.extraFiles.length ? ` + ${detail.extraFiles.length} extra` : ""}</div>
      </div>
      <div class="section-head" style="margin-top:0"><h2 style="font-size:12px">Files</h2>
        ${missing || changed ? `<span class="faint tiny">${missing} missing · ${changed} different</span>` : ""}
      </div>
      <div class="list" style="max-height:210px;overflow:auto">
        ${files
          .map((file) => {
            const mark = file.localState === "same" ? `<span style="color:var(--green)">${icon("check")}</span>`
              : file.localState === "missing" ? `<span style="color:var(--text-faint)">—</span>`
              : `<span style="color:var(--amber)">${icon("alert")}</span>`;
            return `<div class="list-row" style="padding:7px 11px">
              ${mark}
              <span class="mono" style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis">${esc(file.path)}</span>
              <span class="faint tiny nowrap">${fmtSize(file.size)}</span>
            </div>`;
          })
          .join("")}
      </div>`;

    modal({ title: "Addon details", body, actions });
  }

  // ------------------------------------------------------------------ backups

  function renderBackups() {
    const holder = qs("#backups-body");
    const backups = (state.data && state.data.backups) || [];
    if (!backups.length) {
      holder.innerHTML = `
        <div class="empty">${icon("layers")}
          <h3>No backups yet</h3>
          <p>Before installing, updating or removing an addon we save a copy here, so you can always go back.</p>
        </div>`;
      return;
    }
    holder.innerHTML = `
      <div class="list">
        ${backups
          .map(
            (backup) => `
          <div class="list-row">
            <div class="addon-icon" style="width:34px;height:34px;border-radius:9px;font-size:13px;background:${gradientFor(backup.addonId)}">${esc(initials(backup.addonId, backup.addonId))}</div>
            <div class="grow">
              <div style="font-weight:550">${esc(backup.addonId)} <span class="faint mono tiny">${esc(backup.version || "")}</span></div>
              <div class="faint tiny">${esc(backup.created)} · ${fmtSize(backup.size)}</div>
            </div>
            <button class="btn btn-sm" data-restore="${esc(backup.name)}">${icon("refresh")} Restore</button>
            <button class="btn btn-ghost btn-sm" data-delete="${esc(backup.name)}" title="Delete backup">${icon("trash")}</button>
          </div>`
          )
          .join("")}
      </div>`;
    qsa("[data-restore]", holder).forEach((button) => {
      button.addEventListener("click", () => restoreBackup(button.dataset.restore));
    });
    qsa("[data-delete]", holder).forEach((button) => {
      button.addEventListener("click", () => deleteBackup(button.dataset.delete));
    });
  }

  async function restoreBackup(name) {
    const ok = await confirm({
      title: "Restore this backup?",
      message: "The addon folder will be replaced with the backup. Your current version is backed up first.",
      okLabel: "Restore",
    });
    if (!ok) return;
    try {
      const result = await api("/api/backup/restore", { method: "POST", body: { name } });
      await runJob(result.jobId, {
        onDone: async () => {
          await load();
          toast("Backup restored.", "success");
        },
      });
    } catch (error) {
      toast(error.message, "error");
    }
  }

  async function deleteBackup(name) {
    const ok = await confirm({
      title: "Delete this backup?",
      message: "This permanently removes the saved copy.",
      okLabel: "Delete",
      danger: true,
    });
    if (!ok) return;
    try {
      await api("/api/backup/delete", { method: "POST", body: { name } });
      await load();
      toast("Backup deleted.", "success");
    } catch (error) {
      toast(error.message, "error");
    }
  }

  // ------------------------------------------------------------------ settings

  function renderSettings() {
    const data = state.data;
    if (!data) return;
    const settings = data.settings || {};
    qs("#settings-body").innerHTML = `
      <div class="card" style="margin-bottom:14px">
        <div class="panel-title"><h2 style="margin:0">AddOns folder</h2></div>
        <div class="field">
          <label>The folder where the game loads your addons</label>
          <div style="display:flex;gap:8px">
            <input class="input mono" id="addons-dir" value="${esc(data.addonsDir || "")}" placeholder="${esc(addonsExample())}">
            <button class="btn" id="addons-browse">${icon("folder")} Browse</button>
          </div>
          <div class="hint">We only ever touch the addon folders you install through this app.</div>
        </div>
        <div style="display:flex;gap:8px;flex-wrap:wrap">
          <button class="btn btn-primary" id="addons-save">${icon("save")} Save</button>
          <button class="btn" id="addons-detect">${icon("search")} Find it automatically</button>
          <button class="btn btn-ghost" id="addons-open">${icon("external")} Open folder</button>
        </div>
        <div id="settings-detected" style="margin-top:12px"></div>
      </div>

      <div class="card" style="margin-bottom:14px">
        <div class="panel-title"><h2 style="margin:0">Updates</h2></div>
        <label class="checkbox" style="margin-bottom:12px">
          <input type="checkbox" id="pref-autocheck" ${settings.autoCheck !== false ? "checked" : ""}>
          <span>Check for updates automatically when I open the app</span>
        </label>
        <div class="field" style="max-width:260px">
          <label>Check every</label>
          <select class="select" id="pref-interval">
            ${[5, 15, 30, 60, 180].map((minutes) => `<option value="${minutes}" ${Number(settings.checkIntervalMinutes) === minutes ? "selected" : ""}>${minutes} minutes</option>`).join("")}
          </select>
        </div>
        <div style="display:flex;gap:8px">
          <button class="btn" id="pref-save">${icon("save")} Save preferences</button>
          <button class="btn btn-ghost" id="pref-clear">Clear cached addon list</button>
        </div>
      </div>

      <div class="card">
        <div class="panel-title"><h2 style="margin:0">Diagnostics</h2></div>
        <div class="kv" style="margin-bottom:14px">
          <div class="k">App version</div><div class="v">${esc(data.appVersion)}</div>
          <div class="k">Addon list</div><div class="v mono" style="word-break:break-all">${esc(data.manifestUrl)}</div>
          <div class="k">Last working source</div><div class="v mono" style="word-break:break-all">${esc(data.manifestSource || "—")}</div>
          <div class="k">List updated</div><div class="v">${data.manifestFetchedAt ? esc(fmtDate(data.manifestFetchedAt)) : "never"}</div>
          <div class="k">Source</div><div class="v">${esc(data.manifestRepository || "")}</div>
          <div class="k">Addons</div><div class="v">${(data.addons || []).length} available · ${(data.backups || []).length} backup(s)</div>
        </div>
        <div class="field">
          <label>Addon list address</label>
          <div style="display:flex;gap:8px">
            <input class="input mono" id="manifest-url" value="${esc(data.manifestUrl)}">
            <button class="btn" id="manifest-save">${icon("save")} Save</button>
          </div>
          <div class="hint">Only change this if GitHub is blocked on your network — the app already tries three mirrors.</div>
        </div>
        <div style="display:flex;gap:8px;flex-wrap:wrap">
          <button class="btn btn-ghost" id="open-logs">${icon("folder")} Log folder</button>
          <button class="btn btn-ghost" id="open-backups">${icon("folder")} Backups folder</button>
        </div>
      </div>`;

    qs("#addons-save").addEventListener("click", async (event) => {
      const path = qs("#addons-dir").value.trim();
      await App.busy(event.currentTarget, async () => {
        try {
          await api("/api/settings", { method: "POST", body: { addonsDir: path } });
          await load();
          toast("AddOns folder saved.", "success");
        } catch (error) {
          toast(error.message, "error");
        }
      });
    });
    qs("#addons-browse").addEventListener("click", browseAddonsDir);
    qs("#addons-detect").addEventListener("click", async () => {
      const result = await api("/api/detect", { method: "POST", body: {} });
      const holder = qs("#settings-detected");
      const list = result.candidates || [];
      if (!list.length) {
        holder.innerHTML = `<div class="small faint">No game folders found. Use “Browse”.</div>`;
        return;
      }
      holder.innerHTML = list
        .map(
          (item) => `<button class="btn btn-sm" style="margin:0 6px 6px 0" data-dir="${esc(item.path)}">
            ${icon("folder")} ${esc(item.path)} <span class="faint">(${item.addonCount})</span></button>`
        )
        .join("");
      qsa("[data-dir]", holder).forEach((button) => {
        button.addEventListener("click", () => setAddonsDir(button.dataset.dir));
      });
    });
    qs("#addons-open").addEventListener("click", () => openKind("addons"));
    qs("#pref-save").addEventListener("click", async () => {
      await api("/api/settings", {
        method: "POST",
        body: {
          autoCheck: qs("#pref-autocheck").checked,
          checkIntervalMinutes: Number(qs("#pref-interval").value),
        },
      });
      toast("Preferences saved.", "success");
      await load();
    });
    qs("#pref-clear").addEventListener("click", async () => {
      try {
        await api("/api/cache/clear", { method: "POST", body: {} });
        toast("Cached list cleared — checking again.", "info");
        await refresh(false);
      } catch (error) {
        toast(error.message, "error");
      }
    });
    qs("#open-logs").addEventListener("click", () => openKind("logs"));
    qs("#open-backups").addEventListener("click", () => openKind("backups"));
    qs("#manifest-save").addEventListener("click", async (event) => {
      const url = qs("#manifest-url").value.trim();
      await App.busy(event.currentTarget, async () => {
        try {
          await api("/api/settings", { method: "POST", body: { manifestUrl: url } });
          await load();
          toast("Addon list address saved.", "success");
          await refresh(false);
        } catch (error) {
          toast(error.message, "error");
        }
      });
    });
  }

  async function detectDirs() {
    state.detectedLoaded = true;
    try {
      const result = await api("/api/detect", { method: "POST", body: {} });
      state.detected = result.candidates || [];
    } catch (error) {
      state.detected = [];
    }
    renderDetected();
  }

  async function browseAddonsDir() {
    try {
      const path = await App.pickFolder({
        title: "Choose your AddOns folder",
        initial: state.data.addonsDir || "",
        hint: `This is usually ${addonsExample()}.`,
      });
      if (!path) return;
      await setAddonsDir(path);
    } catch (error) {
      toast(error.message, "error");
    }
  }

  async function setAddonsDir(path) {
    try {
      await api("/api/settings", { method: "POST", body: { addonsDir: path } });
      await load();
      toast("AddOns folder set.", "success");
    } catch (error) {
      toast(error.message, "error");
    }
  }

  function openKind(kind) {
    api("/api/open", { method: "POST", body: { kind } }).catch((error) => toast(error.message, "error"));
  }
})();
