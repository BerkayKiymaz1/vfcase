# syntax=docker/dockerfile:1.7
# Uygun imajı bulmak için denemeler yapıldı. Bu yüzden değişken.
ARG RUNTIME_IMAGE=eclipse-temurin:21-jre-alpine

# ---------- build ----------
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src

# Cahce'den alınması için. 
COPY pom.xml .
RUN mvn -B -q dependency:go-offline -DexcludeReactor=true

#Kaynak kodu kopyala ve build al. 4 klasöre aç. 
COPY src ./src
RUN mvn -B -q -o package -DskipTests \
 && java -Djarmode=tools -jar target/orders-api-*.jar extract --layers --launcher --destination /extracted

# ---------- runtime ----------
FROM ${RUNTIME_IMAGE}

WORKDIR /app
# hadolint ignore=DL3017
RUN apk upgrade --no-cache

# Spring Boot katmanları: az değişenden çok değişene doğru.
# Kaynak kod değişince sadece son katman (application) yeniden yazılır.
COPY --from=build /extracted/dependencies/ ./
COPY --from=build /extracted/spring-boot-loader/ ./
COPY --from=build /extracted/snapshot-dependencies/ ./
COPY --from=build /extracted/application/ ./


ENV CACHE_DIR=/app/cache \
    JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError -Djava.io.tmpdir=/tmp"

USER 1001
EXPOSE 8080

ENTRYPOINT ["java", "org.springframework.boot.loader.launch.JarLauncher"]
