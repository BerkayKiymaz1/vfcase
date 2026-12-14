# Yük testleri (k6)

Testler cluster'ın içinde, `loadtest` namespace'inde bir Kubernetes Job olarak koşuyor. Neden içeride, sonuçlar ve yorumlar: [docs/PERFORMANCE.md](../docs/PERFORMANCE.md).

| Script | Ne yapar | SLO eşikleri |
|---|---|---|
| `smoke.js` | 1 kullanıcı, 30 sn. Sistem ayakta ve sayfada siparişler görünüyor mu? | başarı ≥ %99, p95 < 500 ms |
| `load.js` | Sabit hız: `RATE` istek/sn, `DURATION` boyunca (varsayılan 10 RPS, 2 dk) | başarı ≥ %99, p95 < 500 ms, atlanan istek = 0 |
| `stress.js` | 5'ten 50 RPS'e 5 dakikada artan yük. SLO bozulunca durur (`abortOnFail`) | aynı |
| `spike.js` | 60 sn 10 RPS → 3 dk 30 RPS → 60 sn 10 RPS. Eşikler aşama aşama | aynı, her aşama için ayrı |

**Başarılı istek** = HTTP 200 **ve** sayfada `ORD-1001` var. web-portal, orders-api'ye ulaşamayınca da 200 dönüyor ama siparişleri göstermiyor; sadece 200'e bakmak bu hatayı gizler.

Bütün testler hedef olarak `http://web-portal.prod.svc.cluster.local:8080/` kullanır.

## Çalıştırma (repo kökünden, PowerShell)

1) Script'leri cluster'a yükle (script değişince tekrar):

```powershell
kubectl create configmap k6-scripts -n loadtest --from-file=perf/ --dry-run=client -o yaml | kubectl apply -f -
```

2) Testi başlat ve sonucunu izle (`smoke` yerine `load`, `stress` veya `spike` yazılabilir):

```powershell
kubectl delete job k6-smoke -n loadtest --ignore-not-found; kubectl apply -f perf/k8s/smoke-job.yaml
```

```powershell
kubectl logs -n loadtest -f job/k6-smoke
```

Sonuçta eşiklerin yanında ✓ (geçti) veya ✗ (kaldı) görünür. Eşik kalırsa Job `Failed` olur.

3) Load testini farklı hız ve sürede koşmak (dosyayı değiştirmeden; örnek 15 RPS, 8 dk):

```powershell
kubectl delete job k6-load -n loadtest --ignore-not-found; (Get-Content perf\k8s\load-job.yaml -Raw) -replace 'value: "\d+"', "value: `"15`"`n            - name: DURATION`n              value: `"8m`"" | kubectl apply -f -
```

## Ölçüm kuralları (Görev 3'te öğrendiklerim)

- **Önce ısıt.** Ölçmeden önce 2 dk 10 RPS load koş. Yeni açılmış Java pod'u ilk dakikalarda yavaş, ısıtmadan alınan sonuç geçersiz.
- **Aynı koşullarda karşılaştır.** Önce/sonra ölçümünde pod sayısı aynı olmalı (`kubectl get hpa -n prod`).
- **CPU'ya `top` ile değil, throttling ile bak:**

```powershell
kubectl exec -n prod deploy/orders-api -- cat /sys/fs/cgroup/cpu.stat
```

`nr_throttled / nr_periods` oranı, pod'un CPU limitine ne sıklıkla takıldığını gösterir. Testten önce ve sonra bakıp farkı alın.
