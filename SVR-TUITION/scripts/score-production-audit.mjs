import fs from 'node:fs';
import path from 'node:path';

const lighthousePath = process.argv[2] ?? 'reports/lighthouse-prod.json';
const tracePath = process.argv[3] ?? 'reports/puppeteer-prod-trace.json';
const jsonOutPath = process.argv[4] ?? 'reports/perf-score-prod.json';
const markdownOutPath = process.argv[5] ?? 'reports/perf-score-prod.md';

function readJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function clamp(value, min, max) {
  return Math.max(min, Math.min(max, value));
}

function average(values) {
  if (!values.length) return null;
  return values.reduce((sum, value) => sum + value, 0) / values.length;
}

function toPercent(score) {
  return typeof score === 'number' ? Math.round(score * 100) : null;
}

function formatMs(value) {
  return typeof value === 'number' ? `${Math.round(value)} ms` : 'n/a';
}

function formatScore(value) {
  return typeof value === 'number' ? `${value}/100` : 'n/a';
}

function gradeFromScore(score) {
  if (score >= 90) return 'A';
  if (score >= 80) return 'B';
  if (score >= 70) return 'C';
  if (score >= 60) return 'D';
  return 'E';
}

function analyzeCpuTrace(traceJson) {
  const traceEvents = Array.isArray(traceJson?.traceEvents) ? traceJson.traceEvents : [];
  const durationEvents = traceEvents.filter(
    (event) =>
      event &&
      event.ph === 'X' &&
      typeof event.pid === 'number' &&
      typeof event.tid === 'number' &&
      typeof event.ts === 'number' &&
      typeof event.dur === 'number'
  );

  const taskEvents = durationEvents.filter((event) => event.name === 'Task');
  const fallbackEventNames = new Set([
    'FunctionCall',
    'EvaluateScript',
    'EventDispatch',
    'UpdateLayoutTree',
    'Layout',
    'PrePaint',
    'Paint',
    'CommitLoad',
    'AnimationFrame::Render',
    'AnimationFrame::StyleAndLayout',
    'v8.run',
    'v8.compile',
    'v8.callFunction',
  ]);
  const timelineEvents = durationEvents.filter((event) => {
    if (fallbackEventNames.has(event.name)) return true;
    const category = typeof event.cat === 'string' ? event.cat : '';
    return (category.includes('devtools.timeline') || category.includes('v8')) && event.dur > 1000;
  });
  const candidateEvents = taskEvents.length ? taskEvents : timelineEvents;
  const source = taskEvents.length ? 'Task events' : 'timeline/v8 events';

  if (!candidateEvents.length) {
    return {
      available: false,
      reason: 'No usable duration events found in trace.',
    };
  }

  const durationByThread = new Map();
  for (const event of candidateEvents) {
    const key = `${event.pid}:${event.tid}`;
    const totalDuration = durationByThread.get(key) ?? 0;
    durationByThread.set(key, totalDuration + event.dur);
  }

  let mainThreadKey = null;
  let maxDuration = -1;
  for (const [key, duration] of durationByThread.entries()) {
    if (duration > maxDuration) {
      maxDuration = duration;
      mainThreadKey = key;
    }
  }

  if (!mainThreadKey) {
    return {
      available: false,
      reason: 'Unable to determine dominant thread from trace.',
    };
  }

  const mainThreadEvents = candidateEvents.filter((event) => `${event.pid}:${event.tid}` === mainThreadKey);
  const startTs = Math.min(...mainThreadEvents.map((event) => event.ts));
  const endTs = Math.max(...mainThreadEvents.map((event) => event.ts + event.dur));

  const windowMs = (endTs - startTs) / 1000;
  const busyMs = mainThreadEvents.reduce((sum, event) => sum + event.dur, 0) / 1000;
  const busyPercent = windowMs > 0 ? clamp((busyMs / windowMs) * 100, 0, 100) : null;
  const longTaskCount = mainThreadEvents.filter((event) => event.dur > 50000).length;
  const maxTaskMs = Math.max(...mainThreadEvents.map((event) => event.dur)) / 1000;

  return {
    available: true,
    source,
    mainThread: mainThreadKey,
    taskCount: mainThreadEvents.length,
    windowMs: Math.round(windowMs),
    busyMs: Math.round(busyMs),
    busyPercent: typeof busyPercent === 'number' ? Number(busyPercent.toFixed(1)) : null,
    longTaskCount,
    maxTaskMs: Number(maxTaskMs.toFixed(1)),
  };
}

const lighthouse = readJson(lighthousePath);
const trace = readJson(tracePath);

const audits = lighthouse.audits ?? {};
const categories = lighthouse.categories ?? {};

const performanceScore = toPercent(categories.performance?.score);
const accessibilityScore = toPercent(categories.accessibility?.score);
const bestPracticesScore = toPercent(categories['best-practices']?.score);
const seoScore = toPercent(categories.seo?.score);

