# web: node로 화면 파일을 만들고(build) nginx로 서빙한다
# 빌드: 레포 맨 위에서  docker build -f services/web/Dockerfile -t iot-web:step2 .
FROM node:22-alpine AS build
WORKDIR /app
COPY services/web/ /app/
RUN npm ci && npm run build

FROM nginx:1.27-alpine
COPY services/web/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 80
