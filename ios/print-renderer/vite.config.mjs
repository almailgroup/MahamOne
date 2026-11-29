// Bundles the web's print pages (letters, payslips, cheques, the count
// sheet) for the iPhone app, from the repository root:
//   npx vite build --config ios/print-renderer/vite.config.mjs
// Writes ios/App/Resources/PrintRenderer, which the app serves to a hidden
// web view from its own bundle, offline (App/One/Shared/PrintRenderer.swift).
// Run it again when the web's print pages change, and commit the result.
import { fileURLToPath } from 'node:url';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';

const here = fileURLToPath(new URL('.', import.meta.url));
export default {
  root: here,
  base: './',
  plugins: [react(), tailwindcss()],
  resolve: { alias: { '@': fileURLToPath(new URL('../../src', import.meta.url)) } },
  define: { 'process.env.NODE_ENV': JSON.stringify('production') },
  build: {
    outDir: fileURLToPath(new URL('../App/Resources/PrintRenderer', import.meta.url)),
    emptyOutDir: true,
    target: 'safari17',
    assetsInlineLimit: 0,
    modulePreload: false,
    reportCompressedSize: false,
    chunkSizeWarningLimit: 8000,
    rollupOptions: {
      output: {
        entryFileNames: 'print.js',
        chunkFileNames: 'print-[name].js',
        assetFileNames: 'assets/[name][extname]',
        inlineDynamicImports: true,
      },
    },
  },
};
