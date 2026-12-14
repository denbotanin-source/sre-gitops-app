#!/bin/bash
set -e # Останавливать скрипт при любой ошибке

# 1. Запускаем контейнер в фоне (имя test-container, порт 8085)
echo "Starting container..."
docker run -d -p 8085:80 --name test-container ghcr.io/denbotanin-source/sre-gitops-app:pr-check

# 2. Ждем 2 секунды, чтобы Nginx успел запуститься внутри контейнера
sleep 2

# 3. Делаем запрос и сохраняем ответ в переменную RESPONSE
echo "Checking app response..."
RESPONSE=$(curl -s http://localhost:8085)

# 4. Проверяем, есть ли в ответе наш заголовок
if echo "$RESPONSE" | grep -q "Hello from SRE GitOps App!"; then
  echo "✅ Smoke test passed! App is responding."
  docker rm -f test-container
  exit 0
else
  echo "❌ Smoke test failed! App did not respond with expected text."
  docker rm -f test-container
  exit 1
fi
