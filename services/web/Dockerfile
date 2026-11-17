# web 이미지
# step2.1: root가 아닌 사용자로 실행, 포트 8080
# step2.2: ① 명령 순서 — 부품 목록(package.json · package-lock.json) → npm ci → 소스 → npm run build
#          ② 빌드 캐시 마운트 — npm이 내려받은 파일을 빌드 사이에 다시 씀
# step2.3: ① 바탕 이미지 node:22(Debian 전체판) → node:22-alpine (1단계)
#          ② 멀티 스테이지 — 1단계 node에서 화면 파일(dist)을 만들고, 2단계 nginx에는 그 파일만 복사
#             서빙도 개발용 Vite 미리보기 → 운영용 nginx(비루트판, UID 101, 포트 8080)로 바뀐다
#          ④ 2단계 바탕 이미지 nginx-unprivileged:1.27-alpine(74MB) → 1.27-alpine-slim(20MB)
# 빌드: 레포 맨 위에서  docker build -f services/web/Dockerfile -t iot-web:step2.3 .

# ---------- 1단계: build (화면 파일을 만드는 작업대. node · npm · node_modules는 최종 이미지에 들어가지 않는다) ----------
FROM node:22-alpine AS build
WORKDIR /app
# step2.2: 부품 목록 두 파일만 먼저 복사해 설치 → 화면 코드만 고치면 npm ci는 CACHED
COPY services/web/package.json services/web/package-lock.json /app/
# npm ci: package-lock.json에 적힌 버전 그대로 설치. step2.2 ②: 빌드 캐시 마운트(/root/.npm)
RUN --mount=type=cache,target=/root/.npm \
    npm ci
# 자주 바뀌는 화면 코드는 설치 뒤에 복사하고 빌드한다 → /app/dist 에 html · js · css가 생긴다
COPY services/web/ /app/
RUN npm run build

# ---------- 2단계: 실행 (최종 이미지. 화면 파일과 nginx 설정만) ----------
# nginxinc/nginx-unprivileged: nginx 공식 비루트판. 처음부터 UID 101로 돌고 8080을 연다 (1024 아래 포트 불필요)
# step2.3 ④: -alpine-slim = nginx 본체만 든 판 (njs 등 추가 모듈 · 일부 도구 없음). 우리 nginx.conf는 기본 기능만 쓴다
FROM nginxinc/nginx-unprivileged:1.27-alpine-slim
# 화면 파일을 주고 /api 요청은 dashboard-api 컨테이너로 넘기는 설정 (Vite 미리보기의 proxy를 대신함)
COPY services/web/nginx.conf /etc/nginx/conf.d/default.conf
# 1단계에서 만든 화면 파일만 가져온다 (root 소유 → nginx 사용자는 읽기만)
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 8080

# Alpine에 들어 있는 wget으로 첫 화면을 받아 본다 (node가 없으므로 step2.2의 node fetch 대신)
#   localhost 대신 127.0.0.1: nginx가 IPv4(0.0.0.0:8080)에서만 받기 때문
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/ || exit 1
# 바탕 이미지에도 USER 101이 적혀 있지만, Kubernetes runAsNonRoot를 위해 숫자로 한 번 더 적어 둔다
USER 101
# CMD는 바탕 이미지 것을 그대로 쓴다: nginx -g "daemon off;"
