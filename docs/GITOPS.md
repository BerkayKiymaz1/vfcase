# Görev 2 — GitOps ile deploy

## Ne nerede

```
bootstrap/up.sh                kind + Traefik + metrics-server + Sealed Secrets + ArgoCD (sürümler sabit)
bootstrap/credentials.ps1      private repo + GHCR erişimi (token gizli girilir, Git'e girmez)
gitops/bootstrap/root-app.yaml cluster'a elle uygulanan TEK manifest (app-of-apps)
gitops/argocd/                 AppProject'ler, platform Application'ı, ApplicationSet
gitops/platform/               namespace'ler (PSA restricted), default-deny, prod ResourceQuota
gitops/charts/platform-app/    300 uygulamanın ortak chart'ı
gitops/apps/<app>/platform.yaml        geliştiricinin niyeti
gitops/apps/<app>/envs/<env>.yaml      sürüm durumu: image tag + şifreli secret'lar
```

## Kanıt

| | |
|---|---|
| ![](demo/01-argocd-apps-synced-healthy.png) | 2 uygulama × 2 ortam + platform + root: hepsi **Synced / Healthy** |
| ![](demo/02-web-portal-prod-tree.png) | `web-portal-prod` kaynak ağacı. "Last sync" drift demosundaki self-heal'dir |
| ![](demo/03-web-portal-prod.png) | prod: bant **PROD** |
| ![](demo/04-web-portal-dev.png) | dev: bant **DEV**. Aynı image ailesi, ortam runtime'da |

