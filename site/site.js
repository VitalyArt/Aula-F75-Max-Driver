(() => {
  "use strict";
  const translations = window.aulaTranslations;
  const storageKey = "aula-docs-language";
  const releasePage = "https://github.com/VitalyArt/Aula-F75-Max-Driver/releases/latest";
  const api = "https://api.github.com/repos/VitalyArt/Aula-F75-Max-Driver/releases/latest";
  let language = "en";
  let assets = [];
  let releaseVersion = "";
  const resolve = value => Object.hasOwn(translations, value) ? value : "en";
  try { language = resolve(localStorage.getItem(storageKey)); } catch { /* Storage may be unavailable. */ }
  const select = document.querySelector("#language-select");
  const dictionary = () => translations[language];

  function validAssets(platform) {
    const extension = { macos: ".dmg", windows: ".exe", linux: ".deb", android: ".apk" }[platform];
    return assets.filter(asset => {
      if (!asset || typeof asset.name !== "string" || !asset.name.toLowerCase().endsWith(extension)) return false;
      try {
        if (platform === "windows" && !/^AulaF75MaxDriver-v[0-9a-z.-]+-Windows-(x64|arm64)\.exe$/i.test(asset.name)) return false;
        const url = new URL(asset.browser_download_url);
        return url.protocol === "https:" && url.hostname === "github.com" &&
          url.pathname.startsWith("/VitalyArt/Aula-F75-Max-Driver/releases/download/");
      } catch { return false; }
    });
  }

  function renderDownloads() {
    document.querySelectorAll("[data-platform]").forEach(container => {
      const platform = container.dataset.platform;
      const candidates = validAssets(platform);
      const multiArch = platform === "linux" || platform === "windows";
      const choices = multiArch ? candidates : candidates.slice(0, 1);
      const info = container.querySelector(".release-info");
      info.hidden = !releaseVersion || choices.length === 0;
      const format = { macos: "DMG", windows: "EXE", linux: "DEB", android: "APK" }[platform];
      info.textContent = info.hidden ? "" : `${dictionary().version} ${releaseVersion} · ${format}`;
      const options = container.querySelector(".download-options");
      options.replaceChildren();
      const key = {macos: "downloadMac", windows: "downloadWindows", linux: "downloadLinux", android: "downloadAndroid"}[platform];
      (choices.length ? choices : [null]).forEach(asset => {
        const wrapper = document.createElement("div");
        wrapper.className = "asset-choice";
        const link = document.createElement("a");
        link.className = "button";
        link.href = asset ? asset.browser_download_url : releasePage;
        link.textContent = dictionary()[asset ? key : "downloadPage"];
        if (asset && multiArch) {
          const architecture = platform === "windows" ? asset.name.match(/-Windows-(x64|arm64)\.exe$/i)?.[1] : asset.name.match(/_([^_]+)\.deb$/i)?.[1];
          const label = document.createElement("span");
          label.className = "architecture-label";
          const family = { x64: "Intel / AMD", amd64: "Intel / AMD", x86_64: "Intel / AMD", arm64: "ARM", aarch64: "ARM" }[architecture?.toLowerCase()];
          const description = family ? `${family} (${architecture})` : architecture || asset.name;
          label.textContent = `${dictionary().architecture}: ${description}`;
          wrapper.append(label);
          link.setAttribute("aria-label", `${dictionary()[key]} — ${description}`);
        }
        if (asset && Number.isFinite(asset.size)) {
          const size = (asset.size / 1048576).toLocaleString(language, { maximumFractionDigits: 1 });
          link.textContent += " · " + size + " " + dictionary().mb;
        }
        wrapper.append(link);
        options.append(wrapper);
      });
      container.querySelector(".download-hint").hidden = choices.length > 0;
    });
  }

  function applyLanguage(value) {
    language = resolve(value);
    document.documentElement.lang = language;
    document.querySelectorAll("[data-i18n]").forEach(element => {
      element.textContent = dictionary()[element.dataset.i18n];
    });
    ["alt", "aria-label"].forEach(attribute => {
      const data = attribute === "alt" ? "i18nAlt" : "i18nAria";
      document.querySelectorAll(attribute === "alt" ? "[data-i18n-alt]" : "[data-i18n-aria]").forEach(element => {
        element.setAttribute(attribute, dictionary()[element.dataset[data]]);
      });
    });
    document.querySelectorAll('meta[name="description"], meta[property="og:description"]').forEach(meta => {
      meta.content = dictionary().meta;
    });
    document.querySelectorAll(".copy-status").forEach(status => { status.textContent = ""; });
    if (select) select.value = language;
    const heading = document.querySelector("main:not(.home) h1");
    if (heading) document.title = heading.textContent + " · Aula F75 Max Driver";
    renderDownloads();
  }
  select?.addEventListener("change", () => {
    try { localStorage.setItem(storageKey, select.value); } catch { /* Keep the current selection usable. */ }
    applyLanguage(select.value);
  });
  document.querySelectorAll(".copy-button").forEach(button => {
    button.hidden = false;
    button.addEventListener("click", async () => {
      const box = button.closest(".commands");
      try {
        await navigator.clipboard.writeText(box.querySelector("code").textContent);
        box.querySelector(".copy-status").textContent = dictionary().copied;
      } catch {
        box.querySelector(".copy-status").textContent = dictionary().copyFailed;
      }
    });
  });
  function suggestPlatform() {
    const slot = document.querySelector("#suggestion");
    if (!slot) return;
    const os = navigator.userAgentData?.platform || navigator.platform;
    let platform;
    if (/Android/i.test(navigator.userAgent)) platform = "android";
    else if (/^Win/i.test(os)) platform = "windows";
    else if (/Mac/i.test(os) && navigator.maxTouchPoints < 2) platform = "macos";
    else if (/Linux/i.test(os) && !/CrOS/i.test(navigator.userAgent)) platform = "linux";
    if (!platform || !validAssets(platform).length) return;
    slot.querySelector(".download").dataset.platform = platform;
    slot.hidden = false;
    const more = document.querySelector(".hero-download");
    more.dataset.i18n = "other";
    more.textContent = dictionary().other;
    more.classList.remove("button");
  }

  // Keep the original image/link available even without JS or a dark image.
  function compareThemes(image, original = image) {
    const target = image.closest("a") || image;
    const frame = document.createElement("div");
    frame.className = "comparison";
    if (image.classList.contains("guide-shot")) {
      image.classList.remove("guide-shot");
      frame.classList.add("guide-shot");
    }
    target.replaceWith(frame);
    frame.append(target);
    const dark = new Image();
    dark.className = "theme-dark";
    dark.alt = "";
    dark.loading = image.loading || "eager";
    const handle = document.createElement("label");
    handle.className = "divider";
    const slider = document.createElement("input");
    slider.type = "range";
    slider.setAttribute("aria-label", dictionary().compareThemes);
    slider.dataset.i18nAria = "compareThemes";
    slider.value = original.dataset.split || "50";
    handle.append(slider);
    function render() {
      frame.style.setProperty("--split", slider.value + "%");
      original.dataset.split = slider.value;
    }
    slider.oninput = render;
    render();
    handle.onpointerdown = event => {
      if (!event.isPrimary || event.button !== 0) return;
      event.preventDefault();
      slider.focus({ preventScroll: true });
      handle.setPointerCapture(event.pointerId);
    };
    handle.onpointermove = event => {
      if (!handle.hasPointerCapture(event.pointerId)) return;
      const rect = frame.getBoundingClientRect();
      slider.value = String(100 * (event.clientX - rect.left) / rect.width);
      render();
    };
    dark.onload = () => frame.classList.add("paired");
    dark.src = original.dataset.dark;
    frame.append(dark, handle);
    return frame;
  }

  function setupGallery() {
    const triggers = [...document.querySelectorAll('figure a[href^="screenshots/"]')];
    const links = [...new Map(triggers.map(link => [link.href, link])).values()];
    if (!links.length || !window.HTMLDialogElement) return;
    const dialog = document.createElement("dialog");
    dialog.className = "viewer";
    dialog.innerHTML = '<button data-i18n-aria="close" autofocus>×</button><img alt=""><div><button data-i18n-aria="previous">←</button><span aria-live="polite"></span><button data-i18n-aria="next">→</button></div>';
    dialog.setAttribute("data-i18n-aria", "preview");
    document.body.append(dialog);
    const [close, previous, next] = dialog.querySelectorAll("button");
    const image = dialog.querySelector("img");
    let active;
    let index = 0;
    function show(n) {
      index = (n + links.length) % links.length;
      if (active) active.replaceWith(image);
      active = null;
      const original = links[index].querySelector("img");
      image.src = links[index].href;
      image.alt = original.alt;
      if (original.dataset.dark) {
        active = compareThemes(image, original);
        active.style.setProperty("--ratio", original.naturalWidth
          ? original.naturalWidth / original.naturalHeight
          : Number(original.getAttribute("width")) / Number(original.getAttribute("height")));
      }
      dialog.querySelector("span").textContent = (index + 1) + " / " + links.length;
    }
    triggers.forEach(link => link.addEventListener("click", event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey) return;
      event.preventDefault();
      show(links.findIndex(item => item.href === link.href));
      dialog.showModal();
    }));
    dialog.onclose = () => {
      for (const link of triggers) {
        const source = link.querySelector("img");
        const control = link.closest(".comparison")?.querySelector("input");
        if (control) {
          control.value = source.dataset.split;
          control.oninput();
        }
      }
    };
    close.onclick = () => dialog.close();
    previous.onclick = () => show(index - 1);
    next.onclick = () => show(index + 1);
    dialog.onkeydown = event => {
      if (event.target.matches("input")) return;
      if (event.key === "ArrowLeft") previous.click();
      if (event.key === "ArrowRight") next.click();
    };
    dialog.onclick = event => { if (event.target === dialog) dialog.close(); };
    let start;
    dialog.ontouchstart = event => { start = !event.target.closest(".divider") && event.touches.length === 1 ? event.touches[0] : null; };
    dialog.ontouchend = event => {
      if (!start) return;
      const end = event.changedTouches[0];
      const dx = end.clientX - start.clientX;
      if (Math.abs(dx) > Math.max(50, Math.abs(end.clientY - start.clientY))) show(index - Math.sign(dx));
      start = null;
    };
  }

  async function loadHistory() {
    const list = document.querySelector("#releases");
    if (!list) return;
    try {
      const response = await fetch(api.replace("/latest", "?per_page=10"), { signal: AbortSignal.timeout(8000) });
      if (!response.ok) return;
      const releases = await response.json();
      for (const item of releases.filter(r => !r.draft && !r.prerelease && r.tag_name).slice(0, 3)) {
        const details = document.createElement("details");
        const summary = document.createElement("summary");
        summary.textContent = [item.tag_name, item.published_at?.slice(0, 10)].filter(Boolean).join(" · ");
        const notes = document.createElement("p");
        notes.textContent = (item.body || "").replace(/^#{1,6} +/gm, "").replaceAll("**", "");
        const link = document.createElement("a");
        link.href = releasePage.replace("/latest", "/tag/") + encodeURIComponent(item.tag_name);
        link.textContent = "GitHub ↗";
        details.append(summary, notes, link);
        list.append(details);
      }
    } catch { /* Keep the static history link. */ }
  }

  const menu = document.getElementById("menu");
  function toggleNavigation(open) {
    menu.setAttribute("aria-expanded", String(open));
    menu.textContent = open ? "×" : "☰";
  }
  menu.onclick = () => toggleNavigation(menu.getAttribute("aria-expanded") !== "true");
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
      toggleNavigation(false);
      menu.focus();
    }
  });
  document.addEventListener("click", event => {
    if (!event.target.closest(".site-header")) toggleNavigation(false);
  });
  const legacy = { downloads: "download", features: "features", connections: "docs",
    gallery: "gallery", faq: "faq", history: "releases" };
  const hash = location.hash.slice(1);
  if (document.querySelector(".home") && Object.hasOwn(legacy, hash)) {
    location.replace(legacy[hash] + ".html" + location.hash);
  }
  document.querySelectorAll("img[data-dark]").forEach(image => compareThemes(image));
  setupGallery();
  loadHistory();
  applyLanguage(language);
  if (!document.querySelector("#suggestion, [data-platform]")) return;
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 8000);
  fetch(api, { signal: controller.signal, headers: { Accept: "application/vnd.github+json" } })
    .then(response => {
      if (!response.ok) throw new Error("Release unavailable");
      return response.json();
    })
    .then(release => {
      assets = Array.isArray(release.assets) ? release.assets : [];
      releaseVersion = typeof release.tag_name === "string" ? release.tag_name.replace(/^v(?=\d)/, "") : "";
      suggestPlatform();
      renderDownloads();
    })
    .catch(() => { /* The visible release-page links remain available. */ })
    .finally(() => clearTimeout(timeout));
})();
