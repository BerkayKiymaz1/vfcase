# DevOps Platform Engineering — Case Çözümü

Case metni: [docs/CASE.md](docs/CASE.md)

| Görev | Nerede |
|---|---|
| 1. Container image'lar | [docs/IMAGES.md](docs/IMAGES.md) |
| 2. GitOps | [docs/GITOPS.md](docs/GITOPS.md), ekran görüntüleri [docs/demo/](docs/demo/) |
| 3. Performans | [docs/PERFORMANCE.md](docs/PERFORMANCE.md), script'ler ve çalıştırma [perf/](perf/README.md) |
| 4. Pipeline | Bu README, aşağıda |
| 5a. `platform.yaml` | [docs/PLATFORM_YAML.md](docs/PLATFORM_YAML.md) |
| 5b. Platform tasarımı | [docs/PLATFORM_DESIGN.md](docs/PLATFORM_DESIGN.md) |
| 5c. AI kullanımı | [docs/AI_KULLANIMI.md](docs/AI_KULLANIMI.md) |

Zorunlu görevlerin hepsi yapıldı. Bonus'ları yapmadım; nasıl yapacağımı en altta anlattım.

## Depo yapısı

```
apps/                    uygulamalar + Dockerfile'lar
bootstrap/               local cluster'ı sıfırdan kuran script'ler
ci/                      pipeline mantığı (bash; CI aracından bağımsız)
.github/workflows/       platform-pipeline.yml (reusable) + uygulama başına ~15 satırlık çağırıcı
gitops/charts/platform-app   300 uygulama için tek ortak chart
gitops/apps/<app>/platform.yaml        geliştiricinin niyeti
gitops/apps/<app>/envs/<env>.yaml      sürüm durumu (image tag) — pipeline/promotion yazar
gitops/platform/         namespace'ler, default-deny NetworkPolicy, prod ResourceQuota
perf/                    k6 script'leri + cluster içinde koşan Job'lar
docs/                    görev dokümanları
```

## Sıfırdan kurulum (~30 dk)

**Gerekenler:** Docker Desktop (en az 4 CPU / 8 GB; ölçümler 14 CPU / 16 GB ile yapıldı), kind ≥ 0.27, kubectl, Helm, Git Bash (Windows'ta) ve bir GitHub hesabı. Yük testi için k6'yı kurmaya gerek yok, cluster içinde container olarak koşuyor.

Repo ve image'lar private olduğu için iki yol var:

- **Bu repoyla (erişim verildiyse):** Aşağıdaki adımlar olduğu gibi çalışır. Token'ın repoyu okuyabilmesi ve GHCR'dan paket çekebilmesi gerekir.
- **Kendi fork'unuzla:** Repo adresi şu dosyalarda geçiyor, kendi adresinizle değiştirin: `gitops/argocd/*.yaml`, `gitops/bootstrap/root-app.yaml`, `bootstrap/credentials.ps1`, `gitops/apps/*/platform.yaml` (image repository). Image'ları pipeline üretir: `main`'e bir push yeter.

**1) Cluster ve platform bileşenleri** (kind, Traefik, metrics-server, Sealed Secrets, ArgoCD; sürümler `bootstrap/versions.env`'de sabit). Git Bash'te, repo kökünden:

```bash
bash bootstrap/up.sh
```

> Ben kendi cluster'ımı bu adımları tek tek elle çalıştırarak kurdum, ne yaptığını görmek için. `up.sh` aynı komutları aynı sırayla çalıştırıyor. Tekrar çalıştırmak güvenli: var olanı yeniden kurmuyor. Elle kurmak isterseniz (Git Bash, repo kökünden; sürümler `bootstrap/versions.env`'den):
>
> ```bash
> source bootstrap/versions.env
> kind create cluster --config bootstrap/kind-config.yaml --wait 120s
> helm repo add traefik https://traefik.github.io/charts
> helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/
> helm repo add sealed-secrets https://bitnami.github.io/sealed-secrets
> helm repo add argo https://argoproj.github.io/argo-helm
> helm repo update
> helm upgrade --install traefik traefik/traefik --version "$TRAEFIK_CHART" -n traefik --create-namespace -f bootstrap/values/traefik.yaml --wait
> helm upgrade --install metrics-server metrics-server/metrics-server --version "$METRICS_SERVER_CHART" -n kube-system --set 'args={--kubelet-insecure-tls}' --wait
> helm upgrade --install sealed-secrets sealed-secrets/sealed-secrets --version "$SEALED_SECRETS_CHART" -n kube-system --set fullnameOverride=sealed-secrets-controller --wait
> helm upgrade --install argocd argo/argo-cd --version "$ARGOCD_CHART" -n argocd --create-namespace -f bootstrap/values/argocd.yaml --wait --timeout 10m
> ```
>
> 2. adımdan (erişim) sonra root uygulama: `kubectl apply -f gitops/bootstrap/root-app.yaml`. Cluster'a elle uygulanan tek manifest bu; gerisi Git'ten gelir.

