#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

cleanup() {
  docker compose -f "${ROOT_DIR}/docker-compose.integration.yml" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker compose -f "${ROOT_DIR}/docker-compose.integration.yml" up -d
sleep 3

mojo run -I "${ROOT_DIR}/src" "${ROOT_DIR}/tests/integration/test_http_ws.mojo"
