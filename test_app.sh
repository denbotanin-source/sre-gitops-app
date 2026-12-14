#!/bin/bash
set -e

echo "Starting container..."
docker run -d -p 8085:80 --name test-container ghcr.io/denbotanin-source/sre-gitops-app:pr-check

echo "Waiting for app to be ready..."
# Делаем 10 попыток (по 3 секунды каждая = максимум 30 секунд ожидания)
for i in {1..10}; do
  # Пытаемся сделать запрос и сразу проверить текст
  if curl -s http://localhost:8085 | grep -q "Hello from SRE GitOps App!"; then
    echo "✅ Smoke test passed! App is responding."
    docker rm -f test-container
    exit 0
  fi
  echo "Attempt $i: App not ready yet, retrying in 3 seconds..."
  sleep 3
done

echo "❌ Smoke test failed! App did not respond with expected text."
echo "--- WHAT WE ACTUALLY GOT ---"
# Если мы дошли сюда, значит 10 попыток провалились. Показываем, что реально отдает сервер
curl -s http://localhost:8085 || true
echo "----------------------------"

docker rm -f test-container
exit 1
