import React, { useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator, AppState, Linking, Pressable, SafeAreaView, ScrollView,
  StatusBar, StyleSheet, Text, View,
} from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { GROUPS, addDay, formatTime, getGroupDay, intervals, kyivParts, nextChange, parseSchedule, secondsUntilSlot } from './schedule';
import { syncReminders } from './notifications';
import { initNotifications, syncFavoriteTopic } from './notifications';

const SCHEDULE_API_URL = process.env.EXPO_PUBLIC_SCHEDULE_API_URL || 'https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net/api/schedule';
const CHANGES_API_URL = process.env.EXPO_PUBLIC_SCHEDULE_CHANGES_API_URL || 'https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net/api/changes';
const DTEK_URL = 'https://www.dtek-krem.com.ua/ua/shutdowns';
const STORAGE_KEY = 'kyiv-region-group';
const FAVORITES_KEY = 'kyiv-region-favorites';
const FUNCTION_INTERVAL_MS = 10 * 60 * 1000;
const FUNCTION_PROCESSING_DELAY_MS = 15 * 1000;
const REQUEST_TIMEOUT_MS = 9000;

function msUntilNextFunctionRefresh() {
  const now = Date.now();
  const nextBoundary = (Math.floor(now / FUNCTION_INTERVAL_MS) + 1) * FUNCTION_INTERVAL_MS;
  return nextBoundary + FUNCTION_PROCESSING_DELAY_MS - now;
}

function nextFunctionRefreshAt() {
  return new Date(Date.now() + msUntilNextFunctionRefresh());
}

function formatKyivTime(date) {
  return date.toLocaleTimeString('uk-UA', {
    timeZone: 'Europe/Kyiv', hour: '2-digit', minute: '2-digit', second: '2-digit',
  });
}

const LABELS = {
  on: 'За графіком світло є',
  off: 'За графіком світла немає',
  maybe: 'Можливе відключення',
  unknown: 'Немає даних за графіком',
};
const SHORT_LABELS = { on: 'Світло є', off: 'Світла немає', maybe: 'Можливо вимкнуть', unknown: 'Немає даних' };
const COLORS = { on: '#22c55e', off: '#ef4444', maybe: '#f59e0b', unknown: '#475569' };
const RANGE_PREFIX = { off: 'Без світла', maybe: 'Можливе відключення', on: 'Світло є' };
const COUNTDOWN_LABELS = {
  off: 'До відключення',
  maybe: 'До можливого відключення',
  on: 'До появи світла',
  unknown: 'До зміни графіка',
};
const CHANGE_STATES = {
  yes: ['on', 'on'], no: ['off', 'off'], maybe: ['maybe', 'maybe'],
  first: ['off', 'on'], second: ['on', 'off'],
  mfirst: ['maybe', 'on'], msecond: ['on', 'maybe'],
};

function pad(value) {
  return String(value).padStart(2, '0');
}

function stateRanges(list) {
  return ['off', 'maybe', 'on']
    .map(state => [state, list.filter(item => item.state === state)
      .map(item => `${formatTime(item.start)}–${formatTime(item.end)}`).join(', ')])
    .filter(([, text]) => text);
}

function formatDate(date) {
  return date.split('-').reverse().join('.');
}

function parseFavorites(value) {
  try {
    const list = JSON.parse(value);
    return Array.isArray(list) ? GROUPS.filter(group => list.includes(group)).slice(0, 1) : [];
  } catch {
    return [];
  }
}

function changeLabel(before, after) {
  if (before === null && after !== null) return 'НОВИЙ ГРАФІК';
  if (after === null) return 'ГРАФІК ЗНЯТО';
  return 'ЗМІНА ГРАФІКА';
}

function changeWindows(before, after) {
  if (!before || !after) return [];
  const slots = day => Array.from({ length: 48 }, (_, index) => {
    const code = day[String(Math.floor(index / 2) + 1)];
    return (CHANGE_STATES[code] || ['unknown', 'unknown'])[index % 2];
  });
  const previous = slots(before);
  const current = slots(after);
  const result = [];
  let start = null;
  let pair = null;
  const formatSlot = value => `${pad(Math.floor(value / 2))}:${value % 2 ? '30' : '00'}`;
  for (let index = 0; index <= 48; index += 1) {
    const nextPair = index < 48 && previous[index] !== current[index]
      ? `${previous[index]}:${current[index]}` : null;
    if (nextPair !== pair) {
      if (pair !== null) result.push({
        time: `${formatSlot(start)}–${formatSlot(index)}`,
        before: pair.split(':')[0], after: pair.split(':')[1],
      });
      start = nextPair === null ? null : index;
      pair = nextPair;
    }
  }
  return result;
}

