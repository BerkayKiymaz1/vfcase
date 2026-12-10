# Container Image'ları

Ölçüm ortamı: Windows 11, Docker Desktop 29.10 (14 CPU / 16 GB), BuildKit. Boyutlar `docker image inspect` (sıkıştırılmamış).

## Özet

| | orders-api | web-portal |
|---|---|---|
| Runtime base | `eclipse-temurin:21-jre-alpine` + `apk upgrade` | `node:22-alpine` (npm/yarn/corepack silinmiş) |
| Boyut | 343 MB | 313 MB |
| Trivy CRITICAL / HIGH | **0 / 0** | **0 / 0** |
| hadolint | temiz (1 bilinçli `ignore=DL3017`) | temiz |
| Soğuk build | 137 sn | 30 sn |
| **Sadece kaynak kod değişince rebuild** | **6,8 sn** | **7,5 sn** |
| Kod değişince push edilen katman | 111 kB (`application/`) | 64,7 MB (`standalone/`) |
| Rastgele UID + read-only | ✅ | ✅ |

## Çalıştırma (rastgele UID + salt-okunur kök FS)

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

### Hangi dizinler yazılabilir olmalı? (deneyle bulundu)

| Deneme | Sonuç |
|---|---|
| orders-api, `--read-only`, hiç tmpfs yok | ❌ `Unable to create tempDir. java.io.tmpdir is set to /tmp` (Tomcat) |
| orders-api, `--tmpfs /tmp` | ❌ `Cannot write cache to /app/cache: Read-only file system` (CacheWarmer) |
| orders-api, `--tmpfs /tmp --tmpfs /app/cache` | ✅ 2,2 sn'de açıldı, `/api/info` → `cacheWritable: true` |
| web-portal, `--read-only`, hiç tmpfs yok | ✅ 60 istek + 404 sayfası, log'da EROFS/EACCES yok |

Kubernetes'te bunlar `emptyDir` volume'leri olur. web-portal'a da güvenlik payı olarak `/tmp` emptyDir'i verilecek (Node `os.tmpdir()` kullanan bir kütüphane eklenirse sessizce kırılmasın).

## Tasarım kararları

**Multi-stage + bağımlılık katmanı ayrı.** Önce sadece `pom.xml` / `package-lock.json` kopyalanıp bağımlılıklar indiriliyor, kaynak kod sonra geliyor. Kod değişince bağımlılık katmanı cache'ten geliyor (ölçülen: 6,8 / 7,5 sn).

**orders-api: Spring Boot layered jar.** `jarmode=tools extract --layers` ile jar 4 katmana açılıyor (dependencies 24,7 MB → application 111 kB). Kod değişince registry'ye sadece 111 kB gidiyor, node'lar da sadece onu çekiyor. Runtime'da JDK, Maven, kaynak kod yok.

**web-portal: `output: 'standalone'`.** Runtime'a sadece `server.js` + Next'in izlediği `node_modules` (61 MB) giriyor; devDependency ve kaynak yok. npm/yarn/corepack runtime'da gereksiz olduğu için siliniyor (not: base katmanında durdukları için boyutu küçültmüyor, ama son dosya sisteminde ve Trivy sonucunda yoklar).

**Rastgele UID.** Dosyalar root:0'a ait ve herkes tarafından okunabilir; image'ın `USER 1001` değeri OpenShift'te zaten ezilir. Hiçbir şey image içine yazmadığı için `chgrp 0 / chmod g=u` hilesine gerek kalmadı.

