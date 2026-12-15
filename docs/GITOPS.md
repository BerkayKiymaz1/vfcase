# Görev 2: GitOps ile deploy

## Ne nerede?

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
| ![](demo/02-web-portal-prod-tree.png) | `web-portal-prod` kaynak ağacı. "Last sync" drift testindeki self-heal |
| ![](demo/03-web-portal-prod.png) | prod: bant **PROD** |
| ![](demo/04-web-portal-dev.png) | dev: bant **DEV**. Aynı image, ortam adı çalışma anında geliyor |

Git geçmişinde promotion ve rollback:
- **Promotion:** [PR #2](https://github.com/BerkayKiymaz1/vfcase/pull/2) (`a006fa9`). dev'de çalışan `sha-c7c90adec694` prod'a çıktı, yeniden build yok.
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

300 uygulamada her birine ayrı chart, 300 kopya demek. Bir güvenlik ayarını değiştirmek 300 PR olur ve kopyalar zamanla birbirinden uzaklaşır. Şirketteki "değerler bir önceki projeden kopyalandı" sorununun aynısı.

- Geliştirici chart'ı görmüyor, sadece `platform.yaml` yazıyor. Chart bu dosyayı doğrudan okuyor; eksik ya da yanlış alan varsa render hata veriyor.
- Dar bir kaçış kapısı var: `spec.resources`, `spec.replicas`. Güvenlik ayarları değiştirilemiyor.
- **Bedeli:** Chart'taki bir hata herkesi etkiler. Bu yüzden chart sürümlenmeli, CI her uygulama × ortam × platform kombinasyonunu render edip kontrol etmeli (`ci/validate-gitops.sh` bunu yapıyor) ve yeni chart önce dev'e çıkmalı.

### Otomatik keşif → Git files generator

ApplicationSet, her `gitops/apps/*/envs/*.yaml` dosyası için bir ArgoCD uygulaması (`<app>-<env>`) üretiyor:
- **Yeni uygulama** = yeni klasör. ArgoCD tarafında elle iş yok.
- **Yeni ortam** = yeni dosya.
- **Bir uygulamanın prod'da olmaması** = `envs/prod.yaml` dosyasının olmaması.

### Sync politikası

| | automated | selfHeal | prune | Neden |
|---|---|---|---|---|
| dev | ✅ | ✅ | ✅ | Git ne diyorsa o. Artık kaynak birikmesin |
| prod | ✅ | ✅ | ❌ | Onay zaten PR merge'ünde, sonra beklemenin anlamı yok. Elle yapılan değişiklik geri alınır. Ama Git'ten yanlışlıkla **silinen** bir kaynak prod'dan otomatik silinmez; ArgoCD uyarır, insan karar verir |
| platform | ✅ | ✅ | ❌ | Bir namespace'in silinmesi içindeki bütün uygulamaları siler |

### Secret: Sealed Secrets

- `orders-db` parolasını her ortam için rastgele ürettim ve `kubeseal --scope strict` ile şifreledim. Git'te sadece şifreli değer var ([`envs/dev.yaml`](../gitops/apps/orders-api/envs/dev.yaml)). Düz parola hiçbir yere yazılmadı.
- `strict`: Şifreli değer sadece o ad ve o namespace için çözülüyor. dev'in değerini prod'a kopyalasan çözülmez.
- Chart, ortam dosyasındaki `sealedSecrets` alanından bir `SealedSecret` üretiyor, controller onu gerçek `Secret`'a çeviriyor. Kanıt: `/api/info` → `dbPasswordConfigured: true`.
- **Bedeli:** Çözme anahtarı cluster'da duruyor. Cluster yeniden kurulursa ya anahtar yedekten geri yüklenir ya da değerler yeniden şifrelenir. 300 uygulama için **External Secrets + Vault** daha doğru olur: parola değiştirme kolay, denetim merkezi, Git'te şifreli değer bile yok.

### OpenShift: Ingress yerine Route

Tek parametre: `platform.exposure: route`. Render edilmiş çıktı:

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

OpenShift'te iki şey daha farklı:
- NetworkPolicy, Traefik yerine `openshift-ingress` namespace'inden gelen trafiğe izin veriyor (route modunda otomatik).
- `platform.runAsUser` boş bırakılıyor, chart da o zaman `runAsUser` yazmıyor. Çünkü OpenShift UID'yi kendisi atıyor ve sabit UID'yi reddediyor.

CI iki modu da render edip kontrol ediyor.

### Güvenlik politikası: üç katman

| Katman | Ne yapıyor | Kanıt |
|---|---|---|
| Chart varsayılanı | runAsNonRoot, UID 1000750000/GID 0, salt-okunur dosya sistemi, drop ALL, seccomp RuntimeDefault, SA token yok | render çıktısı |
| Pod Security Admission `restricted` | Chart gevşetilse bile pod kabul edilmez | `kubectl run nginx -n prod` → `Forbidden: violates PodSecurity "restricted"` (4 ihlal) |
| AppProject `apps` | Uygulamalar sadece dev/prod'a ve sadece izinli kaynak türlerini deploy edebilir; quota'ya dokunamaz | `gitops/argocd/projects.yaml` |

### NetworkPolicy gerçekten çalışıyor mu?

Manifest yazmak yetmez; ağ eklentisi (CNI) uygulamıyorsa policy işe yaramaz. kind'ın varsayılan CNI'ı uyguluyor. Denedim:

| Nereden | Nereye | Sonuç | Olması gereken | Doğru mu? |
|---|---|---|---|---|
| `default` | orders-api | engellendi (timeout) | engellenmeli: ona sadece web-portal erişebilir | ✅ |
| `default` | web-portal | engellendi (timeout) | engellenmeli: ona sadece Traefik ve loadtest erişebilir | ✅ |
| `loadtest` | web-portal | geçti (200) | geçmeli: k6 buradan test ediyor | ✅ |
| `loadtest` | orders-api | engellendi (timeout) | engellenmeli | ✅ |

## Promotion ve rollback

```
pipeline (main) ──> envs/dev.yaml  (otomatik, her başarılı build'de)
ci/promote.sh dev prod <app...> ──> PR: prod.yaml'a dev'deki tag ──> merge = prod onayı
ci/rollback.sh <promotion-commit> ──> PR: o commit'in revert'ü ──> merge = önceki sürüme dönüş
```

- **Aynı image:** Promotion sadece tag'i (`sha-<commit>`) kopyalıyor. Yeniden build yok; dev'de çalışan image'ın aynısı prod'a çıkıyor.
- **Prod onayı:** Promotion PR'ının merge'ü. PR'da CI (render + kubeconform) çalışıyor.
- **Geri dönüş:** Git revert. Kim, ne zaman, neden geri aldı Git'te kalıyor. ArgoCD'deki "Rollback" butonu auto-sync açıkken kullanılamıyor. Auto-sync kapatılıp kullanılsa bile Git hâlâ yeni sürümü gösterdiği için cluster Git'ten sapar. Yani kalıcı çözüm değil.
- **Ölçtüğüm süre:** Rollback PR'ının merge'ünden iki uygulamanın da `Healthy` olmasına **155 sn**. Çoğu ArgoCD'nin Git'e bakma aralığı (60 sn + 60 sn'ye kadar rastgele ek). Kalanı rollout, en çok da Java'nın açılması. GitHub → ArgoCD webhook'u eklenirse ArgoCD beklemeden saniyeler içinde başlar.
- **Bilinen sınır:** Repo private ve GitHub'ın ücretsiz planında. Bu planda zorunlu onay ve CODEOWNERS zorlaması yok, onay kuralı teknik olarak zorlanamıyor. Gerçek ortamda `main` korumalı olur, `envs/prod.yaml` için CODEOWNERS = ilgili ekip + platform ekibi, pipeline bot'u ise sadece `envs/dev.yaml`'a yazabilir.

## Drift: prod'da elle değişiklik

**Deney 1: `kubectl scale deploy web-portal -n prod --replicas=3`**

```
15:06:09.068  kubectl scale --replicas=3
15:06:09.793  (+923 ms) spec.replicas=1, Synced
ArgoCD: "Initiated automated sync" -> "OutOfSync -> Synced"
prod event'leri: replica set 1 -> 3, 2 pod oluşturuldu ve hemen silindi, 3 -> 1
```

- selfHeal 1 saniyeden kısa sürede geri aldı. Yeni pod'lar ayağa kalkmadan silindi.
- **Yan etkisi:** Bir olay anında "prod'u elle hızlıca büyüteyim" denemiyor; bu da Git'ten geçmek zorunda. Bence bu iyi bir şey: olay sırasında yapılan elle değişiklikler kimsenin hatırlamadığı kalıcı farklara dönüşmüyor.
- HPA kullanan uygulamalarda chart `replicas` alanını yazmıyor. Yoksa ArgoCD ile HPA sürekli birbirinin değişikliğini geri alırdı.

**Deney 2: Git'te olmayan bir kaynak (`kubectl create configmap elle-eklenen -n prod`)**

75 saniye sonra hâlâ duruyordu, uygulamalar `Synced` görünüyordu. ArgoCD sadece kendi **yönettiği** kaynakları izliyor. Bu tür drift'in çözümü ArgoCD değil: prod'da insanların yazma yetkisi olmamalı (sadece ArgoCD yazar) ve admission politikaları olmalı. Testten sonra sildim.

## Karşılaştığım sorunlar

| Sorun | Nasıl fark ettim | Çözüm |
|---|---|---|
| web-portal sürekli `Progressing` kaldı | Pod Ready ama ArgoCD Ingress'i sağlıksız görüyordu | Ingress'in adresi boştu. Traefik'te `reportNodeInternalIPs` |
| Pipeline'ın commit'i ile secret commit'i aynı dosyada çakıştı | `git pull --rebase` conflict | Elle çözdüm. Kalıcı çözüm: makinenin yazdığı (tag) ile insanın yazdığı (secret, ayar) ayrı dosyalarda olmalı |

AI'ın yanıldığı yerler: [AI_KULLANIMI.md](AI_KULLANIMI.md).
