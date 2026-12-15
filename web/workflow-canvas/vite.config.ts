import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// base './' + classic (IIFE) bundle so it loads from file:// inside WKWebView
// (ES modules over file:// are blocked by CORS).
export default defineConfig({
  base: "./",
  plugins: [
    react(),
    {
      name: "verba-classic-script",
      transformIndexHtml(html) {
        const hook = `<script>window.__verbaErr=function(m){try{window.webkit.messageHandlers.verba.postMessage({type:'js.error',payload:{message:String(m)}})}catch(e){}};window.onerror=function(m,s,l){window.__verbaErr(m+' @'+(s||'')+':'+(l||''));};window.addEventListener('unhandledrejection',function(e){window.__verbaErr('unhandled: '+(e.reason&&e.reason.message||e.reason));});</script>`;
        return html
          .replace("<head>", "<head>" + hook)
          .replace(/<script type="module" crossorigin /g, "<script defer ")
          .replace(/<script src=/g, "<script defer src=")
          .replace(/\scrossorigin(=?"[^"]*")?/g, "");
      }
    }
  ],
  build: {
    outDir: "dist",
    emptyOutDir: true,
    target: "es2019",
    modulePreload: false,
    assetsInlineLimit: 0,
    rollupOptions: {
      output: {
        format: "iife",
        inlineDynamicImports: true
      }
    }
  }
});
