import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// 개발 서버: /api 요청을 dashboard-api(로컬 :8000)로 넘긴다.
// 운영(ALB)에서는 /api가 dashboard-api로, 나머지가 web(nginx)으로 가므로 같은 주소라 CORS가 필요 없다.
const API = process.env.API_URL || "http://localhost:8000";

export default defineConfig({
  plugins: [react()],
  server: { port: 5173, proxy: { "/api": API } },
  preview: { port: 4173, proxy: { "/api": API } },
});
