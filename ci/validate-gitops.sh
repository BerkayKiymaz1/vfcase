#!/usr/bin/env bash
# Kullanım: ci/validate-gitops.sh
# Her uygulama x her ortam x her platform (Kubernetes Ingress / OpenShift Route) için
# chart'ı render edip kubeconform ile şemaya karşı doğrular.
source "$(dirname "$0")/lib.sh"

schemas=(-schema-location default
         -schema-location '/platform/ci/schemas/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
         -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json')

render() { # app env exposure
  local app="$1" env="$2" exposure="$3" extra=()
  [[ "$exposure" == "route" ]] && extra+=(--set platform.runAsUser=null)
  tool "$HELM_IMAGE" template "$app" gitops/charts/platform-app \
    -f "gitops/apps/$app/platform.yaml" -f "gitops/apps/$app/envs/$env.yaml" \
    --set "environment=$env" --set "platform.exposure=$exposure" "${extra[@]}"
}

count=0
for app_dir in "$WORKSPACE"/gitops/apps/*/; do
  app="$(basename "$app_dir")"
  for env_file in "$app_dir"envs/*.yaml; do
    env="$(basename "$env_file" .yaml)"
    for exposure in ingress route; do
      log "render + kubeconform: $app / $env / $exposure"
      render "$app" "$env" "$exposure" \
        | tool "$KUBECONFORM_IMAGE" -strict -summary \
            -kubernetes-version "$KUBERNETES_VERSION" "${schemas[@]}" - \
        || fail "gitops doğrulaması: $app/$env/$exposure"
      count=$((count + 1))
    done
  done
done

# Diğer düz manifest'ler (namespace, quota, ArgoCD tanımları) varsa onları da doğrula
for dir in gitops/platform gitops/argocd gitops/bootstrap; do
  [[ -d "$WORKSPACE/$dir" ]] || continue
  log "kubeconform: $dir"
  tool "$KUBECONFORM_IMAGE" -strict -summary \
    -kubernetes-version "$KUBERNETES_VERSION" "${schemas[@]}" "$dir" \
    || fail "gitops doğrulaması: $dir"
done
log "OK: $count render doğrulandı"
