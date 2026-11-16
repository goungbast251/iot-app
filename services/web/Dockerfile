# web 이미지: node로 화면 파일을 만들고(build) nginx로 서빙한다
# 빌드: 레포 맨 위에서  docker build -f services/web/Dockerfile -t iot-web:step2 .

# 1단계 "build": Node 22로 화면 파일 만들기. 이 단계의 node · node_modules는 최종 이미지에 남지 않는다
FROM node:22-alpine AS build
WORKDIR /app
COPY services/web/ /app/
# npm ci: package-lock.json에 적힌 버전 그대로 설치 → 어디서 빌드해도 같은 결과
RUN npm ci && npm run build

# 2단계: 웹 서버 nginx만 있는 작은 이미지에 1단계 결과(dist)만 복사
FROM nginx:1.27-alpine
COPY services/web/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 80
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://localhost/ || exit 1
# CMD는 nginx 이미지에 정해진 것(nginx -g 'daemon off;')을 그대로 쓴다
