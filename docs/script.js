/* FediCaption Promo Page Interactive Enhancements
 * Progressive enhancement: all download links and content work without JavaScript.
 */

(function () {
  "use strict";

  const REPO = "brokengoose/FediCaptionMobile";
  const THEME_STORAGE_KEY = "fedicaption-promo-theme";
  const VALID_THEMES = new Set(["dark", "light", "high-contrast"]);

  const liveRegion = document.getElementById("a11y-announcer");
  function announce(message) {
    if (!liveRegion) return;
    liveRegion.textContent = "";
    window.setTimeout(() => {
      liveRegion.textContent = message;
    }, 30);
  }

  /* -------------------------------------------------------------------------
   * 1. Theme Switcher (Dark, Light, WCAG AAA High Contrast)
   * ----------------------------------------------------------------------- */
  const themeButtons = Array.from(document.querySelectorAll("[data-theme-choice]"));

  function detectPreferredTheme() {
    try {
      const saved = window.localStorage.getItem(THEME_STORAGE_KEY);
      if (saved && VALID_THEMES.has(saved)) return saved;
    } catch (_) {
      // Ignore storage restrictions
    }
    if (window.matchMedia && window.matchMedia("(prefers-contrast: more)").matches) {
      return "high-contrast";
    }
    if (window.matchMedia && window.matchMedia("(prefers-color-scheme: light)").matches) {
      return "light";
    }
    return "dark";
  }

  function applyTheme(theme, shouldAnnounce) {
    const chosen = VALID_THEMES.has(theme) ? theme : "dark";
    document.documentElement.setAttribute("data-theme", chosen);
    const themeColorMeta = document.querySelector('meta[name="theme-color"]');
    if (themeColorMeta) {
      themeColorMeta.setAttribute("content", chosen === "light" ? "#ffffff" : "#000000");
    }
    themeButtons.forEach((btn) => {
      const active = btn.getAttribute("data-theme-choice") === chosen;
      btn.setAttribute("aria-pressed", String(active));
    });
    try {
      window.localStorage.setItem(THEME_STORAGE_KEY, chosen);
    } catch (_) {
      // Ignore storage restrictions
    }
    if (shouldAnnounce) {
      const label = chosen === "high-contrast" ? "WCAG AAA High Contrast" : chosen;
      announce("Theme switched to " + label + " mode.");
    }
  }

  applyTheme(detectPreferredTheme(), false);

  themeButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      applyTheme(btn.getAttribute("data-theme-choice"), true);
    });
  });

  /* -------------------------------------------------------------------------
   * 2. Smart OS Detection for Primary Hero Download CTA & Platform Highlight
   * ----------------------------------------------------------------------- */
  function detectPlatform() {
    const ua = (navigator.userAgent || "").toLowerCase();
    const platform = (navigator.userAgentData && navigator.userAgentData.platform
      ? navigator.userAgentData.platform
      : navigator.platform || ""
    ).toLowerCase();

    if (ua.includes("android")) return "android";
    if (/iphone|ipad|ipod/.test(ua) || (platform.includes("mac") && navigator.maxTouchPoints > 1)) {
      return "ios";
    }
    if (platform.includes("mac") || ua.includes("macintosh")) return "macos";
    if (platform.includes("win") || ua.includes("windows")) return "windows";
    if (platform.includes("linux") || ua.includes("linux")) return "linux";
    return null;
  }

  const detectedPlatform = detectPlatform();

  function updateHeroDownloadForPlatform(assetMap, versionTag) {
    const heroBtn = document.getElementById("hero-primary-download");
    const heroBtnLabel = document.getElementById("hero-download-label");
    if (!heroBtn || !heroBtnLabel) return;

    // Highlight matching card in Download Hub
    if (detectedPlatform) {
      document.querySelectorAll("[data-platform-card]").forEach((card) => {
        card.classList.toggle(
          "is-recommended",
          card.getAttribute("data-platform-card") === detectedPlatform
        );
      });
    }

    const platformTargets = {
      macos: { label: "Download for macOS", key: "macos" },
      android: { label: "Download Android APK", key: "android" },
      windows: { label: "Download for Windows (x64)", key: "windows-x64" },
      linux: { label: "Download for Linux (x64)", key: "linux-x64" },
      ios: { label: "iOS Build Guide", href: "#platform-ios" },
    };

    const match = detectedPlatform && platformTargets[detectedPlatform];
    if (!match) return;

    if (match.href) {
      heroBtn.setAttribute("href", match.href);
      heroBtnLabel.textContent = match.label;
      return;
    }

    const url = assetMap[match.key];
    if (url) {
      heroBtn.setAttribute("href", url);
      heroBtnLabel.textContent = match.label + (versionTag ? " (" + versionTag + ")" : "");
    }
  }

  /* -------------------------------------------------------------------------
   * 3. Live GitHub Releases API Refresh (falls back gracefully to v1.0.0-beta.5)
   * ----------------------------------------------------------------------- */
  function formatBytes(bytes) {
    if (!bytes || typeof bytes !== "number") return "";
    const mb = bytes / (1024 * 1024);
    return mb.toFixed(1) + " MB";
  }

  function collectFallbackAssets() {
    const map = {};
    document.querySelectorAll("[data-asset-key]").forEach((el) => {
      const key = el.getAttribute("data-asset-key");
      const href = el.getAttribute("href");
      if (key && href) map[key] = href;
    });
    return map;
  }

  const fallbackAssets = collectFallbackAssets();
  updateHeroDownloadForPlatform(fallbackAssets, "v1.0.0-beta.5");

  fetch("https://api.github.com/repos/" + REPO + "/releases?per_page=1", {
    headers: { Accept: "application/vnd.github+json" },
  })
    .then((res) => (res.ok ? res.json() : null))
    .then((releases) => {
      if (!Array.isArray(releases) || releases.length === 0) return;
      const latest = releases[0];
      if (!latest || !latest.tag_name) return;

      const tag = latest.tag_name;
      const releaseUrl = latest.html_url || "https://github.com/" + REPO + "/releases";

      document.querySelectorAll("[data-release-tag]").forEach((el) => {
        el.textContent = tag;
      });
      const releasePill = document.getElementById("release-pill-link");
      if (releasePill) releasePill.setAttribute("href", releaseUrl);

      const assets = Array.isArray(latest.assets) ? latest.assets : [];
      const findAsset = (pattern) =>
        assets.find((a) => a && typeof a.name === "string" && pattern.test(a.name));

      const matched = {
        macos: findAsset(/-macos\.zip$/i),
        android: findAsset(/-android\.apk$/i),
        "windows-x64": findAsset(/-windows-x64\.zip$/i),
        "windows-arm64": findAsset(/-windows-arm64\.zip$/i),
        "linux-x64": findAsset(/-linux-x64\.tar\.gz$/i),
        "linux-arm64": findAsset(/-linux-arm64\.tar\.gz$/i),
        "sha-macos": findAsset(/^SHA256SUMS-macos\.txt$/i),
        "sha-android": findAsset(/^SHA256SUMS-android\.txt$/i),
        "sha-windows-x64": findAsset(/^SHA256SUMS-windows-x64\.txt$/i),
        "sha-windows-arm64": findAsset(/^SHA256SUMS-windows-arm64\.txt$/i),
        "sha-linux-x64": findAsset(/^SHA256SUMS-linux-x64\.txt$/i),
        "sha-linux-arm64": findAsset(/^SHA256SUMS-linux-arm64\.txt$/i),
      };

      const urlMap = Object.assign({}, fallbackAssets);
      Object.keys(matched).forEach((key) => {
        const asset = matched[key];
        if (!asset || !asset.browser_download_url) return;
        urlMap[key] = asset.browser_download_url;

        document.querySelectorAll('[data-asset-key="' + key + '"]').forEach((link) => {
          link.setAttribute("href", asset.browser_download_url);
        });
        document.querySelectorAll('[data-asset-size="' + key + '"]').forEach((sizeEl) => {
          sizeEl.textContent = formatBytes(asset.size);
        });
      });

      updateHeroDownloadForPlatform(urlMap, tag);
    })
    .catch(() => {
      // Offline or rate-limited: fallback v1.0.0-beta.5 links remain active.
    });

  /* -------------------------------------------------------------------------
   * 4. Interactive Hero Preview (Tabs, Read Aloud TTS, Translation, Bias Check)
   * ----------------------------------------------------------------------- */
  const previewTabs = Array.from(document.querySelectorAll(".preview-tab"));
  const previewPanels = Array.from(document.querySelectorAll(".preview-panel"));

  function activateTab(tab) {
    const targetId = tab.getAttribute("aria-controls");
    previewTabs.forEach((t) => {
      const selected = t === tab;
      t.setAttribute("aria-selected", String(selected));
      t.setAttribute("tabindex", selected ? "0" : "-1");
    });
    previewPanels.forEach((panel) => {
      panel.hidden = panel.id !== targetId;
    });
  }

  previewTabs.forEach((tab, idx) => {
    tab.addEventListener("click", () => activateTab(tab));
    tab.addEventListener("keydown", (e) => {
      if (e.key === "ArrowRight" || e.key === "ArrowLeft") {
        e.preventDefault();
        const nextIdx =
          e.key === "ArrowRight"
            ? (idx + 1) % previewTabs.length
            : (idx - 1 + previewTabs.length) % previewTabs.length;
        previewTabs[nextIdx].focus();
        activateTab(previewTabs[nextIdx]);
      }
    });
  });

  // Timeline Demo: Translate Toggle
  const translateBtn = document.getElementById("demo-translate-btn");
  const demoPostText = document.getElementById("demo-post-text");
  const demoAltText = document.getElementById("demo-alt-text");
  const demoStatus = document.getElementById("demo-timeline-status");

  const POST_CONTENT = {
    en: {
      body: "Golden hour over the coastal trail — testing FediCaption's on-device alt-text right from the beach!",
      alt: "A sunlit coastal boardwalk winding through golden dune grass toward calm blue ocean waves under a soft orange sunset sky.",
      btn: "Show Original (ES)",
      status: "Translated post + alt-text on-device (Spanish → English).",
    },
    es: {
      body: "Hora dorada sobre el sendero costero — ¡probando el texto alternativo en el dispositivo con FediCaption desde la playa!",
      alt: "Un paseo marítimo iluminado por el sol que serpentea entre hierba dorada hacia olas azules bajo un cielo naranja al atardecer.",
      btn: "Translate Post & Alt-Text",
      status: "Showing original Spanish post and alt-text.",
    },
  };

  let currentDemoLang = "es";

  if (translateBtn && demoPostText && demoAltText) {
    translateBtn.addEventListener("click", () => {
      currentDemoLang = currentDemoLang === "es" ? "en" : "es";
      const data = POST_CONTENT[currentDemoLang];
      demoPostText.textContent = data.body;
      demoAltText.textContent = data.alt;
      translateBtn.textContent = data.btn;
      if (demoStatus) demoStatus.textContent = data.status;
      announce(data.status);
    });
  }

  // Timeline Demo: Read Aloud (Web Speech API)
  const ttsBtn = document.getElementById("demo-tts-btn");
  let isSpeaking = false;

  function resetTtsButton() {
    isSpeaking = false;
    if (ttsBtn) {
      ttsBtn.setAttribute("aria-pressed", "false");
      ttsBtn.textContent = "Read Aloud";
    }
  }

  if (ttsBtn) {
    ttsBtn.addEventListener("click", () => {
      if (!("speechSynthesis" in window)) {
        if (demoStatus) {
          demoStatus.textContent =
            "Browser speech synthesis is unavailable here — FediCaption uses native OS voices on macOS, iOS, Android, Windows & Linux.";
        }
        return;
      }

      if (isSpeaking) {
        window.speechSynthesis.cancel();
        resetTtsButton();
        if (demoStatus) demoStatus.textContent = "Stopped Read Aloud.";
        return;
      }

      window.speechSynthesis.cancel();
      const post = demoPostText ? demoPostText.textContent : "";
      const alt = demoAltText ? demoAltText.textContent : "";
      const utterance = new SpeechSynthesisUtterance(
        post + " Image 1 description: AI generated description: " + alt
      );
      utterance.lang = currentDemoLang === "es" ? "es-ES" : "en-US";
      utterance.onend = () => {
        resetTtsButton();
        if (demoStatus) demoStatus.textContent = "Finished reading post and alt-text aloud.";
      };
      utterance.onerror = () => {
        resetTtsButton();
      };

      isSpeaking = true;
      ttsBtn.setAttribute("aria-pressed", "true");
      ttsBtn.textContent = "Stop Reading";
      if (demoStatus) demoStatus.textContent = "Reading post body + media alt-text aloud…";
      window.speechSynthesis.speak(utterance);
    });
  }

  // Composer Demo: Detail Level Switcher
  const CAPTIONS_BY_DETAIL = {
    concise:
      "AI generated description: A smiling ceramic mug of coffee beside a laptop displaying a Mastodon timeline on a wooden desk.",
    descriptive:
      "AI generated description: A bright wooden desk with a ceramic coffee mug next to an open laptop displaying an accessible dark-mode Mastodon timeline, with soft morning sunlight streaming across the corner.",
    detailed:
      "AI generated description: Close-up desk scene in warm morning sunlight. On the left, a speckled blue ceramic mug filled with freshly brewed coffee rests on a cork coaster. Beside it, an open silver laptop displays a high-contrast Mastodon feed with clear green alt-text badges and readable typography.",
  };

  const detailButtons = Array.from(document.querySelectorAll("[data-detail-level]"));
  const composerAltOutput = document.getElementById("demo-composer-alt");
  const composerAltCount = document.getElementById("demo-composer-count");

  function setDetailLevel(level) {
    const text = CAPTIONS_BY_DETAIL[level] || CAPTIONS_BY_DETAIL.descriptive;
    if (composerAltOutput) composerAltOutput.textContent = text;
    if (composerAltCount) composerAltCount.textContent = text.length + " / 1500";
    detailButtons.forEach((btn) => {
      btn.setAttribute("aria-pressed", String(btn.getAttribute("data-detail-level") === level));
    });
  }

  detailButtons.forEach((btn) => {
    btn.addEventListener("click", () => {
      const level = btn.getAttribute("data-detail-level");
      setDetailLevel(level);
      announce("Switched example alt-text detail level to " + level + ".");
    });
  });

  // Composer Demo: Pre-Post Bias Check Fix Toggle
  const biasFixBtn = document.getElementById("demo-bias-fix-btn");
  const biasDraftText = document.getElementById("demo-bias-draft");
  const biasCard = document.getElementById("demo-bias-card");
  const biasTitle = document.getElementById("demo-bias-title");
  const biasDesc = document.getElementById("demo-bias-desc");

  let biasFixed = false;
  if (biasFixBtn && biasDraftText && biasCard && biasTitle && biasDesc) {
    biasFixBtn.addEventListener("click", () => {
      biasFixed = !biasFixed;
      if (biasFixed) {
        biasDraftText.textContent =
          "Hey everyone! Morning coffee and testing our new accessible Mastodon setup today.";
        biasCard.classList.add("is-clean");
        biasTitle.textContent = "Bias Check Passed";
        biasDesc.textContent =
          "No gender or racial bias detected across post text, alt-text, or links. Ready to publish silently.";
        biasFixBtn.textContent = "Reset Example";
        announce("Applied inclusive wording suggestion. Bias check passed.");
      } else {
        biasDraftText.textContent =
          "Hey guys! Morning coffee and testing our new accessible Mastodon setup today.";
        biasCard.classList.remove("is-clean");
        biasTitle.textContent = "Inclusive Wording Suggestion (Gender)";
        biasDesc.textContent =
          'Detected gendered group address ("guys") in post text. Suggested wording: "Hey everyone!"';
        biasFixBtn.textContent = "Use Suggested Wording";
        announce("Reset bias check example.");
      }
    });
  }

  /* -------------------------------------------------------------------------
   * 5. Copy Buttons on Install Snippets
   * ----------------------------------------------------------------------- */
  document.querySelectorAll("[data-copy-target]").forEach((btn) => {
    btn.addEventListener("click", () => {
      const id = btn.getAttribute("data-copy-target");
      const codeEl = id && document.getElementById(id);
      if (!codeEl) return;
      const text = codeEl.textContent.trim();

      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(() => {
          const original = btn.textContent;
          btn.textContent = "Copied!";
          announce("Command copied to clipboard.");
          window.setTimeout(() => {
            btn.textContent = original;
          }, 1800);
        });
      }
    });
  });
})();
