#!/usr/bin/env bash
# Ortak yardımcılar. CI aracından bağımsız: GitHub Actions, Jenkins veya laptop'ta aynı çalışır.
#
# İki kök var, bilerek ayrı:
#   PLATFORM_ROOT : bu script'lerin bulunduğu repo (platform ekibinin, sürümlenen: @v1)
#                   -> ci/*.sh, versions.env, semgrep kuralları, şemalar
#   WORKSPACE     : üzerinde çalışılan repo (uygulama / gitops) -> apps/, gitops/, .trivyignore
# Monorepo'da ikisi aynı dizin; pipeline ayrı bir repo'ya taşındığında ayrışır.
set -euo pipefail

CI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM_ROOT="$(cd "$CI_DIR/.." && pwd)"
WORKSPACE="$(cd "${WORKSPACE:-$PWD}" && pwd)"
# shellcheck source=versions.env
source "$CI_DIR/versions.env"

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
fail() { printf '\n\033[1;31mGATE FAILED: %s\033[0m\n' "$*" >&2; exit 1; }

# Container olarak araç çalıştır.
#   /work     = WORKSPACE (okunur-yazılır; yq burada dosya düzenler)
#   /platform = PLATFORM_ROOT (salt-okunur; kurallar ve şemalar)
# Dosya sahipliği bozulmasın diye kendi UID'imizle.
tool() {
  local image="$1"; shift
  docker run --rm -i --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$WORKSPACE:/work" -v "$PLATFORM_ROOT:/platform:ro" -w /work "$image" "$@"
}