**2) Repo ve registry erişimi.** Token gizli girilir, diske veya Git'e yazılmaz. PowerShell'de:

```powershell
powershell -ExecutionPolicy Bypass -File bootstrap\credentials.ps1
```

**3) Root uygulamayı kur.** Script'i tekrar çalıştırın. Bu sefer ArgoCD root uygulaması kurulur; geri kalan her şey (namespace'ler, quota, uygulamalar) Git'ten gelir:

```bash
bash bootstrap/up.sh
```

**4) Secret'ı bu cluster için yeniden şifrele.** `orders-db` parolası, Sealed Secrets controller'ının anahtarıyla şifreli. Yeni cluster'da yeni anahtar oluştuğu için Git'teki eski değer çözülmez ve orders-api açılmaz. Her ortam için yeni bir parola üretip şifreleyin ([kubeseal](https://github.com/bitnami-labs/sealed-secrets/releases) gerekir):

```powershell
$p = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 24 | ForEach-Object {[char]$_}); kubectl create secret generic orders-db -n dev --from-literal=password=$p --dry-run=client -o yaml | kubeseal --scope strict --controller-name sealed-secrets-controller --controller-namespace kube-system -o yaml
```

Çıktıdaki `encryptedData.password` değerini `gitops/apps/orders-api/envs/dev.yaml` içindeki `sealedSecrets.orders-db.password`'a yazın. `-n prod` ile aynısını `envs/prod.yaml` için yapın ve commit'leyin. (Gerçek ortamda anahtar yedeklenir ya da External Secrets kullanılır; bkz. [GITOPS.md](docs/GITOPS.md).)

**5) Kontrol.** 2-3 dakika içinde (ArgoCD Git'i 60 sn'de bir yokluyor):

```powershell
kubectl get applications -n argocd
```

Hepsi `Synced / Healthy` olmalı. Adresler:
- ArgoCD: http://argocd.127.0.0.1.nip.io (anonim, salt-okunur)
- dev: http://web-portal.dev.127.0.0.1.nip.io (bant: DEV)
- prod: http://web-portal.prod.127.0.0.1.nip.io (bant: PROD)

**6) Yük testi:** [perf/README.md](perf/README.md).

**Demo akışları:**
- **Promotion (dev → prod):** `bash ci/promote.sh dev prod orders-api web-portal` bir PR açar (`gh` gerekir). Merge edilince ArgoCD aynı image'ı prod'a çıkarır.
- **Rollback:** `bash ci/rollback.sh <promotion-merge-commit>` o promotion'ı geri alan bir PR açar.
- Ayrıntılar: [docs/GITOPS.md](docs/GITOPS.md).

## Pipeline (Görev 4)

```
PR:    test → hadolint → Semgrep → render+kubeconform → build → Trivy gate          (yayın yok)
main:  ...aynısı... → GHCR push (sha-<12>) → gitops/apps/<app>/envs/dev.yaml commit → ArgoCD çeker
```

