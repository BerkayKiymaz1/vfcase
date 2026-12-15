# Performans: yük testi, kapasite ve kesintisiz deploy

> Durum: 3a-3e tamam. Bütün sayılar kendi kind cluster'ımda ölçüldü.

## Ortam

| | |
|---|---|
| Cluster | kind, Kubernetes 1.37, 1 control-plane + 2 worker, tek laptop (Docker Desktop) |
| Laptop | Docker Desktop'a ayrılan: 14 CPU, ~16 GB RAM (k6 ve bütün pod'lar aynı makinede) |
| Yük üretici | k6 `grafana/k6:2.4.0`, `loadtest` namespace'inde Job |
| Hedef | `http://web-portal.prod.svc.cluster.local:8080/` (prod, Traefik'i atlayarak Service'e) |
| Bütçe | prod ResourceQuota: `limits.cpu: 2`, `limits.memory: 4Gi` |

**Yük üretici neden cluster'ın içinde?** Laptop'tan koşunca uygulamanın değil, laptop → Docker port yönlendirmesi → NodePort → Traefik yolunun kapasitesini ölçmüş oluruz.

Bunun bir bedeli var: k6 da aynı laptop'un CPU'sunu kullanır. Yüksek yükte "darboğaz uygulama mı, yük üretici mi?" sorusu ayrıca kontrol edilmeli.

## 3a. Test tasarımı

| Script | Ne yapar | Executor |
|---|---|---|
| [`perf/smoke.js`](../perf/smoke.js) | 1 VU, 30 sn. Sistem ayakta ve doğru mu? | `vus` / `duration` |
| [`perf/load.js`](../perf/load.js) | Sabit hız (`RATE`), 2 dk. Bu hızda SLO tutuyor mu? | `constant-arrival-rate` |
| [`perf/stress.js`](../perf/stress.js) | 5 → 50 RPS, 5 dk. SLO bozulunca kendini durdurur | `ramping-arrival-rate` |
| [`perf/spike.js`](../perf/spike.js) | 10 RPS → bir anda 30 RPS (3 dk) → 10 RPS | `constant-arrival-rate`, aşama aşama |

Job tanımları `perf/k8s/` altında. Script'ler `k6-scripts` ConfigMap'i ile pod'a veriliyor.

### SLO, threshold olarak
```js
checks:            ['rate>=0.99'],   // başarılı istek oranı ≥ %99
http_req_duration: ['p(95)<500'],    // p95 < 500 ms
dropped_iterations:['count==0'],     // k6 hedef hızı gerçekten gönderdi mi
```

**"Başarılı istek" = sayfada siparişin görünmesi.** Sadece HTTP 200'e bakmak yetmiyor: web-portal, orders-api'ye ulaşamayınca da 200 döner ve sayfaya hata mesajı yazar. Bu yüzden check, cevabın içinde `ORD-1001` arar.

`dropped_iterations` eşiği, "X RPS denedim" iddiasını korur: VU havuzu yetmeyip k6 bazı istekleri gönderemezse test kırmızı biter.

### Yük modeli: neden istek hızı (açık model)?
İstek hızı tabanlı (açık) model seçtim, çünkü gerçek kullanıcılar sistem yavaşladı diye istek atmayı bırakmaz.

VU tabanlı (kapalı) modelde her VU cevabı bekleyip bir sonrakini atar. Sistem yavaşlayınca yük kendiliğinden azalır ve sorun gizlenir. Örnek: 10 VU, istek 0,1 s sürerken 100 RPS üretir. İstek 1 s'ye uzayınca sadece 10 RPS üretir.

Case de "kaç RPS?" diye sorduğu için RPS'i doğrudan kontrol etmek gerekiyor.

### Ölçüm protokolü
1. Değişiklik Git'e (prod için PR) → ArgoCD sync → yeni pod.
2. **Isıtma:** 10 RPS, 2 dk (`load.js`).
3. CPU throttling sayaçlarını oku → stress testi → sayaçları tekrar oku.
4. Stress'in bulduğu sınırı **sabit hızlı load testiyle** doğrula.

