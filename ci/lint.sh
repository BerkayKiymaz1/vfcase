#!/usr/bin/env bash
# Kullanım: ci/lint.sh <app-dizini (WORKSPACE'e göre)>
# Gate'ler: hadolint (warning ve üstü kırar), Semgrep (ERROR seviyesi bulgu kırar).
source "$(dirname "$0")/lib.sh"
app="$1"

log "hadolint: $app/Dockerfile"
tool "$HADOLINT_IMAGE" hadolint --failure-threshold warning "$app/Dockerfile" \
  || fail "hadolint"

log "Semgrep (SAST): $app"
# p/default: genel güvenlik kuralları. /platform/ci/semgrep: platform ekibinin kendi kuralları
# (uygulama repo'sundan değil, platform repo'sundan gelir; ekipler kendi kuralını gevşetemez).
tool "$SEMGREP_IMAGE" semgrep scan --metrics=off --error --quiet \
  --config p/default --config /platform/ci/semgrep/ \
  --exclude '*.test.*' --exclude 'src/test' \
  "$app" \
  || fail "semgrep"
