# Görev 1: Container image'lar

Ölçüm ortamı: Windows 11, Docker Desktop 29.10 (14 CPU / 16 GB), BuildKit. Boyutlar `docker image inspect` ile (sıkıştırılmamış).

## Özet

| | orders-api | web-portal |
|---|---|---|
| Runtime base | `eclipse-temurin:21-jre-alpine` + `apk upgrade` | `node:22-alpine` (npm/yarn/corepack silinmiş) |
| Boyut | 343 MB | 313 MB |
| Trivy CRITICAL / HIGH | **0 / 0** | **0 / 0** |
| hadolint | temiz (1 bilinçli `ignore=DL3017`) | temiz |
| İlk (soğuk) build | 137 sn | 30 sn |
| **Sadece kod değişince yeniden build** | **6,8 sn** | **7,5 sn** |
| Kod değişince registry'ye giden katman | 111 kB | 64,7 MB |
| Rastgele UID + salt-okunur | ✅ | ✅ |

## Çalıştırma (rastgele UID + salt-okunur dosya sistemi)

```bash
docker network create vfnet

docker run -d --name oa --network vfnet \
  --user 1000750000:0 --read-only \
  --tmpfs /tmp --tmpfs /app/cache \
  -e ORDERS_DB_PASSWORD=dummy \
  orders-api:dev

docker run -d --name wp --network vfnet -p 8080:8080 \
  --user 1000750000:0 --read-only \
  -e ENV_NAME=prod -e ORDERS_API_URL=http://oa:8080 \
  web-portal:dev
```

### Hangi dizinler yazılabilir olmalı? Deneyerek buldum

| Deneme | Sonuç |
|---|---|
| orders-api, `--read-only`, hiçbir yer yazılabilir değil | ❌ `Unable to create tempDir. java.io.tmpdir is set to /tmp` (Tomcat) |
| orders-api, sadece `--tmpfs /tmp` | ❌ `Cannot write cache to /app/cache: Read-only file system` |
| orders-api, `--tmpfs /tmp --tmpfs /app/cache` | ✅ 2,2 sn'de açıldı, `/api/info` → `cacheWritable: true` |
| web-portal, `--read-only`, hiçbir yer yazılabilir değil | ✅ 60 istek + 404 sayfası, hata yok |

Kubernetes'te bunlar `emptyDir` volume'ü oluyor. web-portal hiçbir yere yazmasa da ona da `/tmp` verdim: ileride geçici dosya yazan bir kütüphane eklenirse sessizce kırılmasın.

## Nasıl yaptım?

**Çok aşamalı build, bağımlılıklar ayrı katmanda.** Önce sadece `pom.xml` / `package-lock.json` kopyalanıp bağımlılıklar indiriliyor, kaynak kod sonra geliyor. Kod değişince bağımlılık katmanı cache'ten geliyor. Bu yüzden yeniden build 6,8 / 7,5 sn.

**orders-api: Spring Boot katmanlı jar.** Jar 4 katmana açılıyor: kütüphaneler (24,7 MB) → ... → bizim kodumuz (111 kB). Kod değişince registry'ye ve node'lara sadece 111 kB gidiyor. Son image'da JDK, Maven ve kaynak kod yok.

**web-portal: Next.js `output: 'standalone'`.** Son image'a sadece `server.js` ve gerçekten kullanılan paketler (61 MB) giriyor; geliştirme paketleri ve kaynak kod yok. npm, yarn ve corepack'i sildim çünkü çalışırken gerekmiyorlar. Bu boyutu küçültmüyor (dosyalar base katmanında duruyor), ama son dosya sisteminde ve Trivy sonucunda yoklar.

**Rastgele UID.** Dosyalar root grubuna (GID 0) ait ve herkes okuyabiliyor. Image'daki `USER 1001` OpenShift'te zaten eziliyor. Image'ın içine hiçbir şey yazılmadığı için `chgrp 0 / chmod g=u` hilesine gerek kalmadı.

**JVM ayarları.**
- `-XX:MaxRAMPercentage=75`: Heap, container limitinin %75'i.
- `-XX:+ExitOnOutOfMemoryError`: Bellek biterse yarı ölü kalmasın, kapansın ve Kubernetes yeniden başlatsın.

Görev 3'te bunları değiştirmedim, çünkü darboğaz bellek değil CPU çıktı.

