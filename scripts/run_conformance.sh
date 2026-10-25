#!/usr/bin/env bash
# Runs the CBOR test vectors of surrealdb-protocol through the SDK's codec.
# The vectors are fetched from the pinned release tag at test time, not
# committed here.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PROTOCOL_TAG="v0.14.0"
# The commit the tag points at, checked so a moved tag can't change the
# vectors unnoticed. Update both together.
PROTOCOL_COMMIT="46cef3eeab5922b526440f7d89c7ef47e6621518"
PROTOCOL_DIR="${ROOT_DIR}/build/surrealdb-protocol-${PROTOCOL_TAG}"
VECTORS="${ROOT_DIR}/build/conformance-vectors-${PROTOCOL_TAG}.json"

if [[ ! -d "${PROTOCOL_DIR}" ]]; then
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "${PROTOCOL_TAG}" \
    https://github.com/surrealdb/surrealdb-protocol.git "${PROTOCOL_DIR}"
fi
actual="$(git -C "${PROTOCOL_DIR}" rev-parse HEAD)"
if [[ "${actual}" != "${PROTOCOL_COMMIT}" ]]; then
  echo "surrealdb-protocol ${PROTOCOL_TAG} is at ${actual}, expected ${PROTOCOL_COMMIT}" >&2
  exit 1
fi

bun "${ROOT_DIR}/scripts/conformance_vectors.ts" "${PROTOCOL_DIR}" "${VECTORS}"
mojo run -I "${ROOT_DIR}/src" "${ROOT_DIR}/tests/conformance/test_vectors.mojo" \
  "${VECTORS}" "${ROOT_DIR}/tests/conformance/known_failures.txt"
