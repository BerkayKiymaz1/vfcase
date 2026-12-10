#!/usr/bin/env bash
# Kullanım: ci/lint.sh <app-dizini>
# Gate'ler: hadolint (warning ve üstü kırar), Semgrep (ERROR seviyesi bulgu kırar).
source "$(dirname "$0")/lib.sh"
app="$1"

log "hadolint: $app/Dockerfile"
tool "$HADOLINT_IMAGE" hadolint --failure-threshold warning "$app/Dockerfile" \
  || fail "hadolint"

log "Semgrep (SAST): $app"
# p/default: genel güvenlik kuralları. ci/semgrep: platformun kendi kuralları.
tool "$SEMGREP_IMAGE" semgrep scan --metrics=off --error --quiet \
  --config p/default --config ci/semgrep/ \
  --exclude '*.test.*' --exclude 'src/test' \
  "$app" \
  || fail "semgrep"
