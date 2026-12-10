import EnvBanner from './EnvBanner';

export const metadata = { title: 'Web Portal' };

export default function RootLayout({ children }) {
  return (
    <html lang="tr">
      <body style={{ fontFamily: 'system-ui, sans-serif', margin: 0 }}>
        <EnvBanner />
        <main style={{ padding: '1.5rem' }}>{children}</main>
      </body>
    </html>
  );
}