# AI kullanımı

## Hangi araç, hangi görevde?

Tek araç kullandım: **Claude Code** (masaüstü uygulaması, terminal ve tarayıcı erişimiyle).

| Görev | Nasıl kullandım |
|---|---|
| 1 (Dockerfile'lar), 4 (pipeline) | AI yazdı, ben çalıştırıp sonuçları kontrol ettim. |
| 2 (GitOps) | İlk kurulumu AI yaptı. Sonra cluster'ı silip her adımı kendim çalıştırdım. |
| 3 (performans) | Testleri ve komutları AI yazdı, ben çalıştırdım. Her ölçümden önce sonucu tahmin ettim, sonra AI ile birlikte yorumladık. |
| 5 (dokümanlar) | AI taslak yazdı, ben okuyup kendi dilime göre düzelttim. |


## AI'ın yanıldığı yerler

**1. Pipeline aslında "merkezi" değildi.** Script'leri uygulamanın kendi repo'sundan çalıştırıyordu. Her şey tek repoda olduğu için çalışıyordu. "Bu başka bir repodan gerçekten kullanılabilir mi?" diye sorunca ortaya çıktı: ayrı bir platform repo'suna taşınsa her adım kırılırdı. Script'leri ayrı bir checkout'tan çalışacak şekilde düzelttik ve `ci/` klasörü olmayan bir kopyada denedik (`0b9cd1b`).

**2. Eski veya yanlış kurulum bilgileri.**
- Ingress için ingress-nginx önerdi, ama proje emekliye ayrılmış. Traefik'e geçtim.
- Sealed Secrets'ın Helm adresi yanlıştı.
- Traefik'in yeni sürümünde adı değişmiş bir ayarı eski adıyla yazdı.

Üçünü de kurulum hata verince fark ettim.

**3. Helm, UID'yi bilimsel sayı olarak yazdı.** `runAsUser: 1000750000` render edilince `1.00075e+09` oldu ve Kubernetes kabul etmedi. Şablon doğru görünüyordu. Render çıktısını kubeconform'dan geçirince gördüm.

**4. Rollback script'i merge commit'lerinde çalışmazdı.** Promotion'lar PR merge'ü olarak geliyor ve `git revert` bunlarda `-m 1` ister. Script'in ilk hâlinde yoktu. İlk rollback'i yapmadan hemen önce fark edildi ve düzeltildi.

**5. Eski GitHub Actions sürümleri.** Seçtiği sürümler güncel değildi. CI çıktısındaki uyarıdan fark ettim.

## Ölçtükten sonra vazgeçtiğim öneri

**Distroless base image.** AI güvenlik için distroless'ı önerdi: "daha az paket, daha az açık". Trivy ile ölçünce tersi çıktı: distroless'ta **2 CRITICAL / 17 HIGH**, `temurin-alpine` + `apk upgrade` ile **0 / 0**. Distroless'ın paketleri daha eskiydi. Alpine'i seçtim ([IMAGES.md](IMAGES.md)).

