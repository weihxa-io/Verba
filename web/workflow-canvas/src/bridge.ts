import type { HostMessage } from "./types";

// 画布 → 宿主（Swift / WKWebView）的桥接
type PostFn = (message: unknown) => void;

declare global {
  interface Window {
    __verba_apply?: (json: string) => void;
    webkit?: {
      messageHandlers?: {
        verba?: { postMessage: PostFn };
      };
    };
  }
}

function hostPost(message: unknown) {
  try {
    const handler = window.webkit?.messageHandlers?.verba;
    if (handler && typeof handler.postMessage === "function") {
      handler.postMessage(message);
    } else {
      // 浏览器开发环境：仅打印，便于调试
      // eslint-disable-next-line no-console
      console.log("[verba→host]", message);
    }
  } catch (e) {
    // eslint-disable-next-line no-console
    console.error("bridge postMessage failed", e);
  }
}

// 事件发送器
export const bridge = {
  emit(type: string, payload: unknown) {
    hostPost({ type, payload });
  }
};

type HostListener = (msg: HostMessage) => void;
let listener: HostListener | null = null;

export function onHostMessage(fn: HostListener) {
  listener = fn;
}

// Swift 通过 evaluateJavaScript 调用此函数
window.__verba_apply = (json: string) => {
  try {
    const msg = JSON.parse(json) as HostMessage;
    listener?.(msg);
  } catch (e) {
    // eslint-disable-next-line no-console
    console.error("bad host message", e);
  }
};

export function notifyReady() {
  bridge.emit("canvas.ready", {});
}