const metrics = {
  firstContentfulPaintMs: audits['first-contentful-paint']?.numericValue ?? null,
  largestContentfulPaintMs: audits['largest-contentful-paint']?.numericValue ?? null,
  speedIndexMs: audits['speed-index']?.numericValue ?? null,
  timeToInteractiveMs: audits.interactive?.numericValue ?? null,
  totalBlockingTimeMs: audits['total-blocking-time']?.numericValue ?? null,
  cumulativeLayoutShift: audits['cumulative-layout-shift']?.numericValue ?? null,
};

const uxMetricAuditIds = [
  'first-contentful-paint',
  'largest-contentful-paint',
  'speed-index',
  'interactive',
  'total-blocking-time',
  'cumulative-layout-shift',
];
const uxInputs = uxMetricAuditIds
  .map((auditId) => audits[auditId]?.score)
  .filter((value) => typeof value === 'number');
const uxScore = uxInputs.length ? Math.round(average(uxInputs) * 100) : null;

const pwaAuditIds = [
  'service-worker',
  'works-offline',
  'installable-manifest',
  'offline-start-url',
  'apple-touch-icon',
  'maskable-icon',
];
const pwaInputs = pwaAuditIds
  .map((auditId) => audits[auditId]?.score)
  .filter((value) => typeof value === 'number');
const pwaMeasured = pwaInputs.length > 0;
const pwaReadinessScore = pwaMeasured ? Math.round(average(pwaInputs) * 100) : null;

const cpuTrace = analyzeCpuTrace(trace);
let cpuScore = 0;
if (cpuTrace.available && typeof cpuTrace.busyPercent === 'number') {
  cpuScore = Math.round(clamp(100 - cpuTrace.busyPercent * 0.9 - cpuTrace.longTaskCount * 1.5, 0, 100));
} else if (typeof audits['total-blocking-time']?.score === 'number') {
  cpuScore = Math.round(audits['total-blocking-time'].score * 100);
}

const scoringDimensions = [
  { key: 'performance', label: 'Performance (Lighthouse)', score: performanceScore, baseWeight: 0.5 },
  { key: 'cpu', label: 'CPU (Puppeteer trace)', score: cpuScore, baseWeight: 0.2 },
  { key: 'ux', label: 'UX Metrics Blend', score: uxScore, baseWeight: 0.2 },
  { key: 'pwa', label: 'PWA Readiness', score: pwaReadinessScore, baseWeight: 0.1 },
];

const enabledWeightTotal = scoringDimensions.reduce(
  (sum, item) => sum + (typeof item.score === 'number' ? item.baseWeight : 0),
  0
);

const weightedBreakdown = scoringDimensions.map((item) => {
  const measured = typeof item.score === 'number' && enabledWeightTotal > 0;
  const effectiveWeight = measured ? item.baseWeight / enabledWeightTotal : 0;
  return {
    ...item,
    measured,
    effectiveWeight: Number(effectiveWeight.toFixed(4)),
    weighted: Number(((item.score ?? 0) * effectiveWeight).toFixed(2)),
  };
});

const overallScore = Math.round(weightedBreakdown.reduce((sum, item) => sum + item.weighted, 0));
const grade = gradeFromScore(overallScore);

const topOpportunities = Object.entries(audits)
  .filter(([, audit]) => audit?.details?.type === 'opportunity' && typeof audit.numericValue === 'number')
  .map(([id, audit]) => ({
    id,
    title: audit.title,
    estimatedSavingsMs: Math.round(audit.numericValue),
    score: toPercent(audit.score),
  }))
  .sort((a, b) => b.estimatedSavingsMs - a.estimatedSavingsMs)
  .slice(0, 5);

const recommendations = [];
if (typeof metrics.largestContentfulPaintMs === 'number' && metrics.largestContentfulPaintMs > 2500) {
  recommendations.push('Reduce LCP by optimizing hero image delivery (next/image priority, width-specific srcset, and CDN compression).');
}
if (typeof metrics.totalBlockingTimeMs === 'number' && metrics.totalBlockingTimeMs > 200) {
  recommendations.push('Lower main-thread blocking by deferring non-critical scripts and reducing client component hydration on initial route.');
}
if (typeof metrics.cumulativeLayoutShift === 'number' && metrics.cumulativeLayoutShift > 0.1) {
  recommendations.push('Improve visual stability by reserving media/layout space and avoiding late style/font swaps.');
}
if (cpuTrace.available && typeof cpuTrace.busyPercent === 'number' && cpuTrace.busyPercent > 65) {
  recommendations.push('Main thread is highly busy during load; split heavy UI work and move expensive logic off initial render path.');
}
if (typeof pwaReadinessScore === 'number' && pwaReadinessScore < 70) {
  recommendations.push('Increase PWA readiness by validating service worker scope, offline fallback behavior, and installability audits.');
}
if (!recommendations.length) {
  recommendations.push('Current profile is healthy; keep monitoring regressions in CI with Lighthouse budgets and route-level tracing.');
}

