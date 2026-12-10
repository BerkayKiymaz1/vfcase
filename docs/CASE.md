# DevOps Platform Engineering — Teknik Case

> **Teslim süresi:** Case'i aldığınız günden itibaren **10 takvim günü**
> **Tahmini efor:** **~10–12 saat.** Her şeyi bitirmeniz beklenmiyor; "Önceliklendirme" bölümünü okuyun.
> **Sonraki adım:** **60 dakikalık teknik görüşme.** Görüşmede çözümünüzü anlatacak, **local cluster'ınızda canlı ölçüm ve arıza giderme** yapacağız. Görüşme sırasında local ortamınızın çalışır durumda olması gerekiyor.

---

## 0. AI hakkında

**AI araçlarını kullanmanızı bekliyoruz.** Bir platform mühendisi bugün Dockerfile'ı, Helm chart'ı ve k6 script'ini AI ile yazar; biz de öyle yapıyoruz.

Bu yüzden bu case yazdığınız YAML'ın güzelliğini ölçmüyor. AI'ın sizin yerinize **yapamayacağı** şeyleri ölçüyor:

- **Kendi ortamınızda ölçmek:** Sonuçlar sizin cluster'ınızda, sizin deneylerinizle ortaya çıkıyor.
- **Hipotez kurmak ve deney yapmak:** Bir değişikliğin etkisini önce tahmin edip sonra ölçmek.
- **Karar vermek:** Birbiriyle çelişen hedefler arasında trade-off yapmak ve bunu savunmak.
- **AI'ı denetlemek:** AI'ın yanlış veya eksik olduğu yeri fark etmek.

Görüşmede çözümünüzün her parçasını açıklamanızı ve canlı olarak **"önce tahmin et, sonra ölç"** yapmanızı isteyeceğiz.

---

## 1. Bağlam

Büyük bir telekom şirketinin platform ekibindesiniz. Şirkette **300'ü aşkın uygulama** var; çoğu **Java (Spring Boot)** backend ve **Next.js** frontend. Bugün CI/CD **Jenkins + Shared Library** ile yürüyor; artifact'lar **Nexus**'ta, kalite kontrolü **SonarQube**'da, güvenlik taraması **Fortify**'da yapılıyor; uygulamalar **OpenShift**'te çalışıyor.

Yaşanan sorunlar:

1. **Imperative deploy.** Deploy'lar Jenkins'ten `oc apply` ile yapılıyor. Prod'da kimin neyi değiştirdiği net değil ve ortamlar arasında **drift** oluşuyor.
2. **Her ortam için yeniden build.** Dev'de test edilen image ile prod'a çıkan image aynı değil.
3. **Kapasite tahminle belirleniyor.** CPU ve memory değerleri "bir önceki projeden kopyalandı" seviyesinde. Kampanya dönemlerinde servisler yavaşlıyor ve kimse nedenini ölçemiyor. **Deploy'lar sırasında kullanıcılar hata görüyor.**
4. **Yavaş onboarding.** Yeni bir uygulamanın ilk deploy'u 1–2 hafta sürüyor.

Platform ekibinin hedefi bir **"golden path"**: Geliştirici repo'sunu seçiyor ve "Deploy"a basıyor. Arkada standart image build'i, güvenlik kontrolleri, **performansı ölçülmüş** standart deploy şablonları ve **GitOps** devreye giriyor.

---

## 2. Araçlar

Lisanslı ürünleri kurmanızı istemiyoruz. Kavramlar aynı; araçlar ücretsiz ve sonucu bizim de görebileceğimiz türden:

| Şirkette | Bu case'te |
|---|---|
| OpenShift | **kind** (local Kubernetes) + aşağıdaki güvenlik politikası |
| Jenkins + Shared Library | **GitHub Actions + reusable workflow** |
| Nexus | **GitHub Container Registry (GHCR)** |
| Fortify | **Semgrep** veya CodeQL |
| — | **k6** (veya JMeter) ile yük testi, **Trivy**, **hadolint**, **kubeconform** |

**Gerekenler:** Docker, [kind](https://kind.sigs.k8s.io/) (v0.27+), kubectl, Helm, [k6](https://grafana.com/docs/k6/latest/) ve bir GitHub hesabı. Docker'a en az **4 CPU / 8 GB** ayırmanızı öneriyoruz.

### Şirket güvenlik politikası

Bütün workload'lar bu kurallara uymak zorunda (OpenShift `restricted-v2` SCC'sini taklit eder). Sorunları bu kuralları gevşeterek çözmeyin:

- `runAsNonRoot: true`. kind'da OpenShift'i taklit etmek için pod'lar `runAsUser: 1000750000` ve `runAsGroup: 0` ile çalışmalı (OpenShift'te bu UID'yi platform atar).
- `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`, `seccompProfile: RuntimeDefault`.
- Her uygulama namespace'inde **varsayılan olarak bütün ingress trafiği engellenir** (default-deny NetworkPolicy). İzinler açıkça tanımlanır.
- Repo'da düz metin secret olmaz.

---

## 3. Başlangıç paketi

| Klasör | İçerik |
|---|---|
| `apps/orders-api/` | Java 21 + Spring Boot 4. `GET /api/orders`, `GET /api/orders/summary` (**CPU yoğun** risk skoru hesabı), Actuator health ve `/actuator/prometheus`. Açılışta `CACHE_DIR` dizinine yazar; **yazamazsa açılmaz.** `orders-db` adlı bir secret'tan `ORDERS_DB_PASSWORD` bekler. |
| `apps/web-portal/` | Next.js 16. Ana sayfa her istekte `ORDERS_API_URL` üzerinden sipariş listesini ve özeti çeker. Üstte bir **ortam bandı** gösterir. |

**Uygulama kodunu değiştirmeyin.** Özellikle `FraudScoringService` iş kuralıdır; CPU maliyeti bilinçli olarak orada. Tek istisna Görev 1'deki Next.js problemi. Kod seviyesinde bir iyileştirme önermek isterseniz yazın ama uygulamayın; biz **platform katmanında** ne yapabildiğinizi görmek istiyoruz.

---

## 4. Görevler

### Görev 1 — Container image'lar

Her iki uygulama için `Dockerfile` ve `.dockerignore` yazın. Image'lar:

- **Port 8080**'de dinlemeli.
- Root olmayan bir kullanıcıyla ve **rastgele bir UID ile** çalışabilmeli (`docker run --user 1000750000:0 …`).
- **Salt-okunur kök dosya sistemiyle** çalışabilmeli (`--read-only`). Hangi dizinlerin yazılabilir olması gerektiğini siz bulun.
- Runtime image'ında build araçları ve kaynak kod olmamalı. Bağımlılıklar katman cache'inden gelmeli.

**Next.js problemi:** Ortam bandı değerini `NEXT_PUBLIC_ENV_NAME` değişkeninden okuyor. Next.js `NEXT_PUBLIC_*` değişkenlerini **build sırasında** koda gömer. Biz **"build once, deploy many"** istiyoruz: Dev'de test edilen image'ın **aynısı** prod'da çalışmalı ve bandında `PROD` yazmalı. Bunu çözün ve trade-off'ları açıklayın.

**Kanıt — `docs/IMAGES.md`:** Her iki image için boyut, `trivy image` CRITICAL/HIGH sayısı, `hadolint` sonucu, **sadece kaynak kod değiştiğinde** yeniden build süresi ve rastgele UID + salt-okunur çalıştırma komutu. Base image seçiminizi gerekçelendirin.

---

### Görev 2 — GitOps ile deploy

kind cluster'ınıza **ArgoCD** kurun ve iki uygulamayı GitOps ile deploy edin.