### Base image seçimi: ölçtüm

orders-api'yi 4 farklı base image ile build edip Trivy ile taradım:

| Base | Boyut | CRITICAL | HIGH |
|---|---|---|---|
| `eclipse-temurin:21-jre-alpine` (olduğu gibi) | 327 MB | 0 | 12 |
| **`eclipse-temurin:21-jre-alpine` + `apk upgrade`** | **343 MB** | **0** | **0** |
| `eclipse-temurin:21-jre` (Ubuntu) | 481 MB | 0 | 4 |
| `gcr.io/distroless/java21-debian12:nonroot` | 295 MB | 2 | 17 |

- Alpine base'inde busybox, openssl ve sqlite için **düzeltmesi yayınlanmış** 12 HIGH açık var. `apk upgrade` hepsini kapatıyor.
- "En güvenlisi distroless" diye bilinir, ama bu ölçümde tutmadı. İçindeki Debian paketleri daha eski.
- **Bedeli:** `apk upgrade` build'i zamana bağlı yapıyor; aynı Dockerfile farklı günlerde farklı paket sürümleri üretebilir. Bu "build once, deploy many"yi bozmuyor, çünkü prod'a dev'deki image'ın aynısı gidiyor. Ama build'in tekrarlanabilirliği azalıyor. Gerçek ortamda base image digest'le sabitlenir, Renovate güncel tutar, CI'daki Trivy de yeni açığı yakalar.
- OpenShift kullanan şirketlerde genelde Red Hat UBI tercih edilir (destek ve sertifika için). Ben ölçüme bakıp alpine'i seçtim.

## Next.js: "build once, deploy many" problemi

**Sorun:** Üstteki ortam bandı (`EnvBanner`) tarayıcıda çalışıyor ve `NEXT_PUBLIC_ENV_NAME`'i okuyordu. Next.js `NEXT_PUBLIC_` ile başlayan değişkenleri **build sırasında** koda sabit olarak yazıyor. Yani image hangi değerle build edildiyse her ortamda o bandı gösteriyor.

**Çözüm:** Değeri build'de değil, çalışma anında sunucuda okumak.
- `app/layout.js` sunucuda çalışıyor. Her istekte `process.env.ENV_NAME`'i okuyup banda parametre olarak veriyor. `NEXT_PUBLIC_` öneki olmadığı için build'e gömülmüyor.
- `layout.js`'e `export const dynamic = 'force-dynamic'` ekledim. Yoksa Next.js layout'u build sırasında bir kere üretip değeri dondururdu.
- `EnvBanner` artık değeri kendisi okumuyor, `env` parametresi alıyor.

**Kanıt:** Aynı `web-portal:dev` image'ı `-e ENV_NAME=dev` ile DEV, `-e ENV_NAME=prod` ile PROD bandı gösterdi.

**Düşündüğüm ama seçmediğim yollar:**

| Yöntem | Neden olmadı |
|---|---|
| Her ortam için ayrı build | Sorunun kendisi bu: dev'de test edilen image prod'a çıkmıyor |
| Container açılınca koddaki değeri `sed` ile değiştirmek | Salt-okunur dosya sisteminde çalışmaz. Ayrıca image'ın içeriği çalışma anında değişmiş olur |
| Tarayıcıdan `/api/config` çağırmak | Fazladan istek, bant ilk anda boş ya da yanlış görünür |
| `window.__ENV` ile sayfaya script gömmek | Çalışır ama güvenlik ayarlarıyla (CSP) çakışır |

**Bu çözümün bedelleri:**
- Layout artık statik olarak cache'lenemiyor. Bu uygulamada ana sayfa zaten her istekte veri çektiği için ek maliyet yok. Çok statik sayfası olan bir uygulamada maliyet olurdu.
- Uygulama kodunda küçük bir değişiklik gerekti. Case bunu tek istisna olarak izin veriyor.
- 300 uygulama için bunu bir kurala çevirdim: **ortama göre değişen bir değer `NEXT_PUBLIC_` olamaz.** Pipeline'daki Semgrep kuralı bunu yakalıyor.
- Değişkenin adını bilerek `ENV_NAME` yaptım. Aynı adı (`NEXT_PUBLIC_ENV_NAME`) sunucuda okumak, build ortamında tanımlıysa yine koda gömülme riskini taşırdı.
