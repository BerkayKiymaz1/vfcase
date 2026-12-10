/** @type {import('next').NextConfig} */
const nextConfig = {
  // Runtime image'ına sadece çalışması gereken dosyalar (server.js + izlenmiş node_modules) girer.
  output: 'standalone',
};

export default nextConfig;
