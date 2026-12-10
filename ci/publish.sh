#!/usr/bin/env bash
# Kullanım: ci/publish.sh <image:tag>
# Tag'ler değişmez (immutable): aynı tag tekrar push edilmez; `latest` kullanılmaz.
source "$(dirname "$0")/lib.sh"
image="$1"

if docker manifest inspect "$image" >/dev/null 2>&1; then
  fail "$image registry'de zaten var; tag'ler değişmez olmalı"
fi
log "push: $image"
docker push "$image"
digest="$(docker inspect --format '{{index .RepoDigests 0}}' "$image")"
log "digest: $digest"
echo "$digest" > "$WORKSPACE/.image-digest"
