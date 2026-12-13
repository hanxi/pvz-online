import process from 'node:process'
import { defineConfig } from 'vite'

// 与 deepfuture / soluna_examples 一致：站点壳只负责加载预构建好的 wasm 运行时，
// 不参与 C/Lua 编译（emcc 构建属于 3rd/soluna，见 README）。
export default defineConfig({
  base: process.env.SITE_BASE || './',
})
