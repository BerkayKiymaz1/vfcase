# DevOps Platform Engineering — Case Çözümü

Case metni: [docs/CASE.md](docs/CASE.md)

> Durum: Görev 1 ✅ · Görev 2 ✅ ([docs/GITOPS.md](docs/GITOPS.md)) · Görev 4 ✅ · Görev 3, 5 devam ediyor.

## Depo yapısı

```
apps/                    uygulamalar + Dockerfile'lar
ci/                      pipeline mantığı (bash; CI aracından bağımsız)
.github/workflows/       platform-pipeline.yml (reusable) + uygulama başına ~15 satırlık çağırıcı
gitops/charts/platform-app   300 uygulama için tek ortak chart
gitops/apps/<app>/platform.yaml        geliştiricinin niyeti
gitops/apps/<app>/envs/<env>.yaml      sürüm durumu (image tag) — pipeline/promotion yazar
docs/                    IMAGES.md, PERFORMANCE.md, PLATFORM_DESIGN.md, AI_KULLANIMI.md
```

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

## Karar kaydı

| Karar | Gerekçe |
|---|---|
| Tek ortak chart (`platform-app`), uygulama başına chart yok | 300 uygulamada güvenlik politikası ve kaynak standartları tek yerde. Uygulama başına chart'ta 300 kopya drift eder. Kaçış kapısı: `spec.resources`/`spec.replicas` override'ları. |
| `platform.yaml` doğrudan Helm values | Ayrı bir "üretici" (platformctl) olmadan otomatik keşif çalışıyor. Chart, şemayı doğruluyor (`required`, `fail`). |
| Ortam durumu ayrı dosyada (`envs/<env>.yaml`) | Geliştiricinin niyeti (`platform.yaml`) ile sürüm durumu (tag) karışmıyor. Pipeline sadece `envs/dev.yaml`'a yazıyor. Promotion = tag'i `prod.yaml`'a kopyalayan PR. |
| Runtime base: temurin-alpine + `apk upgrade` | Ölçüm: [docs/IMAGES.md](docs/IMAGES.md). distroless'ta 2 CRITICAL / 17 HIGH, bu seçenekte 0 / 0. |
| Next.js ortam adı runtime'da, server'da okunuyor | Build once, deploy many. Alternatifler ve trade-off'lar IMAGES.md'de. |

## Bilerek basitleştirdiklerim

- Merkezi pipeline aynı repo'da (`./.github/workflows/...`) duruyor. Ayrı, sürümlenen (`@v1`) bir platform repo'suna taşınmaya hazır (yukarıya bakın), ama ikinci bir repo açılmadı. Kademeli sürüm geçişi için bkz. PLATFORM_DESIGN.md S1.
- Ortak chart, GitOps repo'sunda (`gitops/charts/`) duruyor. Gerçekte platform ekibi onu sürümleyip bir OCI registry'den yayınlar, uygulamalar sürümüyle referans verir.
- Action'lar major tag ile sabitlendi. Gerçekte commit SHA'sı ile sabitlenir ve Renovate günceller.
- OpenShift Route için resmi şema yerine minimal bir şema ([`ci/schemas/`](ci/schemas/)) kullanıldı. Route bir CRD olmadığı için CRD kataloğunda yok.
- Uygulama ve GitOps aynı repo'da (monorepo). Gerçekte GitOps repo'su ayrı olur ve pipeline ona bir deploy key ile yazar.

## Yapsaydım nasıl yapardım

_(doldurulacak)_

## Harcanan süre

_(doldurulacak)_
