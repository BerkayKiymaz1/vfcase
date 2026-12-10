#!/usr/bin/env bash
# Kullanım: ci/bump-env.sh <app> <env> <tag>
# Pipeline cluster'a dokunmaz: sadece GitOps repo'sundaki ortam dosyasını değiştirip commit'ler.
# ArgoCD değişikliği çeker (pull). Birden fazla pipeline aynı anda push ederse rebase + tekrar dener.
source "$(dirname "$0")/lib.sh"
app="$1"; env="$2"; tag="$3"
file="gitops/apps/$app/envs/$env.yaml"

cd "$REPO_ROOT"
for attempt in 1 2 3 4 5; do
  git fetch -q origin "${GITOPS_BRANCH:-main}"
  git reset -q --hard "origin/${GITOPS_BRANCH:-main}"
  [[ -f "$file" ]] || fail "$file yok"

  tool "$YQ_IMAGE" -i ".spec.image.tag = \"$tag\"" "$file"
  if git diff --quiet; then log "$file zaten $tag"; exit 0; fi

  git add "$file"
  git commit -q -m "deploy($env): $app -> $tag" \
    -m "Pipeline: ${RUN_URL:-local}" -m "Source-Commit: ${GIT_SHA:-unknown}"
  if git push -q origin "HEAD:${GITOPS_BRANCH:-main}"; then
    log "$env güncellendi: $app -> $tag ($(git rev-parse --short HEAD))"
    exit 0
  fi
  log "push çakıştı, tekrar deneniyor ($attempt)"
  sleep $((attempt * 2))
done
fail "ortam dosyası güncellenemedi: $file"
