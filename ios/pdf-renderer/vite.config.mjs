// Bundles the web's PDF renderer (entry.ts) for the iPhone app, from the
// repository root:
//   npx vite build --config ios/pdf-renderer/vite.config.mjs
// Writes ios/App/Resources/PDFRenderer (index.html, the script, the fonts),
// which the app serves to a hidden web view from its own bundle, offline.
// Run it again when the web's PDF templates change, and commit the result.
import { fileURLToPath } from 'node:url';
import react from '@vitejs/plugin-react';

const here = fileURLToPath(new URL('.', import.meta.url));
export default {
  root: here,
  base: './',
  plugins: [react()],
  resolve: { alias: { '@': fileURLToPath(new URL('../../src', import.meta.url)) } },
  define: { 'process.env.NODE_ENV': JSON.stringify('production') },
  build: {
    outDir: fileURLToPath(new URL('../App/Resources/PDFRenderer', import.meta.url)),
    emptyOutDir: true,
    target: 'safari17',
    assetsInlineLimit: 0,
    modulePreload: false,
    reportCompressedSize: false,
    chunkSizeWarningLimit: 8000,
    rollupOptions: {
      output: {
        // Stable names: a template change shows as a change of these files only.
        entryFileNames: 'renderer.js',
        chunkFileNames: 'renderer-[name].js',
        assetFileNames: 'fonts/[name][extname]',
        inlineDynamicImports: true,
      },
    },
  },
};
