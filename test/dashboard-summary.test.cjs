const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(require.resolve('../server.cjs'), 'utf8');
const snippet = source.slice(source.indexOf('const TRACKED ='), source.indexOf('// 계정의 온라인 상태'));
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
    assert.equal('chart' in result.FINS, false);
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
test('embedded dashboard script parses; chart removed', () => {
  const script = source.slice(source.lastIndexOf('<script>') + 8, source.lastIndexOf('</script>'));
  new vm.Script(script);
  assert.equal(script.includes('drawChart'),false);
  assert.equal(source.includes('최근 6시간 누적 획득량'),false);
});
