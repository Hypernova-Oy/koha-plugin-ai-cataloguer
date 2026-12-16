import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { fileURLToPath, URL } from 'node:url'
import fs from 'node:fs'
import path from 'node:path'

const pluginDir = fileURLToPath(new URL('./Koha/Plugin/Fi/Hypernova/AICataloguer', import.meta.url))
const assetsDir = path.join(pluginDir, 'assets')
if (fs.existsSync(assetsDir)) {
  fs.rmSync(assetsDir, { recursive: true, force: true })
}

export default defineConfig({
  root: fileURLToPath(new URL('./src', import.meta.url)),
  base: '/api/v1/contrib/aicataloguer/static/',
  plugins: [vue()],
  build: {
    outDir: pluginDir,
    emptyOutDir: false,
    manifest: 'manifest.json',
    rollupOptions: {
      input: fileURLToPath(new URL('./src/index.html', import.meta.url)),
    },
  },
})