Git geçmişinde:
- **Promotion:** [PR #2](https://github.com/BerkayKiymaz1/vfcase/pull/2) (`a006fa9`). dev'de çalışan `sha-c7c90adec694` prod'a çıktı; yeniden build yok.
- **İkinci promotion (v2):** [PR #3](https://github.com/BerkayKiymaz1/vfcase/pull/3) (`960967f`). prod → `sha-e5355b36aff3`.
- **Rollback:** [PR #4](https://github.com/BerkayKiymaz1/vfcase/pull/4) (`9a7a5ba`). PR #3'ün revert'ü, prod tekrar `sha-c7c90adec694`.

```
$ git log --oneline --first-parent -- gitops/apps/*/envs/prod.yaml
9a7a5ba Merge pull request #4 ... rollback/960967f    <- geri dönüş (prod = v1)
960967f Merge pull request #3 ... promote/prod        <- v2
a006fa9 Merge pull request #2 ... promote/prod        <- ilk promotion (v1)
```

## Kararlar

### Ortak chart mı, uygulama başına chart mı? → Ortak chart

300 uygulama ve ~40 ekipte uygulama başına chart, 300 kopya demek. Bir güvenlik politikası değişikliği (ör. `seccompProfile`) 300 PR olur ve kopyalar zamanla birbirinden uzaklaşır. Bugünkü "değerler bir önceki projeden kopyalandı" sorununun YAML versiyonu bu.

- Geliştirici chart görmüyor, sadece `platform.yaml` yazıyor. Chart onu doğrudan değer olarak alıyor (`required`/`fail` ile doğrulama).
- Kaçış kapısı var ama dar: `spec.resources`, `spec.replicas` (ortam dosyasında, deney için). Güvenlik bağlamı override edilemez.
- **Trade-off:** Chart'taki bir hata herkesi etkiler. Bu yüzden chart sürümlenmeli (OCI registry, `version`), CI her uygulama × ortam × platform kombinasyonunu render edip doğrulamalı (`ci/validate-gitops.sh` bunu yapıyor) ve yeni sürüm önce dev'e çıkmalı.

### Otomatik keşif → Git files generator

`ApplicationSet` her `gitops/apps/*/envs/*.yaml` dosyası için bir Application üretiyor (`<app>-<env>`). Yeni uygulama = yeni klasör, ArgoCD tarafında elle iş yok. Yeni ortam = yeni dosya. Bir uygulamanın prod'da olmaması = `envs/prod.yaml` yok.

### Sync politikası

| | automated | selfHeal | prune | Neden |
|---|---|---|---|---|
| dev | ✅ | ✅ | ✅ | Git ne diyorsa o. Hızlı geri bildirim, artık kaynak birikmesin. |
| prod | ✅ | ✅ | ❌ | Onay Git'te (PR merge), merge'den sonra beklemek anlamsız. Drift geri alınır. Ama Git'ten **kaybolan** bir kaynak (yanlış refactor, yanlış path) prod'dan otomatik **silinmez**: Argo "OutOfSync, prune gerekli" der, insan onaylar. |
| platform | ✅ | ✅ | ❌ | Namespace'lerin silinmesi tüm uygulamaları siler. |

### Secret: Sealed Secrets

- `orders-db` parolası ortam başına rastgele üretildi, `kubeseal --scope strict` ile **ad + namespace'e bağlı** şifrelendi. Git'te sadece şifreli değer var ([`envs/dev.yaml`](../gitops/apps/orders-api/envs/dev.yaml)). Düz parola hiçbir yere yazılmadı.
- strict kapsam: dev'in şifreli değeri prod dosyasına kopyalansa çözülmez.
- Chart, ortam dosyasındaki `sealedSecrets` alanından `SealedSecret` üretiyor; controller onu `Secret`'a çeviriyor. Kanıt: `/api/info` → `dbPasswordConfigured: true`.
- **Trade-off:** Çözme anahtarı cluster'da. Cluster yeniden kurulursa ya anahtar yedeği geri yüklenir ya da değerler yeniden şifrelenir. 300 uygulamada **External Secrets + Vault** daha doğru: rotasyon, merkezi denetim, Git'te şifreli değer bile yok.

### OpenShift: Ingress yerine Route

`platform.exposure: route` tek parametresi. Render edilmiş çıktı:

```yaml
apiVersion: route.openshift.io/v1
kind: Route
metadata:
  name: web-portal
  labels:
    app.kubernetes.io/name: web-portal
    app.kubernetes.io/part-of: digital-channels
    app.kubernetes.io/managed-by: platform
    platform.example.com/environment: prod
    platform.example.com/type: nextjs
spec:
  host: web-portal.prod.127.0.0.1.nip.io
  to:
    kind: Service
    name: web-portal
  port:
    targetPort: http
  tls:
    termination: edge
    insecureEdgeTerminationPolicy: Redirect
```

Route modunda chart ayrıca `runAsUser` yazmıyor (OpenShift UID'yi namespace aralığından kendisi atar; sabit UID restricted-v2'de reddedilir). NetworkPolicy, Traefik yerine `openshift-ingress` namespace'ine izin veriyor. CI her iki modu da render edip doğruluyor.

### Güvenlik politikası: üç katman

| Katman | Ne yapıyor | Kanıt |
|---|---|---|
| Chart varsayılanı | runAsNonRoot, UID 1000750000/GID 0, readOnlyRootFilesystem, drop ALL, seccomp RuntimeDefault, SA token mount yok | render çıktısı |
| Pod Security Admission `restricted` (namespace etiketi) | Chart gevşetilse bile pod kabul edilmez | `kubectl run nginx -n prod` → `Forbidden: violates PodSecurity "restricted"` (4 ihlal) |
| AppProject `apps` | Uygulamalar sadece dev/prod'a, sadece izinli türlerde kaynak; ResourceQuota/LimitRange'e dokunamaz | `gitops/argocd/projects.yaml` |

### NetworkPolicy: gerçekten uygulanıyor mu?

Manifest yazmak yetmez. CNI uygulamıyorsa policy süs olur. kind'ın varsayılan CNI'ı (kindnet) uyguluyor, test edildi:

| Nereden | Nereye | Sonuç | Beklenen |
|---|---|---|---|
| `default` | orders-api | ❌ timeout | ✅ (sadece web-portal) |
| `default` | web-portal | ❌ timeout | ✅ (sadece traefik + loadtest) |
| `loadtest` | web-portal | ✅ 200 | ✅ (k6 buradan koşacak) |
| `loadtest` | orders-api | ❌ timeout | ✅ |

## Promotion ve rollback

```
pipeline (main) ──> envs/dev.yaml  (otomatik, her başarılı build)
ci/promote.sh dev prod <app...> ──> PR: envs/prod.yaml tag'i = dev'deki tag ──> merge = prod onayı
ci/rollback.sh <promotion-commit> ──> PR: o commit'in revert'ü ──> merge = önceki tag'e dönüş
```

- **Aynı image:** Promotion tag'i (`sha-<commit>`) kopyalar. Yeniden build yok. dev'de koşan image'ın aynısı prod'a çıkar.
- **Prod onayı nerede:** Promotion PR'ının merge'ünde. PR'da CI (render + kubeconform) koşuyor.
- **Geri dönüş:** Git revert. Kim, ne zaman, neden geri aldı Git'te kalır. ArgoCD UI'daki "Rollback" butonu auto-sync açıkken kullanılamıyor, ArgoCD buna izin vermiyor. Auto-sync kapatılıp kullanılsa bile Git hâlâ yeni sürümü gösterir ve cluster Git'ten sapar. Yani kalıcı çözüm değil.
- **Ölçülen süre:** Rollback PR merge'ünden iki uygulamanın da `Healthy` olmasına kadar **155 sn**. Büyük kısmı ArgoCD'nin Git'i yoklama aralığı (60 sn + 60 sn'ye kadar jitter). Geri kalanı rollout, en çok da JVM'in açılıp readiness'a geçmesi. İyileştirme: GitHub → ArgoCD webhook'u. Yoklamayı beklemeden saniyeler içinde sync başlar. Bu, olay anında geri dönüş süresini doğrudan kısaltır.
- **Bilinen sınır:** Repo private ve GitHub Free planında. Branch protection / ruleset (zorunlu review, CODEOWNERS onayı) bu planda yok, onay kuralı teknik olarak zorlanamıyor. Gerçek ortamda: `main` korumalı, `gitops/apps/*/envs/prod.yaml` için CODEOWNERS = ilgili ekip + platform, pipeline bot'u sadece `envs/dev.yaml`'a yazabilen bir istisna.

## Drift: prod'da elle değişiklik

**Deney 1: `kubectl scale deploy web-portal -n prod --replicas=3`**

```
15:06:09.068  kubectl scale --replicas=3
15:06:09.793  (+923 ms) spec.replicas=1, Synced
ArgoCD: "Initiated automated sync" -> "OutOfSync -> Synced"
prod event'leri: replica set 1 -> 3, 2 pod oluşturuldu ve hemen silindi, 3 -> 1
```

Yorum:
- selfHeal 1 saniyenin altında geri aldı. Pod'lar ayağa kalkmadan silindi.
- **Yan etkisi:** Bir olay anında operatör "prod'u elle hızlıca büyüteyim" diyemez. Bu da Git'ten geçmek zorunda (veya auto-sync bilinçli olarak durdurulur ve bu bir olay kaydına yazılır). Bu bir özellik: olay sırasında yapılan elle değişiklikler, kimsenin hatırlamadığı kalıcı drift'e dönüşmüyor.
- HPA eklenecek uygulamalarda chart `replicas` alanını yazmıyor. Yoksa ArgoCD ile HPA sürekli birbirinin değişikliğini geri alır.

**Deney 2: Git'te olmayan bir kaynak (`kubectl create configmap elle-eklenen -n prod`)**

75 saniye sonra hâlâ duruyor, uygulamalar `Synced`. ArgoCD sadece **yönettiği** kaynakları izliyor. Bu tür drift'in çözümü ArgoCD değil: prod'da insanların yazma yetkisi olmaması (RBAC, sadece ArgoCD'nin service account'u yazar) ve admission politikaları. (Test sonrası silindi.)

## Karşılaşılan sorunlar (ve AI'ın yanıldığı yerler)

| Sorun | Fark etme | Çözüm |
|---|---|---|
| AI varsayılan olarak ingress-nginx önerdi | Proje GitHub'da **archived** (emekliye ayrıldı) | Traefik |
| Sealed Secrets Helm repo adresi yanlıştı (`bitnami-labs.github.io`) | `helm repo add` 404 | README'deki doğru adres: `bitnami.github.io/sealed-secrets` |
| Traefik chart v43'te `service.type` şemadan kalkmış | Helm şema doğrulama hatası | `service.spec.type`, chart'ın `values.yaml`'ından bakılarak |
| web-portal sonsuza kadar `Progressing` | Pod Ready ama ArgoCD health: Ingress | NodePort servisinde LB adresi yok, Ingress status boş. Traefik `reportNodeInternalIPs` |
| `ci/rollback.sh` merge commit'i geri alamazdı (ilk sürümü AI yazdı) | Çalıştırmadan önce okurken: promotion'lar merge commit olarak geliyor, düz `git revert` bunlarda hata verir | `-m 1` ile ana ebeveyne dönüş |
| Pipeline commit'i ile secret commit'i aynı dosyada çakıştı | `git pull --rebase` conflict | Elle çözüldü. Kalıcı çözüm: makinenin yazdığı (tag) ile insanın yazdığı (secret, config) ayrı dosyada |
