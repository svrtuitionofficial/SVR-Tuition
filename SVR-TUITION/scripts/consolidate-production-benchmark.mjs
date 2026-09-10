import fs from 'node:fs';
import path from 'node:path';

const seriesDir = process.argv[2] ?? 'reports/series';
const pwaCheckPath = process.argv[3] ?? 'reports/pwa-production-check.json';
const outJson = process.argv[4] ?? 'reports/perf-production-consolidated.json';
const outMd = process.argv[5] ?? 'reports/perf-production-consolidated.md';

function readJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function median(values) {
  if (!values.length) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid];
}

function avg(values) {
  if (!values.length) return null;
  return values.reduce((sum, value) => sum + value, 0) / values.length;
}

function fmtMs(value) {
  return typeof value === 'number' ? `${Math.round(value)} ms` : 'n/a';
}

function grade(score) {
  if (score >= 90) return 'A';
  if (score >= 80) return 'B';
  if (score >= 70) return 'C';
  if (score >= 60) return 'D';
  return 'E';
}

const files = fs
  .readdirSync(seriesDir)
  .filter((file) => file.endsWith('.json'))
  .sort();

const runs = files.map((file) => {
  const json = readJson(path.join(seriesDir, file));
  const audits = json.audits ?? {};
  const categories = json.categories ?? {};

  return {
    file,
    requestedUrl: json.requestedUrl ?? null,
    finalUrl: json.finalDisplayedUrl ?? json.finalUrl ?? null,
    scores: {
      performance: Math.round((categories.performance?.score ?? 0) * 100),
      accessibility: Math.round((categories.accessibility?.score ?? 0) * 100),
      bestPractices: Math.round((categories['best-practices']?.score ?? 0) * 100),
      seo: Math.round((categories.seo?.score ?? 0) * 100),
    },
    metrics: {
      fcpMs: audits['first-contentful-paint']?.numericValue ?? null,
      lcpMs: audits['largest-contentful-paint']?.numericValue ?? null,
      ttiMs: audits.interactive?.numericValue ?? null,
      tbtMs: audits['total-blocking-time']?.numericValue ?? null,
      speedIndexMs: audits['speed-index']?.numericValue ?? null,
      cls: audits['cumulative-layout-shift']?.numericValue ?? null,
    },
  };
});

const perfScores = runs.map((run) => run.scores.performance).filter((v) => typeof v === 'number');
const fcpValues = runs.map((run) => run.metrics.fcpMs).filter((v) => typeof v === 'number');
const lcpValues = runs.map((run) => run.metrics.lcpMs).filter((v) => typeof v === 'number');
const ttiValues = runs.map((run) => run.metrics.ttiMs).filter((v) => typeof v === 'number');
const tbtValues = runs.map((run) => run.metrics.tbtMs).filter((v) => typeof v === 'number');
const siValues = runs.map((run) => run.metrics.speedIndexMs).filter((v) => typeof v === 'number');
const clsValues = runs.map((run) => run.metrics.cls).filter((v) => typeof v === 'number');

const stable = {
  runCount: runs.length,
  performanceMedian: median(perfScores),
  performanceAverage: avg(perfScores),
  fcpMedianMs: median(fcpValues),
  lcpMedianMs: median(lcpValues),
  ttiMedianMs: median(ttiValues),
  tbtMedianMs: median(tbtValues),
  speedIndexMedianMs: median(siValues),
  clsMedian: median(clsValues),
};

const pwa = fs.existsSync(pwaCheckPath) ? readJson(pwaCheckPath) : null;

const pwaChecklist = {
  manifestLinked: Boolean(pwa?.manifestLink),
  manifestReachable: (pwa?.manifest?.status ?? 0) === 200,
  serviceWorkerReachable: (pwa?.serviceWorker?.status ?? 0) === 200,
  hasDisplayStandalone: pwa?.manifest?.fields?.display === 'standalone',
  hasStartUrl: typeof pwa?.manifest?.fields?.start_url === 'string' && pwa.manifest.fields.start_url.length > 0,
  hasIcon192: Boolean(pwa?.manifest?.has192),
  hasIcon512: Boolean(pwa?.manifest?.has512),
  offlineRouteUsable: (pwa?.offlineRoute?.status ?? 0) === 200,
};

const pwaChecks = Object.values(pwaChecklist);
const pwaPassRatio = pwaChecks.length
  ? pwaChecks.filter(Boolean).length / pwaChecks.length
  : 0;
const pwaScore = Math.round(pwaPassRatio * 100);

const compositeScore = Math.round((stable.performanceMedian ?? 0) * 0.7 + pwaScore * 0.3);
const compositeGrade = grade(compositeScore);

