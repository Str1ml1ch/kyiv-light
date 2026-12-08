const test = require('node:test');
const assert = require('node:assert/strict');
const { halves, kyivParts, formatTime, intervals, parseSchedule, getGroupDay, addDay, nextChange, secondsUntilSlot, transitions } = require('../schedule');

test('nextChange merges states across midnight and counts down to the boundary', () => {
  const full = value => Object.fromEntries(Array.from({ length: 24 }, (_, i) => [i + 1, value]));
  const today = { ...full('yes'), 24: 'no' };
  const tomorrow = { ...full('yes'), 1: 'no', 2: 'second' };
  const days = [
    { date: '2026-12-01', groups: { 'GPV1.1': today } },
    { date: '2026-12-02', groups: { 'GPV1.1': tomorrow } },
  ];
  assert.equal(addDay('2026-12-31'), '2027-01-01');
  assert.deepEqual(nextChange(days, '1.1', '2026-12-01', 10), { state: 'on', end: 46, next: 'off' });
  assert.deepEqual(nextChange(days, '1.1', '2026-12-01', 46), { state: 'off', end: 50, next: 'on' });
  assert.deepEqual(nextChange(days.slice(0, 1), '1.1', '2026-12-01', 10), { state: 'on', end: 46, next: 'off' });
  assert.deepEqual(nextChange(days.slice(0, 1), '1.1', '2026-12-01', 47), { state: 'off', end: 48, next: null });
  assert.equal(nextChange(days, '9.9', '2026-12-01', 10), null);
  assert.equal(secondsUntilSlot(46, { hour: 22, minute: 45 }, 20), 880);
  assert.equal(secondsUntilSlot(2, { hour: 1, minute: 10 }, 0), 0);
});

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

test('transitions lists switches across midnight and skips maybe slots', () => {
  const full = value => Object.fromEntries(Array.from({ length: 24 }, (_, i) => [i + 1, value]));
  const days = [
    { date: '2026-12-01', timestamp: 1000, groups: { 'GPV1.1': { ...full('yes'), 3: 'first', 24: 'no' } } },
    { date: '2026-12-02', timestamp: 1000 + 86400, groups: { 'GPV1.1': { ...full('yes'), 5: 'maybe' } } },
  ];
  assert.deepEqual(transitions(days, '1.1'), [
    { at: 1000000 + 4 * 30 * 60000, state: 'off' },
    { at: 1000000 + 5 * 30 * 60000, state: 'on' },
    { at: 1000000 + 46 * 30 * 60000, state: 'off' },
    { at: (1000 + 86400) * 1000, state: 'on' },
  ]);
  assert.deepEqual(transitions(days, '9.9'), []);
});