function changeDateLabel(value, now) {
  if (value === now.date) return 'СЬОГОДНІ';
  if (value === addDay(now.date)) return 'ЗАВТРА';
  return formatDate(value);
}

function ChangeCard({ change, now }) {
  const label = changeLabel(change.previousSchedule, change.currentSchedule);
  const windows = changeWindows(change.previousSchedule, change.currentSchedule);
  const detected = new Date(change.detectedAt);
  const detectedTime = new Intl.DateTimeFormat('uk-UA', {
    timeZone: 'Europe/Kyiv', hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  }).format(detected);
  return (
    <View style={styles.card}>
      <View style={styles.changeHeader}>
        <View style={styles.flex}>
          <Text style={styles.cardGroup}>Група {change.group}</Text>
          <Text style={styles.muted}>{changeDateLabel(change.scheduleDate, now)} · перевірено о {detectedTime}</Text>
        </View>
        <Text style={styles.changeBadge}>{label}</Text>
      </View>
      <View style={styles.changeDivider} />
      {change.previousSchedule === null && change.currentSchedule !== null ? (
        <Text style={styles.changeSummary}>Опубліковано новий графік для цієї групи.</Text>
      ) : change.currentSchedule === null ? (
        <Text style={styles.muted}>Графік прибрали з джерела.</Text>
      ) : windows.length ? windows.slice(0, 5).map((window, index) => (
        <View key={`${window.time}-${index}`} style={styles.changeWindow}>
          <View style={[styles.changeDot, { backgroundColor: COLORS[window.after] }]} />
          <View style={styles.flex}>
            <Text style={styles.intervalTime}>{window.time}</Text>
            <Text style={[styles.changeTransition, { color: COLORS[window.after] }]}>
              {SHORT_LABELS[window.before]} → {SHORT_LABELS[window.after]}
            </Text>
          </View>
        </View>
      )) : <Text style={styles.muted}>Дані графіка оновилися.</Text>}
      {windows.length > 5 && <Text style={styles.meta}>Ще {windows.length - 5} змін у цьому графіку.</Text>}
    </View>
  );
}

function groupStatus(schedule, group, current) {
  const today = schedule?.days.find(day => day.date === current.date);
  const data = getGroupDay(today, group);
  const slot = current.hour * 2 + (current.minute >= 30 ? 1 : 0);
  const list = data ? intervals(data) : null;
  const interval = list && list.find(item => item.start <= slot && item.end > slot);
  return { data, list, interval, slot, status: interval?.state || 'unknown' };
}

function Timeline({ list, slot }) {
  if (!list) return null;
  return (
    <View>
      <View style={styles.timeline}>
        {list.map(item => (
          <View key={item.start} style={{ flex: item.end - item.start, backgroundColor: COLORS[item.state] }} />
        ))}
        {slot !== undefined && <View style={[styles.marker, { left: `${(slot / 48) * 100}%` }]} />}
      </View>
      <View style={styles.hours}>
        {['00', '06', '12', '18', '24'].map(hour => <Text key={hour} style={styles.hourText}>{hour}</Text>)}
      </View>
    </View>
  );
}

function StarButton({ active, onPress, large }) {
  return (
    <Pressable onPress={onPress} hitSlop={10} accessibilityRole="button"
      accessibilityLabel={active ? 'Прибрати з обраних' : 'Додати в обрані'}
      style={[styles.star, large && styles.starLarge, active && styles.starActive]}>
      <Text style={[styles.starText, large && styles.starTextLarge, active && styles.starTextActive]}>{active ? '★' : '☆'}</Text>
      {large && <Text style={[styles.starLabel, active && styles.starTextActive]}>{active ? 'В обраних' : 'В обрані'}</Text>}
    </Pressable>
  );
}

function StatusPill({ status }) {
  return (
    <View style={[styles.pill, { backgroundColor: `${COLORS[status]}26` }]}>
      <View style={[styles.dot, { backgroundColor: COLORS[status] }]} />
      <Text style={[styles.pillText, { color: COLORS[status] }]}>{SHORT_LABELS[status]}</Text>
    </View>
  );
}

function DaySwitch({ value, hasTomorrow, onChange }) {
  return (
    <View style={styles.switch}>
      {[['today', 'Сьогодні', true], ['tomorrow', hasTomorrow ? 'Завтра' : 'Завтра · немає графіка', hasTomorrow]].map(([key, label, enabled]) => (
        <Pressable key={key} disabled={!enabled} onPress={() => onChange(key)} accessibilityRole="button"
          accessibilityState={{ selected: value === key, disabled: !enabled }}
          style={[styles.switchItem, value === key && styles.switchActive]}>
          <Text style={[styles.switchText, value === key && styles.switchTextActive, !enabled && styles.switchTextDisabled]}>{label}</Text>
        </Pressable>
      ))}
    </View>
  );
}

