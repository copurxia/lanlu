import { defineConfig } from 'vite';
import solid from '@solidjs/vite-plugin';
import { fileURLToPath, URL } from 'node:url';

const apiUrl = process.env.NEXT_PUBLIC_API_URL || '';
const apiKey = process.env.NEXT_PUBLIC_API_KEY || 'comic';
const homeMasonryVirtualization = process.env.NEXT_PUBLIC_HOME_MASONRY_VIRTUALIZATION || '';

export default defineConfig({
  plugins: [solid()],
  resolve: {
    alias: {
      '@': fileURLToPath(new URL('./src', import.meta.url)),
    },
  },
  define: {
    'process.env.NEXT_PUBLIC_API_URL': JSON.stringify(apiUrl),
    'process.env.NEXT_PUBLIC_API_KEY': JSON.stringify(apiKey),
    'process.env.NEXT_PUBLIC_STATIC_EXPORT': JSON.stringify('true'),
    'process.env.NEXT_PUBLIC_HOME_MASONRY_VIRTUALIZATION': JSON.stringify(homeMasonryVirtualization),
  },
  build: {
    outDir: 'out',
    emptyOutDir: true,
    rolldownOptions: {
      output: {
        // 将 @lucide/solid 图标聚合为单个 chunk，避免路由懒加载后
        // 每个被多处引用的图标都拆成独立小文件（首页请求数可减少 24 个）。
        codeSplitting: {
          groups: [
            {
              name: 'icons',
              test: /node_modules[\\/]@lucide[\\/]solid/,
              minSize: 0,
              includeDependenciesRecursively: false,
            },
          ],
        },
      },
    },
  },
  server: {
    port: 3000,
    proxy: {
      '/api': {
        target: apiUrl || 'http://localhost:8080',
        changeOrigin: true,
      },
    },
  },
});
