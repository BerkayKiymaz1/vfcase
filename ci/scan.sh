#!/usr/bin/env bash
# Kullanım: ci/scan.sh <image:tag>
#
# Trivy politikası (karar ve gerekçe: README "Karar kaydı"):
#   KIRAR      : CRITICAL veya HIGH ve fix'i yayınlanmış (--ignore-unfixed)
#                -> ekip bunu bir base güncellemesi / bağımlılık yükseltmesiyle kapatabilir.
#   RAPORLANIR : fix'i olmayan CRITICAL/HIGH ve MEDIUM -> görünür ama deploy'u durdurmaz;
#                düzeltilemeyen bir şey için tüm teslimatı durdurmak "gate yorgunluğu" yaratır.
#   İSTİSNA    : .trivyignore (CVE + gerekçe + son tarih), PR ile ve güvenlik onayıyla.
source "$(dirname "$0")/lib.sh"
image="$1"

trivy() {
  docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
    -v "$REPO_ROOT:/work" -w /work -v trivy-cache:/root/.cache "$TRIVY_IMAGE" "$@"
}

log "Trivy (rapor): CRITICAL,HIGH,MEDIUM"
trivy image --quiet --scanners vuln --severity CRITICAL,HIGH,MEDIUM --format table "$image"

log "Trivy (gate): fix'i olan CRITICAL/HIGH"
trivy image --quiet --scanners vuln --severity CRITICAL,HIGH --ignore-unfixed \
  --ignorefile .trivyignore --exit-code 1 --format table "$image" \
  || fail "trivy: fix'i yayınlanmış CRITICAL/HIGH zafiyet var"
