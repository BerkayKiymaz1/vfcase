# DevOps Platform Engineering — Case Çözümü

Case metni: [docs/CASE.md](docs/CASE.md)

> Durum: Görev 1 ✅ · Görev 4 ✅ · Görev 2, 3, 5 devam ediyor.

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
- ✅ Yeşil: [orders-api #48595719479](https://github.com/BerkayKiymaz1/vfcase/actions/runs/48595719479), [web-portal #48595719339](https://github.com/BerkayKiymaz1/vfcase/actions/runs/48595719339). Sonuç: `deploy(dev)` commit'leri `4d3cbcb`, `801453a`.
- ❌ Kırmızı: [PR #1, run #48596851308](https://github.com/BerkayKiymaz1/vfcase/actions/runs/48596851308). Dockerfile'dan `apk upgrade` kaldırıldı → 12 HIGH (fix'li) → Trivy gate kırdı, push ve dev güncellemesi yapılmadı.
- Gate'lerin gerçekten çalıştığı yerelde de denendi: `NEXT_PUBLIC_` kullanan bir dosya Semgrep platform kuralına takılıyor.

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

- Merkezi pipeline aynı repo'da (`./.github/workflows/...`). Gerçekte ayrı, sürümlenen (`@v1`) bir platform repo'su olur. Bkz. PLATFORM_DESIGN.md S1.
- Action'lar major tag ile sabitlendi. Gerçekte commit SHA'sı ile sabitlenir ve Renovate günceller.
- OpenShift Route için resmi şema yerine minimal bir şema ([`ci/schemas/`](ci/schemas/)) kullanıldı. Route bir CRD olmadığı için CRD kataloğunda yok.
- Uygulama ve GitOps aynı repo'da (monorepo). Gerçekte GitOps repo'su ayrı olur ve pipeline ona bir deploy key ile yazar.

## Yapsaydım nasıl yapardım

_(doldurulacak)_

## Harcanan süre

_(doldurulacak)_
