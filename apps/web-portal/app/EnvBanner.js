'use client';

const colors = { dev: '#2563eb', test: '#d97706', prod: '#dc2626' };

// Ortam adı artık build sırasında gömülmüyor: layout (server component) her istekte
// runtime'daki ENV_NAME değişkenini okuyup prop olarak geçiriyor. Böylece aynı image
// dev'de DEV, prod'da PROD gösterir ("build once, deploy many").
export default function EnvBanner({ env = 'local' }) {
  return (
    <div style={{ background: colors[env] ?? '#4b5563', color: 'white', padding: '0.5rem 1.5rem' }}>
      Ortam: <strong>{env.toUpperCase()}</strong>
    </div>
  );
}
