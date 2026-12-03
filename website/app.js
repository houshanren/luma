/* 拾光 Luma — 官网交互
   原生 API：主题切换、滚动状态、出现动效、网格演示、对比分栏、复制命令。
   主题规则：默认浅色；深色只由用户选择。 */

(function () {
  "use strict";

  var root = document.documentElement;
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  root.classList.add("js");

  /* ---------- 主题 ---------- */
  function isDark() { return root.getAttribute("data-theme") === "dark"; }

  function applyTheme(dark, persist) {
    if (dark) root.setAttribute("data-theme", "dark");
    else root.removeAttribute("data-theme");

    if (persist) {
      try { localStorage.setItem("luma.theme", dark ? "dark" : "light"); } catch (e) {}
    }

    var btn = document.getElementById("themeToggle");
    if (btn) {
      var label = dark ? "切换到浅色外观" : "切换到深色外观";
      btn.setAttribute("aria-pressed", dark ? "true" : "false");
      btn.setAttribute("aria-label", label);
      btn.title = label;
    }
  }

  var themeBtn = document.getElementById("themeToggle");
  if (themeBtn) {
    themeBtn.addEventListener("click", function () {
      applyTheme(!isDark(), true);
    });
  }
  applyTheme(isDark(), false);

  window.addEventListener("storage", function (e) {
    if (e.key === "luma.theme") applyTheme(e.newValue === "dark", false);
  });

  /* ---------- 滚动出现 ---------- */
  var revealItems = document.querySelectorAll(".reveal");
  if ("IntersectionObserver" in window && !reduceMotion) {
    var revealObserver = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) {
          entry.target.classList.add("is-visible");
          revealObserver.unobserve(entry.target);
        }
      });
    }, { threshold: 0.12, rootMargin: "0px 0px -6% 0px" });

    revealItems.forEach(function (el) { revealObserver.observe(el); });

    document.querySelectorAll(".story-grid, .bento, .intel-grid, .intel-list, .module-grid, .privacy-grid, .fit-grid, .steps").forEach(function (group) {
      var kids = group.querySelectorAll(":scope > .reveal");
      kids.forEach(function (kid, i) { kid.style.setProperty("--delay", (i * 70) + "ms"); });
    });
  } else {
    revealItems.forEach(function (el) { el.classList.add("is-visible"); });
  }

  /* 兜底：观察器未触发时，仍让首屏可见内容出现 */
  setTimeout(function () {
    revealItems.forEach(function (el) {
      if (el.classList.contains("is-visible")) return;
      var rect = el.getBoundingClientRect();
      if (rect.top < window.innerHeight && rect.bottom > 0) el.classList.add("is-visible");
    });
  }, 1600);

  /* ---------- 导航状态与阅读进度 ---------- */
  var nav = document.getElementById("siteNav");
  var progress = document.getElementById("navProgress");
  var navToggle = document.getElementById("navToggle");
  var navMobile = document.getElementById("navMobile");

  function setMenu(open) {
    if (!navToggle || !navMobile) return;
    navMobile.classList.toggle("is-open", open);
    navToggle.setAttribute("aria-expanded", open ? "true" : "false");
    navToggle.setAttribute("aria-label", open ? "关闭导航菜单" : "打开导航菜单");
  }

  if (navToggle && navMobile) {
    navToggle.addEventListener("click", function () {
      setMenu(navToggle.getAttribute("aria-expanded") !== "true");
    });
    navMobile.querySelectorAll("a").forEach(function (link) {
      link.addEventListener("click", function () { setMenu(false); });
    });
    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape") setMenu(false);
    });
    window.addEventListener("resize", function () {
      if (window.innerWidth > 900) setMenu(false);
    });
  }

  function onScroll() {
    var y = window.scrollY || window.pageYOffset;
    if (nav) nav.classList.toggle("is-scrolled", y > 16);
    if (progress) {
      var max = document.documentElement.scrollHeight - window.innerHeight;
      progress.style.width = (max > 0 ? Math.min(100, (y / max) * 100) : 0) + "%";
    }
  }
  window.addEventListener("scroll", onScroll, { passive: true });
  onScroll();

  /* ---------- Hero 轻微跟随 ---------- */
  var stage = document.getElementById("heroStage");
  var win = document.getElementById("tiltWindow");
  if (stage && win && !reduceMotion && window.matchMedia("(pointer: fine)").matches) {
    win.style.setProperty("--rx", "1deg");
    stage.addEventListener("mousemove", function (e) {
      var rect = stage.getBoundingClientRect();
      var px = (e.clientX - rect.left) / rect.width - 0.5;
      var py = (e.clientY - rect.top) / rect.height - 0.5;
      win.style.setProperty("--ry", (px * 2.4).toFixed(2) + "deg");
      win.style.setProperty("--rx", (1 - py * 1.6).toFixed(2) + "deg");
    });
    stage.addEventListener("mouseleave", function () {
      win.style.setProperty("--ry", "0deg");
      win.style.setProperty("--rx", "1deg");
    });
  }

  /* ---------- 网格形式演示 ---------- */
  var demoGrid = document.getElementById("demoGrid");
  var demoLabel = document.getElementById("demoLabel");
  var demoButtons = document.querySelectorAll(".demo-btn");
  var layoutNames = {
    square: "正方形裁剪",
    aspect: "完整宽高比",
    waterfall: "瀑布流",
    list: "列表"
  };

  demoButtons.forEach(function (btn) {
    btn.addEventListener("click", function () {
      var layout = btn.getAttribute("data-layout");
      if (!demoGrid || !layout) return;
      if (demoGrid.getAttribute("data-layout") === layout) return;
      demoGrid.setAttribute("data-layout", layout);
      demoButtons.forEach(function (b) {
        var on = b === btn;
        b.classList.toggle("is-on", on);
        b.setAttribute("aria-selected", on ? "true" : "false");
      });
      if (demoLabel) demoLabel.textContent = layoutNames[layout] || layout;
      if (!reduceMotion && demoGrid.animate) {
        demoGrid.animate(
          [{ opacity: .3, transform: "translateY(5px)" }, { opacity: 1, transform: "none" }],
          { duration: 220, easing: "cubic-bezier(.22,1,.36,1)" }
        );
      }
    });
  });

  /* ---------- 数据边界演示 ---------- */
  var boundaryDemo = document.getElementById("boundaryDemo");
  var boundaryToggle = document.getElementById("boundaryToggle");
  var boundaryState = document.getElementById("bdState");
  var boundaryNote = document.getElementById("bdNote");

  if (boundaryDemo && boundaryToggle) {
    boundaryToggle.addEventListener("click", function () {
      var on = boundaryDemo.classList.toggle("on");
      boundaryToggle.setAttribute("aria-pressed", on ? "true" : "false");
      if (boundaryState) boundaryState.textContent = on ? "开" : "关";
      if (boundaryNote) {
        boundaryNote.textContent = on
          ? "会发送一张长边 1024 的 JPEG，最多 4 张。"
          : "只带元数据，原图留在本机。";
      }
    });
  }

  /* ---------- 对比分栏 ---------- */
  document.querySelectorAll(".cmp-tab").forEach(function (tab) {
    tab.addEventListener("click", function () {
      var cat = tab.getAttribute("data-cat");
      document.querySelectorAll(".cmp-tab").forEach(function (t) {
        var on = t === tab;
        t.classList.toggle("is-on", on);
        t.setAttribute("aria-selected", on ? "true" : "false");
      });
      document.querySelectorAll(".cmp-panel").forEach(function (panel) {
        panel.classList.toggle("is-on", panel.id === "cmp-" + cat);
      });
    });
  });

  /* ---------- Toast 与复制 ---------- */
  var toast = document.getElementById("toast");
  var toastTimer = null;

  function showToast(message) {
    if (!toast) return;
    toast.textContent = message;
    toast.classList.add("is-on");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { toast.classList.remove("is-on"); }, 1900);
  }

  document.querySelectorAll(".copy-btn").forEach(function (btn) {
    btn.addEventListener("click", function () {
      var value = btn.getAttribute("data-copy") || "";
      if (!value) return;
      var done = function () { showToast("已复制：" + value); };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(value).then(done, function () { showToast("复制失败，请手动选择"); });
      } else {
        showToast("请手动选择命令复制");
      }
    });
  });

  /* ---------- 页内锚点偏移（固定导航） ---------- */
  document.querySelectorAll('a[href^="#"]').forEach(function (link) {
    link.addEventListener("click", function (e) {
      var id = link.getAttribute("href");
      if (!id || id === "#") return;
      var target = document.querySelector(id);
      if (!target) return;
      e.preventDefault();
      var top = target.getBoundingClientRect().top + window.scrollY - 68;
      window.scrollTo({ top: top, behavior: reduceMotion ? "auto" : "smooth" });
      history.replaceState(null, "", id);
    });
  });
})();