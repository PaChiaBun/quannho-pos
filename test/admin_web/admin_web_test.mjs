import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const ROOT = path.resolve(import.meta.dirname, '..', '..');
const core = require(path.join(ROOT, 'admin_web', 'js', 'core.js'));
const charts = require(path.join(ROOT, 'admin_web', 'js', 'charts.js'));

test('core: formatters & VND parser', () => {
  assert.equal(core.fmtMoneyShort(7_500_000_000), '7,5 tỷ');
  assert.equal(core.fmtMoneyShort(48_200_000), '48tr');
  assert.equal(core.fmtMoneyShort(850_000), '850k');
  assert.equal(core.parseVnd('1.500.000đ'), 1500000);
  assert.equal(core.parseVnd('499,000 VND'), 499000);
  assert.ok(Number.isNaN(core.parseVnd('abc')));
  assert.equal(core.MODULE_NAMES.tinh_gio, 'Tính giờ');
});

test('core: CSV escapes formula injection & includes UTF-8 BOM', () => {
  const csv = core.buildCsv(['Tên', 'Công thức'], [['Quán "A", B', '=CMD()']]);
  assert.ok(csv.startsWith('\uFEFF'));
  assert.match(csv, /"Quán ""A"", B"/);
  assert.match(csv, /'=CMD\(\)/);
});

test('core: URL hash parse and build round-trip', () => {
  const h = core.buildHash('stores', { f: 'active', pf: 'has_errors', sort: 'revenue_30d:desc', q: 'Phở', unused: 'all' });
  assert.equal(h, '#stores?f=active&pf=has_errors&sort=revenue_30d%3Adesc&q=Ph%E1%BB%9F');
  const parsed = core.parseHash(h);
  assert.equal(parsed.tab, 'stores');
  assert.equal(parsed.params.f, 'active');
  assert.equal(parsed.params.pf, 'has_errors');
  assert.equal(parsed.params.q, 'Phở');
  assert.equal(parsed.params.unused, undefined);
});

test('charts: multi-outlier cap prevents normal bars from being flattened', () => {
  const daily = [
    4e6, 5e6, 6e6, 5.5e6, 4.8e6, 6.2e6, 5.1e6, 4.9e6,
    95e6, // spike #1
    5.2e6, 4.7e6, 6.1e6, 5.4e6, 5.8e6, 6.0e6, 5.3e6,
    7_500_000_000, // spike #2
  ];
  const res = charts.computeChartCeiling(daily, true);
  assert.equal(res.capped, true);
  assert.ok(res.yMax < 25_000_000, `Expected yMax < 25M, got ${res.yMax}`);
  const uncapped = charts.computeChartCeiling(daily, false);
  assert.equal(uncapped.capped, false);
  assert.ok(uncapped.yMax >= 7_500_000_000);
});

test('charts: cohort heatmap levels', () => {
  assert.equal(charts.cohortHeatLevel(null, 10), 0);
  assert.equal(charts.cohortHeatLevel(1, 20), 1);  // 5%
  assert.equal(charts.cohortHeatLevel(4, 20), 2);  // 20%
  assert.equal(charts.cohortHeatLevel(9, 20), 3);  // 45%
  assert.equal(charts.cohortHeatLevel(14, 20), 4); // 70%
});

test('security: zero innerHTML / eval / inline style & single <main> landmark in admin_web', () => {
  const html = fs.readFileSync(path.join(ROOT, 'admin_web', 'index.html'), 'utf8');
  const mainTags = html.match(/<main\b/gi) || [];
  assert.equal(mainTags.length, 1, 'Expected exactly 1 <main> landmark');
  assert.match(html, /script-src 'self'/);
  assert.doesNotMatch(html, /\sstyle="/i);

  const jsDir = path.join(ROOT, 'admin_web', 'js');
  const jsFiles = [
    path.join(ROOT, 'admin_web', 'app.js'),
    ...fs.readdirSync(jsDir).filter((f) => f.endsWith('.js')).map((f) => path.join(jsDir, f)),
  ];
  for (const file of jsFiles) {
    const src = fs.readFileSync(file, 'utf8');
    assert.doesNotMatch(src, /\.innerHTML\s*=/, `innerHTML forbidden in ${file}`);
    assert.doesNotMatch(src, /\.outerHTML\s*=/, `outerHTML forbidden in ${file}`);
    assert.doesNotMatch(src, /insertAdjacentHTML\s*\(/, `insertAdjacentHTML forbidden in ${file}`);
    assert.doesNotMatch(src, /document\.write\s*\(/, `document.write forbidden in ${file}`);
    assert.doesNotMatch(src, /\beval\s*\(/, `eval forbidden in ${file}`);
  }
});
