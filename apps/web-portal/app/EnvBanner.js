'use client';

const colors = { dev: '#2563eb', test: '#d97706', prod: '#dc2626' };

// Ortam adı build sırasında NEXT_PUBLIC_ENV_NAME değişkeninden okunur.
export default function EnvBanner() {
  const env = process.env.NEXT_PUBLIC_ENV_NAME || 'local';
  return (
    <div style={{ background: colors[env] ?? '#4b5563', color: 'white', padding: '0.5rem 1.5rem' }}>
      Ortam: <strong>{env.toUpperCase()}</strong>
    </div>
  );
}