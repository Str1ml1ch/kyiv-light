const test = require('node:test');
const assert = require('node:assert/strict');
const { halves, kyivParts, formatTime, intervals, parseSchedule, getGroupDay } = require('../schedule');

test('all DTEK values represent the correct half hours', () => {
  assert.deepEqual(halves('yes'), ['on', 'on']);
  assert.deepEqual(halves('no'), ['off', 'off']);
  assert.deepEqual(halves('maybe'), ['maybe', 'maybe']);
  assert.deepEqual(halves('first'), ['off', 'on']);
  assert.deepEqual(halves('second'), ['on', 'off']);
  assert.deepEqual(halves('mfirst'), ['maybe', 'on']);
  assert.deepEqual(halves('msecond'), ['on', 'maybe']);
  assert.deepEqual(halves('unexpected'), ['unknown', 'unknown']);
  assert.deepEqual(halves(undefined), ['unknown', 'unknown']);
});

test('intervals merge adjacent half hours and retain unknowns through midnight', () => {
  const day = Object.fromEntries(Array.from({ length: 24 }, (_, i) => [i + 1, 'yes']));
  day[3] = 'second';
  day[4] = 'no';
  day[5] = 'first';
  delete day[24];
  assert.deepEqual(intervals(day), [
    { state: 'on', start: 0, end: 5 },
    { state: 'off', start: 5, end: 9 },
    { state: 'on', start: 9, end: 46 },
    { state: 'unknown', start: 46, end: 48 },
  ]);
  assert.equal(formatTime(5), '02:30');
  assert.equal(formatTime(48), '24:00');
});

test('Kyiv date handles local midnight and daylight saving time', () => {
  assert.deepEqual(kyivParts(new Date('2026-12-01T22:30:00Z')), { date: '2026-12-02', hour: 0, minute: 30 });
  assert.deepEqual(kyivParts(new Date('2026-07-01T21:30:00Z')), { date: '2026-07-02', hour: 0, minute: 30 });
});

test('parse groups, dates, source warnings, and reject invalid payloads', () => {
  const schedule = parseSchedule({
    fact: { data: { 1796076000: { 'GPV6.1': { 1: 'no' }, 'GPV5.1': { 1: 'yes' } } }, update: '01.12.2026 08:07' },
    attention: { text: 'Увага' },
    lastUpdateStatus: { ok: false },
  });
  assert.equal(schedule.days[0].date, '2026-12-01');
  assert.equal(getGroupDay(schedule.days[0], '6.1')[1], 'no');
  assert.equal(getGroupDay(schedule.days[0], '5.1')[1], 'yes');
  assert.equal(getGroupDay(schedule.days[0], '2.1'), null);
  assert.equal(schedule.attention, 'Увага');
  assert.ok(schedule.sourceError);
  assert.throws(() => parseSchedule({ fact: { data: null } }));
  assert.throws(() => parseSchedule({ fact: { data: { abc: {} } } }));
});
