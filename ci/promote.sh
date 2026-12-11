#!/usr/bin/env bash
# Kullanım: ci/promote.sh <kaynak-env> <hedef-env> <app> [app...]
# Örnek  : ci/promote.sh dev prod orders-api web-portal
#
# Kaynak ortamda doğrulanmış image tag'ini hedef ortamın dosyasına kopyalar ve PR açar.
#   - Yeniden build YOK: dev'de test edilen image'ın AYNISI prod'a gider.
#   - Prod onayı = PR'ın merge edilmesi (review, CODEOWNERS, CI'daki gitops doğrulaması).
#   - Geri dönüş = promotion commit'inin revert PR'ı (ci/rollback.sh); ArgoCD önceki tag'e döner.
# CI'da (workflow_dispatch) veya bir mühendisin laptop'unda aynı şekilde çalışır; `gh` gerekir.
source "$(dirname "$0")/lib.sh"
from="$1"; to="$2"; shift 2
[[ $# -gt 0 ]] || fail "en az bir uygulama verin"

cd "$WORKSPACE"
git fetch -q origin main
branch="promote/${to}-$(date +%Y%m%d-%H%M%S)"
git switch -q -c "$branch" origin/main

get_tag() { tool "$YQ_IMAGE" '.spec.image.tag' "$1"; }

rows=""; changed=()
for app in "$@"; do
  src="gitops/apps/$app/envs/$from.yaml"; dst="gitops/apps/$app/envs/$to.yaml"
  [[ -f "$src" && -f "$dst" ]] || fail "$app için $from/$to dosyası yok"
  new="$(get_tag "$src")"; old="$(get_tag "$dst")"
  [[ "$new" == sha-* ]] || fail "$app: $from ortamında yayınlanmış bir tag yok ($new)"
  if [[ "$new" == "$old" ]]; then log "$app: $to zaten $new"; continue; fi
  tool "$YQ_IMAGE" -i ".spec.image.tag = \"$new\"" "$dst"
  rows+="| \`$app\` | \`$old\` | \`$new\` |"$'\n'
  changed+=("$app")
done

if [[ ${#changed[@]} -eq 0 ]]; then
  git switch -q - ; git branch -q -D "$branch"; log "Değişiklik yok"; exit 0
fi

title="promote($to): ${changed[*]}"
git add gitops/apps/*/envs/"$to".yaml
git commit -q -m "$title" -m "$from ortamında doğrulanan image'lar $to ortamına (yeniden build yok)."
git push -q -u origin "$branch"

body="$(cat <<EOF
## Promotion: \`$from\` → \`$to\`

| Uygulama | Şu an ($to) | Yeni ($from'da doğrulanmış) |
|---|---|---|
$rows
Aynı image, yeniden build yok. Merge edilince ArgoCD $to ortamını bu tag'lere senkronlar.

**Onay kontrol listesi**
- [ ] $from ortamında smoke test geçti
- [ ] CI (gitops render + kubeconform) yeşil
- [ ] Geri dönüş: bu PR'ın merge commit'i revert edilir (\`ci/rollback.sh <commit>\`)
EOF
)"
gh pr create --base main --head "$branch" --title "$title" --body "$body"
git switch -q -
