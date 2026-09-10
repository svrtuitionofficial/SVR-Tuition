import puppeteer from 'puppeteer';
const url = process.argv[2] || 'https://svr-tuition.vercel.app';
const out = process.argv[3] || 'reports/trace-prod.json';
(async ()=>{
  try {
    const browser = await puppeteer.launch({args:['--no-sandbox','--disable-setuid-sandbox']});
    const page = await browser.newPage();
    await page.tracing.start({path: out, categories:['devtools.timeline','v8']});
    await page.goto(url, {waitUntil: 'networkidle2', timeout: 60000});
    await new Promise((resolve) => setTimeout(resolve, 2500));
    await page.tracing.stop();
    await browser.close();
    console.log('Trace saved to', out);
    process.exit(0);
  } catch (err) {
    console.error('Trace collection failed:', err);
    process.exit(2);
  }
})();
