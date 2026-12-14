#!/bin/bash
set -e

echo "Starting container..."
docker run -d -p 8085:80 --name test-container ghcr.io/denbotanin-source/sre-gitops-app:pr-check

sleep 2

echo "Checking app response..."
RESPONSE=$(curl -s http://localhost:8085)

if echo "$RESPONSE" | grep -q "Hello from SRE GitOps App"; then
  echo "✅ Smoke test passed! App is responding."
  docker rm -f test-container
  exit 0
else
  echo "❌ Smoke test failed! App did not respond with expected text."
  docker rm -f test-container
  exit 1
fi