**JVM.** `-XX:MaxRAMPercentage=75` (heap container limitine göre), `-XX:+ExitOnOutOfMemoryError` (OOM'da yarı ölü kalmak yerine çıkıp yeniden başlasın). Ayarlar Görev 3'te ölçülerek değiştirilecek.

### Base image seçimi — ölçüm

orders-api için 4 runtime base aynı uygulamayla build edilip taranarak karşılaştırıldı:

| Base | Boyut | CRITICAL | HIGH |
|---|---|---|---|
| `eclipse-temurin:21-jre-alpine` (olduğu gibi) | 327 MB | 0 | 12 |
| **`eclipse-temurin:21-jre-alpine` + `apk upgrade`** | **343 MB** | **0** | **0** |
| `eclipse-temurin:21-jre` (Ubuntu) | 481 MB | 0 | 4 |
| `gcr.io/distroless/java21-debian12:nonroot` | 295 MB | 2 | 17 |

- Upstream alpine image'ında (alpine 3.24.4) busybox, openssl ve sqlite-libs için **fix'i yayınlanmış** 12 HIGH CVE var. `apk upgrade` hepsini kapatıyor.
- "En güvenlisi distroless" genel kabulü bu ölçümde tutmadı: debian12 paketleri daha geride.
- **Trade-off:** `apk upgrade` build'i zamana bağlı yapıyor (aynı Dockerfile farklı günlerde farklı paket sürümleri üretebilir). Bu "build once, deploy many"yi bozmaz (promote edilen image digest'i sabit), ama build'in tekrarlanabilirliğini azaltır. Prod'da: base digest'le sabitlenir, Renovate güncel tutar, CI'daki Trivy gate'i yeni CVE'yi yakalar.
- OpenShift'te kurumsal tercih çoğunlukla Red Hat UBI olur (destek + sertifikasyon); burada ölçüme dayanarak alpine seçildi.

## Next.js "build once, deploy many" problemi

**Sorun:** `EnvBanner` bir client component ve `process.env.NEXT_PUBLIC_ENV_NAME` okuyor. Next.js `NEXT_PUBLIC_*` değerlerini build sırasında JS bundle'ına gömer; aynı image her ortamda aynı bandı gösterir.

**Çözüm:** Değer runtime'da server'da okunuyor:
- `app/layout.js` (server component) her istekte `process.env.ENV_NAME` okuyup `EnvBanner`'a **prop** olarak geçiriyor. `NEXT_PUBLIC_` öneki olmayan değişkenler build'e gömülmez.
- `layout.js`'e `export const dynamic = 'force-dynamic'` eklendi; layout build sırasında statik olarak render edilip değeri dondurmasın.
- `EnvBanner` artık `env` prop'u alıyor.

**Kanıt:** Aynı `web-portal:dev` image'ı `-e ENV_NAME=dev` ile `DEV`, `-e ENV_NAME=prod` ile `PROD` bandı gösterdi.

**Değerlendirilen alternatifler:**

| Yöntem | Neden seçilmedi |
|---|---|
| Ortam başına ayrı build | Problemin kendisi: dev'de test edilen image prod'a çıkmıyor. |
| Container açılışında `sed` ile bundle'daki placeholder'ı değiştirmek | `readOnlyRootFilesystem` ile çalışmaz; image içeriğini runtime'da değiştirmek denetlenebilirliği bozar. |
| `/api/config` endpoint'i + client'ta fetch | Ekstra istek, ilk render'da bant boş/yanlış görünür (flash). |
| `window.__ENV` inline script | Çalışır ama CSP ile çakışır, global state. |

**Seçilen çözümün trade-off'ları:**
- Layout statik olarak cache'lenemez. Bu uygulamada ana sayfa zaten `force-dynamic` olduğu için ek maliyet yok; statik sayfası çok olan bir uygulamada bu bir maliyet olur.
- Uygulama kodunda küçük bir değişiklik gerektirdi (case'in izin verdiği tek istisna). 300 uygulamada platform kuralı: **"ortama göre değişen hiçbir şey `NEXT_PUBLIC_` olmaz"**. Bunu CI'da bir Semgrep kuralı ile zorlamak mümkün.
- Değişken adı `NEXT_PUBLIC_ENV_NAME`'den `ENV_NAME`'e değişti. Bilerek yapıldı: aynı adı server'da okumak, build ortamında tanımlıysa yine gömülme riskini taşır.
