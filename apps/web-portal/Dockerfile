# syntax=docker/dockerfile:1.7

# ---------- deps ----------
FROM node:22-alpine AS deps
WORKDIR /src
# Sadece lock dosyası -> bağımlılık katmanı. Kaynak kod değişince cache'ten gelir.
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund

# ---------- build ----------
FROM node:22-alpine AS build
WORKDIR /src
#Next.js'in build sırasında Vercel'e kullanım istatistiği göndermesini kapatıyor.
ENV NEXT_TELEMETRY_DISABLED=1
COPY --from=deps /src/node_modules ./node_modules
COPY . .
RUN npm run build

# ---------- runtime ----------
FROM node:22-alpine
WORKDIR /app

# Runtime'da npm/yarn/corepack gerekmiyor: hem saldırı yüzeyi hem CVE kaynağı.
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
           /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack /opt/yarn* \
           /usr/local/bin/yarn /usr/local/bin/yarnpkg

ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    PORT=8080 \
    HOSTNAME=0.0.0.0

# standalone çıktısı: server.js + sadece gereken node_modules. Static dosyalar ayrıca kopyalanır.
COPY --from=build /src/.next/standalone ./
COPY --from=build /src/.next/static ./.next/static

# Dosyalar root:0 ve salt-okunur; rastgele UID ile çalışır.
USER 1001
EXPOSE 8080

CMD ["node", "server.js"]
