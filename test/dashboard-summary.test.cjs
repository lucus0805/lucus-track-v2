const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(require.resolve('../server.cjs'), 'utf8');
const snippet = 'const HISTORY_MS = 6 * 3600000;\n' + source.slice(source.indexOf('const TRACKED ='), source.indexOf('// 계정의 온라인 상태'));
const context = vm.createContext({ console });
vm.runInContext(snippet + '\nthis.summary = dashboardSummary;', context);
const now = 1700000000000;
const item = "Sea King's Fin";
function account(materials, history = [], fruits = {}) {
  return { materials, fruits, history };
}
function delta(amount, time = now - 5000) {
  return {deltaVersion: 2, time, materials: {[item]: amount}};
}
for (const [name, history] of [
  ['gain and collection', [delta(100), delta(-50)]],
  ['temporary missing stock and restoration', [delta(-50), delta(50)]],
  ['expired and duplicate snapshots', [delta(100, now-3600001), delta(50), delta(50)]],
  ['empty history', []]
]) {
  test(name + ': no unverifiable acquisition claim', () => {
    const result = context.summary([account({[item]: 50}, history)], now);
    assert.equal(result.FINS.total, 50);
    assert.equal(result.FINS.hourly, null);
    assert.equal(result.FINS.hourlyStatus, 'unverified');
    assert.equal(result.FINS.windowStart, now-3600000);
    assert.equal(result.FINS.windowEnd, now);
    assert.equal(result.FINS.chart.length, 37);
    assert.equal(result.FINS.netHourly, history.filter(e => e.time >= now-3600000 && e.time <= now).reduce((n,e)=>n+e.materials[item],0));
  });
}
test('all four item totals retained and statuses consistent', () => {
  const result = context.summary([
    account({[item]: 10, "Hydra's Tail": 5, "Sea's Wraith": 7}, [], {"Erebus Fruit": 3}),
    account({[item]: 2})
  ], now);
  for (const [key,total] of Object.entries({FINS:12,TAILS:5,WRAITHS:7,EREBUS:3})) {
    assert.equal(result[key].total,total);
    assert.equal(result[key].hourly,null);
  }
});
test('embedded dashboard script parses; chart restored with clear label', () => {
  const script = source.slice(source.lastIndexOf('<script>') + 8, source.lastIndexOf('</script>'));
  new vm.Script(script);
  assert.equal(script.includes('drawChart'),true);
  assert.equal(source.includes('최근 6시간 누적 순재고 변동'),true);
});