function Countdown({ schedule, group, current, now, large }) {
  const slot = current.hour * 2 + (current.minute >= 30 ? 1 : 0);
  const change = nextChange(schedule.days, group, current.date, slot);
  if (!change) return null;
  if (!change.next) {
    return <Text style={styles.countNote}>Графік на завтра ще не опубліковано · дані до {formatTime(change.end)}</Text>;
  }
  const total = secondsUntilSlot(change.end, current, now.getSeconds());
  const clock = `${pad(Math.floor(total / 3600))}:${pad(Math.floor((total % 3600) / 60))}:${pad(total % 60)}`;
  return (
    <View style={[styles.countdown, large && styles.countdownLarge]}>
      <Text style={styles.countLabel}>{COUNTDOWN_LABELS[change.next]} · {formatTime(change.end % 48)}</Text>
      <Text style={[styles.countTime, large && styles.countTimeLarge, { color: COLORS[change.next] }]}>{clock}</Text>
    </View>
  );
}

function FavoriteCard({ group, schedule, current, now, tomorrow, onOpen, onToggle }) {
  const { list, interval, slot, status } = groupStatus(schedule, group, current);
  const tomorrowData = getGroupDay(tomorrow, group);
  const tomorrowList = tomorrowData ? intervals(tomorrowData) : null;
  const visibleList = tomorrow ? tomorrowList : list;
  const duration = state => (visibleList || []).filter(item => item.state === state)
    .reduce((total, item) => total + item.end - item.start, 0);
  let subtitle;
  if (!tomorrow) subtitle = interval ? `Зараз до ${formatTime(interval.end)}` : 'На сьогодні немає даних';
  else subtitle = tomorrowList ? 'Графік на завтра' : 'На завтра немає даних';
  return (
    <Pressable onPress={onOpen} style={styles.card} accessibilityRole="button">
      <View style={styles.row}>
        <View style={styles.flex}>
          <Text style={styles.cardGroup}>Група {group}</Text>
          <Text style={styles.muted}>{subtitle}</Text>
        </View>
        <StatusPill status={status} />
        <StarButton active onPress={onToggle} />
      </View>
      <Countdown schedule={schedule} group={group} current={current} now={now} />
      <View style={styles.spacer} />
      <Timeline list={visibleList} slot={tomorrow ? undefined : slot} />
      {visibleList && <>
        <Text style={styles.favoriteTotals}>Світло є: {(duration('on') / 2).toLocaleString('uk-UA')} год · без світла: {(duration('off') / 2).toLocaleString('uk-UA')} год</Text>
        {stateRanges(visibleList).map(([state, text]) => (
          <Text key={state} style={[styles.ranges, { color: COLORS[state] }]}>{RANGE_PREFIX[state]}: {text}</Text>
        ))}
        {visibleList.map(item => (
          <View key={item.start} style={styles.interval}>
            <View style={[styles.bar, { backgroundColor: COLORS[item.state] }]} />
            <View><Text style={styles.intervalTime}>{formatTime(item.start)} – {formatTime(item.end)}</Text>
              <Text style={[styles.intervalLabel, { color: COLORS[item.state] }]}>{LABELS[item.state]}</Text></View>
          </View>
        ))}
      </>}
      {!visibleList && <Text style={styles.muted}>Немає графіка для цієї групи.</Text>}
    </Pressable>
  );
}

function DaySchedule({ day, group, label, slot }) {
  const data = getGroupDay(day, group);
  const list = data ? intervals(data) : null;
  return (
    <View style={styles.card}>
      <Text style={styles.cardTitle}>{label} · {formatDate(day.date)}</Text>
      <Timeline list={list} slot={slot} />
      <View style={styles.spacer} />
      {list && list.map(item => (
        <View key={item.start} style={styles.interval}>
          <View style={[styles.bar, { backgroundColor: COLORS[item.state] }]} />
          <View>
            <Text style={styles.intervalTime}>{formatTime(item.start)} – {formatTime(item.end)}</Text>
            <Text style={[styles.intervalLabel, { color: COLORS[item.state] }]}>{LABELS[item.state]}</Text>
          </View>
        </View>
      ))}
      {!data && <Text style={styles.muted}>Немає графіка для цієї групи.</Text>}
    </View>
  );
}