const result = {
  generatedAt: new Date().toISOString(),
  targetUrl: lighthouse.finalDisplayedUrl ?? lighthouse.finalUrl ?? lighthouse.requestedUrl ?? 'unknown',
  inputs: {
    lighthousePath,
    tracePath,
  },
  categoryScores: {
    performance: performanceScore,
    accessibility: accessibilityScore,
    bestPractices: bestPracticesScore,
    seo: seoScore,
  },
  computedScores: {
    uxScore,
    cpuScore,
    pwaReadinessScore,
    pwaMeasured,
    enabledWeightTotal: Number(enabledWeightTotal.toFixed(2)),
    overallScore,
    grade,
    weightedBreakdown,
  },
  metrics,
  cpuTrace,
  topOpportunities,
  recommendations,
};

fs.mkdirSync(path.dirname(jsonOutPath), { recursive: true });
fs.writeFileSync(jsonOutPath, `${JSON.stringify(result, null, 2)}\n`, 'utf8');

const markdown = [
  '# Production Performance Report',
  '',
  `- Generated: ${result.generatedAt}`,
  `- Target URL: ${result.targetUrl}`,
  '',
  '## Scorecard',
  '',
  '| Dimension | Score | Base Weight | Effective Weight | Weighted |',
  '|---|---:|---:|---:|---:|',
  ...weightedBreakdown.map(
    (item) =>
      `| ${item.label} | ${formatScore(item.score)} | ${item.baseWeight.toFixed(2)} | ${item.measured ? item.effectiveWeight.toFixed(2) : 'n/a'} | ${item.weighted} |`
  ),
  ...(pwaMeasured
    ? []
    : ['_PWA audits were not present in this Lighthouse profile, so PWA weight was redistributed across measured dimensions._']),
  '',
  `**Overall Score:** ${overallScore}/100 (Grade ${grade})`,
  '',
  '## Lighthouse Categories',
  '',
  `- Performance: ${formatScore(performanceScore)}`,
  `- Accessibility: ${formatScore(accessibilityScore)}`,
  `- Best Practices: ${formatScore(bestPracticesScore)}`,
  `- SEO: ${formatScore(seoScore)}`,
  '',
  '## Core Metrics',
  '',
  `- FCP: ${formatMs(metrics.firstContentfulPaintMs)}`,
  `- LCP: ${formatMs(metrics.largestContentfulPaintMs)}`,
  `- Speed Index: ${formatMs(metrics.speedIndexMs)}`,
  `- TTI: ${formatMs(metrics.timeToInteractiveMs)}`,
  `- Total Blocking Time: ${formatMs(metrics.totalBlockingTimeMs)}`,
  `- CLS: ${typeof metrics.cumulativeLayoutShift === 'number' ? metrics.cumulativeLayoutShift.toFixed(3) : 'n/a'}`,
  '',
  '## CPU Trace Summary (Puppeteer)',
  '',
  cpuTrace.available ? `- Event Source: ${cpuTrace.source}` : '- Event Source: n/a',
  cpuTrace.available
    ? `- Main Thread: ${cpuTrace.mainThread}`
    : `- Trace Analysis: unavailable (${cpuTrace.reason ?? 'unknown'})`,
  cpuTrace.available ? `- Task Count: ${cpuTrace.taskCount}` : '- Task Count: n/a',
  cpuTrace.available ? `- Busy Window: ${cpuTrace.busyMs} ms of ${cpuTrace.windowMs} ms (${cpuTrace.busyPercent}%)` : '- Busy Window: n/a',
  cpuTrace.available ? `- Long Tasks (>50ms): ${cpuTrace.longTaskCount}` : '- Long Tasks: n/a',
  cpuTrace.available ? `- Max Task: ${cpuTrace.maxTaskMs} ms` : '- Max Task: n/a',
  '',
  '## Top Opportunities',
  '',
  ...(topOpportunities.length
    ? topOpportunities.map((item) => `- ${item.title}: ~${item.estimatedSavingsMs} ms potential savings`)
    : ['- No high-savings opportunities reported by Lighthouse.']),
  '',
  '## Recommendations',
  '',
  ...recommendations.map((item, index) => `${index + 1}. ${item}`),
  '',
].join('\n');

fs.writeFileSync(markdownOutPath, markdown, 'utf8');

console.log(`Overall Score: ${overallScore}/100 (Grade ${grade})`);
console.log(`Category scores: perf=${performanceScore}, a11y=${accessibilityScore}, best-practices=${bestPracticesScore}, seo=${seoScore}`);
if (cpuTrace.available) {
  console.log(`CPU trace (${cpuTrace.source}): busy=${cpuTrace.busyPercent}% longTasks=${cpuTrace.longTaskCount}`);
} else {
  console.log(`CPU trace analysis unavailable: ${cpuTrace.reason ?? 'unknown reason'}`);
}
console.log(`Report JSON: ${jsonOutPath}`);
console.log(`Report Markdown: ${markdownOutPath}`);
