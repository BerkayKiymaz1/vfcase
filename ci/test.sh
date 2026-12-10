#!/usr/bin/env bash
# Kullanım: ci/test.sh <java|nextjs> <app-dizini (WORKSPACE'e göre)>
source "$(dirname "$0")/lib.sh"
type="$1"; app_dir="$WORKSPACE/$2"

log "Unit test ($type): $2"
case "$type" in
  java)   (cd "$app_dir" && ./mvnw -B -ntp verify) ;;
  nextjs) (cd "$app_dir" && npm ci --no-audit --no-fund && npm test) ;;
  *)      fail "bilinmeyen tip: $type" ;;
esac
