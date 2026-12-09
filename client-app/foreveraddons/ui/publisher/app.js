/* Publisher app - edit addons in the repo and push them to GitHub. */

(() => {
  "use strict";

  const { icon, esc, qs, qsa, api, toast, modal, confirm, runJob, fmtSize, fmtDate, timeAgo, gradientFor, initials, pill } = App;

  const PAGE_META = {
    addons: { title: "Your addons", sub: "" },
    publish: { title: "Publish", sub: "Send your latest changes to everyone" },
    history: { title: "History", sub: "What has been published so far" },
    settings: { title: "Settings", sub: "Where your repository lives and how publishing behaves" },
  };

  const prettyRemote = (url) => String(url || "").replace(/\.git$/i, "");

  const state = {
    data: null,
    page: "addons",
    filter: "all",
    search: "",
    editing: null,
    loadFiles: [],
    preview: null,
    history: null,
  };

  // ------------------------------------------------------------------ boot

  document.addEventListener("DOMContentLoaded", async () => {
    bindChrome();
    await load();
    const wanted = (location.hash || "").replace("#", "");
    if (wanted && PAGE_META[wanted]) go(wanted);
    window.setInterval(pollSource, 7000);
    window.addEventListener("focus", pollSource);
  });

  function bindChrome() {
    qsa("#nav .nav-item").forEach((node) => {
      node.addEventListener("click", () => go(node.dataset.page));
    });
    qs("#drawer-close").addEventListener("click", closeDrawer);
    qs("#overlay").addEventListener("click", closeDrawer);
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && !qs("#modal-root")) closeDrawer();
    });
    qs("#addon-search").addEventListener(
      "input",
      App.debounce((event) => {
        state.search = event.target.value.trim().toLowerCase();
        renderAddonGrid();
      }, 120)
    );
    qsa("#addon-filters .chip").forEach((chip) => {
      chip.addEventListener("click", () => {
        state.filter = chip.dataset.filter;
        qsa("#addon-filters .chip").forEach((node) => node.classList.toggle("active", node === chip));
        renderAddonGrid();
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
    if (page === "publish") loadPreview();
    if (page === "history") loadHistory();
    if (page === "settings") renderSettings();
    if (page === "addons") renderAddons();
  }

  // ------------------------------------------------------------------ render

  function render() {
    if (!state.data) return;
    renderMeta();
    renderTopbar();
    renderAddons();
    renderSettings();
    if (state.page === "publish") loadPreview();
    if (state.page === "history") loadHistory();
  }

  function renderMeta() {
    const data = state.data;
    const git = data.git || {};
    qs("#meta-branch").textContent = git.branch || "—";
    qs("#meta-changes").textContent = data.isGit ? `${(git.changes || []).length} file(s)` : "no git";
    qs("#meta-version").textContent = `v${data.appVersion}`;
    const publishable = (data.addons || []).filter((a) => a.state !== "published").length;
    qs("#badge-addons").textContent = (data.addons || []).length;
    qs("#badge-publish").textContent = publishable;
  }

  function sourceChanges() {
    return (state.data?.addons || []).filter((addon) => addon.sourceState === "changed");
  }

  function renderTopbar() {
    const meta = PAGE_META[state.page] || PAGE_META.addons;
    qs("#page-title").textContent = meta.title;
    const data = state.data || {};
    let sub = meta.sub;
    if (state.page === "addons") {
      if (data.repoPath) sub = data.repoPath;
      else sub = "No repository connected yet";
    }
    if (state.page === "publish") {
      sub = data.git && data.git.branch ? `Branch ${data.git.branch} · ${prettyRemote(data.git.remote)}` : meta.sub;
    }
    qs("#page-sub").textContent = sub;
    qs("#page-sub").title = sub;

    const actions = qs("#topbar-actions");
    actions.innerHTML = "";
    const add = (label, opts = {}, handler) => {
      const button = App.el("button", { class: `btn ${opts.class || ""}`.trim() }, `${opts.icon ? icon(opts.icon) : ""}${label}`);
      button.addEventListener("click", handler);
      actions.appendChild(button);
      return button;
    };

    if (state.page === "addons") {
      const changes = sourceChanges().length;
      if (changes) {
        add(`Update all (${changes})`, { icon: "arrowUp", class: "btn-primary" }, () =>
          syncAddons(sourceChanges().map((addon) => addon.id))
        );
      }
      add("Refresh", { icon: "refresh", class: "btn-ghost" }, async () => {
        await load();
        toast("Re-scanned your folder and the repository.", "success");
      });
      add("Open folder", { icon: "folder", class: "btn-ghost" }, () => openFolder());
      add("New addon", { icon: "plus", class: changes ? "" : "btn-primary" }, newAddonDialog);
    } else if (state.page === "publish") {
      add("Refresh", { icon: "refresh", class: "btn-ghost" }, loadPreview);
      add("Publish changes", { icon: "upload", class: "btn-primary" }, publish);
    } else if (state.page === "history") {
      add("Pull from GitHub", { icon: "download", class: "btn-ghost" }, pull);
    } else if (state.page === "settings") {
      if (state.data && state.data.isGit) {
        add("Open folder", { icon: "folder", class: "btn-ghost" }, () => openFolder());
      }
    }
  }

  // ------------------------------------------------------------------ addons

  function renderAddons() {
    const data = state.data;
    renderSetupBanner();
    const addons = data.addons || [];
    const shared = addons.filter((a) => !a.private);
    const privateAddons = addons.filter((a) => a.private);
    const changed = shared.filter((a) => a.state !== "published").length;
    const published = shared.filter((a) => a.state === "published").length;
    const totalFiles = shared.reduce((sum, a) => sum + (a.fileCount || 0), 0);
    const manifestInfo = data.manifest || {};

    const privateChip = qs("#chip-private");
    if (privateChip) {
      privateChip.innerHTML = `Private <span class="count">${privateAddons.length}</span>`;
      privateChip.style.display = privateAddons.length ? "" : "none";
    }

    qs("#addon-stats").innerHTML = `
      <div class="stat"><div class="value">${shared.length}</div><div class="label">Shared addons</div></div>
      <div class="stat ${changed ? "accent" : ""}"><div class="value">${changed}</div><div class="label">Waiting to publish</div></div>
      <div class="stat"><div class="value">${published}</div><div class="label">Published</div></div>
      ${privateAddons.length ? `<div class="stat"><div class="value">${privateAddons.length}</div><div class="label">Private</div></div>` : ""}
      <div class="stat"><div class="value">${totalFiles}</div><div class="label">Files</div></div>
      <div class="stat"><div class="value" style="font-size:15px;font-weight:600;padding-top:6px">${manifestInfo.exists ? timeAgo(manifestInfo.generated) : "never"}</div><div class="label">Last published</div></div>`;

    renderAddonGrid();
  }

  function renderSetupBanner() {
    const holder = qs("#setup-banner");
    const data = state.data;
    const git = data.git || {};
    let html = "";

    if (!data.repoExists) {
      html = `
        <div class="banner info">
          ${icon("info")}
          <div class="grow">
            <strong>Connect your addon repository</strong>
            <div class="small" style="margin-top:4px;opacity:.9">
              Point this app at the folder that holds your addon folders (the same layout as
              <span class="mono">${esc(data.expectedRepoUrl || "")}</span>).
            </div>
            <div style="display:flex;gap:8px;margin-top:12px;flex-wrap:wrap">
              <button class="btn btn-primary btn-sm" data-action="choose-repo">${icon("folder")} Choose folder…</button>
              <button class="btn btn-sm" data-action="clone">${icon("download")} Clone from GitHub</button>
              <button class="btn btn-sm" data-action="suggest">${icon("search")} Find it automatically</button>
            </div>
            <div id="suggest-list" style="margin-top:10px"></div>
          </div>
        </div>`;
    } else if (!data.isGit) {
      html = `
        <div class="banner">
          ${icon("alert")}
          <div class="grow">
            <strong>This folder is not a git repository</strong>
            <div class="small" style="margin-top:4px;opacity:.9">
              Publishing needs git. Connect this folder to <span class="mono">${esc(data.expectedRepoUrl || "")}</span>
              — it will create a commit and push your addons there.
            </div>
            <div style="display:flex;gap:8px;margin-top:10px">
              <button class="btn btn-sm" data-action="setup-git">${icon("git")} Set up Git here</button>
            </div>
          </div>
        </div>`;
    } else if (git.behind) {
      html = `
        <div class="banner info">
          ${icon("download")}
          <div class="grow">
            <strong>GitHub has ${git.behind} newer commit(s)</strong>
            <div class="small" style="margin-top:4px">Pull before publishing so you build on the latest version.</div>
            <div style="margin-top:10px"><button class="btn btn-sm" data-action="pull">${icon("download")} Pull now</button></div>
          </div>
        </div>`;
    }

    const source = data.source || {};
    const suggested = source.suggested || {};
    if (data.repoExists && !source.configured) {
      html += `
        <div class="banner info">
          ${icon("info")}
          <div class="grow">
            <strong>Point this app at the AddOns folder you actually play with</strong>
            <div class="small" style="margin-top:4px">
              Then any edit you make there shows up here with a one-click <strong>Update</strong> button.
            </div>
            <div style="display:flex;gap:8px;margin-top:10px;flex-wrap:wrap">
              ${suggested.path
                ? `<button class="btn btn-sm btn-primary" data-action="use-suggested">${icon("check")} Use ${esc(suggested.path)}</button>`
                : ""}
              <button class="btn btn-sm ${suggested.path ? "" : "btn-primary"}" data-action="choose-source">${icon("folder")} Choose folder…</button>
              <button class="btn btn-sm" data-action="detect-source">${icon("search")} Find it automatically</button>
            </div>
            <div id="source-suggest" style="margin-top:10px"></div>
          </div>
        </div>`;
    } else if (data.repoExists && !source.exists) {
      html += `
        <div class="banner">
          ${icon("alert")}
          <div class="grow">
            <strong>Your AddOns folder is missing</strong>
            <div class="small" style="margin-top:4px">${esc(source.sourceDir || "")} does not exist any more.</div>
            <div style="margin-top:10px"><button class="btn btn-sm" data-action="choose-source">${icon("folder")} Choose it again</button></div>
          </div>
        </div>`;
    }

    holder.innerHTML = html;
    qsa("[data-action]", holder).forEach((button) => {
      const action = button.dataset.action;
      if (action === "choose-repo") button.addEventListener("click", chooseRepo);
      if (action === "clone") button.addEventListener("click", cloneDialog);
      if (action === "suggest") button.addEventListener("click", suggestRepo);
      if (action === "setup-git") button.addEventListener("click", setupGit);
      if (action === "pull") button.addEventListener("click", pull);
      if (action === "choose-source") button.addEventListener("click", chooseSource);
      if (action === "detect-source") button.addEventListener("click", detectSource);
      if (action === "use-suggested") {
        button.addEventListener("click", () => {
          const path = ((state.data.source || {}).suggested || {}).path;
          if (path) setSourceDir(path);
        });
      }
    });
  }

  function renderAddonGrid() {
    const grid = qs("#addon-grid");
    const addons = (state.data.addons || []).filter((addon) => {
      if (state.filter === "private") return Boolean(addon.private);
      if (addon.private) return false;
      if (state.filter === "source" && addon.sourceState !== "changed") return false;
      if (state.filter === "changed" && addon.state === "published") return false;
      if (state.filter === "published" && addon.state !== "published") return false;
      if (state.filter === "unpublished" && addon.state !== "unpublished") return false;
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
          <h3>${state.data.repoExists ? "No addons match" : "No repository connected"}</h3>
          <p>${state.data.repoExists
            ? "Try a different search or filter."
            : "Pick the folder that holds your addon folders to get started."}</p>
        </div>`;
      return;
    }

    grid.innerHTML = addons
      .map((addon) => {
        const accent = gradientFor(addon.id);
        const sourceChanged = addon.sourceState === "changed";
        const isPrivate = Boolean(addon.private);
        const version = sourceChanged && addon.sourceVersion && addon.sourceVersion !== addon.version
          ? `${esc(addon.version)} <span class="faint">→</span> ${esc(addon.sourceVersion)}`
          : esc(addon.version);
        const statePill = isPrivate
          ? pill("private")
          : sourceChanged
            ? pill("source-changed")
            : pill(addon.state);
        const action = isPrivate
          ? `<button class="btn btn-sm" data-share="${esc(addon.id)}">${icon("eye")} Share</button>`
          : `<button class="btn btn-ghost btn-sm" data-private="${esc(addon.id)}" title="Keep this addon for myself (never shipped)">${icon("eyeOff")}</button>`;
        return `
        <div class="addon-card${isPrivate ? " is-private" : ""}" data-id="${esc(addon.id)}">
          <div class="addon-icon" style="background:${accent}">${esc(initials(addon.title, addon.id))}</div>
          <div class="addon-body">
            <div class="addon-head">
              <span class="addon-title truncate">${esc(addon.title)}</span>
              <span class="addon-version">${version}</span>
            </div>
            <div class="addon-author truncate">${esc(addon.author || "no author")} · ${addon.fileCount} file(s) · ${fmtSize(addon.size)}</div>
            <div class="addon-notes">${esc(addon.notes || "No description in the .toc file.")}</div>
            <div class="addon-foot">
              ${statePill}
              ${addon.dirty && !sourceChanged ? `<span class="pill pill-grey no-dot">uncommitted</span>` : ""}
              <span class="spacer"></span>
              <span class="faint tiny mono">${esc(addon.id)}</span>
              ${sourceChanged && !isPrivate ? `<button class="btn btn-primary btn-sm" data-sync="${esc(addon.id)}">${icon("arrowUp")} Update</button>` : ""}
              ${action}
            </div>
          </div>
        </div>`;
      })
      .join("");

    qsa(".addon-card", grid).forEach((card) => {
      card.addEventListener("click", () => openEditor(card.dataset.id));
      qsa("[data-sync]", card).forEach((button) => {
        button.addEventListener("click", (event) => {
          event.stopPropagation();
          syncAddons([button.dataset.sync]);
        });
      });
      qsa("[data-private]", card).forEach((button) => {
        button.addEventListener("click", (event) => {
          event.stopPropagation();
          togglePrivate(button.dataset.private, true);
        });
      });
      qsa("[data-share]", card).forEach((button) => {
        button.addEventListener("click", (event) => {
          event.stopPropagation();
          togglePrivate(button.dataset.share, false);
        });
      });
    });
  }

  // ------------------------------------------------------------------ folder pickers

  async function chooseRepo() {
    const path = await App.pickFolder({
      title: "Where are your addons?",
      initial: state.data.repoPath || "",
      hint: "Pick the folder that contains your addon folders (for example …\\ForeverAddons).",
    });
    if (!path) return;
    await api("/api/settings", { method: "POST", body: { repoPath: path } });
    await load();
    toast("Repository connected.", "success");
  }

  async function suggestRepo() {
    const list = qs("#suggest-list");
    if (list) list.innerHTML = `<div class="small faint">Searching…</div>`;
    const result = await api("/api/suggest", { method: "POST", body: {} });
    const candidates = (result.candidates || []).filter((c) => c.looksRight);
    if (!candidates.length) {
      if (list) list.innerHTML = `<div class="small faint">Nothing found. Use “Choose folder…” instead.</div>`;
      return;
    }
    if (list) {
      list.innerHTML = candidates
        .map(
          (candidate) => `
        <button class="btn btn-sm" style="margin:0 6px 6px 0" data-path="${esc(candidate.path)}">
          ${icon("folder")} ${esc(candidate.path)}
          <span class="faint">(${candidate.addonCount})</span>
        </button>`
        )
        .join("");
      qsa("[data-path]", list).forEach((button) => {
        button.addEventListener("click", async () => {
          await api("/api/settings", { method: "POST", body: { repoPath: button.dataset.path } });
          await load();
          toast("Repository connected.", "success");
        });
      });
    }
  }

  function cloneDialog() {
    modal({
      title: "Clone the repository",
      body: `
        <div class="field">
          <label>Where should it go?</label>
          <div style="display:flex;gap:8px">
            <input class="input" id="clone-path" placeholder="C:\\Users\\you\\Documents\\ForeverAddons" value="">
            <button class="btn" id="clone-browse">${icon("folder")}</button>
          </div>
          <div class="hint">The folder must not exist yet (or be an empty folder).</div>
        </div>`,
      actions: [
        { label: "Cancel", class: "btn-ghost", value: false },
        {
          label: "Clone",
          class: "btn-primary",
          onClick: async ({ box }) => {
            const path = qs("#clone-path", box).value.trim();
            if (!path) { toast("Choose a folder first.", "warn"); return false; }
            const result = await api("/api/repo/clone", { method: "POST", body: { path } });
            await runJob(result.jobId, {
              onDone: async () => {
                await load();
                toast("Repository cloned.", "success");
              },
            });
          },
        },
      ],
    });
    setTimeout(() => {
      const browse = qs("#clone-browse");
      if (browse) {
        browse.addEventListener("click", async () => {
          const folder = await App.pickFolder({
            title: "Where should the repository go?",
            hint: "A new folder named ForeverAddons will be created inside the folder you pick.",
          });
          if (folder) qs("#clone-path").value = `${folder}\\${"ForeverAddons"}`;
        });
      }
    }, 30);
  }

  async function setupGit() {
    const ok = await confirm({
      title: "Set up Git in this folder?",
      message:
        "This creates a git repository here, connects it to your GitHub repo, " +
        "writes the first manifest and tries to push.<br><br>" +
        "Only use this for a folder that is <em>not</em> already on GitHub.",
      okLabel: "Set up Git",
    });
    if (!ok) return;
    const result = await api("/api/repo/setup", { method: "POST", body: {} });
    await runJob(result.jobId, {
      onDone: async () => { await load(); toast("Git repository ready.", "success"); },
    });
  }

  async function pull() {
    try {
      const result = await api("/api/git/pull", { method: "POST", body: {} });
      await runJob(result.jobId, {
        onDone: async () => { await load(); toast("Pulled the latest changes.", "success"); },
      });
    } catch (error) {
      toast(error.message, "error");
    }
  }

  function openFolder() {
    api("/api/open", { method: "POST", body: { path: state.data.repoPath } }).catch((error) =>
      toast(error.message, "error")
    );
  }

  async function togglePrivate(id, makePrivate) {
    const addon = (state.data.addons || []).find((item) => item.id === id);
    const title = (addon && addon.title) || id;
    if (makePrivate) {
      const ok = await confirm({
        title: `Keep ${title} for yourself?`,
        message:
          "It stays in your repository — versioned, backed up, yours — but disappears from the list " +
          "friends get. Their installed copies stay where they are and simply stop updating.<br><br>" +
          "Press <strong>Publish</strong> afterwards to apply it.",
        okLabel: "Make private",
      });
      if (!ok) return;
    }
    try {
      const result = await api("/api/addon/private", {
        method: "POST",
        body: { id, private: makePrivate },
      });
      state.data = result.state;
      render();
      toast(
        makePrivate
          ? `${title} is private now. Publish to apply it.`
          : `${title} is shared again. Publish to apply it.`,
        makePrivate ? "info" : "success"
      );
    } catch (error) {
      toast(error.message, "error", "Could not change that");
    }
  }

  // ------------------------------------------------------------------ source folder

  async function chooseSource() {
    const path = await App.pickFolder({
      title: "Which AddOns folder do you play with?",
      initial: (state.data.source || {}).sourceDir || "",
      hint: "The folder you edit addons in — usually …\\World of Warcraft\\_forever_\\Interface\\AddOns.",
    });
    if (!path) return;
    await setSourceDir(path);
  }

  async function setSourceDir(path) {
    try {
      await api("/api/settings", { method: "POST", body: { sourceDir: path } });
      lastSourceSig = "";
      await load();
      toast("AddOns folder connected.", "success");
    } catch (error) {
      toast(error.message, "error", "Could not use that folder");
    }
  }

  async function detectSource(targetId = "source-suggest") {
    const holder = qs(`#${targetId}`);
    try {
      const result = await api("/api/source/detect", { method: "POST", body: {} });
      const candidates = (result.candidates || []).filter((item) => item.addonCount > 0).slice(0, 6);
      if (!holder) return;
      if (!candidates.length) {
        holder.innerHTML = `<div class="small faint">Nothing found automatically — use “Choose folder…”.</div>`;
        return;
      }
      holder.innerHTML = candidates
        .map(
          (item) =>
            `<button class="btn btn-sm" style="margin:0 6px 6px 0" data-src="${esc(item.path)}">
              ${icon("folder")} ${esc(item.path)} <span class="faint">(${item.addonCount})</span>
            </button>`
        )
        .join("");
      qsa("[data-src]", holder).forEach((button) => {
        button.addEventListener("click", () => setSourceDir(button.dataset.src));
      });
    } catch (error) {
      toast(error.message, "error");
    }
  }

  async function importFromSource() {
    let data;
    try {
      data = await api("/api/source/addons");
    } catch (error) {
      toast(error.message, "error");
      return;
    }
    const candidates = (data.addons || []).filter((addon) => !addon.inRepo);
    const body = `
      <div class="field">
        <input class="input" id="import-search" placeholder="Search ${candidates.length} addons in your folder…" autocomplete="off">
      </div>
      <div class="list" id="import-list" style="max-height:330px;overflow:auto"></div>`;
    App.modal({
      title: "Add an addon from your AddOns folder",
      body,
      actions: [{ label: "Close", class: "btn-ghost", value: false }],
    });

    const list = qs("#import-list");
    const draw = (filter = "") => {
      const query = filter.trim().toLowerCase();
      const rows = candidates.filter((addon) =>
        !query || `${addon.title} ${addon.id}`.toLowerCase().includes(query)
      );
      list.innerHTML = rows.length
        ? rows
            .map(
              (addon) => `
          <button class="list-row clickable" style="width:100%;text-align:left" data-import="${esc(addon.id)}">
            <div class="addon-icon" style="width:30px;height:30px;border-radius:8px;font-size:12px;background:${gradientFor(addon.id)}">${esc(initials(addon.title, addon.id))}</div>
            <span class="grow" style="min-width:0">
              <span style="display:block;font-weight:550" class="truncate">${esc(addon.title)}</span>
              <span class="faint tiny mono">${esc(addon.id)} · ${esc(addon.version || "no version")}</span>
            </span>
            <span class="pill pill-purple no-dot">Add</span>
          </button>`
            )
            .join("")
        : `<div class="empty" style="padding:24px"><h3 style="font-size:13px">Nothing matches</h3></div>`;
      qsa("[data-import]", list).forEach((button) => {
        button.addEventListener("click", () => {
          App.closeModal();
          syncAddons([button.dataset.import]);
        });
      });
    };
    draw();
    qs("#import-search").addEventListener("input", (event) => draw(event.target.value));
  }

  async function syncAddons(ids) {
    if (!ids.length) return;
    const chosen = ids
      .map((id) => (state.data.addons || []).find((addon) => addon.id === id))
      .filter(Boolean);
    const pending = chosen.filter((addon) => addon.state !== "published");
    if (pending.length) {
      const names = pending.map((addon) => addon.title).join(", ");
      const plural = pending.length === 1;
      const ok = await confirm({
        title: plural ? `Replace ${pending[0].title} in the repo?` : `Replace ${pending.length} addons in the repo?`,
        message:
          `<strong>${esc(names)}</strong> ${plural ? "has" : "have"} unpublished changes in the repository. ` +
          `Updating from your AddOns folder replaces ${plural ? "that copy" : "those copies"}.`,
        okLabel: "Update and publish",
      });
      if (!ok) return;
    }
    try {
      const result = await api("/api/addon/sync", { method: "POST", body: { ids } });
      await App.runJob(result.jobId, {
        onDone: async (job) => {
          lastSourceSig = "";
          await load();
          const payload = job.result || {};
          if (payload.published) {
            const names = (payload.synced || ids).join(", ");
            toast(`Published ${names}. Friends get it on their next check.`, "success");
          }
        },
      });
    } catch (error) {
      toast(error.message, "error", "Update failed");
    }
  }

  let lastSourceSig = "";

  async function pollSource() {
    if (document.hidden || App.isBusy()) return;
    if (!state.data || !state.data.repoExists) return;
    let source;
    try {
      source = await api("/api/source/status");
    } catch (error) {
      return;
    }
    const signature =
      JSON.stringify(source.addons || {}) + `|${source.exists ? 1 : 0}|${source.sourceDir}`;
    if (signature === lastSourceSig) return;
    const first = !lastSourceSig;
    lastSourceSig = signature;
    state.data.source = source;
    applySource(source);
    renderAddons();
    renderTopbar();
    renderMeta();
    const count = sourceChanges().length;
    if (!first && count) {
      toast(`${count} addon${count === 1 ? "" : "s"} changed in your AddOns folder.`, "info", "Ready to update");
    }
  }

  function applySource(source) {
    const map = (source && source.addons) || {};
    (state.data.addons || []).forEach((addon) => {
      const info = map[addon.id] || {};
      addon.sourceState = info.state || "off";
      addon.sourceVersion = info.version || "";
    });
  }

  // ------------------------------------------------------------------ editor drawer

  function showDrawer() {
    qs("#overlay").classList.add("show");
    qs("#drawer").classList.add("show");
  }

  function closeDrawer() {
    qs("#overlay").classList.remove("show");
    qs("#drawer").classList.remove("show");
    state.editing = null;
  }

  async function openEditor(id) {
    try {
      const detail = await api(`/api/addon?id=${encodeURIComponent(id)}`);
      state.editing = detail;
      state.loadFiles = [...(detail.loadFiles || [])];
      renderEditor();
      showDrawer();
    } catch (error) {
      toast(error.message, "error", "Could not open that addon");
    }
  }

  function renderEditor() {
    const detail = state.editing;
    if (!detail) return;
    const addon = (state.data.addons || []).find((a) => a.id === detail.id) || {};
    qs("#drawer-icon").style.background = gradientFor(detail.id);
    qs("#drawer-icon").textContent = initials(addon.title, detail.id);
    qs("#drawer-title").textContent = addon.title || detail.id;
    qs("#drawer-sub").textContent = `${detail.id} · ${detail.published ? `published as ${detail.publishedVersion}` : "never published"}${detail.private ? " · private" : ""}`;

    const fields = detail.fields || {};
    const value = (key) => esc(fields[key] || "");
    const field = (key, label, hint = "", extra = "") => `
      <div class="field">
        <label>${label}</label>
        <input class="input" data-field="${key}" value="${value(key)}" ${extra}>
        ${hint ? `<div class="hint">${hint}</div>` : ""}
      </div>`;

    qs("#drawer-body").innerHTML = `
      ${(detail.issues || []).length ? `
      <div class="banner ${(detail.issues || []).some((i) => i.level === "error") ? "error" : ""}" style="margin-bottom:16px">
        ${icon("alert")}
        <div class="grow small">
          ${(detail.issues || []).map((issue) => `<div>${esc(issue.message)}</div>`).join("")}
        </div>
      </div>` : ""}

      <h3>Basics</h3>
      <div class="field">
        <label>Title</label>
        <input class="input" data-field="Title" value="${value("Title")}">
      </div>
      <div class="field-row">
        <div class="field">
          <label>Version</label>
          <input class="input mono" data-field="Version" value="${value("Version")}">
          <div class="hint" style="display:flex;gap:6px;margin-top:8px">
            <button class="btn btn-sm" data-bump="patch">Patch</button>
            <button class="btn btn-sm" data-bump="minor">Minor</button>
            <button class="btn btn-sm" data-bump="major">Major</button>
          </div>
        </div>
        <div class="field">
          <label>Author</label>
          <input class="input" data-field="Author" value="${value("Author")}">
        </div>
      </div>
      <div class="field">
        <label>Description shown to your friends</label>
        <textarea class="textarea" data-field="Notes" rows="3">${value("Notes")}</textarea>
      </div>

      <h3>Game details</h3>
      <div class="field-row">
        ${field("Interface", "Interface version", "Usually 16001 for this server.")}
        ${field("AllowLoadGameType", "AllowLoadGameType", "e.g. <span class='mono'>forever</span>")}
      </div>
      <div class="field-row">
        ${field("SavedVariables", "SavedVariables", "One name per line is not needed — commas are fine.")}
        ${field("IconTexture", "Icon texture", "e.g. <span class='mono'>Interface\\Icons\\Trade_Fishing</span>")}
      </div>

      <div class="hr"></div>
      <h3>Load order <span class="faint small">(.toc file list)</span></h3>
      <div id="load-files" style="display:flex;flex-direction:column;gap:5px"></div>
      <div style="display:flex;gap:8px;margin-top:9px">
        <select class="select" id="add-file-select" style="flex:1">
          <option value="">Add a file that is not listed…</option>
        </select>
      </div>

      <div class="hr"></div>
      <h3>Files in this folder</h3>
      <div class="list" id="file-table"></div>

      <div class="hr"></div>
      <div class="kv">
        <div class="k">Folder</div><div class="v mono">${esc(detail.folder)}</div>
        <div class="k">.toc file</div><div class="v mono">${esc(detail.tocPath.split("\\").pop())}</div>
        <div class="k">Content hash</div><div class="v mono">${esc((detail.localHash || "").slice(0, 16))}…</div>
        <div class="k">Published hash</div><div class="v mono">${detail.publishedHash ? esc(detail.publishedHash.slice(0, 16)) + "…" : "—"}</div>
      </div>`;

    renderLoadFiles();
    renderFileTable();
    renderAddFileSelect();

    qsa("[data-bump]").forEach((button) => {
      button.addEventListener("click", () => bump(button.dataset.bump));
    });

    qs("#drawer-foot").innerHTML = `
      <button class="btn btn-danger btn-sm" id="delete-addon">${icon("trash")} Delete</button>
      <button class="btn btn-sm" id="toggle-private">${detail.private ? `${icon("eye")} Share with friends` : `${icon("eyeOff")} Keep private`}</button>
      <span class="spacer"></span>
      <button class="btn btn-ghost" id="cancel-edit">Cancel</button>
      <button class="btn btn-primary" id="save-addon">${icon("save")} Save changes</button>`;

    qs("#toggle-private").addEventListener("click", () => {
      const next = !detail.private;
      closeDrawer();
      togglePrivate(detail.id, next);
    });
    qs("#delete-addon").addEventListener("click", deleteAddon);
    qs("#cancel-edit").addEventListener("click", closeDrawer);
    qs("#save-addon").addEventListener("click", (event) => saveEditor(event.currentTarget));
  }

  function renderLoadFiles() {
    const holder = qs("#load-files");
    if (!holder) return;
    if (!state.loadFiles.length) {
      holder.innerHTML = `<div class="faint small">No files listed. The addon will not load anything.</div>`;
      return;
    }
    holder.innerHTML = state.loadFiles
      .map(
        (name, index) => `
      <div class="list-row" style="padding:7px 10px">
        <span class="mono" style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis">${esc(name)}</span>
        <button class="btn btn-ghost btn-sm" data-move="${index}:-1" title="Move up" ${index === 0 ? "disabled" : ""}>↑</button>
        <button class="btn btn-ghost btn-sm" data-move="${index}:1" title="Move down" ${index === state.loadFiles.length - 1 ? "disabled" : ""}>↓</button>
        <button class="btn btn-ghost btn-sm" data-remove="${index}" title="Remove">×</button>
      </div>`
      )
      .join("");
    qsa("[data-remove]", holder).forEach((button) => {
      button.addEventListener("click", () => {
        state.loadFiles.splice(Number(button.dataset.remove), 1);
        renderLoadFiles();
        renderAddFileSelect();
        renderFileTable();
      });
    });
    qsa("[data-move]", holder).forEach((button) => {
      button.addEventListener("click", () => {
        const [index, delta] = button.dataset.move.split(":").map(Number);
        const target = index + delta;
        if (target < 0 || target >= state.loadFiles.length) return;
        const [item] = state.loadFiles.splice(index, 1);
        state.loadFiles.splice(target, 0, item);
        renderLoadFiles();
      });
    });
  }

  function renderFileTable() {
    const holder = qs("#file-table");
    if (!holder) return;
    const files = state.editing.files || [];
    holder.innerHTML = files
      .map(
        (file) => `
      <div class="list-row" style="padding:8px 12px">
        <span style="color:${file.inToc ? "var(--green)" : "var(--text-faint)"};width:16px">${file.inToc ? icon("check") : "—"}</span>
        <span class="mono" style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis">${esc(file.path)}</span>
        <span class="faint tiny nowrap">${fmtSize(file.size)}</span>
      </div>`
      )
      .join("");
  }

  function renderAddFileSelect() {
    const select = qs("#add-file-select");
    if (!select) return;
    const files = state.editing.files || [];
    const options = files
      .filter((file) => !state.loadFiles.includes(file.path))
      .map((file) => `<option value="${esc(file.path)}">${esc(file.path)}</option>`)
      .join("");
    select.innerHTML = `<option value="">Add a file that is not listed…</option>${options}`;
    select.onchange = () => {
      const value = select.value;
      if (!value) return;
      state.loadFiles.push(value);
      renderLoadFiles();
      renderFileTable();
      renderAddFileSelect();
    };
  }

  function collectFields() {
    const fields = { ...(state.editing.fields || {}) };
    qsa("[data-field]").forEach((input) => {
      fields[input.dataset.field] = input.value;
    });
    return fields;
  }

  async function saveEditor(button) {
    const detail = state.editing;
    if (!detail) return;
    await App.busy(button, async () => {
      try {
        const result = await api("/api/addon/save", {
          method: "POST",
          body: { id: detail.id, fields: collectFields(), files: state.loadFiles },
        });
        state.editing = result.addon;
        state.loadFiles = [...(result.addon.loadFiles || [])];
        renderEditor();
        await load();
        toast("Saved. Publish when you are ready.", "success");
      } catch (error) {
        toast(error.message, "error", "Could not save");
      }
    });
  }

  async function bump(level) {
    const detail = state.editing;
    if (!detail) return;
    try {
      const result = await api("/api/addon/bump", { method: "POST", body: { id: detail.id, level } });
      const input = qs('[data-field="Version"]');
      if (input) input.value = result.version;
      state.editing.fields.Version = result.version;
      toast(`Version bumped to ${result.version}`, "success");
    } catch (error) {
      toast(error.message, "error");
    }
  }

  async function deleteAddon() {
    const detail = state.editing;
    if (!detail) return;
    const ok = await confirm({
      title: `Delete ${detail.id}?`,
      message:
        "This removes the addon folder from your repository (and from GitHub on the next publish).<br><br>" +
        "Friends who installed it keep their copy until they remove it.",
      okLabel: "Delete addon",
      danger: true,
    });
    if (!ok) return;
    try {
      await api("/api/addon/delete", { method: "POST", body: { id: detail.id, confirm: true } });
      closeDrawer();
      await load();
      toast(`${detail.id} deleted.`, "success");
    } catch (error) {
      toast(error.message, "error");
    }
  }

  function newAddonDialog() {
    if (!state.data.repoExists) {
      toast("Connect your repository first.", "warn");
      return;
    }
    modal({
      title: "New addon",
      body: `
        <div class="field">
          <label>Folder name</label>
          <input class="input mono" id="new-folder" placeholder="MyAddon" value="">
          <div class="hint">Letters, numbers and underscores. This is the folder name in the repository.</div>
        </div>
        <div class="field">
          <label>Title</label>
          <input class="input" id="new-title" placeholder="My Addon" value="">
        </div>
        <div class="field-row">
          <div class="field"><label>Version</label><input class="input mono" id="new-version" value="1.0.0"></div>
          <div class="field"><label>Author</label><input class="input" id="new-author" value=""></div>
        </div>
        <div class="field">
          <label>Description</label>
          <textarea class="textarea" id="new-notes" rows="2" placeholder="What does it do?"></textarea>
        </div>
        <label class="checkbox">
          <input type="checkbox" id="new-private">
          <span>Private — only for me, never shipped to friends</span>
        </label>`,
      actions: [
        { label: "Cancel", class: "btn-ghost", value: false },
        {
          label: "Create addon",
          class: "btn-primary",
          onClick: async ({ box }) => {
            const body = {
              folder: qs("#new-folder", box).value.trim(),
              title: qs("#new-title", box).value.trim(),
              version: qs("#new-version", box).value.trim(),
              author: qs("#new-author", box).value.trim(),
              notes: qs("#new-notes", box).value.trim(),
              private: qs("#new-private", box).checked,
            };
            if (!body.folder) { toast("Folder name is required.", "warn"); return false; }
            try {
              const result = await api("/api/addon/create", { method: "POST", body });
              await load();
              toast(`${result.id} created. Add your Lua files to the folder.`, "success");
              openEditor(result.id);
            } catch (error) {
              toast(error.message, "error", "Could not create addon");
              return false;
            }
          },
        },
      ],
    });
    setTimeout(() => qs("#new-folder")?.focus(), 40);
  }

  // ------------------------------------------------------------------ publish

  async function loadPreview() {
    if (!state.data || !state.data.repoExists) {
      renderPublishBody(null);
      return;
    }
    qs("#publish-body").innerHTML = `<div class="empty"><div class="spinner" style="margin:0 auto 8px"></div>Building the manifest…</div>`;
    try {
      state.preview = await api("/api/manifest/preview");
    } catch (error) {
      qs("#publish-body").innerHTML = `<div class="banner error">${icon("alert")}<div class="grow">${esc(error.message)}</div></div>`;
      return;
    }
    renderPublishBody(state.preview);
  }

  function renderPublishBody(preview) {
    const holder = qs("#publish-body");
    if (!preview) {
      holder.innerHTML = `
        <div class="empty">${icon("cloud")}<h3>No repository connected</h3>
        <p>Open Settings and choose the folder that holds your addons.</p></div>`;
      return;
    }
    const summary = preview.summary || {};
    const total = (summary.added || []).length + (summary.updated || []).length + (summary.removed || []).length;
    const git = preview.git || {};

    if (!summary.changed) {
      holder.innerHTML = `
        <div class="empty">
          ${icon("check")}
          <h3>Everything is published</h3>
          <p>Your manifest matches what is on disk. Edit an addon (or bump a version) and come back here.</p>
          <button class="btn btn-sm" id="recheck">${icon("refresh")} Check again</button>
        </div>
        <div class="section-head"><h2>Latest manifest</h2></div>
        <div class="card tight">
          <div class="kv">
            <div class="k">Addons</div><div class="v">${(preview.manifest.addons || []).length}</div>
            <div class="k">Generated</div><div class="v">${esc(fmtDate((preview.manifest || {}).generated))}</div>
            <div class="k">Uncommitted files</div><div class="v">${(git.changes || []).length}</div>
          </div>
        </div>`;
    } else {
      const isPrivateNow = (addonId) =>
        (state.data.addons || []).some((addon) => addon.id === addonId && addon.private);

      const row = (item, kind) => {
        const nowPrivate = kind === "removed" && isPrivateNow(item.id);
        const detail =
          kind === "updated" && item.previousVersion
            ? `${esc(item.previousVersion)} → ${esc(item.version)}${item.versionChanged ? "" : " (content changed)"}`
            : kind === "added"
              ? "New addon"
              : nowPrivate
                ? "Now private — friends keep their copy but stop getting updates"
                : "Removed from the repository";
        const tag = nowPrivate
          ? pill("private", "Private")
          : pill(
              kind === "added" ? "unpublished" : kind === "removed" ? "error" : "changed",
              kind === "added" ? "New" : kind === "removed" ? "Remove" : item.versionChanged ? "Updated" : "Changed"
            );
        return `
        <div class="list-row">
          <div class="addon-icon" style="width:30px;height:30px;border-radius:8px;font-size:13px;background:${gradientFor(item.id)}">${esc(initials(item.title, item.id))}</div>
          <div class="grow">
            <div style="display:flex;gap:8px;align-items:baseline">
              <span style="font-weight:600">${esc(item.title || item.id)}</span>
              <span class="mono faint tiny">${esc(item.version || "")}</span>
            </div>
            <div class="faint tiny">${detail}</div>
          </div>
          ${tag}
        </div>`;
      };

      holder.innerHTML = `
        <div class="stats">
          <div class="stat accent"><div class="value">${total}</div><div class="label">Changes</div></div>
          <div class="stat"><div class="value">${(summary.updated || []).length}</div><div class="label">Updated</div></div>
          <div class="stat"><div class="value">${(summary.added || []).length}</div><div class="label">New</div></div>
          <div class="stat"><div class="value">${(summary.removed || []).length}</div><div class="label">Removed</div></div>
          <div class="stat"><div class="value">${(git.changes || []).length}</div><div class="label">Changed files</div></div>
        </div>

        <div class="section-head"><h2>What will be published</h2></div>
        <div class="list" style="margin-bottom:18px">
          ${(summary.updated || []).map((item) => row(item, "updated")).join("")}
          ${(summary.added || []).map((item) => row(item, "added")).join("")}
          ${(summary.removed || []).map((item) => row(item, "removed")).join("")}
        </div>

        <div class="section-head"><h2>Commit</h2></div>
        <div class="card">
          <div class="field">
            <label>Commit message</label>
            <input class="input" id="commit-message" placeholder="Leave empty for an automatic message">
            <div class="hint">Pushed to <span class="mono">${esc(git.branch || "main")}</span> · ${esc(prettyRemote(git.remote))}</div>
          </div>
          ${(git.changes || []).length ? `
          <details style="margin-bottom:14px">
            <summary class="small muted" style="cursor:pointer;user-select:none">
              ${(git.changes || []).length} file(s) will be committed
            </summary>
            <div class="mono tiny" style="margin-top:8px;max-height:170px;overflow:auto;padding:10px;background:#080a0f;border:1px solid var(--border);border-radius:8px">
              ${(git.changes || []).map((change) => `<div><span class="faint">${esc(change.code.padEnd(2))}</span> ${esc(change.path)}</div>`).join("")}
            </div>
          </details>` : ""}
          <div style="display:flex;gap:9px;align-items:center">
            <button class="btn btn-primary" id="do-publish">${icon("upload")} Publish ${total} change(s)</button>
            <span class="faint small">Your friends see it the next time their app checks.</span>
          </div>
        </div>`;
    }

    qs("#do-publish")?.addEventListener("click", (event) => publish(event.currentTarget));
    qs("#recheck")?.addEventListener("click", loadPreview);
  }

  async function publish(button) {
    if (!state.data || !state.data.isGit) {
      toast(state.data && state.data.repoExists
        ? "Connect this folder to Git first (Settings → Set up Git here)."
        : "Connect your repository first.", "warn");
      return;
    }
    const messageNode = qs("#commit-message");
    const message = messageNode ? messageNode.value.trim() : "";
    let result;
    try {
      result = await api("/api/publish", { method: "POST", body: { message } });
    } catch (error) {
      toast(error.message, "error", "Publish failed");
      return;
    }
    const job = await runJob(result.jobId, {
      onDone: async (finished) => {
        const payload = finished.result || {};
        if (payload.published === false) {
          toast("Nothing to publish — already up to date.", "info");
        } else {
          toast("Published to GitHub.", "success");
        }
        await load();
        renderPublishResult(payload);
      },
    });
    if (job && job.status === "error") {
      await loadPreview();
    }
  }

  function renderPublishResult(payload) {
    const holder = qs("#publish-body");
    if (!payload || payload.published === false) {
      loadPreview();
      return;
    }
    holder.innerHTML = `
      <div class="empty" style="border-color:rgba(61,220,151,.35);background:rgba(61,220,151,.05)">
        ${icon("check")}
        <h3>Published</h3>
        <p>Commit <span class="mono">${esc(payload.commit || "")}</span> was pushed to
          <span class="mono">${esc(payload.branch || "main")}</span>.</p>
        <div style="display:flex;gap:8px;justify-content:center">
          <button class="btn btn-sm" id="back-to-publish">${icon("refresh")} Back to publish</button>
        </div>
      </div>
      <div class="section-head"><h2>Commit message</h2></div>
      <div class="card tight"><div class="mono small">${esc(payload.message || "")}</div></div>
      <div class="section-head"><h2>What changed</h2></div>
      <div class="card tight">
        <div class="kv">
          <div class="k">Files committed</div><div class="v">${payload.changedFiles || 0}</div>
          <div class="k">Updated addons</div><div class="v">${(payload.updated || []).join(", ") || "—"}</div>
          <div class="k">New addons</div><div class="v">${(payload.added || []).join(", ") || "—"}</div>
          <div class="k">Removed</div><div class="v">${(payload.removed || []).join(", ") || "—"}</div>
        </div>
      </div>`;
    qs("#back-to-publish")?.addEventListener("click", loadPreview);
  }

  // ------------------------------------------------------------------ history

  async function loadHistory() {
    const holder = qs("#history-body");
    if (!state.data || !state.data.repoExists) {
      holder.innerHTML = `<div class="empty">${icon("clock")}<h3>No repository yet</h3><p>Connect your folder in Settings.</p></div>`;
      return;
    }
    holder.innerHTML = `<div class="empty"><div class="spinner" style="margin:0 auto 8px"></div>Reading git history…</div>`;
    try {
      state.history = await api("/api/git/log");
    } catch (error) {
      holder.innerHTML = `<div class="banner error">${icon("alert")}<div class="grow">${esc(error.message)}</div></div>`;
      return;
    }
    const entries = state.history.entries || [];
    const manifest = state.data.manifest || {};
    holder.innerHTML = `
      <div class="stats">
        <div class="stat"><div class="value" style="font-size:15px;font-weight:600;padding-top:6px">${manifest.exists ? esc(timeAgo(manifest.generated)) : "never"}</div><div class="label">Manifest updated</div></div>
        <div class="stat"><div class="value">${manifest.count || 0}</div><div class="label">Addons in manifest</div></div>
        <div class="stat"><div class="value">${(state.data.git.changes || []).length}</div><div class="label">Uncommitted files</div></div>
      </div>
      <div class="section-head"><h2>Recent commits</h2></div>
      ${entries.length ? `<div class="list">${entries
        .map(
          (entry) => `
        <div class="list-row">
          <span class="mono faint tiny">${esc(entry.hash)}</span>
          <span class="grow small">${esc(entry.subject)}</span>
          <span class="faint tiny nowrap">${esc(entry.date)}</span>
        </div>`
        )
        .join("")}</div>` : `<div class="empty">${icon("clock")}<h3>No commits yet</h3><p>Publish something and it will show up here.</p></div>`}`;
  }

  // ------------------------------------------------------------------ settings

  function renderSettings() {
    const data = state.data;
    if (!data) return;
    const git = data.git || {};
    const settings = data.settings || {};
    const isGit = data.isGit;
    const source = data.source || {};
    qs("#settings-body").innerHTML = `
      <div class="card" style="margin-bottom:14px">
        <div class="panel-title"><h2 style="margin:0">Your AddOns folder</h2></div>
        <div class="field">
          <label>The folder you play and edit in</label>
          <div style="display:flex;gap:8px">
            <input class="input mono" id="source-dir" value="${esc(source.sourceDir || "")}" placeholder="…\\World of Warcraft\\_forever_\\Interface\\AddOns">
            <button class="btn" id="source-browse">${icon("folder")} Browse</button>
          </div>
          <div class="hint">
            When the files here differ from the repository, the AddOns page shows an
            <strong>Update</strong> button that copies them across and publishes.
          </div>
        </div>
        <div style="display:flex;gap:8px;flex-wrap:wrap">
          <button class="btn btn-primary" id="source-save">${icon("save")} Save</button>
          <button class="btn" id="source-detect">${icon("search")} Find it automatically</button>
          <button class="btn btn-ghost" id="source-open">${icon("external")} Open folder</button>
          <button class="btn btn-ghost" id="source-import">${icon("plus")} Add addon from my folder…</button>
        </div>
        <div id="source-detected" style="margin-top:12px"></div>
      </div>

      <div class="card" style="margin-bottom:14px">
        <div class="panel-title"><h2 style="margin:0">Repository folder</h2></div>
        <div class="field">
          <label>The folder that holds your addon folders</label>
          <div style="display:flex;gap:8px">
            <input class="input mono" id="repo-path" value="${esc(data.repoPath || "")}" placeholder="C:\\Users\\you\\Documents\\ForeverAddons">
            <button class="btn" id="repo-browse">${icon("folder")} Browse</button>
          </div>
          <div class="hint">Expected remote: <span class="mono">${esc(prettyRemote(git.remote || data.expectedRepoUrl || ""))}</span></div>
        </div>
        <div style="display:flex;gap:8px;flex-wrap:wrap">
          <button class="btn btn-primary" id="repo-save">${icon("save")} Save</button>
          <button class="btn" id="repo-clone">${icon("download")} Clone from GitHub</button>
          ${isGit ? `<button class="btn" id="repo-pull">${icon("download")} Pull</button>` : `<button class="btn" id="repo-setup">${icon("git")} Set up Git here</button>`}
          <button class="btn btn-ghost" id="repo-open">${icon("external")} Open in Explorer</button>
        </div>
        <div class="hr"></div>
        <div class="kv">
          <div class="k">Git repository</div><div class="v">${isGit ? `yes · branch ${esc(git.branch || "?")}` : "no"}</div>
          <div class="k">Uncommitted</div><div class="v">${(git.changes || []).length} file(s)</div>
          <div class="k">Ahead / behind</div><div class="v">${git.ahead || 0} / ${git.behind || 0}</div>
          <div class="k">Git available</div><div class="v">${data.gitAvailable ? "yes" : "no — install Git for Windows"}</div>
        </div>
      </div>

      <div class="card" style="margin-bottom:14px">
        <div class="panel-title"><h2 style="margin:0">Publishing</h2></div>
        <label class="checkbox" style="margin-bottom:12px">
          <input type="checkbox" id="pref-autobump" ${settings.autoBumpOnPublish ? "checked" : ""}>
          <span>Bump the patch version automatically when an addon changed but its version did not</span>
        </label>
        <div class="small faint">
          Version numbers are what your friends see in the addon list, so bumping keeps updates obvious.
        </div>
        <div style="margin-top:14px"><button class="btn" id="pref-save">${icon("save")} Save preferences</button></div>
      </div>

      <div class="card">
        <div class="panel-title"><h2 style="margin:0">Diagnostics</h2></div>
        <div class="kv" style="margin-bottom:14px">
          <div class="k">App version</div><div class="v">${esc(data.appVersion)}</div>
          <div class="k">Addons found</div><div class="v">${(data.addons || []).length}</div>
          <div class="k">Manifest</div><div class="v">${data.manifest && data.manifest.exists ? "present" : "not created yet"}</div>
        </div>
        <button class="btn btn-ghost" id="open-logs">${icon("folder")} Open log folder</button>
      </div>`;

    qs("#source-save").addEventListener("click", async (event) => {
      const path = qs("#source-dir").value.trim();
      await App.busy(event.currentTarget, async () => {
        try {
          await api("/api/settings", { method: "POST", body: { sourceDir: path } });
          lastSourceSig = "";
          await load();
          toast("AddOns folder saved.", "success");
        } catch (error) {
          toast(error.message, "error");
        }
      });
    });
    qs("#source-browse").addEventListener("click", chooseSource);
    qs("#source-detect").addEventListener("click", () => detectSource("source-detected"));
    qs("#source-import").addEventListener("click", importFromSource);
    qs("#source-open").addEventListener("click", () => {
      const path = (state.data.source || {}).sourceDir;
      if (!path) {
        toast("Choose your AddOns folder first.", "warn");
        return;
      }
      api("/api/open", { method: "POST", body: { path } }).catch((error) =>
        toast(error.message, "error")
      );
    });

    qs("#repo-save").addEventListener("click", async (event) => {
      const path = qs("#repo-path").value.trim();
      await App.busy(event.currentTarget, async () => {
        try {
          await api("/api/settings", { method: "POST", body: { repoPath: path } });
          await load();
          toast("Saved.", "success");
        } catch (error) {
          toast(error.message, "error");
        }
      });
    });
    qs("#repo-browse").addEventListener("click", chooseRepo);
    qs("#repo-clone").addEventListener("click", cloneDialog);
    qs("#repo-open").addEventListener("click", openFolder);
    qs("#repo-pull")?.addEventListener("click", pull);
    qs("#repo-setup")?.addEventListener("click", setupGit);
    qs("#pref-save").addEventListener("click", async () => {
      const autoBump = qs("#pref-autobump").checked;
      await api("/api/settings", { method: "POST", body: { autoBumpOnPublish: autoBump } });
      toast("Preferences saved.", "success");
      await load();
    });
    qs("#open-logs").addEventListener("click", () => {
      api("/api/open", { method: "POST", body: { kind: "logs" } }).catch((error) =>
        toast(error.message, "error")
      );
    });
  }
})();
