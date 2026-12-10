import EnvBanner from './EnvBanner';

export const metadata = { title: 'Web Portal' };

// Layout her istekte render edilsin ki ENV_NAME build'de değil runtime'da okunsun.
export const dynamic = 'force-dynamic';

export default function RootLayout({ children }) {
  // NEXT_PUBLIC_ olmayan değişkenler build'e gömülmez; server'da runtime'da okunur.
  const env = process.env.ENV_NAME || 'local';
  return (
    <html lang="tr">
      <body style={{ fontFamily: 'system-ui, sans-serif', margin: 0 }}>
        <EnvBanner env={env} />
        <main style={{ padding: '1.5rem' }}>{children}</main>
      </body>
    </html>
  );
}
