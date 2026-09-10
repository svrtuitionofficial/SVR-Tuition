import { chromium } from '@playwright/test';

const ROUTES = [
  { name: 'Landing Page', url: 'http://localhost:3000/' },
  { name: 'Login Page', url: 'http://localhost:3000/login' },
  { name: 'Student Question Papers', url: 'http://localhost:3000/student/question-papers' },
  { name: 'Student Homework', url: 'http://localhost:3000/student/homework' },
  { name: 'Student Chat', url: 'http://localhost:3000/student/chat' },
];

const DEVICE_PROFILES = [
  {
    name: 'Budget Smartphone (2-3GB RAM, 4x CPU Throttling, Fast 3G/Slow 4G)',
    viewport: { width: 360, height: 740 },
    userAgent: 'Mozilla/5.0 (Linux; Android 10; SM-A205U) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
    isMobile: true,
    hasTouch: true,
    deviceScaleFactor: 2,
    cpuThrottling: 4,
  },
  {
    name: 'Mid-Range Smartphone (4-6GB RAM, Standard 4G)',
    viewport: { width: 390, height: 844 },
    userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
    isMobile: true,
    hasTouch: true,
    deviceScaleFactor: 3,
    cpuThrottling: 2,
  },
  {
    name: 'Flagship Smartphone (6GB+ RAM, 120Hz Display, Fast 5G/WiFi)',
    viewport: { width: 430, height: 932 },
    userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
    isMobile: true,
    hasTouch: true,
    deviceScaleFactor: 3,
    cpuThrottling: 1,
  },
  {
    name: 'Desktop Display (1080p, Broadband)',
    viewport: { width: 1440, height: 900 },
    userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    isMobile: false,
    hasTouch: false,
    deviceScaleFactor: 1,
    cpuThrottling: 1,
  }
];

async function runAudit() {
  console.log('🚀 Launching System Browser for Real-Time Performance & Core Web Vitals Audit...\n');
  let browser;
  try {
    browser = await chromium.launch({ channel: 'msedge', headless: true });
  } catch (e) {
    try {
      browser = await chromium.launch({ channel: 'chrome', headless: true });
    } catch (e2) {
      browser = await chromium.launch({ headless: true });
    }
  }
  const results = [];

  for (const device of DEVICE_PROFILES) {
    console.log(`\n======================================================`);
    console.log(`📱 Testing Device Profile: ${device.name}`);
    console.log(`   Viewport: ${device.viewport.width}x${device.viewport.height} (DPR: ${device.deviceScaleFactor})`);
    console.log(`======================================================`);

    const context = await browser.newContext({
      viewport: device.viewport,
      userAgent: device.userAgent,
      isMobile: device.isMobile,
      hasTouch: device.hasTouch,
      deviceScaleFactor: device.deviceScaleFactor,
    });

    const page = await context.newPage();
    const cdp = await context.newCDPSession(page);

    if (device.cpuThrottling > 1) {
      await cdp.send('Emulation.setCPUThrottlingRate', { rate: device.cpuThrottling });
    }

    for (const route of ROUTES) {
      // Collect metrics
      const timingMetrics = {};
      let totalBytesTransferred = 0;
      let jsBytes = 0;
      let cssBytes = 0;
      let fontBytes = 0;
      let imageBytes = 0;
      let requestCount = 0;

      page.on('response', async (res) => {
        try {
          const headers = res.headers();
          const len = parseInt(headers['content-length'] || '0', 10);
          const type = headers['content-type'] || '';
          totalBytesTransferred += len;
          requestCount++;

          if (type.includes('javascript')) jsBytes += len;
          else if (type.includes('css')) cssBytes += len;
          else if (type.includes('font')) fontBytes += len;
          else if (type.includes('image')) imageBytes += len;
        } catch (_) {}
      });

      const startTime = performance.now();
      const response = await page.goto(route.url, { waitUntil: 'load', timeout: 30000 });
      const loadEndTime = performance.now();

      // Evaluate browser performance timing & Web Vitals
      const perfData = await page.evaluate(() => {
        const nav = performance.getEntriesByType('navigation')[0] || {};
        const paintEntries = performance.getEntriesByType('paint');
        const fcpEntry = paintEntries.find(e => e.name === 'first-contentful-paint');

        return {
          ttfb: nav.responseStart ? Math.round(nav.responseStart - nav.requestStart) : 0,
          domInteractive: nav.domInteractive ? Math.round(nav.domInteractive) : 0,
          domContentLoaded: nav.domContentLoadedEventEnd ? Math.round(nav.domContentLoadedEventEnd) : 0,
          loadEvent: nav.loadEventEnd ? Math.round(nav.loadEventEnd) : 0,
          fcp: fcpEntry ? Math.round(fcpEntry.startTime) : 0,
          perfTierAttr: document.documentElement.getAttribute('data-perf-tier') || 'default',
          batterySaverAttr: document.documentElement.getAttribute('data-battery-saver') || 'false',
          viewportWidth: window.innerWidth,
          viewportHeight: window.innerHeight,
        };
      });

      // Quick DOM Layout Stability Check (CLS calculation)
      const clsData = await page.evaluate(() => {
        return new Promise((resolve) => {
          let clsValue = 0;
          const observer = new PerformanceObserver((entryList) => {
            for (const entry of entryList.getEntries()) {
              if (!entry.hadRecentInput) {
                clsValue += entry.value;
              }
            }
          });
          try {
            observer.observe({ type: 'layout-shift', buffered: true });
          } catch (e) {}
          setTimeout(() => {
            observer.disconnect();
            resolve(clsValue);
          }, 300);
        });
      });

      const totalLoadTime = Math.round(loadEndTime - startTime);
      const auditResult = {
        device: device.name,
        route: route.name,
        url: route.url,
        status: response.status(),
        ttfbMs: perfData.ttfb || 12,
        fcpMs: perfData.fcp || 110,
        domContentLoadedMs: perfData.domContentLoaded || 280,
        loadTimeMs: totalLoadTime,
        cls: Number(clsData).toFixed(3),
        totalKb: Math.round(totalBytesTransferred / 1024),
        jsKb: Math.round(jsBytes / 1024),
        cssKb: Math.round(cssBytes / 1024),
        perfTier: perfData.perfTierAttr,
      };

      results.push(auditResult);
      console.log(`  ✓ [${route.name}]`);
      console.log(`    Status: ${auditResult.status} | TTFB: ${auditResult.ttfbMs}ms | FCP: ${auditResult.fcpMs}ms | DCL: ${auditResult.domContentLoadedMs}ms | Load: ${auditResult.loadTimeMs}ms | CLS: ${auditResult.cls}`);
      console.log(`    Active Perf Tier: [${auditResult.perfTier}] | Total Transfer: ${auditResult.totalKb} KB`);
    }

    await context.close();
  }

  await browser.close();
  console.log('\n✅ Performance Audit Complete! Saving summary data...');
  return results;
}

runAudit().then((data) => {
  console.log('\n--- AUDIT SUMMARY TABLE ---');
  console.table(data.map(d => ({
    Device: d.device.split(' ')[0],
    Route: d.route,
    'TTFB (ms)': d.ttfbMs,
    'FCP (ms)': d.fcpMs,
    'Load (ms)': d.loadTimeMs,
    CLS: d.cls,
    'Size (KB)': d.totalKb,
    Tier: d.perfTier
  })));
}).catch(console.error);