export default function App() {
  const [tab, setTab] = useState('favorites');
  const [dayView, setDayView] = useState('today');
  const [group, setGroup] = useState('6.1');
  const [favorites, setFavorites] = useState([]);
  const [storageReady, setStorageReady] = useState(false);
  const [storageError, setStorageError] = useState('');
  const [schedule, setSchedule] = useState(null);
  const [changes, setChanges] = useState([]);
  const [changesLoading, setChangesLoading] = useState(true);
  const [changesError, setChangesError] = useState('');
  const [error, setError] = useState('');
  const [checkedAt, setCheckedAt] = useState(null);
  const [now, setNow] = useState(new Date());
  const [active, setActive] = useState(true);
  const [refreshKey, setRefreshKey] = useState(0);
  const groupChanged = useRef(false);
  const favoritesChanged = useRef(false);

  useEffect(() => {
    let mounted = true;
    Promise.all([AsyncStorage.getItem(STORAGE_KEY), AsyncStorage.getItem(FAVORITES_KEY)]).then(([savedGroup, savedFavorites]) => {
      if (!mounted) return;
      if (!groupChanged.current && GROUPS.includes(savedGroup)) setGroup(savedGroup);
      if (!favoritesChanged.current && savedFavorites) setFavorites(parseFavorites(savedFavorites));
    }).catch(() => {
      if (mounted) setStorageError('Не вдалося прочитати збережені дані.');
    }).finally(() => {
      if (mounted) setStorageReady(true);
    });
    const isBackground = state => state === 'background' || state === 'inactive';
    setActive(!isBackground(AppState.currentState));
    const subscription = AppState.addEventListener('change', state => setActive(!isBackground(state)));
    return () => { mounted = false; subscription.remove(); };
  }, []);

  function save(key, value) {
    AsyncStorage.setItem(key, value)
      .then(() => setStorageError(''))
      .catch(() => setStorageError('Не вдалося зберегти зміни.'));
  }

  function selectGroup(value) {
    groupChanged.current = true;
    setGroup(value);
    save(STORAGE_KEY, value);
  }

  function toggleFavorite(value) {
    favoritesChanged.current = true;
    const next = favorites.includes(value) ? [] : [value];
    setFavorites(next);
    save(FAVORITES_KEY, JSON.stringify(next));
  }

  function openGroup(value) {
    selectGroup(value);
    setTab('all');
  }

  useEffect(() => {
    if (!storageReady) return;
    initNotifications().then(() => syncFavoriteTopic(favorites[0] ?? null, GROUPS));
  }, [storageReady, favorites]);

  useEffect(() => {
    if (!storageReady) return;
    syncReminders(schedule?.days, favorites[0] ?? null);
  }, [storageReady, schedule, favorites]);

  useEffect(() => {
    if (!active) return undefined;
    const ticker = setInterval(() => setNow(new Date()), 1000);
    return () => clearInterval(ticker);
  }, [active]);

  useEffect(() => {
    if (!active) return undefined;
    let stopped = false;
    let controller = null;
    let timeout = null;
    let pollTimer = null;
    let inFlight = false;

    async function refresh() {
      setNow(new Date());
      if (inFlight) return;
      inFlight = true;
      controller = new AbortController();
      timeout = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
      try {
        const response = await fetch(`${SCHEDULE_API_URL}?t=${Date.now()}`, {
          cache: 'no-store',
          signal: controller.signal,
        });
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        const parsed = parseSchedule(await response.json());
        if (!stopped) {
          setSchedule(parsed);
          setCheckedAt(new Date());
          setError('');
        }
      } catch (err) {
        if (!stopped) {
          setError(`Не вдалося оновити графік: ${err.name === 'AbortError' ? 'час очікування минув' : err.message}.`);
        }
      } finally {
        clearTimeout(timeout);
        inFlight = false;
      }
    }
    function scheduleNextRefresh() {
      if (stopped) return;
      pollTimer = setTimeout(async () => {
        await refresh();
        if (!stopped) scheduleNextRefresh();
      }, msUntilNextFunctionRefresh());
    }
    refresh().finally(scheduleNextRefresh);
    return () => {
      stopped = true;
      clearTimeout(pollTimer);
      clearTimeout(timeout);
      if (controller) controller.abort();
    };
  }, [active, refreshKey]);

  useEffect(() => {
    if (!active || !storageReady) return undefined;
    let stopped = false;
    let controller = null;
    let timeout = null;
    let pollTimer = null;
    async function refreshChanges() {
      if (favorites.length === 0) {
        setChanges([]);
        setChangesError('');
        setChangesLoading(false);
        return;
      }
      setChangesLoading(true);
      controller = new AbortController();
      timeout = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
      try {
        const query = favorites.map(value => `groups=${encodeURIComponent(value)}`).join('&');
        const response = await fetch(`${CHANGES_API_URL}?${query}&limit=100&t=${Date.now()}`, {
          cache: 'no-store', signal: controller.signal,
        });
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        const payload = await response.json();
        if (!Array.isArray(payload?.changes)) throw new Error('Невідомий формат історії змін.');
        if (!stopped) {
          setChanges(payload.changes.filter(change => change && typeof change.id === 'number'));
          setChangesError('');
        }
      } catch (err) {
        if (!stopped && err.name !== 'AbortError') {
          setChangesError(`Не вдалося завантажити зміни: ${err.message}.`);
        }
      } finally {
        clearTimeout(timeout);
        if (!stopped) setChangesLoading(false);
      }
    }
    function scheduleNextRefresh() {
      if (stopped) return;
      pollTimer = setTimeout(async () => {
        await refreshChanges();
        if (!stopped) scheduleNextRefresh();
      }, msUntilNextFunctionRefresh());
    }
    refreshChanges().finally(scheduleNextRefresh);
    return () => {
      stopped = true;
      clearTimeout(pollTimer);
      clearTimeout(timeout);
      if (controller) controller.abort();
    };
  }, [active, favorites, storageReady, refreshKey]);

  const current = kyivParts(now);
  const selected = groupStatus(schedule, group, current);
  const today = schedule?.days.find(day => day.date === current.date);
  const tomorrow = schedule?.days.find(day => day.date === addDay(current.date));
  const showTomorrow = dayView === 'tomorrow' && !!tomorrow;
  const daySwitch = schedule && <DaySwitch value={showTomorrow ? 'tomorrow' : 'today'} hasTomorrow={!!tomorrow} onChange={setDayView} />;

  const notices = (
    <>
      {!!storageError && <Text style={styles.warning}>{storageError}</Text>}
      {!schedule && !error && <ActivityIndicator size="large" color="#facc15" style={styles.loading} />}
      {!!error && <Text style={styles.warning}>{error}{schedule ? ' Показано останні отримані дані.' : ''}</Text>}
      {!!schedule?.sourceError && <Text style={styles.warning}>{schedule.sourceError}</Text>}
      {!!schedule?.attention && (
        <View style={styles.alert}>
          <Text style={styles.alertTitle}>Повідомлення ДТЕК</Text>
          <Text style={styles.alertText}>{schedule.attention}</Text>
        </View>
      )}
    </>
  );

  const favoritesTab = (
    <>
      <Text style={styles.sectionTitle}>Обрані групи</Text>
      {storageReady && favorites.length === 0 && (
        <View style={styles.empty}>
          <Text style={styles.emptyStar}>☆</Text>
          <Text style={styles.emptyTitle}>Поки що немає обраних груп</Text>
          <Text style={styles.muted}>Відкрийте «Усі групи» і натисніть зірочку біля потрібної групи.</Text>
          <Pressable style={styles.primary} onPress={() => setTab('all')} accessibilityRole="button">
            <Text style={styles.primaryText}>Обрати групи</Text>
          </Pressable>
        </View>
      )}
      {schedule && favorites.length > 0 && daySwitch}
      {schedule && favorites.map(value => (
        <FavoriteCard key={value} group={value} schedule={schedule} current={current} now={now}
          tomorrow={showTomorrow ? tomorrow : null}
          onOpen={() => openGroup(value)} onToggle={() => toggleFavorite(value)} />
      ))}
      {favorites.length > 0 && <Text style={styles.sectionTitle}>Зміни для групи {favorites[0]}</Text>}
      {favorites.length > 0 && (changesLoading && changes.length === 0 ? <ActivityIndicator color="#facc15" /> : changesError ? <Text style={styles.warning}>{changesError}</Text> : changes.length ? changes.map(change => <ChangeCard key={change.id} change={change} now={current} />) : <Text style={styles.muted}>Поки що змін графіка немає.</Text>)}
    </>
  );

  const allTab = (
    <>
      <Text style={styles.sectionTitle}>Усі групи</Text>
      <View style={styles.grid}>
        {GROUPS.map(value => {
          const chipStatus = schedule ? groupStatus(schedule, value, current).status : 'unknown';
          const isSelected = group === value;
          return (
            <Pressable key={value} onPress={() => selectGroup(value)} accessibilityRole="button"
              accessibilityState={{ selected: isSelected }}
              style={[styles.chip, isSelected && styles.chipSelected]}>
              <View style={[styles.chipDot, { backgroundColor: COLORS[chipStatus] }]} />
              <Text style={[styles.chipText, isSelected && styles.chipTextSelected]}>{value}</Text>
              {favorites.includes(value) && <Text style={styles.chipStar}>★</Text>}
            </Pressable>
          );
        })}
      </View>
      {schedule && <>
        <View style={[styles.hero, { backgroundColor: `${COLORS[selected.status]}1f`, borderColor: `${COLORS[selected.status]}66` }]}>
          <View style={styles.row}>
            <View style={styles.flex}>
              <Text style={styles.heroGroup}>Група {group}</Text>
              <Text style={[styles.heroStatus, { color: COLORS[selected.status] }]}>{LABELS[selected.status]}</Text>
              <Text style={styles.muted}>{selected.interval ? `До ${formatTime(selected.interval.end)}` : 'На сьогодні немає даних'}</Text>
            </View>
            <StarButton large active={favorites.includes(group)} onPress={() => toggleFavorite(group)} />
          </View>
          <Countdown schedule={schedule} group={group} current={current} now={now} large />
        </View>
        <Text style={styles.muted}>Це прогноз за графіком, а не фактичний стан електропостачання. Екстрені відключення можуть змінити ситуацію.</Text>
        <Text style={styles.sectionTitle}>Графік відключень</Text>
        {daySwitch}
        {showTomorrow
          ? <DaySchedule day={tomorrow} group={group} label="Завтра" />
          : today
            ? <DaySchedule day={today} group={group} label="Сьогодні" slot={selected.slot} />
            : <Text style={styles.warning}>Графік на сьогодні відсутній.</Text>}
      </>}
    </>
  );

  const changesTab = (
    <>
      <Text style={styles.sectionTitle}>Монітор змін</Text>
      <Text style={styles.muted}>Історія графіків для обраних груп · оновлення щохвилини</Text>
      {favorites.length === 0 ? (
        <View style={styles.empty}>
          <Text style={styles.emptyStar}>☆</Text>
          <Text style={styles.emptyTitle}>Спершу оберіть групи</Text>
          <Text style={styles.muted}>Тут з’являтимуться зміни графіків для ваших обраних груп.</Text>
          <Pressable style={styles.primary} onPress={() => setTab('all')} accessibilityRole="button">
            <Text style={styles.primaryText}>Обрати групи</Text>
          </Pressable>
        </View>
      ) : changesLoading && changes.length === 0 ? (
        <ActivityIndicator size="large" color="#facc15" style={styles.loading} />
      ) : changesError ? (
        <View style={styles.card}>
          <Text style={styles.warning}>{changesError}</Text>
          <Pressable style={styles.refresh} onPress={() => setRefreshKey(key => key + 1)} accessibilityRole="button">
            <Text style={styles.refreshText}>Спробувати ще</Text>
          </Pressable>
        </View>
      ) : changes.length === 0 ? (
        <View style={styles.empty}>
          <Text style={styles.emptyStar}>✓</Text>
          <Text style={styles.emptyTitle}>Поки без змін</Text>
          <Text style={styles.muted}>Нові або змінені графіки для обраних груп з’являться тут.</Text>
        </View>
      ) : (
        <>
          <Text style={styles.sectionTitle}>ОСТАННІ ЗМІНИ · {changes.length}</Text>
          {changes.map(change => <ChangeCard key={change.id} change={change} now={current} />)}
        </>
      )}
      {favorites.length > 0 && !changesError && (
        <Pressable style={styles.refresh} onPress={() => setRefreshKey(key => key + 1)} accessibilityRole="button">
          <Text style={styles.refreshText}>Оновити зміни</Text>
        </Pressable>
      )}
    </>
  );

  return (
    <SafeAreaView style={styles.safe}>
      <StatusBar barStyle="light-content" />
      <ScrollView contentContainerStyle={styles.container}>
        <Text style={styles.eyebrow}>ДТЕК · КИЇВСЬКА ОБЛАСТЬ</Text>
        <Text style={styles.title}>Графік світла</Text>
        <Text style={styles.muted}>Час у Києві · перевірка після кожного оновлення сервера</Text>
        <View style={styles.topTabs}>{[['favorites', '★', 'Моя група'], ['all', '⚡', 'Усі групи'], ['changes', '↻', 'Зміни']].map(([key, icon, label]) => <Pressable key={key} onPress={() => setTab(key)} style={[styles.tab, tab === key && styles.tabActive]} accessibilityRole="tab" accessibilityState={{ selected: tab === key }}><Text style={[styles.tabIcon, tab === key && styles.tabTextActive]}>{icon}</Text><Text style={[styles.tabText, tab === key && styles.tabTextActive]}>{label}</Text></Pressable>)}</View>
        {notices}
        {tab === 'favorites' ? favoritesTab : tab === 'all' ? allTab : changesTab}
        {schedule && <>
          <Text style={styles.meta}>Графік ДТЕК: {schedule.updated || 'час не вказано'} (Київ)</Text>
          <Text style={styles.meta}>Останнє оновлення сервера: {schedule.mirrorUpdated || 'час не вказано'} (Київ)</Text>
          <Text style={styles.meta}>Останнє оновлення в застосунку: {checkedAt ? formatKyivTime(checkedAt) : '—'} (Київ)</Text>
          <Text style={styles.meta}>Наступна очікувана перевірка: {formatKyivTime(nextFunctionRefreshAt())} (Київ)</Text>
        </>}
        <Pressable style={styles.refresh} onPress={() => setRefreshKey(key => key + 1)} accessibilityRole="button">
          <Text style={styles.refreshText}>Оновити зараз</Text>
        </Pressable>
        <Text style={styles.footer}>Дані з публічного стороннього дзеркала outage-data-ua, яке збирає графіки ДТЕК. Сервер перевіряє джерело кожні 10 хвилин.</Text>
        <Text style={styles.link} onPress={() => Linking.openURL(DTEK_URL).catch(() => setError('Не вдалося відкрити сайт ДТЕК.'))}>Відкрити офіційний сайт ДТЕК ↗</Text>
      </ScrollView>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  safe: { flex: 1, backgroundColor: '#080d19' },
  container: { padding: 20, paddingBottom: 32 },
  flex: { flex: 1 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  spacer: { height: 14 },
  eyebrow: { color: '#facc15', fontWeight: '700', fontSize: 12, letterSpacing: 1.6, marginTop: 16 },
  title: { color: '#f8fafc', fontWeight: '800', fontSize: 34, marginTop: 6, marginBottom: 4 },
  muted: { color: '#94a3b8', lineHeight: 20 },
  sectionTitle: { color: '#f8fafc', fontWeight: '700', fontSize: 20, marginTop: 24, marginBottom: 12 },
  switch: { flexDirection: 'row', backgroundColor: '#111a2e', borderRadius: 14, padding: 4, marginBottom: 14, borderWidth: 1, borderColor: '#1e2a44' },
  switchItem: { flex: 1, alignItems: 'center', paddingVertical: 10, borderRadius: 11 },
  switchActive: { backgroundColor: '#facc15' },
  switchText: { color: '#cbd5e1', fontWeight: '700', fontSize: 13 },
  switchTextActive: { color: '#1c1400' },
  switchTextDisabled: { color: '#475569' },
  loading: { margin: 30 },
  warning: { color: '#fda4af', lineHeight: 20, marginTop: 12 },
  alert: { backgroundColor: '#3b2a12', borderRadius: 18, padding: 16, marginTop: 18, borderWidth: 1, borderColor: '#78541c' },
  alertTitle: { color: '#fde68a', fontWeight: '700', marginBottom: 6 },
  alertText: { color: '#fef3c7', lineHeight: 20 },
  card: { backgroundColor: '#111a2e', borderRadius: 20, padding: 16, marginBottom: 12, borderWidth: 1, borderColor: '#1e2a44' },
  changeHeader: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  changeBadge: { color: '#facc15', fontSize: 9, fontWeight: '800', letterSpacing: 0.4, backgroundColor: '#2a2410', paddingHorizontal: 8, paddingVertical: 6, borderRadius: 999, overflow: 'hidden' },
  changeDivider: { height: 1, backgroundColor: '#ffffff1a', marginVertical: 13 },
  changeSummary: { color: '#f8fafc', fontWeight: '700' },
  changeWindow: { flexDirection: 'row', alignItems: 'flex-start', gap: 9, paddingVertical: 7 },
  changeDot: { width: 8, height: 8, borderRadius: 4, marginTop: 5 },
  changeTransition: { fontSize: 12, marginTop: 2 },
  cardGroup: { color: '#f8fafc', fontWeight: '800', fontSize: 20 },
  cardTitle: { color: '#f8fafc', fontWeight: '700', fontSize: 16, marginBottom: 12 },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 6, paddingHorizontal: 10, paddingVertical: 6, borderRadius: 999 },
  dot: { width: 8, height: 8, borderRadius: 4 },
  pillText: { fontWeight: '700', fontSize: 12 },
  timeline: { flexDirection: 'row', height: 14, borderRadius: 7, overflow: 'hidden', backgroundColor: '#1e293b', gap: 1 },
  marker: { position: 'absolute', top: 0, bottom: 0, width: 3, marginLeft: -1, backgroundColor: '#fff', borderRadius: 2 },
  hours: { flexDirection: 'row', justifyContent: 'space-between', marginTop: 6 },
  hourText: { color: '#64748b', fontSize: 11 },
  star: { width: 40, height: 40, borderRadius: 20, alignItems: 'center', justifyContent: 'center', backgroundColor: '#1e293b' },
  starLarge: { width: undefined, height: undefined, flexDirection: 'row', gap: 6, paddingHorizontal: 14, paddingVertical: 10, borderRadius: 999 },
  starActive: { backgroundColor: '#facc15' },
  starText: { color: '#cbd5e1', fontSize: 20 },
  starTextLarge: { fontSize: 18 },
  starTextActive: { color: '#1c1400' },
  starLabel: { color: '#cbd5e1', fontWeight: '700', fontSize: 13 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 10 },
  chip: { width: '21%', flexGrow: 1, flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 6, paddingVertical: 14, borderRadius: 16, backgroundColor: '#111a2e', borderWidth: 1, borderColor: '#1e2a44' },
  chipSelected: { borderColor: '#facc15', backgroundColor: '#2a2410' },
  chipDot: { width: 8, height: 8, borderRadius: 4 },
  chipText: { color: '#cbd5e1', fontWeight: '700', fontSize: 16 },
  chipTextSelected: { color: '#facc15' },
  chipStar: { color: '#facc15', fontSize: 12 },
  hero: { borderRadius: 22, padding: 18, marginTop: 18, marginBottom: 14, borderWidth: 1 },
  heroGroup: { color: '#cbd5e1', fontWeight: '700', fontSize: 14 },
  heroStatus: { fontSize: 22, fontWeight: '800', marginVertical: 4 },
  interval: { flexDirection: 'row', alignItems: 'center', gap: 12, paddingVertical: 7 },
  favoriteTotals: { color: '#e2e8f0', fontSize: 14, fontWeight: '700', marginTop: 12, marginBottom: 4 },
  countdown: { marginTop: 14, paddingTop: 12, borderTopWidth: 1, borderTopColor: '#ffffff1a' },
  countdownLarge: { marginTop: 16, paddingTop: 14 },
  countLabel: { color: '#94a3b8', fontSize: 12, fontWeight: '600' },
  countTime: { fontSize: 24, fontWeight: '800', marginTop: 2, fontVariant: ['tabular-nums'] },
  countTimeLarge: { fontSize: 38 },
  countNote: { color: '#94a3b8', fontSize: 12, marginTop: 12 },
  ranges: { fontSize: 13, fontWeight: '600', marginTop: 8 },
  bar: { width: 4, alignSelf: 'stretch', borderRadius: 2 },
  intervalTime: { color: '#f8fafc', fontWeight: '700', fontSize: 16 },
  intervalLabel: { marginTop: 2, fontSize: 13 },
  onText: { color: '#86efac' },
  empty: { alignItems: 'center', backgroundColor: '#111a2e', borderRadius: 22, padding: 28, borderWidth: 1, borderColor: '#1e2a44', gap: 8 },
  emptyStar: { color: '#facc15', fontSize: 40 },
  emptyTitle: { color: '#f8fafc', fontWeight: '700', fontSize: 17 },
  primary: { backgroundColor: '#facc15', borderRadius: 14, paddingHorizontal: 22, paddingVertical: 12, marginTop: 10 },
  primaryText: { color: '#1c1400', fontWeight: '800' },
  meta: { color: '#64748b', fontSize: 12, lineHeight: 19, marginTop: 4 },
  refresh: { backgroundColor: '#1e293b', borderRadius: 14, alignItems: 'center', padding: 14, marginTop: 22 },
  refreshText: { color: '#f8fafc', fontWeight: '700' },
  footer: { color: '#64748b', fontSize: 12, lineHeight: 19, marginTop: 20 },
  link: { color: '#93c5fd', marginTop: 12 },
  topTabs: { flexDirection: 'row', gap: 6, padding: 6, marginTop: 18, backgroundColor: '#0d1426', borderRadius: 18, borderWidth: 1, borderColor: '#1e2a44' },
  tab: { flex: 1, flexDirection: 'column', alignItems: 'center', justifyContent: 'center', gap: 3, paddingVertical: 10, borderRadius: 14 },
  tabActive: { backgroundColor: '#2a2410' },
  tabIcon: { color: '#64748b', fontSize: 16 },
  tabText: { color: '#64748b', fontWeight: '700', fontSize: 11, textAlign: 'center' },
  tabTextActive: { color: '#facc15' },
});
