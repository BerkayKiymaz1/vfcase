#!/usr/bin/env bash
# Kullanım: ci/build.sh <app-dizini (WORKSPACE'e göre)> <image:tag> [cache-ref]
# Image yerel docker'a yüklenir (--load); push, tarama geçtikten sonra publish.sh ile yapılır.
# Böylece Trivy gate'ini geçemeyen bir image registry'ye hiç girmez.
source "$(dirname "$0")/lib.sh"
app="$1"; image="$2"; cache_ref="${3:-}"

cache_args=()
if [[ -n "$cache_ref" ]]; then
  # Registry cache: CI aracından bağımsız (GHA cache'ine bağlı değil), Jenkins'te de çalışır.
  cache_args+=(--cache-from "type=registry,ref=$cache_ref")
  [[ "${PUBLISH:-false}" == "true" ]] && cache_args+=(--cache-to "type=registry,ref=$cache_ref,mode=max")
fi

log "docker build: $image"
docker buildx build "$WORKSPACE/$app" \
  --tag "$image" \
  --label "org.opencontainers.image.source=${REPO_URL:-unknown}" \
  --label "org.opencontainers.image.revision=${GIT_SHA:-unknown}" \
  --provenance=false \
  --load \
  "${cache_args[@]}"
