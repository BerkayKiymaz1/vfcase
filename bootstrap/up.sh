#!/usr/bin/env bash
# Local platformu sıfırdan kurar (idempotent: tekrar çalıştırmak güvenli).
#   1. kind cluster
#   2. Traefik (ingress), metrics-server, Sealed Secrets, ArgoCD
#   3. Repo erişimi varsa: ArgoCD root uygulaması -> geri kalan her şey GitOps ile gelir
#
# Kullanım: bootstrap/up.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source bootstrap/versions.env
CLUSTER=vfcase

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }

if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  log "kind cluster oluşturuluyor"
  kind create cluster --config bootstrap/kind-config.yaml --wait 120s
fi
kubectl config use-context "kind-$CLUSTER" >/dev/null

log "Helm repoları"
helm repo add traefik https://traefik.github.io/charts >/dev/null
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ >/dev/null
helm repo add sealed-secrets https://bitnami.github.io/sealed-secrets >/dev/null
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm repo update >/dev/null

log "Traefik (ingress-nginx emekliye ayrıldı; bkz. README)"
helm upgrade --install traefik traefik/traefik --version "$TRAEFIK_CHART" \
  -n traefik --create-namespace -f bootstrap/values/traefik.yaml --wait

log "metrics-server (kind: --kubelet-insecure-tls)"
helm upgrade --install metrics-server metrics-server/metrics-server --version "$METRICS_SERVER_CHART" \
  -n kube-system --set 'args={--kubelet-insecure-tls}' --wait

log "Sealed Secrets"
helm upgrade --install sealed-secrets sealed-secrets/sealed-secrets --version "$SEALED_SECRETS_CHART" \
  -n kube-system --set fullnameOverride=sealed-secrets-controller --wait

log "ArgoCD"
helm upgrade --install argocd argo/argo-cd --version "$ARGOCD_CHART" \
  -n argocd --create-namespace -f bootstrap/values/argocd.yaml --wait --timeout 10m

if kubectl -n argocd get secret repo-vfcase >/dev/null 2>&1; then
  log "Root uygulama (app-of-apps)"
  kubectl apply -f gitops/bootstrap/root-app.yaml
else
  printf '\n\033[1;33mRepo erişimi yok. Önce token ile erişimi kurun:\033[0m\n'
  printf '  PowerShell: bootstrap\\credentials.ps1\n  sonra bu script'"'"'i tekrar çalıştırın.\n'
fi

log "Hazır"
echo "ArgoCD UI : http://argocd.127.0.0.1.nip.io  (anonim salt-okunur)"
echo "dev       : http://web-portal.dev.127.0.0.1.nip.io"
echo "prod      : http://web-portal.prod.127.0.0.1.nip.io"
