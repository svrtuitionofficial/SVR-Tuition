const fs = require('fs');
const https = require('https');
const { URL } = require('url');

const base = 'https://svr-tuition.vercel.app';

function get(u) {
  return new Promise((resolve, reject) => {
    https.get(u, (res) => {
      let b = '';
      res.on('data', (d) => (b += d));
      res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, body: b, url: u }));
    }).on('error', reject);
  });
}

(async () => {
  const result = { baseUrl: base, checkedAt: new Date().toISOString() };

  const home = await get(base + '/');
  result.home = { status: home.status, contentType: home.headers['content-type'] || null };

  const html = home.body || '';
  const m = html.match(/<link[^>]+rel=["']manifest["'][^>]*href=["']([^"']+)["']/i);
  const manifestHref = m ? m[1] : null;
  result.manifestLink = manifestHref;

  if (manifestHref) {
    const manifestUrl = new URL(manifestHref, base).toString();
    const manifestRes = await get(manifestUrl);
    result.manifest = { url: manifestUrl, status: manifestRes.status };
    if (manifestRes.status === 200) {
      const mj = JSON.parse(manifestRes.body);
      result.manifest.fields = {
        name: !!mj.name,
        short_name: !!mj.short_name,
        start_url: mj.start_url ?? null,
        display: mj.display ?? null,
        theme_color: mj.theme_color ?? null,
        background_color: mj.background_color ?? null,
        icons: Array.isArray(mj.icons) ? mj.icons.length : 0
      };
      if (Array.isArray(mj.icons)) {
        const sizes = mj.icons.map((i) => i.sizes || '').join(' ');
        result.manifest.has192 = /192x192/.test(sizes);
        result.manifest.has512 = /512x512/.test(sizes);
      }
    }
  }

  const sw = await get(base + '/sw.js');
  result.serviceWorker = {
    url: base + '/sw.js',
    status: sw.status,
    contentType: sw.headers['content-type'] || null,
    size: (sw.body || '').length
  };

  const offline = await get(base + '/offline');
  result.offlineRoute = { url: base + '/offline', status: offline.status };

  fs.mkdirSync('reports', { recursive: true });
  fs.writeFileSync('reports/pwa-production-check.json', JSON.stringify(result, null, 2));
  console.log(JSON.stringify(result));
})();
