# web 이미지
# Node 22 이미지 하나에서 화면 파일을 만들고(build), 같은 이미지의 Vite 미리보기 서버로 보여 준다.
# step2.1: root가 아닌 node 사용자(UID 1000)로 실행, 포트 8080
# step2.2: ① 명령 순서 — 부품 목록(package.json · package-lock.json) → npm ci → 소스 → npm run build
#          ② 빌드 캐시 마운트 — npm이 내려받은 파일을 빌드 사이에 다시 씀
# step2.3: ① 바탕 이미지 node:22(Debian 전체판) → node:22-alpine
# 일부러 고치지 않은 것: 빌드 도구가 그대로 남는 한 단계 구조(→ step2.3 ②에서 nginx로 나눔)
# 빌드: 레포 맨 위에서  docker build -f services/web/Dockerfile -t iot-web:step2.3 .

# 바탕 이미지: Alpine + Node 22 (step2.3 ①). node 사용자(UID 1000)는 alpine판에도 있다
FROM node:22-alpine
WORKDIR /app
# 미리보기 서버가 /api 요청을 넘길 곳 (vite.config.js의 preview.proxy). docker run -e 로 바꿀 수 있다
ENV API_URL=http://dashboard-api:8000
# step2.1: 1024 아래 포트(80)는 root만 열 수 있다 → 비루트로 열 수 있는 8080 (실행할 때 -p 8080:8080)
EXPOSE 8080

# step2.2: 부품 목록 두 파일만 먼저 복사해 설치한다
#   두 파일 내용이 그대로면 npm ci는 CACHED(다시 하지 않음) → 화면 코드만 고치면 설치를 건너뛴다
COPY services/web/package.json services/web/package-lock.json /app/
# npm ci: package-lock.json에 적힌 버전 그대로 설치 → 어디서 빌드해도 같은 결과
# step2.2 ②: 빌드 캐시 마운트 — npm이 내려받은 파일(/root/.npm)을 이미지 밖에 두고 다음 빌드에서 다시 쓴다
#   부품 목록이 바뀌어 npm ci를 다시 해도 이미 받은 부품은 내려받지 않는다 (root로 실행되므로 USER 줄보다 위)
RUN --mount=type=cache,target=/root/.npm \
    npm ci

# step2.1: vite preview는 시작할 때 설정 파일을 변환해 node_modules/.vite-temp에 임시로 쓴다
#   (안 하면 EACCES: permission denied로 꺼짐) → 이 폴더만 node 사용자 것으로 미리 만든다
#   step2.2: node_modules가 생긴 npm ci 바로 뒤로 올림 (소스가 바뀌어도 다시 하지 않음)
RUN mkdir -p /app/node_modules/.vite-temp && chown 1000:1000 /app/node_modules/.vite-temp

# 자주 바뀌는 화면 코드는 설치 뒤에 복사하고 빌드한다 (.dockerignore가 node_modules를 빼므로 위 설치를 덮어쓰지 않음)
COPY services/web/ /app/
RUN npm run build

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://localhost:8080/').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"
# step2.1: node 이미지에 처음부터 있는 사용자 node(UID 1000)로 실행. 숫자로 적는 이유는 Python 이미지와 같다
#   /app은 root 소유로 남아 node 사용자는 읽기만 한다 (.vite-temp만 예외)
USER 1000
# 빌드한 dist 폴더를 8080번 포트로 서빙 (/api는 API_URL로 넘김)
CMD ["npx", "vite", "preview", "--host", "0.0.0.0", "--port", "8080", "--strictPort"]