const findings = [];
if ((stable.lcpMedianMs ?? 0) > 2500) {
  findings.push('LCP median is above 2.5s target; prioritize above-the-fold media optimization and critical render path trimming.');
}
if ((stable.tbtMedianMs ?? 0) > 200) {
  findings.push('TBT median exceeds 200ms; reduce synchronous main-thread work and defer non-critical JS.');
}
if (!pwaChecklist.offlineRouteUsable) {
  findings.push('Offline route did not return 200 in production check; verify offline fallback behavior and route handling.');
}
if (!findings.length) {
  findings.push('Production profile is stable; keep Lighthouse CI budgets to guard against regressions.');
}

const output = {
  generatedAt: new Date().toISOString(),
  targetUrl: runs[0]?.finalUrl ?? runs[0]?.requestedUrl ?? 'https://svr-tuition.vercel.app',
  stable,
  pwa: {
    source: pwaCheckPath,
    checklist: pwaChecklist,
    score: pwaScore,
  },
  composite: {
    score: compositeScore,
    grade: compositeGrade,
    formula: '0.7 * performanceMedian + 0.3 * pwaScore',
  },
  runs,
  findings,
};

fs.mkdirSync(path.dirname(outJson), { recursive: true });
fs.writeFileSync(outJson, `${JSON.stringify(output, null, 2)}\n`, 'utf8');

const md = [
  '# Production Consolidated Benchmark',
  '',
  `- Generated: ${output.generatedAt}`,
  `- Target URL: ${output.targetUrl}`,
  '',
  '## Composite',
  '',
  `- Score: ${output.composite.score}/100 (Grade ${output.composite.grade})`,
  `- Formula: ${output.composite.formula}`,
  '',
  '## Lighthouse Stability (3 runs)',
  '',
  `- Performance median: ${stable.performanceMedian ?? 'n/a'}`,
  `- Performance average: ${typeof stable.performanceAverage === 'number' ? stable.performanceAverage.toFixed(1) : 'n/a'}`,
  `- FCP median: ${fmtMs(stable.fcpMedianMs)}`,
  `- LCP median: ${fmtMs(stable.lcpMedianMs)}`,
  `- TTI median: ${fmtMs(stable.ttiMedianMs)}`,
  `- TBT median: ${fmtMs(stable.tbtMedianMs)}`,
  `- Speed Index median: ${fmtMs(stable.speedIndexMedianMs)}`,
  `- CLS median: ${typeof stable.clsMedian === 'number' ? stable.clsMedian.toFixed(3) : 'n/a'}`,
  '',
  '## PWA Checklist',
  '',
  `- Manifest linked: ${pwaChecklist.manifestLinked ? 'yes' : 'no'}`,
  `- Manifest reachable: ${pwaChecklist.manifestReachable ? 'yes' : 'no'}`,
  `- Service worker reachable: ${pwaChecklist.serviceWorkerReachable ? 'yes' : 'no'}`,
  `- Standalone display: ${pwaChecklist.hasDisplayStandalone ? 'yes' : 'no'}`,
  `- Start URL present: ${pwaChecklist.hasStartUrl ? 'yes' : 'no'}`,
  `- Icon 192x192 present: ${pwaChecklist.hasIcon192 ? 'yes' : 'no'}`,
  `- Icon 512x512 present: ${pwaChecklist.hasIcon512 ? 'yes' : 'no'}`,
  `- Offline route usable (200): ${pwaChecklist.offlineRouteUsable ? 'yes' : 'no'}`,
  `- PWA checklist score: ${pwaScore}/100`,
  '',
  '## Per-Run Metrics',
  '',
  '| Run | Perf | FCP | LCP | TTI | TBT | SI | CLS |',
  '|---|---:|---:|---:|---:|---:|---:|---:|',
  ...runs.map(
    (run, index) =>
      `| ${index + 1} (${run.file}) | ${run.scores.performance} | ${Math.round(run.metrics.fcpMs ?? 0)} | ${Math.round(run.metrics.lcpMs ?? 0)} | ${Math.round(run.metrics.ttiMs ?? 0)} | ${Math.round(run.metrics.tbtMs ?? 0)} | ${Math.round(run.metrics.speedIndexMs ?? 0)} | ${(run.metrics.cls ?? 0).toFixed(3)} |`
  ),
  '',
  '## Findings',
  '',
  ...findings.map((finding, index) => `${index + 1}. ${finding}`),
  '',
].join('\n');

fs.writeFileSync(outMd, md, 'utf8');

console.log(`Composite: ${output.composite.score}/100 (${output.composite.grade})`);
console.log(`Stability median perf: ${stable.performanceMedian}`);
console.log(`PWA checklist score: ${pwaScore}`);
console.log(`Wrote: ${outJson}`);
console.log(`Wrote: ${outMd}`);