**Neden ısıtma?** Isıtmasız iki ölçüm geçersiz çıktı:
- Cluster yeniden başladıktan sonra orders-api (JVM, JIT ısınmamış) 8-10 RPS'te bile 3 s timeout'a düştü.
- Deney 1'deki yeni web-portal pod'u ile test 32. saniyede durdu.

**Neden stress tek başına yetmez?** k6, p95'i testin başından itibaren birikimli hesaplıyor. Düşük hızdaki binlerce hızlı istek, sonlardaki yavaş istekleri bir süre sulandırır. Bu yüzden stress'in durduğu RPS **iyimser** bir üst sınırdır.

### Darboğazı nasıl ölçtüm?
`kubectl top` 15 sn'lik ortalama gösterir ve yanıltıcıdır. Başlangıç ayarlarında test kırıldığında iki uygulama da limitin (250m) çok altında, ~140m görünüyordu.

Asıl veri container'ın cgroup sayaçlarında:
```powershell
kubectl exec -n prod deploy/orders-api -- cat /sys/fs/cgroup/cpu.stat /sys/fs/cgroup/cpu.max
```
- `cpu.max = 25000 100000` → her 100 ms'lik dilimde en fazla 25 ms CPU.
- `nr_throttled / nr_periods` → hakkını bitirip **zorla bekletildiği** dilimlerin oranı.

Yük yokken `nr_throttled` artmıyor. Yük altında artıyor.

## 3b. Kapasite

### Başlangıç kapasitesi
Başlangıç ayarları: her iki uygulama 1 replica, CPU 250m, bellek 256Mi/512Mi.

| Ölçüm | Sonuç |
|---|---|
| 10 RPS load | ✅ p95 100 ms, med 15 ms, %100 başarı. CPU ~100m / ~100m |
| 12 RPS load | ✅ p95 98 ms. Throttle: web-portal **%11**, orders-api **%5** |
| Stress | ❌ **~15 RPS**'te p95 530 ms |

**Başlangıç kapasitesi: ~12-15 RPS.**

**Darboğaz: CPU limiti, özellikle web-portal.** `top` ortalaması limitin altında kalsa bile dilimlerin bir kısmında hak bitiyor ve süreç 100 ms'lik dilimin geri kalanında bekletiliyor. Medyan 15 ms iken p95'in ~100 ms olması da bununla uyumlu (bekleme en fazla ~75 ms). Ancak bu son nokta çıkarım, doğrudan ölçülmedi.

Bellek her testte sabit kaldı (orders-api ~150-160Mi, web-portal ~45-65Mi), darboğaz değil.

### Deneyler

