# syntax=docker/dockerfile:1.7
ARG RUNTIME_IMAGE=eclipse-temurin:21-jre-alpine

# ---------- build ----------
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src

# 1) Sadece pom.xml -> bağımlılık katmanı. Kaynak kod değiştiğinde bu katman cache'ten gelir.
COPY pom.xml .
RUN mvn -B -q dependency:go-offline -DexcludeReactor=true

# 2) Kaynak kod -> paket. Testler CI'da ayrı adımda koşuyor.
COPY src ./src
RUN mvn -B -q -o package -DskipTests \
 && java -Djarmode=tools -jar target/orders-api-*.jar extract --layers --launcher --destination /extracted

# ---------- runtime ----------
FROM ${RUNTIME_IMAGE}

WORKDIR /app

# Ölçüm (docs/IMAGES.md): upstream temurin-alpine base'inde fix'i yayınlanmış 12 HIGH CVE var.
# apk upgrade ile 0'a iniyor. Trade-off: build tekrarlanabilirliği biraz azalır (paket sürümleri
# build anına bağlı) -> CI'da Trivy gate'i ve base digest'inin Renovate ile güncellenmesi bunu dengeler.
# hadolint ignore=DL3017
RUN apk upgrade --no-cache

# Spring Boot katmanları: az değişenden çok değişene doğru.
# Kaynak kod değişince sadece son katman (application) yeniden yazılır.
COPY --from=build /extracted/dependencies/ ./
COPY --from=build /extracted/spring-boot-loader/ ./
COPY --from=build /extracted/snapshot-dependencies/ ./
COPY --from=build /extracted/application/ ./

# OpenShift: rastgele UID, GID 0. Dosyalar root:0'a ait ve sadece okunabilir;
# yazılabilir olması gereken yerler (/tmp, CACHE_DIR) runtime'da volume (emptyDir/tmpfs) olarak gelir.
ENV CACHE_DIR=/app/cache \
    JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError -Djava.io.tmpdir=/tmp"

USER 1001
EXPOSE 8080

ENTRYPOINT ["java", "org.springframework.boot.loader.launch.JarLauncher"]