- **İki ortam:** `dev` ve `prod` (ayrı namespace'ler).
- **Şablonlama:** Helm veya Kustomize. 300 uygulama düşünüldüğünde **ortak bir chart/base** mı, her uygulamaya ayrı bir chart mı? Kararınızı gerekçelendirin.
- **Otomatik keşif:** Yeni bir uygulama eklendiğinde ArgoCD tarafında elle hiçbir şey yapılmamalı.
- **Image:** Görev 4'teki pipeline'ın GHCR'a push ettiği image'lar.
- **Promotion ve rollback:** Dev'de doğrulanan **aynı image** prod'a nasıl çıkıyor, prod onayı nerede, geri dönüş nasıl yapılıyor?
- **Secret:** `orders-db` Git'e düz metin girmeden (Sealed Secrets, External Secrets vb.).
- **OpenShift farkı:** Chart Kubernetes'te Ingress, OpenShift'te **Route** üretebilmeli (bir parametreyle). Route'un render edilmiş çıktısını göstermeniz yeterli.
- **Sync politikası ve drift:** Dev ve prod için `automated`, `prune` ve `selfHeal` ayarlarını seçin. Prod'da elle bir değişiklik yapıp ArgoCD'nin tepkisini gösterin ve yorumlayın.
- **Güvenlik politikası** (§2) chart'ın varsayılanı olmalı.

**Kanıt — `docs/demo/`:** ArgoCD'de iki uygulamanın iki ortamda `Synced / Healthy` olduğunu gösteren ekran görüntüleri. Git geçmişinde bir promotion ve bir rollback.

---

### Görev 3 — Performans: yük testi, kapasite ve kesintisiz deploy *(case'in merkezi)*

Bu görevde **k6** (önerilir) veya **JMeter** kullanın. Daha önce yük testi yapmadıysanız sorun değil, öğrenmenizi bekliyoruz. Bu görevin doğru cevabı **yok**; sonuçlar sizin ortamınızda ortaya çıkacak.

#### Kurallar

- **Yük üreticiyi cluster'ın içinde çalıştırın** (ör. ayrı bir `loadtest` namespace'inde bir Job ya da Pod). Neden önemli olduğunu bir cümleyle yazın.
- **Hedef:** `web-portal` ana sayfası (`/`), **prod** ortamı.
- **SLO:** p95 gecikme **< 500 ms** ve **başarılı istek oranı ≥ %99**. **Başarılı istek, kullanıcının sipariş listesini gördüğü istektir.**
- **Kaynak bütçesi:** Prod namespace'ine GitOps ile şu ResourceQuota'yı koyun ve **bütçe içinde kalın**:

  ```yaml
  spec:
    hard:
      limits.cpu: "2"
      limits.memory: 4Gi
  ```
- **Başlangıç ayarları** (ilk ölçümünüz bununla olmalı): Her iki uygulama da **1 replica**, CPU request/limit **250m**, memory request **256Mi** / limit **512Mi**.
- **Her deney bir Git commit'idir.** Ayarları `kubectl edit` ile değil, GitOps üzerinden değiştirin.

#### 3a. Test tasarımı

`perf/` altında k6 script'lerinizi yazın. En az şu senaryolar olsun:
- **smoke:** Sistemin ayakta ve doğru olduğunu doğrulayan kısa bir test.
- **load:** Belirli bir yükte SLO'nun sağlanıp sağlanmadığını ölçen sabit yük.
- **stress:** Kırılma noktasını bulan artan yük.
- **spike:** Ani yük artışı.

SLO'yu script içinde **threshold** olarak tanımlayın; SLO sağlanmazsa test kırmızı bitmeli. Yük modelinizi (VU tabanlı mı, istek hızı tabanlı mı) neden seçtiğinizi açıklayın.

#### 3b. Kapasite

1. **Başlangıç kapasitesi:** Başlangıç ayarlarıyla SLO'yu sağlayan **maksimum sürdürülebilir RPS** ne?
2. **Darboğaz:** Neden daha fazla değil? İddianızı **veriyle** gösterin (`kubectl top`, Prometheus metrikleri, CPU throttling, JVM metrikleri…).
3. **İyileştirme:** Bütçeyi aşmadan kapasiteyi artırın. Değiştirebilecekleriniz: replica sayısı, request/limit değerleri, JVM ve Node.js ayarları, probe'lar, HPA, bütçenin uygulamalar arasında dağılımı. Her deneyi `docs/PERFORMANCE.md`'de tabloya yazın:

   | # | Hipotez | Değişiklik (commit linki) | Beklenen | Ölçülen (RPS / p95 / başarı) | Yorum |
   |---|---|---|---|---|---|

   **Beklentisi tutmayan deneyler de değerlidir.** Onları silmeyin.
4. **Sonuç:** Son ayarlarınızla kapasite kaç RPS? Darboğaz şimdi nerede?

#### 3c. Spike ve otomatik ölçekleme

