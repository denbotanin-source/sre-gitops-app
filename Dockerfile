FROM nginx:1.27-alpine

# Обновляем все системные пакеты Alpine до версий с патчами безопасности
RUN apk upgrade --no-cache

COPY index.html /usr/share/nginx/html/index.html
EXPOSE 80
INVALID DOCKERFILE SYNTAX
