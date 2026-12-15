import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// base './' so the built index.html references assets with relative paths,
// which is required for loading via WKWebView file:// URLs.
export default defineConfig({
  base: "./",
  plugins: [react()],
  build: {
    outDir: "dist",
    emptyOutDir: true,
    target: "es2020",
    assetsInlineLimit: 0
  }
});
