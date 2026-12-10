export function formatAmount(amount) {
  return new Intl.NumberFormat('tr-TR', { style: 'currency', currency: 'TRY' }).format(Number(amount));
}

export function statusLabel(status) {
  const labels = { DELIVERED: 'Teslim edildi', SHIPPED: 'Kargoda', PREPARING: 'Hazırlanıyor' };
  return labels[status] ?? status;
}