- **Uygulama tarafı:** [`.github/workflows/orders-api.yml`](.github/workflows/orders-api.yml), sadece `app` ve `type` veriyor.
- **Tag:** `sha-<commit[:12]>`, değişmez (`publish.sh` var olan tag'i ezmeyi reddeder), `latest` yok.
- **Push, taramadan sonra:** Image önce yerelde build edilip Trivy'den geçiyor, sonra push ediliyor. Gate'i geçemeyen image registry'ye hiç girmiyor.
- **Pipeline cluster'a erişmiyor:** Kubeconfig/token yok. Tek yazdığı şey Git'teki `envs/dev.yaml`.
- **Eşzamanlılık:** İki uygulama aynı anda dev'i güncellerse `concurrency: gitops-write` + rebase/retry. İlk çalışmada iki commit çakışmadan girdi.

**Trivy politikası:** Fix'i yayınlanmış CRITICAL/HIGH → kırar. Fix'i olmayanlar ve MEDIUM → raporlanır, kırmaz. İstisnalar `.trivyignore`'da gerekçe + son tarihle. Gerekçe: ekibin düzeltebileceği şeyi zorla; düzeltemeyeceği şey için tüm teslimatı durdurmak gate'i kapattırır.

**Kanıt:**
- ✅ Yeşil: [orders-api #48600874679](https://github.com/BerkayKiymaz1/vfcase/actions/runs/48600874679), [web-portal #48600874518](https://github.com/BerkayKiymaz1/vfcase/actions/runs/48600874518). Sonuç: `deploy(dev)` commit'leri `d236a58`, `bb03bd8`.
- ❌ Kırmızı: [PR #1, run #48601830988](https://github.com/BerkayKiymaz1/vfcase/actions/runs/48601830988). Dockerfile'dan `apk upgrade` kaldırıldı → 12 HIGH (fix'li) → Trivy gate kırdı, push ve dev güncellemesi yapılmadı.
- Gate'lerin gerçekten çalıştığı yerelde de denendi: `NEXT_PUBLIC_` kullanan bir dosya Semgrep platform kuralına takılıyor.

### Ayrı bir platform repo'suna taşınabilir mi? (Shared Library gibi)

Evet. Bu, ilk versiyonda gözden kaçmış bir sorundu. Reusable workflow **çağıranın** repo'sunu checkout ediyordu ve `ci/*.sh`'yi oradan çalıştırıyordu. Monorepo'da çalışıyordu çünkü script'ler aynı repodaydı. Ayrı bir platform repo'suna taşındığı anda uygulama repo'larında `ci/` olmayacağı için her adım kırılırdı.

Düzeltme ([`0b9cd1b`](https://github.com/BerkayKiymaz1/vfcase/commit/0b9cd1b)):
- Script'ler iki kökle çalışıyor ([`ci/lib.sh`](ci/lib.sh)): `PLATFORM_ROOT` (script'ler, Semgrep kuralları, şemalar; platform ekibinin) ve `WORKSPACE` (`apps/`, `gitops/`, `.trivyignore`; uygulama ekibinin).
- Workflow, script'leri `platform-repository` / `platform-ref` girdileriyle **ayrı bir checkout** olarak `.platform/`'a çekiyor. Monorepo'da da her çalışma bu yoldan geçiyor. Böylece taşınabilirlik iddiası her CI çalışmasında sınanıyor, sadece kâğıt üzerinde kalmıyor.
- Lokal kanıt: `ci/` klasörü **olmayan** bir uygulama repo'su kopyasında script'ler ayrı dizinden çalıştırıldı. 8 render doğrulandı, platform Semgrep kuralı ihlali yakaladı.

Ayrı repoda kullanım:

```yaml
jobs:
  pipeline:
    uses: sirket/platform-pipelines/.github/workflows/platform-pipeline.yml@v1
    with: { app: orders-api, type: java }
    secrets: { platform-token: ${{ secrets.PLATFORM_READ_TOKEN }} }   # platform repo'su private ise
```

- **Sürüm tutarlılığı:** Platform repo'sunun her release'inde workflow'daki `platform-ref` varsayılanı tag ile aynı yapılır. `@v1` workflow'u her zaman `v1` script'lerini çeker; workflow ve script'ler birlikte sürümlenir.
- **Kurallar gevşetilemez:** Semgrep kuralları ve şemalar platform repo'sundan geliyor. Bir uygulama ekibi kendi repo'sunda bunları değiştiremez.
- **Private platform repo'su:** `GITHUB_TOKEN` sadece çağıranın repo'sunu okuyabilir. Bu yüzden platform repo'sunu okumak için bir GitHub App token'ı gerekir (veya platform repo'su organizasyon içinde `internal` yapılır).

### Pipeline mantığı CI aracına ne kadar bağımlı? Jenkins'e geçsek?

Mantığın tamamı [`ci/*.sh`](ci/) içinde. Araçlar (hadolint, Semgrep, Trivy, kubeconform, helm, yq) sürümleri [`ci/versions.env`](ci/versions.env)'de sabitlenmiş **container'lar** olarak çalışıyor. Ajanda sadece `docker`, `bash` ve `git` gerekiyor. Aynı script'ler laptop'ta da koşuyor; bu README'deki doğrulamalar öyle yapıldı.

| Olduğu gibi taşınır | Yeniden yazılır (GitHub Actions'a özel) |
|---|---|
| `ci/*.sh`: test, lint, SAST, build, scan, publish, render+validate, dev bump | Tetikleyiciler (`on: push/pull_request`, `paths`) |
| Araç sürümleri, Trivy/Semgrep politikaları, `.trivyignore` | `uses:` ile reusable workflow çağrısı → Jenkins'te `@Library` + `vars/platformPipeline.groovy` |
| Registry cache (`type=registry`, GHA cache'ine bağlı değil) | `GITHUB_TOKEN`, `permissions:` → Jenkins credentials |
| Ortak chart, kubeconform şemaları | `concurrency:` → Jenkins `lock()` / `disableConcurrentBuilds` |
| | `setup-java` / `setup-node` → ajan image'ı |

Kabaca: Mantığın ~%80'i aynen taşınır. Yeniden yazılan ~%20, her ikisi de ince olan orkestrasyon katmanı. Bilinçli bir tercih: CI aracının sadece "ne zaman, hangi sırayla, hangi yetkiyle" sorusuna cevap vermesi.

## Performans (Görev 3) kısaca

Ayrıntılar ve bütün deneyler: [docs/PERFORMANCE.md](docs/PERFORMANCE.md).

- **Başlangıç kapasitesi:** ~15 RPS (iki uygulama da 1 × 250m). Darboğaz **CPU throttling**: `kubectl top` limitin altında gösterirken pod'lar 100 ms'lik dilimlerde limite takılıyordu (cgroup `cpu.stat` ile ölçüldü).
- **Aynı bütçede:** 1 × 500m ~35 RPS, 2 × 250m ~25 RPS. Tek büyük pod daha verimli, ama prod'da tek pod riskli.
- **Son ayar:** HPA (2-3 pod, hedef CPU %50). Spike'ta HPA ~40-70 sn'de yetişti, SLO bozulmadı.
- **Kesintisiz deploy:** Yük altında rollout'ta önce 4 istek hata verdi, `preStop` + Java için `minReadySeconds: 60` ile **0**.
- **Bütçe dersi:** Quota'yı %100 doldurunca rolling update kilitlendi. Rollout ve HPA için pay bırakmak gerekiyor.

## Karar kaydı

| Karar | Gerekçe |
|---|---|
| Tek ortak chart (`platform-app`), uygulama başına chart yok | 300 uygulamada güvenlik politikası ve kaynak standartları tek yerde. Uygulama başına chart'ta 300 kopya drift eder. Kaçış kapısı: `spec.resources`/`spec.replicas` override'ları. |
| `platform.yaml` doğrudan Helm values | Ayrı bir "üretici" (platformctl) olmadan otomatik keşif çalışıyor. Chart, şemayı doğruluyor (`required`, `fail`). |
| Ortam durumu ayrı dosyada (`envs/<env>.yaml`) | Geliştiricinin niyeti (`platform.yaml`) ile sürüm durumu (tag) karışmıyor. Pipeline sadece `envs/dev.yaml`'a yazıyor. Promotion = tag'i `prod.yaml`'a kopyalayan PR. |
| Runtime base: temurin-alpine + `apk upgrade` | Ölçüm: [docs/IMAGES.md](docs/IMAGES.md). distroless'ta 2 CRITICAL / 17 HIGH, bu seçenekte 0 / 0. |
| Next.js ortam adı runtime'da, server'da okunuyor | Build once, deploy many. Alternatifler ve trade-off'lar IMAGES.md'de. |
| Yük testi cluster içinde, istek hızı tabanlı (açık model) | Laptop ağını değil uygulamayı ölçmek için. Açık modelde sistem yavaşlayınca yük azalmıyor, gerçek kullanıcılar gibi. |
| "Başarılı istek" = 200 + sayfada sipariş var | web-portal, orders-api zaman aşımına uğrayınca da 200 dönüyor. Sadece 200'e bakmak hatayı gizlerdi. |
| Prod: HPA 2-3 pod, `maxReplicas` 3 | 2 CPU bütçede rollout'un fazladan pod'u için pay kalıyor. 4'te deploy kilitleniyor. |
| preStop, grace, minReadySeconds chart'ta (tipe göre) | Kesintisiz deploy her uygulamanın sorunu. Geliştiriciye bırakılırsa 300 uygulamada unutulur. |

## Bilerek basitleştirdiklerim

- Merkezi pipeline aynı repo'da (`./.github/workflows/...`) duruyor. Ayrı, sürümlenen (`@v1`) bir platform repo'suna taşınmaya hazır (yukarıya bakın), ama ikinci bir repo açılmadı. Kademeli sürüm geçişi için bkz. PLATFORM_DESIGN.md S1.
- Ortak chart, GitOps repo'sunda (`gitops/charts/`) duruyor. Gerçekte platform ekibi onu sürümleyip bir OCI registry'den yayınlar, uygulamalar sürümüyle referans verir.
- Action'lar major tag ile sabitlendi. Gerçekte commit SHA'sı ile sabitlenir ve Renovate günceller.
- OpenShift Route için resmi şema yerine minimal bir şema ([`ci/schemas/`](ci/schemas/)) kullanıldı. Route bir CRD olmadığı için CRD kataloğunda yok.
- Uygulama ve GitOps aynı repo'da (monorepo). Gerçekte GitOps repo'su ayrı olur ve pipeline ona bir deploy key ile yazar.
- k6 script'leri cluster'a elle (`kubectl create configmap`) yükleniyor, GitOps ile değil. Yük testi bir ölçüm aracı, prod'un parçası değil.
- Prod'un HPA ayarı `envs/prod.yaml`'da duruyor (her deney bir commit olsun diye). Hedef tasarımda `platform.yaml`'a taşınır ([PLATFORM_YAML.md](docs/PLATFORM_YAML.md)).
- Tek bir token hem repo hem GHCR için kullanılıyor (local demo kolaylığı). Gerçekte salt-okunur deploy key + registry için robot hesap.

## Varsayımlar

- Kapasite ölçümü `web-portal` ana sayfası üzerinden yapıldı. Her sayfa isteği orders-api'ye de gittiği için ikisi birlikte ölçülmüş oluyor.
- Görev 3d'de "yeni versiyon" olarak bir ortam değişkeni (`ROLLOUT_ID`) değiştirildi; case'in önerdiği gibi. Image aynı kaldı, rollout gerçek.
- Bütçe (2 CPU) sadece prod namespace'ine uygulandı; dev'de quota yok.

## Yapsaydım nasıl yapardım

Case'teki bonus görevleri yapmadım. Yapsaydım şöyle yapardım:

- **Prometheus + Grafana (ölçüm ekranı):** Görev 3'te CPU throttling'i her testte elle, komutla okudum. Bir Grafana ekranında RPS, p95, throttling ve pod sayısını yan yana, sürekli görürdüm. k6 sonuçlarını da aynı yere yazardım (`--out experimental-prometheus-rw`).
- **Pipeline'da otomatik performans testi:** Her dev deploy'undan sonra dev'de 1-2 dakikalık kısa bir yük testi koşardım. SLO bozulursa o sürüm prod'a çıkamazdı. Pipeline cluster'a erişmediği için testi cluster'ın içinde, ArgoCD'nin deploy bitince çalıştırdığı bir Job olarak koşardım (PostSync hook). Ayrıntı: PERFORMANCE.md 3e.
- **`platformctl` (küçük bir komut satırı aracı):**
  - `platformctl new` yeni bir uygulama için `platform.yaml` ve `envs/dev.yaml` dosyalarını hazır üretirdi.
  - `platformctl check` dosyayı ve bütçeyi deploy'dan önce kontrol ederdi. Örnek: "Bu ayarla rollout için yer kalmıyor, deploy kilitlenir."
- **Kyverno (cluster'da kural kontrolü):** Bugün güvenlik kuralları chart'ta ve PSA'da. Kyverno ile chart'ı kullanmayan biri de kurala takılırdı. Örnekler: "Limitsiz pod olmaz", "`latest` tag yasak".
- **Argo Rollouts (canary):** Yeni sürüm önce trafiğin %10'unu alır. Hata oranı ve p95 iyiyse %50'ye, sonra %100'e çıkar; kötüyse kendiliğinden geri döner. Görev 3d'deki `minReadySeconds` bunun basit hâli: yeni pod'a zaman tanıyor ama ölçüp geri almıyor.
- **Jenkins Shared Library:** Pipeline'ın mantığı zaten `ci/*.sh` script'lerinde. Jenkins'te sadece bu script'leri sırayla çağıran kısa bir dosya yazardım (`vars/platformPipeline.groovy`).
- **AI SRE agent prototipi:** Tasarımı PLATFORM_DESIGN.md'de. İlk sürüm sadece okurdu: event'lere, ArgoCD durumuna ve son commit'lere bakıp "sorun şu, düzeltme şu" diye bir teşhis ve düzeltme PR'ı taslağı hazırlardı. PR'ı insan açardı.

## Harcanan süre

Toplam yaklaşık **20 saat**.