[metrics-server](https://github.com/kubernetes-sigs/metrics-server) kurun (kind için `--kubelet-insecure-tls` gerekir). En az bir uygulamaya **HPA** ekleyin ve spike testini çalıştırın. Ölçekleme sırasında ne oldu? HPA yükü ne kadar sürede yakaladı, kullanıcılar bu sürede ne yaşadı? Daha iyi olması için ne yapılabilir?

#### 3d. Yük altında kesintisiz deploy

Kapasitenizin yaklaşık **%60'ı** kadar sabit yük uygularken prod'a **GitOps üzerinden** yeni bir versiyon çıkın (ör. bir ortam değişkenini değiştirerek iki uygulamada da rollout tetikleyin).

- Rollout sırasında **kaç istek başarısız oldu?** Sayıyı verin.
- Hedef: **sıfır** başarısız istek. Hedefe ulaşana kadar iyileştirin. **Önce ve sonra** ölçümlerini yazın.
- Neden başarısız oluyordu? Kök nedeni açıklayın.

#### 3e. Yorum

`docs/PERFORMANCE.md`'nin sonunda kısaca cevaplayın:
- Laptop'unuzdaki bu ölçümler prod hakkında **neyi söyler, neyi söylemez?**
- 300 uygulama için yük testini bir **platform hizmetine** nasıl dönüştürürdünüz? (Ne zaman koşar, kim eşik belirler, sonuçlar nerede saklanır, bir regresyon nasıl yakalanır?)

---

### Görev 4 — Platform pipeline'ı (CI)

GitHub Actions ile iki uygulamanın da kullandığı **tek bir merkezi pipeline** yazın ([reusable workflow](https://docs.github.com/en/actions/sharing-automations/reusing-workflows)). Bu, Jenkins Shared Library'nin karşılığıdır; uygulama tarafındaki workflow birkaç satırdan ibaret olmalı.

En az şu adımlar olmalı: build ve unit test, **hadolint**, **Semgrep/CodeQL**, GHCR'a push (tekrarlanabilir bir tag ile, `latest` olmadan), **Trivy** (hangi durumda kıracağına siz karar verin), GitOps manifest doğrulaması (render + kubeconform) ve **dev ortamını güncelleyen Git değişikliği**. Pipeline cluster'a doğrudan erişmemeli.

**Kanıt:** Başarılı bir çalışmanın linki ve bir gate'in **gerçekten kırdığını** gösteren **kırmızı** bir çalışmanın linki.

**README'de kısaca cevaplayın:** Pipeline mantığınız CI aracına ne kadar bağımlı? Yarın Jenkins'e geçsek ne kadarını olduğu gibi taşıyabilirsiniz?

---

### Görev 5 — Platform

#### 5a. Uygulama tanımı — `platform.yaml`

Geliştiricinin uygulamasını tarif ettiği tek bir dosya tasarlayın. Bu dosyanın GitOps repo'suna eklenmesi uygulamayı **dev'e deploy etmeye yetmeli** (Görev 2'deki otomatik keşifle). Örnek bir başlangıç noktası:

```yaml
apiVersion: platform.example.com/v1
kind: Application
metadata:
  name: orders-api
  team: payments
spec:
  type: java          # java | nextjs
  size: small         # small | medium | large
  environments:
    dev:  { replicas: 1 }
    prod: { replicas: 2 }
```

**Görev 3'te öğrendikleriniz bu dosyayı nasıl değiştirdi?** Örneğin `size: small` sizin için artık ne anlama geliyor ve neden? Geliştiriciye hangi kararlar bırakılmalı, hangileri platformda kalmalı?

#### 5b. Tasarım dokümanı — `docs/PLATFORM_DESIGN.md` *(en fazla ~3,5 sayfa)*

**300 uygulama ve ~40 ekip** için:

1. Mimari diyagram ve **"Deploy" butonuna basıldığında** adım adım neler olduğu.
2. **Doğruluğun kaynağı:** Platformun kendi veritabanı (deploy geçmişi, onaylar) ile GitOps'un "Git doğruluğun kaynağıdır" ilkesi nasıl birlikte yaşar? İkisi çeliştiğinde ne olur?
3. **Push mu, pull mu?** Güvenlik ve denetlenebilirlik farkları.
4. **Guardrail'ler:** Güvenlik politikası ve kaynak bütçeleri hangi katmanda zorlanmalı (chart, pipeline, admission controller)?
5. **Geçiş planı:** Bugün `oc apply` ile deploy edilen 300 uygulamayı big bang olmadan nasıl taşırsınız? Başarıyı hangi metriklerle ölçersiniz?
6. **AI SRE agent'ı** *(~yarım sayfa)*: Platforma, cluster'ları izleyen, sorunları teşhis eden ve çözen bir AI agent'ı eklemek istiyoruz. Tasarlayın:
   - **Ne görür, neyi değiştirebilir?** Hangi sinyalleri okur (event'ler, loglar, metrikler, ArgoCD durumu, Git geçmişi…)? Yetkileri nasıl sınırlanır?
   - **Düzeltmeyi nasıl uygular?** Görev 2'deki GitOps kurgunuzla nasıl birlikte yaşar?
   - **Yanıldığında ne olur?** Yanlış teşhisin hasarı nasıl sınırlanır, agent ne zaman insana devreder?
   - **Güven:** Agent'ın okuduğu log, event ve annotation'ları uygulamalar ve kullanıcılar yazıyor. Bu nasıl bir risk yaratır?
   - **Başarı:** Agent'ın işe yarayıp yaramadığını nasıl ölçersiniz?

   Implementasyon **zorunlu değil**. Çalışan bir prototip yazmak isterseniz (herhangi bir LLM, local model dahil) `agent/` klasörüne koyun ve README'de nasıl çalıştırıldığını anlatın. Görüşmedeki canlı arıza giderme bölümünde kullanabilirsiniz.

Sonuna şu iki senaryoya **~120 kelime** ile cevap verin:
- **S1.** Merkezi pipeline'a yapılan bir değişiklik 40 uygulamanın build'ini kırdı. Hemen ne yaparsınız? Bir daha olmaması için ne değiştirirsiniz?
- **S2.** Bir Spring Boot pod'unun memory limit'i `1Gi`, `-Xmx` değeri `900m`. Pod sürekli `OOMKilled` oluyor. Neden?

#### 5c. AI kullanımı — `docs/AI_KULLANIMI.md` *(kısa)*

- Hangi araçları, hangi görevlerde kullandınız?
- AI'ın **yanlış veya eksik** olduğu **en az iki somut örnek**. Nasıl fark ettiniz, ne yaptınız?
- AI'ın önerdiği ama **ölçüm yaptıktan sonra** vazgeçtiğiniz bir şey oldu mu?

---

## 5. Önceliklendirme

| Öncelik | İçerik |
|---|---|
| **Zorunlu** | Görev 1 · **Görev 2** · **Görev 3 (3a–3d)** · Görev 4 · Görev 5a, 5b, 5c |
| **Bonus** | Prometheus + Grafana ile ölçüm dashboard'u · Pipeline'da dev deploy'undan sonra otomatik **performans smoke testi** (threshold'larla gate) · `platform.yaml`'dan dosya üreten küçük bir `platformctl` CLI · Kyverno/Gatekeeper ile güvenlik politikası ve bütçe zorlama · Merkezi pipeline'ın Jenkins Shared Library karşılığı (`jenkins/`; çalıştırılması gerekmez) · Argo Rollouts ile canary · JMeter **ve** k6 karşılaştırması · 5b/6'daki **AI SRE agent'ının** çalışan prototipi |

Bitiremediğiniz kısımları README'de *"Yapsaydım nasıl yapardım"* başlığı altında anlatın. **Az ama ölçülmüş ve doğru**, çok ama yarım olandan daha değerlidir.

---

## 6. Teslim

Tek bir public veya bize erişim verilmiş GitHub repo'su:

```
.
├── README.md                # Kurulum, kararlar, "yapsaydım nasıl yapardım", harcanan süre
├── .github/workflows/       # Merkezi pipeline + uygulama workflow'ları
├── apps/                    # + Dockerfile'lar
├── gitops/                  # Chart/base, ortamlar, ArgoCD tanımları, quota
├── perf/                    # k6 (veya JMeter) script'leri + çalıştırma talimatı
├── agent/                   # (isteğe bağlı) AI SRE agent prototipi
└── docs/
    ├── IMAGES.md
    ├── PERFORMANCE.md
    ├── PLATFORM_DESIGN.md
    ├── AI_KULLANIMI.md
    └── demo/
```

README'de: sıfırdan kurulum adımları (bir mühendisin demoyu **30 dakikada** tekrarlayabilmesi hedef), kısa bir karar kaydı, bilerek basitleştirdikleriniz ve toplam harcadığınız süre.

Belirsiz bir nokta varsa makul bir varsayım yapın ve README'ye yazın.

---

## 7. Teknik görüşme (60 dk)

| Süre | İçerik |
|---|---|
| 10 dk | Demo: Dev → prod promotion ve bir yük testi çalıştırma |
| 15 dk | **Önce tahmin et, sonra ölç:** Ayarlarınızda bir değişiklik soracağız. Sonucunu tahmin edip gerekçelendireceksiniz, sonra birlikte ölçeceğiz |
| 10 dk | Kararlarınız üzerine sorular |
| 15 dk | **Canlı arıza giderme:** Cluster'ınızda bir şeyleri bozacağız, siz bulacaksınız. AI SRE agent'ı yazdıysanız onu da kullanabilirsiniz |
| 10 dk | Sizin sorularınız |

Başarılar! 🚀
