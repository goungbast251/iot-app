# web 이미지 (step2: 가장 기본 형태, 한 단계)
# Node 22 이미지 하나에서 화면 파일을 만들고(build), 같은 이미지의 Vite 미리보기 서버로 보여 준다.
# 일부러 고치지 않은 것: root로 실행(→ step2.1), 명령 순서 · 캐시(→ step2.2),
#                       빌드 도구가 그대로 남는 한 단계 구조 · 바탕 이미지(→ step2.3에서 nginx로 나눔)
# 빌드: 레포 맨 위에서  docker build -f services/web/Dockerfile -t iot-web:step2 .

FROM node:22
WORKDIR /app
COPY services/web/ /app/
# npm ci: package-lock.json에 적힌 버전 그대로 설치 → 어디서 빌드해도 같은 결과
RUN npm ci && npm run build
# 미리보기 서버가 /api 요청을 넘길 곳 (vite.config.js의 preview.proxy). docker run -e 로 바꿀 수 있다
ENV API_URL=http://dashboard-api:8000
EXPOSE 80
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://localhost/').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"
# 빌드한 dist 폴더를 80번 포트로 서빙 (/api는 API_URL로 넘김)
CMD ["npx", "vite", "preview", "--host", "0.0.0.0", "--port", "80", "--strictPort"]
