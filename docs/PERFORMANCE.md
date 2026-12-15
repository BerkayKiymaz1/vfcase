# Görev 3: Yük testi, kapasite ve kesintisiz deploy

Bütün sayıları kendi kind cluster'ımda ölçtüm. Testleri çalıştırma talimatı: [perf/README.md](../perf/README.md).

## Ortam

| | |
|---|---|
| Cluster | kind, Kubernetes 1.37, 1 control-plane + 2 worker, tek laptop (Docker Desktop) |
| Laptop | Docker'a ayrılan: 14 CPU, ~16 GB RAM (k6 ve bütün pod'lar aynı makinede) |
| Yük üretici | k6 `grafana/k6:2.4.0`, `loadtest` namespace'inde bir Job |
| Hedef | `http://web-portal.prod.svc.cluster.local:8080/` (prod, doğrudan Service'e) |
| Bütçe | prod ResourceQuota: `limits.cpu: 2`, `limits.memory: 4Gi` |

**Yük üretici neden cluster'ın içinde?** Laptop'tan test etseydim uygulamayı değil, laptop → Docker → Traefik yolunun kapasitesini ölçmüş olurdum.

Bunun bir bedeli var: k6 da aynı laptop'un CPU'sunu kullanıyor. Yüksek yükte "yavaşlayan uygulama mı, yük üretici mi?" diye ayrıca bakmak gerekiyor.

## 3a. Test tasarımı

| Script | Ne yapar | k6 executor |
|---|---|---|
| [`smoke.js`](../perf/smoke.js) | 1 kullanıcı, 30 sn. Sistem ayakta ve doğru mu? | `vus` / `duration` |
| [`load.js`](../perf/load.js) | Sabit hız (`RATE`), 2 dk. Bu hızda SLO tutuyor mu? | `constant-arrival-rate` |
| [`stress.js`](../perf/stress.js) | 5 → 50 RPS, 5 dk. SLO bozulunca kendini durdurur | `ramping-arrival-rate` |
| [`spike.js`](../perf/spike.js) | 10 RPS → bir anda 30 RPS (3 dk) → 10 RPS | `constant-arrival-rate`, aşama aşama |

Job tanımları `perf/k8s/` altında. Script'ler pod'a `k6-scripts` ConfigMap'iyle veriliyor.

### SLO, test içinde eşik olarak

```js
checks:            ['rate>=0.99'],   // başarılı istek oranı ≥ %99
http_req_duration: ['p(95)<500'],    // p95 < 500 ms
dropped_iterations:['count==0'],     // k6 hedef hızı gerçekten gönderebildi mi
```

SLO tutmazsa test kırmızı bitiyor.

**"Başarılı istek" = sayfada siparişin görünmesi.** Sadece HTTP 200'e bakmak yetmiyor: web-portal, orders-api'ye ulaşamayınca da 200 dönüyor ama sayfada sipariş olmuyor. Bu yüzden test cevabın içinde `ORD-1001` arıyor.

`dropped_iterations` eşiği "X RPS ile denedim" sözümü koruyor: k6'nın kullanıcı havuzu yetmez de bazı istekleri gönderemezse test kırmızı biter.

### Yük modeli: neden istek hızı?

İstek hızına dayalı modeli (açık model) seçtim, çünkü gerçek kullanıcılar site yavaşladı diye istek atmayı bırakmıyor.

Kullanıcı sayısına dayalı modelde (kapalı model) her sanal kullanıcı cevabı bekleyip sonra yeni istek atıyor. Sistem yavaşlayınca yük kendiliğinden azalıyor ve sorun gizleniyor. Örnek: 10 kullanıcı, istek 0,1 sn sürerken 100 RPS üretir. İstek 1 sn'ye uzayınca sadece 10 RPS üretir.

Case de "kaç RPS?" diye sorduğu için RPS'i doğrudan ben belirlemeliydim.

### Nasıl ölçtüm?

1. Değişikliği Git'e koydum (prod için PR), ArgoCD uyguladı, yeni pod açıldı.
2. **Isıttım:** 2 dk boyunca 10 RPS (`load.js`).
3. CPU throttling sayaçlarını okudum → stress testi → sayaçları tekrar okudum.
4. Stress'in bulduğu sınırı **sabit hızlı load testiyle** doğruladım.

**Neden ısıtma?** Isıtmadan yaptığım iki ölçüm geçersiz çıktı:
- Cluster yeniden başladıktan sonra orders-api (Java henüz ısınmamış) 8-10 RPS'te bile 3 sn timeout'a düştü.
- Deney 1'de yeni açılmış web-portal pod'uyla test 32. saniyede durdu.

**Neden stress tek başına yetmiyor?** k6 p95'i testin başından itibaren birikimli hesaplıyor. Düşük hızdaki binlerce hızlı istek, sondaki yavaş istekleri bir süre gizliyor. Bu yüzden stress'in durduğu RPS **iyimser** bir sınır; gerçek sınırı load testiyle buldum.

### Darboğazı nasıl buldum?

`kubectl top` 15 sn'lik ortalama gösteriyor ve yanıltıcı. Test kırıldığında iki uygulama da limitin (250m) çok altında, ~140m görünüyordu.

Asıl bilgi container'ın cgroup sayaçlarında:

```powershell
kubectl exec -n prod deploy/orders-api -- cat /sys/fs/cgroup/cpu.stat /sys/fs/cgroup/cpu.max
```

- `cpu.max = 25000 100000`: Her 100 ms'lik dilimde en fazla 25 ms CPU kullanılabilir.
- `nr_throttled / nr_periods`: Hakkını bitirip **zorla bekletildiği** dilimlerin oranı.

Yük yokken `nr_throttled` artmıyor, yük altında artıyor.

## 3b. Kapasite

### Başlangıç kapasitesi

Başlangıç ayarları: iki uygulama da 1 pod, CPU 250m, bellek 256Mi/512Mi.

| Ölçüm | Sonuç |
|---|---|
| 10 RPS load | ✅ p95 100 ms, medyan 15 ms, %100 başarı. CPU ~100m / ~100m |
| 12 RPS load | ✅ p95 98 ms. Throttle: web-portal **%11**, orders-api **%5** |
| Stress | ❌ **~15 RPS**'te p95 530 ms |

**Başlangıç kapasitesi: ~12-15 RPS.**

**Darboğaz: CPU limiti, özellikle web-portal'ınki.** `top` ortalaması limitin altında kalsa da bazı dilimlerde hak bitiyor ve uygulama o dilimin geri kalanında bekletiliyor. Medyan 15 ms iken p95'in ~100 ms olması da bununla uyumlu (bekleme en fazla ~75 ms). Ama bu son kısım benim çıkarımım, doğrudan ölçmedim.

Bellek bütün testlerde sabit kaldı (orders-api ~150-160Mi, web-portal ~45-65Mi). Darboğaz değil.

### Deneyler

| # | Hipotez | Değişiklik | Beklenen | Ölçülen (RPS / p95 / başarı) | Yorum |
|---|---|---|---|---|---|
| 0 | — | Başlangıç ayarları | — | Stress ~15 RPS / 530 ms / %100 | web-portal daha çok throttle oluyor (%11 vs %5) |
| 0a | — | Aynı ayar, cluster yeni açılmış | — | ~8-10 RPS / 3 s / %87 | **Geçersiz:** Java soğuktu, yavaş istekler web-portal'ın 3 sn timeout'una takıldı. Ölçüme ısıtma ekledim |
| 1a | Darboğaz web-portal'ın CPU limiti | web-portal CPU 250m → 500m ([PR #8](https://github.com/BerkayKiymaz1/vfcase/pull/8)) | ~20 RPS | ~10 RPS / 651 ms | **Geçersiz:** yeni pod soğuktu, test 32. sn'de durdu |
| 1 | Aynı | Aynı, ısıtarak | ~20 RPS (sıradaki darboğaz orders-api olur) | Stress ~23 RPS / 329 ms / **%98,85** | Kapasite +%50. Bu sefer yavaşlıktan değil, orders-api'nin 3 sn timeout'larından kırıldı. Throttle: orders-api %7, web-portal %3 → **darboğaz yer değiştirdi** |
| 2 | Darboğaz artık orders-api'nin CPU limiti | orders-api CPU 250m → 500m ([PR #9](https://github.com/BerkayKiymaz1/vfcase/pull/9)) | ~30 RPS | Stress ~43 RPS. Load: **35 RPS ✅** (131 ms / %100), **40 RPS ❌** (1 s / %100, 10 dropped) | Beklediğimden iyi. Throttle eşitlendi (%8 / %9). 35'ten 40 RPS'e çıkınca p95 131 ms'den 1 sn'ye fırlıyor: kuyruk etkisi |
| 3a | — | `replicas: 2` ekledim ama `resources` override'ını silmeyi unuttum → 2 × 500m ([PR #10](https://github.com/BerkayKiymaz1/vfcase/pull/10)) | — | ölçülmedi | Benim hatam. Bütçe %100 doldu (2000m / 2000m) |
| 3b | — | Override'ı kaldırdım → 2 × 250m ([PR #11](https://github.com/BerkayKiymaz1/vfcase/pull/11)) | Rollout | **Rollout kilitlendi** | Rolling update önce yeni pod açıyor. Quota dolu olduğu için açamadı (`FailedCreate: exceeded quota`), eskiyi de kapatmadı. Çözüm: önce `replicas: 1` ([PR #12](https://github.com/BerkayKiymaz1/vfcase/pull/12)), sonra 2. Sorun düzeldikten sonra da ReplicaSet birkaç dakika bekledi (backoff) |
| 3 | Aynı CPU'yu iki pod'a bölmek kapasiteyi pek değiştirmez, Java'nın pod başına sabit maliyeti yüzünden biraz düşürür | İki uygulama da 2 × 250m ([PR #13](https://github.com/BerkayKiymaz1/vfcase/pull/13)) | ~35'e yakın, biraz az | Stress ~29 RPS. Load: **25 RPS ✅** (400 ms / %100), **30 RPS ❌** (595 ms / %100) | Beklediğimden kötü: **~%30 daha az**. Her pod'un 100 ms'deki hakkı 25 ms'ye iniyor, ani yüklerde daha çabuk throttle oluyor. Ama pod kaybına ve deploy'a dayanıklı |

Her deneyde tek bir şeyi değiştirdim: `size: medium` yerine sadece CPU'yu artıran `spec.resources` kullandım, bellek aynı kaldı.

### Sonuç (3b)

- **Aynı bütçede (1000m):** 1 × 500m **~35 RPS**, 2 × 250m **~25 RPS**. Tek büyük pod daha verimli, ama prod'da tek pod kabul edilemez.
- **Darboğaz:** İki uygulamanın da CPU limiti (throttling).
- **Bütçe dersi:** Quota'yı limitlerle %100 doldurunca deploy kilitleniyor. Rolling update'in açacağı fazladan pod ve HPA'nın ekleyeceği pod'lar için pay bırakmak gerekiyor.
- Son prod ayarları (HPA, kesintisiz deploy) için 3c ve 3d'ye bakın.

## 3c. Spike ve otomatik ölçekleme

**Kurulum:** İki uygulamaya da HPA ekledim (chart: [`templates/hpa.yaml`](../gitops/charts/platform-app/templates/hpa.yaml); prod: `autoscaling: { minReplicas: 2, maxReplicas: 3, targetCPU: 50 }`). Pod başına 250m.

- **Neden en fazla 3 pod?** 2 uygulama × 3 × 250m = 1500m. Bütçede rollout için 500m pay kalıyor (deney 3b'deki kilitlenmeyi hatırla).
- **Neden hedef %50, varsayılan %70 değil?** Başlangıç ayarlarında SLO, `top` ortalaması ~140m (yani %56) iken bozuluyordu. %70'te HPA ancak SLO bozulduktan sonra devreye girerdi.

**Test:** [`spike.js`](../perf/spike.js): 60 sn 10 RPS → bir anda **30 RPS** (2 pod'un kaldırabildiği ~25 RPS'in üstü), 3 dk → 60 sn 10 RPS. Spike'ı "HPA yetişmeden" (ilk 45 sn) ve "sonrası" diye ikiye böldüm; sonuçta her aşama ayrı görünüyor.

**HPA ne kadar sürede yetişti?** (spike başlangıcı = 0)

| An | Ne oldu |
|---|---|
| +36 sn | HPA web-portal'ı 3 pod'a çıkardı |
| +42 sn | Yeni web-portal pod'u hazır (6 sn) |
| +44 sn | HPA orders-api'yi 3 pod'a çıkardı |
| +70 sn | Yeni orders-api pod'u hazır (26 sn, Java) |

**Kullanıcılar ne yaşadı?**

| Aşama | p95 | Başarı |
|---|---|---|
| Normal (10 RPS) | 72 ms | %100 |
| Spike, ilk 45 sn (2+2 pod) | 316 ms | %100 |
| Spike, sonrası (3+3 pod) | 385 ms | %100 |
| Normal | 62 ms | %100 |

Hata olmadı, SLO tuttu. Ama sayfalar spike boyunca 4-5 kat yavaşladı.
- 2 pod 30 RPS'i 2 dakika taşıyamıyordu (deney 3). 45 saniyelik kısmı taşıdı, çünkü kuyruğun büyümesi zaman alıyor.
- **3. pod gelince p95 düzelmedi, arttı.** Yeni orders-api pod'u hazır olur olmaz trafiğin üçte birini aldı, ama Java henüz soğuktu. Yeni pod ilk dakikasında kapasite eklemekten çok gecikme ekledi.

**Daha iyi olması için:**
1. Önceden bilinen yük için (kampanya, mesai başı) `minReplicas`'ı önceden artırmak. HPA, tahmin edilebilen yüke geç kalıyor.
2. Java'nın açılışını kısaltmak (CDS / AOT cache) ve yeni pod'a trafik gelmeden önce ısıtmak.
3. `behavior.scaleUp` ile HPA'yı daha hızlı yapmak. Ama gecikmenin çoğu ölçüm döngüsünde (~36-44 sn), kazanç sınırlı.
4. Geçişte (`replicas: 2` → HPA) Deployment kısa bir süre 1 pod'a düştü, sonra HPA 2'ye çıkardı. Prod'da bu geçiş, `replicas` Git'ten silinmeden önce HPA eklenerek yapılmalı.

## 3d. Yük altında kesintisiz deploy

**Test:** 15 RPS (2 pod'luk kapasitenin ~%60'ı) ile 8 dk sabit yük. Yükün 1. dakikasında, iki uygulamada da bir ortam değişkenini (`ROLLOUT_ID`) değiştiren PR'ı merge ettim. ArgoCD aldı, iki uygulama da rolling update yaptı.

**Neden 8 dakika?** ArgoCD'nin fark etmesi 1-3 dk, rollout 1-2 dk, sonra yeni (soğuk) pod'ları da ölçmek için 1-2 dk.

### Önce

| | Sonuç |
|---|---|
| İstek | 7201 |
| **Başarısız** | **4** (%0,05): 1 `request timeout` (k6 → web-portal), 3 sayfada sipariş yok (web-portal → orders-api, 3 sn timeout) |
| p95 | 162 ms (max 5 sn) |

**Kök neden:** Dört hatanın hepsi bir eski pod'un kapandığı saniyelerde oldu. Kubernetes bir pod'u kapatırken iki şeyi **aynı anda** yapıyor: uygulamaya SIGTERM gönderiyor ve pod'u Service'in adres listesinden çıkarıyor. Ama listenin güncellenmesi node'lara birkaç saniyede yayılıyor. Uygulama bu arada kapanırsa, hâlâ ona gönderilen istekler cevapsız kalıyor. Chart'ta `preStop` yoktu. orders-api'nin Spring `shutdown: graceful` ayarı elindeki istekleri bitiriyor, ama bu yarışı çözmüyor.

**Düzeltme:** Chart'a `lifecycle.preStop.sleep: 10 sn` ve `terminationGracePeriodSeconds: 40` (10 sn bekleme + 30 sn kapanış) ekledim. Bekleme süresi bir platform ayarı (`platform.preStopSeconds`), bütün uygulamalara uygulanıyor.

### Sonra, 1. deneme: preStop

| | Sonuç |
|---|---|
| **Başarısız** | **87** (%1,2), SLO kırmızı. `http_req_failed` **0** (öncesinde 1). 87'sinin hepsi "sayfada sipariş yok" (web-portal → orders-api, 3 sn timeout, max 3,34 sn) |
| p95 | 192 ms |

- **preStop kendi sorununu çözdü:** k6 → web-portal arasında hata kalmadı.
- **Yeni sorun, soğuk Java:** Yeni orders-api pod'ları ~21 sn'de açıldı; readiness kontrolleri bile zaman aşımına uğradı. Kubernetes yeni pod hazır olur olmaz sıradaki eski pod'u kapattığı için orders-api'nin 3 pod'u ~1 dakika içinde arka arkaya soğuk pod'larla değişti. Trafiğin hepsi ısınmamış Java'lara gitti.
- **Benim ölçüm hatam:** Koşullar "önce" ile aynı değildi. Düzeltmenin kendi rollout'u pod'ları az önce yenilemişti. Testin başında orders-api 3 soğuk pod'daydı (HPA bu yüzden 3'e çıkmıştı); "önce" ölçümünde ise 2 ısınmış pod vardı. Önce/sonra karşılaştırmasında pod sayısı ve ısınma aynı olmalı.

**Düzeltme 2:** `minReadySeconds`, uygulama tipine göre (`java: 60`, `nextjs: 10`). Yeni pod hazır olduktan sonra bu süre boyunca trafik alıp ısınıyor; sıradaki eski pod ancak ondan sonra kapanıyor. Bu arada yükü ısınmış eski pod'lar taşıyor.

### Sonra, 2. deneme: preStop + minReadySeconds

Bu sefer koşulları "önce" ile eşitledim: rollout'tan önce her uygulamada 2 pod, en az 10 dk açık, HPA 2'de, 2 dk ısıtma.

| | Önce | preStop | **preStop + minReadySeconds** |
|---|---|---|---|
| İstek | 7201 | 7201 | 7201 |
| **Başarısız** | 4 | 87 (koşullar eşit değildi) | **0** ✅ |
| `http_req_failed` | 1 | 0 | 0 |
| p95 / max | 162 ms / 5 sn | 192 ms / 3,3 sn | **109 ms / 1,4 sn** |

Pod zamanlarından kontrol ettim: orders-api'de eski pod'lar, yeni pod hazır olduktan **tam 60 sn sonra** kapandı (17:16:27 → 17:17:27, 17:17:58 → 17:18:58). Hiçbir anda birden fazla soğuk orders-api pod'u olmadı.

**Hedefe ulaştım: yük altında rollout'ta sıfır başarısız istek.**

**Bedeli:** orders-api rollout'u pod başına ~90 sn sürüyor (~30 sn açılış + 60 sn bekleme). 2 pod için ~3 dk.

**Kök nedenler, kısaca:**
1. **Kapanan pod'a istek gitmesi:** SIGTERM ile adres listesinden çıkma aynı anda oluyor, yayılması birkaç saniye sürüyor → `preStop` beklemesi.
2. **Soğuk Java pod'larının arka arkaya devreye girmesi:** Pod "hazırım" diyor ama 250m CPU'lu Java henüz yavaş, Kubernetes de hemen sıradaki eski pod'u kapatıyor → `minReadySeconds`.

İkisini de uygulama koduna değil, **ortak chart'a** ekledim. 300 uygulamanın hepsi bunu kendiliğinden alır.

## 3e. Yorum

### Laptop'ta yaptığım ölçümler prod hakkında ne söylüyor?

**Bana söylediği şeyler:**
- **Darboğaz CPU.** Bellek her testte sabit kaldı. `top` CPU'yu limitin altında gösterse bile throttling yüzünden sayfalar yavaşlıyordu. Bu Linux'un CPU limitini uygulama şekli, prod'da da aynı olur.
- **Hangi değişiklik neyi, hangi yönde etkiliyor.** web-portal'a CPU verince darboğaz orders-api'ye kaydı. Aynı bütçede tek büyük pod, iki küçük pod'dan daha çok yük kaldırdı. Bu farklar prod'da da benzer yönde olur.
- **Davranışlar.** Yeni açılan Java pod'unun ilk dakikada yavaş olması, deploy sırasında kapanan pod'a istek gitmesi, bütçe dolunca deploy'un kilitlenmesi. Bunlar ortama bağlı değil, prod'da da yaşanır.

**Bana söylemediği şeyler:**
- **"Prod 35 RPS kaldırır" diyemem.** Laptop'umun işlemcisi prod sunucularından farklı. Bütün pod'lar ve k6 aynı makinede, birbirinin kaynağını kullanıyor.
- **Gerçek veritabanı yok.** orders-api hep aynı listeyi dönüyor. Prod'da asıl darboğaz büyük ihtimalle veritabanında olur.
- **Gerçek ağ yok.** Testte Traefik'i ve TLS'i atlayıp doğrudan Service'e gittim.
- **Gerçek kullanıcı davranışı yok.** Hep aynı sayfayı istedim. Gerçek kullanıcılar farklı sayfalar açar.
- **Testler kısa.** En uzunu 8 dakika. Saatler içinde ortaya çıkan sorunları (ör. bellek sızıntısı) göremem.
- **Sonuçlar biraz oynuyor.** Laptop'ta başka işler de çalışıyor. Bu yüzden kesin sayı yerine aralık verdim (ör. "35 ile 40 RPS arası").

**Kısacası:** Laptop bana *neyin, neden ve hangi yönde* değiştiğini gösterdi. *Prod'da kaç RPS* sorusunu ancak prod'a benzeyen bir ortamda, gerçek veriyle ölçerek cevaplayabilirim.

### 300 uygulama için yük testini nasıl bir platform hizmetine çevirirdim?

**Temel fikir:** Her ekip kendi yük testini kurmasın. Yük testi, pipeline'ın sıradan bir adımı olsun. Ekip sadece "benim uygulamam için başarılı istek ne demek" bilgisini versin.

**Ekip ne verir?** `platform.yaml`'a birkaç satır:
```yaml
spec:
  performance:
    path: /                  # hangi sayfa test edilecek
    successContains: ORD-    # sayfada ne görünmeli (200 dönmesi yetmiyor, bunu bu case'te gördüm)
    slo: { p95Ms: 500, successRate: 0.99 }
    expectedRps: 20          # normalde beklenen trafik
```
k6 script'ini platform bu bilgilerden kendisi üretir. Bu repodaki `load.js` ve `spike.js` o şablonun başlangıcı olabilir.

**Ne zaman koşar?**
- **Her dev deploy'undan sonra:** 1-2 dakikalık kısa bir test. Eşik kırılırsa uygulama prod'a geçemez.
- **Her gece:** Kırılma noktasını bulan stress testi. Kapasitenin zamanla düşüp düşmediğini izlemek için.
- **Platform değişikliklerinden önce** (chart, Java sürümü, base image): Tam test. Bir platform değişikliği 300 uygulamayı birden yavaşlatabilir.

Testler laptop'ta değil, prod'a benzeyen ayrı bir ortamda koşar.

**Eşikleri kim belirler?**
- **SLO'yu uygulama ekibi belirler.** Kullanıcının ne kadar beklemeye razı olduğu bir iş kararı.
- **Platform ekibi varsayılanı belirler.** Ekip bir şey yazmazsa varsayılan geçerli olur (bu case'teki gibi p95 < 500 ms, %99 başarı). Daha sıkı yapmak serbest, daha gevşek yapmak için gerekçe ve onay gerekir.

**Sonuçlar nerede saklanır?**
- Her sonuç **hangi sürüme ait olduğuyla** (commit, image tag) birlikte saklanır: zaman serisi olarak Prometheus'ta, özet olarak platformun veritabanında.
- Grafana'da her uygulama için "sürümler boyunca p95 ve kapasite" grafiği olur.
- PR'a kısa bir özet yorum yazılır.

**Bir yavaşlama (regresyon) nasıl yakalanır?**
- Her sürüm **bir önceki sürümle** karşılaştırılır. Sadece SLO'ya bakmak yetmez: p95 100 ms'den 400 ms'ye çıkarsa SLO hâlâ tutar ama bir şey bozulmuştur.
- SLO bozulursa pipeline durur. Belirgin kötüleşme (ör. %20) uyarı olarak PR'a yazılır.
- Bu case'te öğrendiklerim de kurala dönüşür: Her testten önce **ısıtma** yapılır. Önce/sonra karşılaştırması **aynı koşullarda** (aynı pod sayısı) yapılır. "Başarılı istek" sadece HTTP 200'e bakılarak sayılmaz.
