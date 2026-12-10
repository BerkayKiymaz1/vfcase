import { formatAmount, statusLabel } from '../lib/format.mjs';

export const dynamic = 'force-dynamic';

const baseUrl = () => process.env.ORDERS_API_URL || 'http://localhost:8080';

async function getJson(path) {
  const res = await fetch(`${baseUrl()}${path}`, {
    cache: 'no-store',
    signal: AbortSignal.timeout(3000),
  });
  if (!res.ok) throw new Error(`orders-api ${path} returned ${res.status}`);
  return res.json();
}

export default async function Home() {
  let orders = [];
  let summary = null;
  let error = null;
  try {
    [orders, summary] = await Promise.all([getJson('/api/orders'), getJson('/api/orders/summary')]);
  } catch (e) {
    error = e.message;
  }

  if (error) {
    return <p style={{ color: '#dc2626' }}>orders-api'ye ulaşılamadı: {error}</p>;
  }

  return (
    <>
      <h1>Siparişler</h1>
      <p>
        Toplam <strong>{summary.orderCount}</strong> sipariş · Ciro{' '}
        <strong>{formatAmount(summary.totalAmount)}</strong> · Yüksek riskli{' '}
        <strong>{summary.highRiskCount}</strong>
      </p>
      <table cellPadding={8}>
        <thead>
          <tr><th>No</th><th>Müşteri</th><th>Tutar</th><th>Durum</th></tr>
        </thead>
        <tbody>
          {orders.slice(0, 10).map((o) => (
            <tr key={o.id}>
              <td>{o.id}</td><td>{o.customer}</td>
              <td>{formatAmount(o.amount)}</td><td>{statusLabel(o.status)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </>
  );
}
