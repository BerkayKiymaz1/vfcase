# AI kullanımı

> Durum: **taslak**.

## Hangi araç, hangi görevde?

Tek araç: **Claude Code** (masaüstü uygulaması), terminal ve tarayıcı erişimiyle.

| Görev | Nasıl kullandım |
|---|---|
| 1 (Dockerfile'lar), 4 (pipeline) | AI yazdı, ben çalıştırıp sonuçları kontrol ettim. Sonra "bu satır neden var?" sorularıyla üzerinden geçtim |
| 2 (GitOps) | İlk kurulumu AI yaptı. Sonra cluster'ı silip **her adımı kendim** yazdım, AI sadece yönlendirdi ve "önce tahmin et" soruları sordu |
| 3 (performans) | Komutları ve script'leri ben çalıştırdım, AI açıkladı. Ölçüm sonuçlarını ben yorumladım, darboğaz hipotezlerini birlikte kurduk |
| 5 (dokümanlar) | AI taslak yazdı, ben okuyup düzelttim |

Bu yolu seçmemin sebebi: Görüşmede her kararı açıklayabilmem ve cluster'ımda canlı arıza bulabilmem gerekiyor. AI'ın yazdığı ama benim anlamadığım bir şey bu iki noktada işe yaramaz.

## AI'ın yanlış veya eksik olduğu örnekler

**1. Pipeline aslında "merkezi" değildi.** Reusable workflow çağıranın repo'sunu checkout edip script'leri oradan çalıştırıyordu. Monorepo'da çalıştığı için fark edilmedi. Ben "bu gerçekten başka bir repodan kullanılabilir mi?" diye sorunca ortaya çıktı. Script'ler ayrı bir checkout'tan çalışacak şekilde düzeltildi ve uygulama repo'sunda `ci/` klasörü olmadan denendi (README, `0b9cd1b`).

**2. Arşivlenmiş bir proje önerdi.** Ingress controller olarak varsayılan öneri ingress-nginx'ti, ama proje emekliye ayrılmış. Traefik'e geçildi. Aynı kurulumda Sealed Secrets'ın Helm repo adresi yanlıştı ve Traefik'in yeni sürümünde değişen bir ayar (`service.spec.type`) eski adıyla yazılmıştı. İkisi de kurulum hatasıyla ortaya çıktı.

**3. Helm, kullanıcı ID'sini bilimsel gösterimle yazdı.** `runAsUser: 1000750000` render edilince `1.00075e+09` oldu, Kubernetes kabul etmedi. AI'ın yazdığı şablon doğru görünüyordu. Hatayı render çıktısını kubeconform'dan geçirince gördüm (`int64` ile düzeltildi).

**4. Rollback script'i merge commit'lerinde çalışmıyordu.** `git revert` merge commit'i için hangi tarafın korunacağını (`-m 1`) ister. Script bunu vermiyordu. Gerçek bir rollback denemesinde kırıldı.

**5. Eski action sürümleri.** AI'ın seçtiği GitHub Actions sürümleri güncel değildi (Node 20 uyarısı). CI çıktısındaki uyarıdan fark edildi.

**6. Kendinden emin ama yanlış açıklamalar.**
- "ArgoCD değişikliği en fazla ~2 dakikada alır" dedi. Ölçünce ~3 dakika çıktı (polling + rastgele gecikme).
- Dokümanda, ArgoCD'nin Rollback düğmesinin auto-sync açıkken "geri alıp tekrar Git'e döndüğünü" yazdı. Doğrusu: ArgoCD auto-sync açıkken rollback'e izin vermez. Konuşurken fark edip düzelttik.

## Ölçtükten sonra vazgeçtiğim öneri

**Distroless base image.** AI, güvenlik için distroless'ı önerdi: "daha az paket, daha az açık". Trivy ile ölçünce sonuç tersine çıktı: distroless'ta **2 CRITICAL / 17 HIGH**, `temurin-alpine` + `apk upgrade` ile **0 / 0**. Distroless image'ın kendi paketleri eskiydi. Alpine seçildi (ölçüm: `docs/IMAGES.md`).

## Ölçünce yanlış çıkan bir varsayım (AI önerisi değil)

**Throttling'i `top` ile anlamak.** Görev 3'te başlangıç ayarlarında test kırıldığında `kubectl top` CPU'yu limitin çok altında (~140m / 250m) gösteriyordu. İlk akla gelen "darboğaz CPU değil" sonucuydu. cgroup sayaçlarını (`nr_throttled`) okuyunca uygulamanın 100 ms'lik dilimlerde zorla bekletildiği görüldü. Ortalamaya bakan araç yanıltıcıydı.

## Çıkardığım ders

AI'ın en riskli olduğu yer, **güncelliği hızla değişen bilgiler** (sürümler, arşivlenen projeler, değişen ayar adları) ve **ölçmeden söylenen sayılar**. Her ikisinde de korunmanın yolu aynıydı: çalıştır, ölç, karşılaştır.