| # | Hipotez | Değişiklik | Beklenen | Ölçülen (RPS / p95 / başarı) | Yorum |
|---|---|---|---|---|---|
| 0 | — | Başlangıç ayarları | — | Stress ~15 RPS / 530 ms / %100 | web-portal daha çok throttle oluyor (%11 vs %5) |
| 0a | — | Aynı ayar, cluster yeni açılmış | — | ~8-10 RPS / 3 s / %87 | **Geçersiz:** JVM soğuk. Yavaş istekler web-portal'ın 3 s timeout'una takıldı. Ölçüm protokolüne ısıtma eklendi |
| 1a | Darboğaz web-portal'ın CPU limiti | web-portal CPU 250m → 500m ([PR #8](https://github.com/BerkayKiymaz1/vfcase/pull/8)) | ~20 RPS | ~10 RPS / 651 ms | **Geçersiz:** yeni pod soğuktu, test 32. sn'de durdu |
| 1 | Aynı | Aynı, ısıtmalı | ~20 RPS (orders-api sıradaki darboğaz olur) | Stress ~23 RPS / 329 ms / **%98,85** | Kapasite +%50. Bu sefer yavaşlıktan değil, orders-api'nin 3 s timeout'larından kırıldı. Throttle: orders-api %7, web-portal %3 → **darboğaz kaydı** |
| 2 | Darboğaz artık orders-api'nin CPU limiti | orders-api CPU 250m → 500m ([PR #9](https://github.com/BerkayKiymaz1/vfcase/pull/9)) | ~30 RPS | Stress ~43 RPS. Load: **35 RPS ✅** (131 ms / %100), **40 RPS ❌** (1 s / %100, 10 dropped) | Beklentiden iyi. Throttle eşitlendi (%8 / %9). 35 → 40 RPS arasında p95 131 ms'den 1 s'ye fırlıyor: kuyruk etkisi |
| 3a | — | `replicas: 2` eklendi ama `resources` override'ı silinmeyi unutuldu → 2 × 500m ([PR #10](https://github.com/BerkayKiymaz1/vfcase/pull/10)) | — | ölçülmedi | Hata. Bütçe %100 doldu (2000m / 2000m) |
| 3b | — | Override kaldırıldı → 2 × 250m ([PR #11](https://github.com/BerkayKiymaz1/vfcase/pull/11)) | Rollout | **Rollout kilitlendi** | Rolling update önce yeni pod açar. Quota dolu olduğu için açamadı (`FailedCreate: exceeded quota`), eskiyi de kapatmadı. Çözüm: önce `replicas: 1` ([PR #12](https://github.com/BerkayKiymaz1/vfcase/pull/12)), sonra 2. Kök neden düzeldikten sonra da ReplicaSet backoff yüzünden birkaç dakika bekledi |
| 3 | Aynı toplam CPU'yu iki kopyaya bölmek kapasiteyi değiştirmez, JVM'in pod başına sabit maliyeti yüzünden biraz düşürür | Her iki uygulama 2 × 250m ([PR #13](https://github.com/BerkayKiymaz1/vfcase/pull/13)) | ~35'e yakın, biraz az | Stress ~29 RPS. Load: **25 RPS ✅** (400 ms / %100), **30 RPS ❌** (595 ms / %100) | Beklenenden kötü: **~%30 daha az**. 100 ms'lik dilimde her pod'un hakkı 25 ms'ye iniyor, patlamalarda daha çabuk throttle oluyor. Ama pod kaybına ve deploy'a dayanıklı |

Her deneyde tek değişken değişti: `size: medium` yerine sadece CPU'yu artıran `spec.resources` override'ı kullanıldı, bellek sabit kaldı.

### Sonuç (3b)
- **Aynı bütçede (1000m):** 1 × 500m **~35 RPS**, 2 × 250m **~25 RPS**. Dikey büyütme bu uygulamalar için daha verimli, ama tek kopya prod için kabul edilebilir değil.
- **Darboğaz:** Her iki uygulamanın CPU limiti (throttling).
- **Bütçe dersi:** Quota'yı limitlerle %100 doldurmak deploy'u kilitler. Rolling update'in fazladan pod'u ve HPA'nın ekleyeceği pod'lar için bütçede pay bırakılmalı.
- Son prod ayarları (HPA, kesintisiz deploy) için bkz. 3c ve 3d.

## 3c. Spike ve otomatik ölçekleme

**Kurulum:** Her iki uygulamaya HPA (chart: [`templates/hpa.yaml`](../gitops/charts/platform-app/templates/hpa.yaml), prod: `autoscaling: { minReplicas: 2, maxReplicas: 3, targetCPU: 50 }`). Pod 250m.

- **maxReplicas 3:** 2 uygulama × 3 × 250m = 1500m. Bütçede rollout için 500m pay kalır (bkz. deney 3b'deki kilit).
- **Hedef %50, varsayılan %70 değil:** Başlangıç ayarlarında SLO, `top` ortalaması ~140m (= %56) iken bozuluyordu. %70 hedefi ancak SLO bozulduktan sonra tetiklenirdi.

**Test:** [`perf/spike.js`](../perf/spike.js): 60 sn 10 RPS → bir anda **30 RPS** (2 pod'un sürdürülebilir kapasitesinin, ~25 RPS, üstü) 3 dk → 60 sn 10 RPS. Spike, "HPA yetişmeden" (ilk 45 sn) ve "sonra" olarak iki senaryoya bölündü, özet her fazı ayrı gösterir.

**HPA ne kadar sürede yakaladı?** (spike başlangıcı = 0)

| An | Olay |
|---|---|
| +36 sn | HPA web-portal → 3 |
| +42 sn | Yeni web-portal pod'u Ready (6 sn) |
| +44 sn | HPA orders-api → 3 |
| +70 sn | Yeni orders-api pod'u Ready (26 sn, JVM) |

**Kullanıcılar ne yaşadı?**

| Faz | p95 | Başarı |
|---|---|---|
| Normal (10 RPS) | 72 ms | %100 |
| Spike, ilk 45 sn (2+2 pod) | 316 ms | %100 |
| Spike, sonrası (3+3 pod) | 385 ms | %100 |
| Normal | 62 ms | %100 |

Hata yok, SLO tuttu, ama sayfalar spike boyunca 4-5 kat yavaşladı.
- 30 RPS'i 2 pod 2 dk boyunca taşıyamıyordu (deney 3). 45 sn'lik spike'ı taşıdı, çünkü kuyruğun büyümesi zaman alıyor.
- **3. pod gelince p95 düzelmedi, arttı.** Yeni orders-api pod'u Ready olur olmaz trafiğin üçte birini aldı ama JVM soğuktu. Yeni pod ilk dakikasında kapasite eklemekten çok gecikme ekliyor.

**Daha iyi olması için:**
1. Beklenen yük için (kampanya, mesai başlangıcı) `minReplicas`'ı önceden yükseltmek. HPA, tahmin edilebilen yük için geç kalan bir araç.
2. JVM açılışını kısaltmak (CDS / AOT cache) ve yeni pod'a trafik gelmeden önce ısıtmak (ör. readiness'ı ısınma sonrasına bağlamak).
3. `behavior.scaleUp` ile daha agresif ölçekleme. Ama gecikmenin büyük kısmı ölçüm döngüsünde (~36-44 sn), kazanç sınırlı.
4. Geçişte (`replicas: 2` → HPA) Deployment kısa süre 1 pod'a düştü, HPA `below MinReplicas` ile 2'ye çıkardı. Prod'da bu geçiş `replicas` alanı Git'ten silinmeden önce HPA'yı ekleyerek yapılmalı.

## 3d. Yük altında kesintisiz deploy

**Test:** 15 RPS (2 pod'luk kapasitenin ~%60'ı), 8 dk sabit yük. Yükün 1. dakikasında prod'a iki uygulamada da ortam değişkeni değiştiren bir PR merge edildi (`ROLLOUT_ID`). ArgoCD aldı, iki uygulama da rolling update yaptı.

**8 dakika neden?** ArgoCD'nin fark etmesi 1-3 dk, rollout 1-2 dk, sonrasında yeni (soğuk) pod'ları da ölçmek için 1-2 dk.

### Önce
| | Sonuç |
|---|---|
| İstek | 7201 |
| **Başarısız** | **4** (%0,05): 1 `request timeout` (k6 → web-portal), 3 sayfa 200 ama sipariş yok (web-portal → orders-api, 3 s timeout) |
| p95 | 162 ms (max 5 s) |

**Kök neden:** Dört hatanın hepsi bir eski pod'un kapandığı saniyelerde. Kubernetes pod'u kapatırken SIGTERM'i göndermek ile pod'u Service adres listesinden çıkarmayı **aynı anda** yapar. Listeden çıkma bilgisi node'lara birkaç saniyede yayılır. Uygulama bu arada kapanırsa, hâlâ ona yönlendirilen istekler cevapsız kalır. Chart'ta `preStop` yoktu. orders-api'nin Spring `shutdown: graceful` ayarı devam eden istekleri bitiriyor ama bu yarışı çözmüyor.

**Düzeltme:** Chart'a `lifecycle.preStop.sleep: 10 sn` ve `terminationGracePeriodSeconds: 40` (10 sn bekleme + 30 sn graceful shutdown). Bekleme süresi platform ayarı (`platform.preStopSeconds`), bütün uygulamalara uygulanır.

### Sonra, 1. deneme: preStop
| | Sonuç |
|---|---|
| **Başarısız** | **87** (%1,2), SLO kırmızı. `http_req_failed` **0** (önce 1). 87'sinin hepsi sayfa 200 ama sipariş yok (web-portal → orders-api, 3 s timeout, max 3,34 s) |
| p95 | 192 ms |

- **preStop kendi sorununu çözdü:** k6 → web-portal arasında hata kalmadı.
- **Yeni sorun, soğuk JVM:** Yeni orders-api pod'ları ~21 sn'de açıldı. Readiness probe'ları bile `context deadline exceeded` aldı. Kubernetes yeni pod Ready olur olmaz sıradaki eski pod'u kapattığı için orders-api'nin 3 pod'u ~1 dakika içinde arka arkaya soğuk pod'larla değişti. Trafiğin tamamı ısınmamış JVM'lere gitti.
- **Ölçüm hatası (benim):** Koşullar "önce" ile aynı değildi. Düzeltmenin kendi rollout'u pod'ları az önce yenilemişti. Testin başında orders-api 3 soğuk pod'daydı (HPA bu yüzden 3'e çıkmıştı), "önce" ölçümünde ise 2 ısınmış pod vardı. Önce/sonra karşılaştırmasında pod sayısı ve ısınma aynı olmalı.

**Düzeltme 2:** `minReadySeconds`, tipe göre (`java: 60`, `nextjs: 10`). Yeni pod Ready olduktan sonra bu süre kadar trafik alıp ısınır, ancak ondan sonra sıradaki eski pod kapanır. Yükü bu arada ısınmış eski pod'lar taşır.

### Sonra, 2. deneme: preStop + minReadySeconds
Koşullar "önce" ile eşitlendi: rollout'tan önce her uygulamada 2 pod, en az 10 dk açık, HPA 2'de, 2 dk ısıtma.

| | Önce | preStop | **preStop + minReadySeconds** |
|---|---|---|---|
| İstek | 7201 | 7201 | 7201 |
| **Başarısız** | 4 | 87 (koşullar eşit değildi) | **0** ✅ |
| `http_req_failed` | 1 | 0 | 0 |
| p95 / max | 162 ms / 5 s | 192 ms / 3,3 s | **109 ms / 1,4 s** |

Rollout'un test penceresi içinde olduğu pod zamanlarından doğrulandı. orders-api'de eski pod'lar, yeni pod Ready olduktan **tam 60 sn sonra** kapandı (17:16:27 → 17:17:27, 17:17:58 → 17:18:58). Herhangi bir anda en fazla bir soğuk orders-api pod'u vardı.

**Hedefe ulaşıldı: yük altında rollout'ta sıfır başarısız istek.**

**Bedeli:** orders-api rollout'u pod başına ~90 sn sürüyor (~30 sn açılış + 60 sn bekleme). 2 pod için ~3 dk.

**Kök nedenler, özet:**
1. **Kapanan pod'a istek gitmesi:** SIGTERM ile endpoint'ten çıkarılma aynı anda oluyor, yayılma birkaç sn sürüyor → `preStop` beklemesi.
2. **Soğuk JVM'lerin arka arkaya devreye girmesi:** Readiness "açıldım" diyor ama 250m CPU'lu JVM henüz yavaş. Kubernetes hemen sıradaki eski pod'u kapatıyor → `minReadySeconds`.

İkisi de uygulama koduna değil, **ortak chart'a** eklendi. 300 uygulamanın hepsi bunu kendiliğinden alır.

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
