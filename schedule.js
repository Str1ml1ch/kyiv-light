const TIME_ZONE = 'Europe/Kyiv';
const GROUPS = ['1.1', '1.2', '2.1', '2.2', '3.1', '3.2', '4.1', '4.2', '5.1', '5.2', '6.1', '6.2'];
const STATES = {
  yes: ['on', 'on'],
  no: ['off', 'off'],
  maybe: ['maybe', 'maybe'],
  first: ['off', 'on'],
  second: ['on', 'off'],
  mfirst: ['maybe', 'on'],
  msecond: ['on', 'maybe'],
};

function halves(value) {
  return Object.prototype.hasOwnProperty.call(STATES, value)
    ? STATES[value]
    : ['unknown', 'unknown'];
}

function kyivParts(date) {
  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: TIME_ZONE,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }).formatToParts(date);
  const values = Object.fromEntries(parts.map(({ type, value }) => [type, value]));
  return {
    date: `${values.year}-${values.month}-${values.day}`,
    hour: Number(values.hour),
    minute: Number(values.minute),
  };
}

function formatTime(slot) {
  return `${String(Math.floor(slot / 2)).padStart(2, '0')}:${slot % 2 ? '30' : '00'}`;
}

function intervals(day) {
  const slots = [];
  for (let hour = 1; hour <= 24; hour++) {
    slots.push(...halves(day[String(hour)]));
  }
  const result = [];
  let start = 0;
  for (let i = 1; i <= slots.length; i++) {
    if (i === slots.length || slots[i] !== slots[start]) {
      result.push({ state: slots[start], start, end: i });
      start = i;
    }
  }
  return result;
}

function parseSchedule(payload) {
  if (!payload || typeof payload !== 'object' ||
      !payload.fact || typeof payload.fact !== 'object' ||
      !payload.fact.data || typeof payload.fact.data !== 'object' ||
      Array.isArray(payload.fact.data)) {
    throw new Error('Невідомий формат даних графіка.');
  }
  const days = Object.entries(payload.fact.data).map(([timestamp, groups]) => {
    const seconds = Number(timestamp);
    if (!Number.isFinite(seconds) || !timestamp.trim() ||
        !groups || typeof groups !== 'object' || Array.isArray(groups)) {
      throw new Error('Невідомий формат дня графіка.');
    }
    const date = new Date(seconds * 1000);
    if (Number.isNaN(date.getTime())) throw new Error('Неправильна дата графіка.');
    return { date: kyivParts(date).date, timestamp: seconds, groups };
  }).sort((a, b) => a.timestamp - b.timestamp);
  return {
    days,
    updated: typeof payload.fact.update === 'string' ? payload.fact.update :
      typeof payload.fact.updateFact === 'string' ? payload.fact.updateFact : null,
    mirrorUpdated: typeof payload.lastUpdated === 'string' ? payload.lastUpdated : null,
    attention: typeof payload.attention?.text === 'string' ? payload.attention.text : null,
    sourceError: payload.lastUpdateStatus?.ok === false
      ? 'Джерелу не вдалося оновити дані ДТЕК. Графік може бути застарілим.'
      : null,
  };
}

function getGroupDay(day, group) {
  const value = day?.groups?.[`GPV${group}`];
  return value && typeof value === 'object' && !Array.isArray(value) ? value : null;
}

function addDay(date) {
  return new Date(Date.parse(`${date}T00:00:00Z`) + 86400000).toISOString().slice(0, 10);
}

// Finds when the current state ends, merging today's and tomorrow's intervals across midnight.
function nextChange(days, group, date, slot) {
  const merged = [];
  let day = date;
  for (let offset = 0; offset < 2; offset++, day = addDay(day)) {
    const data = getGroupDay(days.find(item => item.date === day), group);
    if (!data) break;
    for (const item of intervals(data)) {
      const last = merged[merged.length - 1];
      if (last && last.state === item.state && last.end === item.start + offset * 48) {
        last.end = item.end + offset * 48;
      } else {
        merged.push({ state: item.state, start: item.start + offset * 48, end: item.end + offset * 48 });
      }
    }
  }
  const index = merged.findIndex(item => item.start <= slot && item.end > slot);
  if (index < 0) return null;
  return { state: merged[index].state, end: merged[index].end, next: merged[index + 1]?.state || null };
}

// On/off switches for a group across the given days, as { at (ms), state } where state is the new state.
// Unknown and "maybe" slots are skipped, matching the server's reminder rules.
function transitions(days, group) {
  const result = [];
  let previous = null;
  for (const day of days) {
    const data = getGroupDay(day, group);
    if (!data) { previous = null; continue; }
    const slots = [];
    for (let hour = 1; hour <= 24; hour++) slots.push(...halves(data[String(hour)]));
    let before = previous && addDay(previous.date) === day.date ? previous.last : null;
    slots.forEach((after, slot) => {
      if (before && before !== after && (before === 'on' || before === 'off') && (after === 'on' || after === 'off')) {
        result.push({ at: day.timestamp * 1000 + slot * 30 * 60000, state: after });
      }
      before = after;
    });
    previous = { date: day.date, last: slots[slots.length - 1] };
  }
  return result;
}

function secondsUntilSlot(end, current, seconds) {
  return Math.max(0, (end * 30 - (current.hour * 60 + current.minute)) * 60 - seconds);
}

module.exports = { GROUPS, halves, kyivParts, formatTime, intervals, parseSchedule, getGroupDay, addDay, nextChange, secondsUntilSlot, transitions };
