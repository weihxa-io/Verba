(function () {
  "use strict";

  var transcript = document.getElementById("transcript");
  var statusEl = document.getElementById("status");
  var toBottom = document.getElementById("toBottom");
  var lightbox = document.getElementById("lightbox");
  var lightboxImg = document.getElementById("lightbox-img");

  var pinned = true;          // 是否贴底（自动跟随）
  var nearThreshold = 40;     // 距底部该距离内视为贴底

  function post(msg) {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bridge) {
        window.webkit.messageHandlers.bridge.postMessage(msg);
      }
    } catch (e) {}
  }

  function atBottom() {
    var doc = document.scrollingElement || document.documentElement;
    return doc.scrollHeight - doc.scrollTop - window.innerHeight <= nearThreshold;
  }

  function scrollToBottom(force) {
    var doc = document.scrollingElement || document.documentElement;
    doc.scrollTop = doc.scrollHeight;
    if (force || pinned) {
      pinned = true;
      post({ type: "atBottom", value: true });
    }
    updateToBottom();
  }

  function updateToBottom() {
    toBottom.hidden = pinned;
  }

  function follow() {
    if (pinned) scrollToBottom(false);
  }

  function esc(s) {
    return s; // 文本由 Swift 侧已转义后传入；streamAppend 传纯文本，这里转义
  }

  function escapeText(text) {
    return String(text)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;");
  }

  // ---- 主题 ----
  window.verba = window.verba || {};

  window.verba.setVars = function (cssText) {
    var el = document.getElementById("vars");
    if (!el) {
      el = document.createElement("style");
      el.id = "vars";
      document.head.appendChild(el);
    }
    el.textContent = cssText || "";
  };

  // 整段替换
  window.verba.setAll = function (html) {
    transcript.innerHTML = html || "";
    scrollToBottom(true);
    post({ type: "rendered", count: transcript.querySelectorAll("article.msg").length });
  };

  window.onerror = function (m) { post({ type: "error", message: String(m) }); };
  post({ type: "ready" });

  window.verba.upsert = function (id, html) {
    var existing = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"]');
    var tmp = document.createElement("div");
    tmp.innerHTML = html;
    var node = tmp.firstElementChild;
    if (!node) return;
    if (existing) {
      existing.replaceWith(node);
    } else {
      transcript.appendChild(node);
    }
    follow();
  };

  window.verba.remove = function (id) {
    var existing = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"]');
    if (existing) existing.remove();
  };

  window.verba.streamBegin = function (id, headHtml, placeholderText) {
    var art = document.createElement("article");
    art.className = "msg assistant";
    art.setAttribute("data-id", id);
    art.setAttribute("data-streaming", "1");
    var body = placeholderText
      ? '<div class="body"><span class="typing"><span></span><span></span><span></span></span></div>'
      : '<div class="body"><span class="stream-text"></span><span class="cursor"></span></div>';
    art.innerHTML = (headHtml || "") + body;
    transcript.appendChild(art);
    scrollToBottom(true);
  };

  window.verba.streamAppend = function (id, text) {
    var art = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"][data-streaming]');
    if (!art) return;
    // 若还在占位（typing），切换为流式文本容器
    var textSpan = art.querySelector(".stream-text");
    if (!textSpan) {
      var body = art.querySelector(".body");
      body.innerHTML = '<span class="stream-text"></span><span class="cursor"></span>';
      textSpan = art.querySelector(".stream-text");
    }
    textSpan.insertAdjacentHTML("beforeend", escapeText(text));
    follow();
  };

  window.verba.streamFinalize = function (id, html) {
    var art = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"]');
    if (!art) return;
    var tmp = document.createElement("div");
    tmp.innerHTML = html;
    var node = tmp.firstElementChild;
    if (node) art.replaceWith(node);
    follow();
  };

  window.verba.setStatus = function (text) {
    if (text) { statusEl.textContent = text; statusEl.hidden = false; }
    else { statusEl.hidden = true; }
  };

  window.verba.setPinned = function (value) {
    pinned = !!value;
    if (pinned) scrollToBottom(true);
    updateToBottom();
  };

  window.verba.scrollToBottom = function () { scrollToBottom(true); };

  window.verba.tickDurations = function () {
    // 生成中耗时：由 # 元素 data-start 计算
    var now = Date.now();
    document.querySelectorAll("[data-elapsed-start]").forEach(function (el) {
      var start = parseFloat(el.getAttribute("data-elapsed-start"));
      if (!isNaN(start)) el.textContent = ((now - start) / 1000).toFixed(1) + "s";
    });
  };

  // ---- 事件 ----
  window.addEventListener("scroll", function () {
    var b = atBottom();
    if (b !== pinned) {
      pinned = b;
      post({ type: "atBottom", value: b });
    }
    updateToBottom();
  }, { passive: true });

  toBottom.addEventListener("click", function () { scrollToBottom(true); });

  transcript.addEventListener("click", function (ev) {
    var el = ev.target.closest("[data-act]");
    if (el) {
      var act = el.getAttribute("data-act");
      if (act === "copy") {
        var text = el.getAttribute("data-copy") || "";
        if (navigator.clipboard) navigator.clipboard.writeText(text);
        var tip = el.getAttribute("data-tip") || el.textContent;
        el.textContent = "已复制";
        setTimeout(function () { el.textContent = tip; }, 1200);
        return;
      }
      if (act === "reveal") { post({ type: "reveal", path: el.getAttribute("data-path") || "" }); return; }
      if (act === "edit") { post({ type: "edit", id: el.getAttribute("data-id") || "" }); return; }
      if (act === "retry") { post({ type: "retry", id: el.getAttribute("data-id") || "" }); return; }
      if (act === "trace") { post({ type: "trace", id: el.getAttribute("data-id") || "" }); return; }
    }
    var img = ev.target.closest("img.kb-img");
    if (img) {
      lightboxImg.src = img.src;
      lightbox.hidden = false;
      return;
    }
    var link = ev.target.closest("a[href]");
    if (link) {
      ev.preventDefault();
      post({ type: "openURL", url: link.getAttribute("href") });
    }
  });

  lightbox.addEventListener("click", function () { lightbox.hidden = true; });

  setInterval(function () { if (window.verba.tickDurations) window.verba.tickDurations(); }, 1000);

  updateToBottom();
})();
