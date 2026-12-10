#!/usr/bin/env bash
# Ortak yardımcılar. CI aracından bağımsız: GitHub Actions, Jenkins veya laptop'ta aynı çalışır.
set -euo pipefail

CI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$CI_DIR/.." && pwd)"
# shellcheck source=versions.env
source "$CI_DIR/versions.env"

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
fail() { printf '\n\033[1;31mGATE FAILED: %s\033[0m\n' "$*" >&2; exit 1; }

# Container olarak araç çalıştır; repo /work'e bağlanır, dosya sahipliği bozulmasın diye kendi UID'imizle.
tool() {
  local image="$1"; shift
  docker run --rm -i --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$REPO_ROOT:/work" -w /work "$image" "$@"
}
