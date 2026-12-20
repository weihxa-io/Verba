(function () {
  "use strict";

  var transcript = document.getElementById("transcript");
  var statusEl = document.getElementById("status");
  var toBottom = document.getElementById("toBottom");
  var toBottomLabel = document.getElementById("toBottomLabel");

  var pinned = true;
  var nearThreshold = 40;
  var strings = { toBottom: "回到底部", copied: "已复制" };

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

  function updateToBottom() { toBottom.hidden = pinned; }
  function follow() { if (pinned) scrollToBottom(false); }

  function escapeText(text) {
    return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  window.verba = window.verba || {};

  window.verba.setStrings = function (s) {
    strings = Object.assign(strings, s || {});
    if (toBottomLabel) toBottomLabel.textContent = strings.toBottom || "";
  };

  window.verba.setVars = function (cssText) {
    var el = document.getElementById("vars");
    if (!el) { el = document.createElement("style"); el.id = "vars"; document.head.appendChild(el); }
    el.textContent = cssText || "";
  };

  function streamingNode() { return transcript.querySelector('article.msg[data-streaming]'); }
  // 流式文章永远保持在末尾，避免新提交消息被追加到它下面导致错位
  function pinStreamingLast() { var s = streamingNode(); if (s) transcript.appendChild(s); }

  window.verba.setAll = function (html) {
    var s = streamingNode();
    transcript.innerHTML = html || "";
    if (s) transcript.appendChild(s);
    scrollToBottom(true);
    post({ type: "rendered", count: transcript.querySelectorAll("article.msg").length });
  };

  // 仅当可见消息顺序与给定 id 序列不符时，按序重排（保留流式文章在末尾）
  window.verba.order = function (ids) {
    var doc = transcript.querySelectorAll("article.msg");
    var current = [];
    for (var i = 0; i < doc.length; i++) {
      if (!doc[i].hasAttribute("data-streaming")) current.push(doc[i].getAttribute("data-id"));
    }
    var ok = current.length === ids.length;
    if (ok) {
      for (var j = 0; j < ids.length; j++) { if (current[j] !== ids[j]) { ok = false; break; } }
    }
    if (!ok) {
      for (var k = 0; k < ids.length; k++) {
        var el = transcript.querySelector('article.msg[data-id="' + CSS.escape(ids[k]) + '"]');
        if (el) transcript.appendChild(el);
      }
    }
    pinStreamingLast();
  };

  window.verba.upsert = function (id, html) {
    var existing = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"]');
    var openStates = [];
    if (existing) {
      existing.querySelectorAll("details").forEach(function (d) { openStates.push(d.open); });
    }
    var tmp = document.createElement("div");
    tmp.innerHTML = html;
    var node = tmp.firstElementChild;
    if (!node) return;
    if (openStates.length) {
      var target = node.querySelectorAll("details");
      for (var i = 0; i < target.length && i < openStates.length; i++) { target[i].open = openStates[i]; }
    }
    if (existing) existing.replaceWith(node); else transcript.appendChild(node);
    pinStreamingLast();
    follow();
  };

  window.verba.remove = function (id) {
    var existing = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"]');
    if (existing) existing.remove();
    pinStreamingLast();
  };

  function streamBodyHTML() {
    return '<div class="body"><div class="stream-blocks"></div><div class="stream-tail-wrap"><span class="stream-tail"></span><span class="cursor"></span></div></div>';
  }

  function ensureStreamBody(art) {
    var blocks = art.querySelector(".stream-blocks");
    if (blocks) return { blocks: blocks, tail: art.querySelector(".stream-tail") };
    var body = art.querySelector(".body");
    body.innerHTML = '<div class="stream-blocks"></div><div class="stream-tail-wrap"><span class="stream-tail"></span><span class="cursor"></span></div>';
    return { blocks: art.querySelector(".stream-blocks"), tail: art.querySelector(".stream-tail") };
  }

  window.verba.streamBegin = function (id, headHtml, placeholderText) {
    var art = document.createElement("article");
    art.className = "msg assistant";
    art.setAttribute("data-id", id);
    art.setAttribute("data-streaming", "1");
    var body = placeholderText
      ? '<div class="body"><span class="typing"><span></span><span></span><span></span></span></div>'
      : streamBodyHTML();
    art.innerHTML = (headHtml || "") + body;
    var existing = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"]');
    if (existing) existing.replaceWith(art); else transcript.appendChild(art);
    scrollToBottom(true);
  };

  // 追加一个已完成块（Markdown HTML）
  window.verba.streamBlock = function (id, html) {
    var art = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"][data-streaming]');
    if (!art) return;
    var parts = ensureStreamBody(art);
    var tmp = document.createElement("div");
    tmp.innerHTML = html;
    while (tmp.firstChild) parts.blocks.appendChild(tmp.firstChild);
    follow();
  };

  // 设置进行中的尾部（纯文本，替换）
  window.verba.streamTail = function (id, text) {
    var art = transcript.querySelector('article.msg[data-id="' + CSS.escape(id) + '"][data-streaming]');
    if (!art) return;
    var parts = ensureStreamBody(art);
    parts.tail.textContent = text || "";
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
    if (text) {
      var t = statusEl.querySelector(".status-text");
      if (t) t.textContent = text;
      statusEl.classList.add("on");
    } else {
      statusEl.classList.remove("on");
    }
  };

  window.verba.setPinned = function (value) { pinned = !!value; if (pinned) scrollToBottom(true); updateToBottom(); };
  window.verba.scrollToBottom = function () { scrollToBottom(true); };

  window.verba.tickDurations = function () {
    var now = Date.now();
    document.querySelectorAll("[data-elapsed-start]").forEach(function (el) {
      var start = parseFloat(el.getAttribute("data-elapsed-start"));
      if (!isNaN(start)) el.textContent = ((now - start) / 1000).toFixed(1) + "s";
    });
  };

  window.onerror = function (m) { post({ type: "error", message: String(m) }); };
  if (toBottomLabel) toBottomLabel.textContent = strings.toBottom;
  post({ type: "ready" });

  // ---- 事件 ----
  window.addEventListener("scroll", function () {
    var b = atBottom();
    if (b !== pinned) { pinned = b; post({ type: "atBottom", value: b }); }
    updateToBottom();
  }, { passive: true });

  toBottom.addEventListener("click", function () { scrollToBottom(true); });

  transcript.addEventListener("click", function (ev) {
    var jump = ev.target.closest("[data-jump]");
    if (jump) {
      var target = transcript.querySelector('article.msg[data-id="' + CSS.escape(jump.getAttribute("data-jump")) + '"]');
      if (target) {
        target.scrollIntoView({ block: "center" });
        target.classList.add("jump-flash");
        setTimeout(function () { target.classList.remove("jump-flash"); }, 900);
      }
      return;
    }

    var md = ev.target.closest("img.mdimg");
    if (md) {
      var raw = md.getAttribute("src") || "";
      if (raw.indexOf("verba-file://") === 0) { raw = decodeURIComponent(raw.slice("verba-file://".length)); }
      post({ type: "openImage", images: [raw], index: 0 });
      return;
    }

    var img = ev.target.closest("img.kb-img");
    if (img) {
      var grid = img.closest(".kb-grid");
      var imgs = grid ? Array.prototype.slice.call(grid.querySelectorAll("img.kb-img")) : [img];
      var refs = imgs.map(function (x) { return x.getAttribute("data-ref") || x.src; });
      post({ type: "openImage", images: refs, index: Math.max(0, imgs.indexOf(img)) });
      return;
    }

    var el = ev.target.closest("[data-act]");
    if (el) {
      var act = el.getAttribute("data-act");
      if (act === "copy") {
        var text = el.getAttribute("data-copy") || "";
        if (navigator.clipboard) navigator.clipboard.writeText(text);
        var lbl = el.querySelector(".lbl");
        if (lbl) { var t = lbl.textContent; lbl.textContent = strings.copied; setTimeout(function () { lbl.textContent = t; }, 1200); }
        return;
      }
      if (act === "reveal") { post({ type: "reveal", path: el.getAttribute("data-path") || "" }); return; }
      if (act === "edit") { post({ type: "edit", id: el.getAttribute("data-id") || "" }); return; }
      if (act === "retry") { post({ type: "retry", id: el.getAttribute("data-id") || "" }); return; }
      if (act === "trace") { post({ type: "trace", id: el.getAttribute("data-id") || "" }); return; }
    }

    var link = ev.target.closest("a[href]");
    if (link) { ev.preventDefault(); post({ type: "openURL", url: link.getAttribute("href") }); }
  });

  transcript.addEventListener("contextmenu", function (ev) {
    var img = ev.target.closest("img.kb-img, img.mdimg");
    if (!img) { return; }
    ev.preventDefault();
    var raw = img.getAttribute("data-ref") || img.getAttribute("src") || "";
    if (raw.indexOf("verba-file://") === 0) { raw = decodeURIComponent(raw.slice("verba-file://".length)); }
    if (raw) { post({ type: "saveImage", ref: raw }); }
  });

  setInterval(function () { window.verba.tickDurations(); }, 1000);

  updateToBottom();
})();
