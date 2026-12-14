# Görev 5a: Uygulama tanımı (`platform.yaml`)

Geliştirici uygulamasını tek bir dosyayla anlatıyor: `gitops/apps/<app>/platform.yaml`. Bu dosya ve bir `envs/dev.yaml` eklemek, uygulamayı dev'e deploy etmeye yetiyor. ArgoCD ApplicationSet klasörü kendisi buluyor, elle iş yok ([GITOPS.md](GITOPS.md)).

## Bugünkü dosya

```yaml
apiVersion: platform.example.com/v1
kind: Application
metadata:
  name: orders-api
  team: payments
spec:
  type: java                     # java | nextjs  -> probe yolları, kapanış ve rollout ayarları buradan gelir
  size: small                    # small | medium | large -> CPU/bellek tablodan gelir
  image:
    repository: ghcr.io/berkaykiymaz1/orders-api
  writablePaths: [/app/cache]    # salt-okunur dosya sisteminde yazılabilir olması gereken yerler
  secretEnv:                     # secret'ın kendisi değil, sadece adı (değer Sealed Secret'ta)
    - { env: ORDERS_DB_PASSWORD, secret: orders-db, key: password }
  allowFrom:                     # varsayılan her şey kapalı; kim bana erişebilir?
    apps: [web-portal]
  environments:
    dev:  { replicas: 1 }
    prod: { replicas: 1 }        # prod'da sayıyı HPA yönetiyor (aşağıya bakın)
```

Dosyanın yanında `envs/<ortam>.yaml` duruyor. İçinde sadece **sürüm durumu** var: image tag'i ve o ortama özel ayarlar. Pipeline ve promotion PR'ları sadece bu dosyaya yazıyor. Böylece "geliştirici ne istiyor" ile "şu an hangi sürüm çalışıyor" birbirine karışmıyor.

## Görev 3 bu dosyayı nasıl değiştirdi?

Görev 3'ten önce `size: small` benim için sadece "250m CPU, 512Mi bellek" demekti. Ölçtükten sonra birkaç şeyi farklı görüyorum.

### 1. `size: small` artık ne demek?

**Bir kaynak miktarı değil, ölçülmüş bir kapasite demek.** Ölçtüklerim ([PERFORMANCE.md](PERFORMANCE.md)):

| Ayar (iki uygulama da) | SLO'yu sağlayan yük |
|---|---|
| 1 × 250m (`small`) | ~15 RPS |
| 1 × 500m | ~35 RPS |
| 2 × 250m (aynı toplam CPU) | ~25 RPS |

Bunlardan çıkardıklarım:
- **Darboğaz CPU limiti, bellek değil.** Bellek hiçbir testte sınıra yaklaşmadı. Bu yüzden "size" büyürken CPU'yu ve belleği aynı oranda büyütmek gereksiz olabilir. Deneylerde sadece CPU'yu değiştirdim.
- **`kubectl top` yanıltıyor.** Ortalama CPU limitin altında görünürken pod throttle oluyordu. Bir size'ın yeterli olup olmadığına `top` ile değil, throttling oranı ve p95 ile bakılmalı.
- **Java için 250m çok küçük.** orders-api 250m'de ~21 saniyede açılıyor, limitsiz 2 saniyede. Yeni açılan pod ilk dakikada da yavaş (JIT ısınması). Bu yüzden Java için `small` aslında "500m" olmalı. Bunu değiştirmedim, çünkü case başlangıç ayarı olarak 250m istiyor ve bütün ölçümlerim ona göre.
- **Aynı CPU'yu iki küçük pod'a bölmek ~%30 kapasite kaybettirdi.** Ama tek pod prod için riskli (pod ölürse ya da deploy olurken kimse kalmaz). Bu yüzden prod'da en az 2 pod, ama pod başına çok küçük değil.

**Tasarımda size'ı şöyle tanımlardım:** Platform her size için "bu tipte bir uygulama bu ayarla yaklaşık şu kadar RPS kaldırır" diye ölçülmüş bir tablo yayınlar. Geliştirici CPU sayısı değil, beklediği trafiğe göre size seçer. Tablo platformun yük testleriyle düzenli güncellenir.

### 2. Yeni ayarlar geliştiriciye değil platforma eklendi

Görev 3d'de deploy sırasında hata veren istekleri sıfıra indirmek için üç ayar gerekti. Hiçbirini `platform.yaml`'a koymadım, hepsi chart'ın varsayılanı:

| Ayar | Değer | Neden platformda? |
|---|---|---|
| `preStop` bekleme | 10 sn (bütün uygulamalar) | Pod kapanırken trafiğin ondan çekilmesini bekliyor. Her uygulama için aynı sorun, aynı çözüm |
| `terminationGracePeriodSeconds` | preStop + 30 | preStop'tan sonra uygulamanın elindeki işleri bitirmesine süre |
| `minReadySeconds` | Java 60 sn, Next.js 10 sn | Yeni pod hazır olunca hemen sıradaki eski pod kapanmasın, önce ısınsın. Süre **uygulama tipine** bağlı, uygulamaya değil |

Bunları geliştiriciye bırakırsam 300 uygulamanın çoğu bilmeden yanlış ayarlar ve "deploy sırasında hata" sorunu geri gelir. Platform bir kere doğru ayarlıyor, herkes kazanıyor.

### 3. HPA eklendi, ama sınırları bütçeye bağlı

Prod'da şu an ([`envs/prod.yaml`](../gitops/apps/orders-api/envs/prod.yaml)):

```yaml
autoscaling: { minReplicas: 2, maxReplicas: 3, targetCPU: 50 }
```

- **`maxReplicas: 3` neden 4 değil?** Bütçe 2 CPU. İki uygulama × 3 pod × 250m = 1,5 CPU. Kalan 0,5 CPU rolling update'in açtığı fazladan pod'lar için. Bütçeyi %100 doldurduğumda deploy kilitlendi (Görev 3, deney 3b). Bu ders platform kuralına dönüşmeli: *pipeline, `maxReplicas × limit` toplamı + rollout payı quota'yı aşıyorsa PR'ı kırmalı.*
- **`targetCPU: 50` neden 70 değil?** SLO ortalama CPU ~%56'dayken bozuldu. 70'te HPA çok geç devreye girerdi. Bu sayı uygulama tipine göre platformun ölçtüğü bir varsayılan olmalı, geliştiricinin tahmini değil.
- Bugün HPA ayarı `envs/prod.yaml`'da, çünkü Görev 3'te her deney bir commit oldu ve prod'a özel ayarları oraya koydum. Hedef tasarımda `platform.yaml`'daki `environments.prod` altına taşınır, geliştirici sadece `min`/`max` verir.

### 4. Yük testi tanımı eklenmeli

Görev 3'te "HTTP 200 = başarılı" saymanın yanlış olduğunu gördüm. orders-api zaman aşımına uğradığında web-portal yine 200 dönüyor ama sayfada sipariş yok. Bu yüzden k6 sayfanın içine bakıyor. Bunu her uygulama için platform bilemez, geliştirici söylemeli. Önerdiğim ek ([PERFORMANCE.md 3e](PERFORMANCE.md)):

```yaml
spec:
  performance:
    path: /
    successContains: ORD-        # "başarılı istek" ne demek
    slo: { p95Ms: 500, successRate: 0.99 }
    expectedRps: 20              # size seçiminin ve HPA sınırlarının dayanağı
```

Bunu chart'a eklemedim; platformun yük testi hizmeti okuyacak bir alan olarak tasarladım.

## Hangi karar kimde?

| Geliştirici karar verir | Platform karar verir |
|---|---|
| Uygulama tipi (`type`) | Tipin ayarları: probe yolları, preStop, minReadySeconds, JVM/Node varsayılanları |
| Size (ölçülmüş menüden) | Size tablosunun içeriği (kaç CPU, kaç RPS) |
| Prod'da min/max pod sayısı | HPA hedef CPU yüzdesi, rollout stratejisi, bütçe kontrolü |
| Ortam değişkenleri, hangi secret'ı kullandığı | Secret'ın nasıl saklandığı (Sealed Secrets), registry erişimi |
| Kim bana erişebilir (`allowFrom`), dışarı açık mı (`expose`) | Varsayılan her şey kapalı (NetworkPolicy), Ingress/Route farkı |
| Yazılabilir dizinler (`writablePaths`) | Güvenlik ayarları (non-root, salt-okunur, capabilities): **geliştirici değiştiremez** |
| SLO ve "başarılı istek" tanımı | Varsayılan SLO, yük testinin ne zaman ve nerede koştuğu |

**Genel kural:** Geliştirici *uygulamasını* anlatır (ne iş yapar, ne kadar trafik bekler, kime bağlanır). *Nasıl çalıştırılacağı* (güvenlik, kapanış, rollout, kaynak sayıları) platformda kalır. Çünkü bu ayarların doğrusu ölçerek bulunuyor ve 300 uygulamada bir kere doğru yapmak, 300 kere tahmin etmekten iyi.

**Kaçış kapısı:** `spec.resources` ile CPU/belleği doğrudan vermek mümkün (Görev 3 deneylerinde bunu kullandım). Ama bu bir istisna olmalı: platform ekibinin onayıyla ve bir ölçüm sonucuna dayanarak.
