#!/usr/bin/env bash
# Kullanım: ci/rollback.sh <promotion-commit-sha> [sebep]
# Bir promotion'ı geri almak = onun commit'ini revert eden bir PR. Geri dönüş de bir Git
# değişikliğidir: kim, ne zaman, neden geri aldı Git geçmişinde kalır; ArgoCD önceki tag'e döner.
# (ArgoCD UI'daki "Rollback" butonu auto-sync açıkken kullanılamaz. Auto-sync kapatılsa bile
#  Git hâlâ yeni sürümü gösterir ve cluster Git'ten sapar. Kalıcı geri dönüş Git'ten yapılmalı.)
source "$(dirname "$0")/lib.sh"
commit="$1"; reason="${2:-belirtilmedi}"

cd "$WORKSPACE"
git fetch -q origin main
short="$(git rev-parse --short "$commit")"
branch="rollback/$short-$(date +%Y%m%d-%H%M%S)"
git switch -q -c "$branch" origin/main
# Promotion PR'ları merge commit olarak gelir; merge commit'i revert etmek için hangi
# ebeveyne dönüleceği söylenmeli (-m 1 = main'in o andaki hâli).
revert_args=(--no-edit)
[[ "$(git rev-list --parents -n1 "$commit" | wc -w)" -gt 2 ]] && revert_args+=(-m 1)
git revert "${revert_args[@]}" "$commit" >/dev/null
subject="$(git log -1 --format=%s "$commit")"
git commit -q --amend -m "rollback: $subject" -m "Revert $commit. Sebep: $reason"
git push -q -u origin "$branch"

gh pr create --base main --head "$branch" \
  --title "rollback: $subject" \
  --body "Geri alınan: $commit (\`$subject\`)

**Sebep:** $reason

Merge edilince ArgoCD ortamı önceki image tag'lerine senkronlar."
git switch -q -
