const groups = [
  '1.1', '1.2', '2.1', '2.2', '3.1', '3.2',
  '4.1', '4.2', '5.1', '5.2', '6.1', '6.2',
];

enum PowerState { on, off, maybe, unknown }

const _states = <String, List<PowerState>>{
  'yes': [PowerState.on, PowerState.on],
  'no': [PowerState.off, PowerState.off],
  'maybe': [PowerState.maybe, PowerState.maybe],
  'first': [PowerState.off, PowerState.on],
  'second': [PowerState.on, PowerState.off],
  'mfirst': [PowerState.maybe, PowerState.on],
  'msecond': [PowerState.on, PowerState.maybe],
};

List<PowerState> halves(Object? value) =>
    _states[value] ?? const [PowerState.unknown, PowerState.unknown];

class KyivTime {
  const KyivTime(this.date, this.hour, this.minute, this.second);

  final String date;
  final int hour;
  final int minute;
  final int second;

  int get slot => hour * 2 + (minute >= 30 ? 1 : 0);
}

DateTime _lastSundayUtc(int year, int month, int hour) {
  var day = DateTime.utc(year, month + 1, 0, hour);
  while (day.weekday != DateTime.sunday) {
    day = day.subtract(const Duration(days: 1));
  }
  return day;
}

// Europe/Kyiv is UTC+2, and UTC+3 between the last Sundays of March and October at 01:00 UTC.
Duration kyivOffset(DateTime utc) {
  final start = _lastSundayUtc(utc.year, 3, 1);
  final end = _lastSundayUtc(utc.year, 10, 1);
  final summer = !utc.isBefore(start) && utc.isBefore(end);
  return Duration(hours: summer ? 3 : 2);
}

String _two(int value) => value.toString().padLeft(2, '0');

KyivTime kyivParts(DateTime moment) {
  final utc = moment.toUtc();
  final local = utc.add(kyivOffset(utc));
  return KyivTime(
    '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-${_two(local.day)}',
    local.hour,
    local.minute,
    local.second,
  );
}

String addDay(String date) {
  final next = DateTime.parse('${date}T00:00:00Z').add(const Duration(days: 1));
  return '${next.year.toString().padLeft(4, '0')}-${_two(next.month)}-${_two(next.day)}';
}

String formatTime(int slot) => '${_two(slot ~/ 2)}:${slot.isOdd ? '30' : '00'}';

String formatDate(String date) => date.split('-').reversed.join('.');

class Interval {
  const Interval(this.state, this.start, this.end);

  final PowerState state;
  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is Interval &&
      other.state == state &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(state, start, end);
}

List<Interval> intervals(Map<String, dynamic> day) {
  final slots = <PowerState>[];
  for (var hour = 1; hour <= 24; hour++) {
    slots.addAll(halves(day['$hour']));
  }
  final result = <Interval>[];
  var start = 0;
  for (var i = 1; i <= slots.length; i++) {
    if (i == slots.length || slots[i] != slots[start]) {
      result.add(Interval(slots[start], start, i));
      start = i;
    }
  }
  return result;
}

class ScheduleDay {
  const ScheduleDay(this.date, this.timestamp, this.groups);

  final String date;
  final int timestamp;
  final Map<String, dynamic> groups;

  Map<String, dynamic>? forGroup(String group) {
    final value = groups['GPV$group'];
    return value is Map<String, dynamic> ? value : null;
  }
}

class Schedule {
  const Schedule({
    required this.days,
    this.updated,
    this.mirrorUpdated,
    this.attention,
    this.sourceError,
  });

  final List<ScheduleDay> days;
  final String? updated;
  final String? mirrorUpdated;
  final String? attention;
  final String? sourceError;

  ScheduleDay? dayFor(String date) {
    for (final day in days) {
      if (day.date == date) return day;
    }
    return null;
  }
}

class ScheduleChange {
  const ScheduleChange({
    required this.id,
    required this.scheduleDate,
    required this.group,
    required this.detectedAt,
    required this.previousSchedule,
    required this.currentSchedule,
  });

  final int id;
  final String scheduleDate;
  final String group;
  final DateTime detectedAt;
  final Map<String, dynamic>? previousSchedule;
  final Map<String, dynamic>? currentSchedule;

  factory ScheduleChange.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic>? schedule(Object? value) => value is Map
        ? Map<String, dynamic>.from(value)
        : null;

    return ScheduleChange(
      id: json['id'] as int,
      scheduleDate: json['scheduleDate'] as String,
      group: json['group'] as String,
      detectedAt: DateTime.parse(json['detectedAt'] as String),
      previousSchedule: schedule(json['previousSchedule']),
      currentSchedule: schedule(json['currentSchedule']),
    );
  }
}

class ScheduleTransition {
  const ScheduleTransition(this.before, this.after, this.start, this.end);

  final PowerState before;
  final PowerState after;
  final int start;
  final int end;
}

List<ScheduleTransition> scheduleTransitions(ScheduleChange change) {
  final before = change.previousSchedule;
  final after = change.currentSchedule;
  if (before == null || after == null) return const [];

  final previousStates = <PowerState>[];
  final currentStates = <PowerState>[];
  for (var hour = 1; hour <= 24; hour++) {
    previousStates.addAll(halves(before['$hour']));
    currentStates.addAll(halves(after['$hour']));
  }

  final result = <ScheduleTransition>[];
  int? start;
  PowerState? oldState;
  PowerState? newState;
  void flush(int end) {
    if (start != null && oldState != null && newState != null) {
      result.add(ScheduleTransition(oldState!, newState!, start!, end));
    }
    start = null;
    oldState = null;
    newState = null;
  }

  for (var slot = 0; slot < 48; slot++) {
    final oldValue = previousStates[slot];
    final newValue = currentStates[slot];
    if (oldValue == newValue) {
      flush(slot);
      continue;
    }
    if (start == null || oldState != oldValue || newState != newValue) {
      flush(slot);
      start = slot;
      oldState = oldValue;
      newState = newValue;
    }
  }
  flush(48);
  return result;
}

Schedule parseSchedule(Object? payload) {
  if (payload is! Map<String, dynamic>) {
    throw const FormatException('Невідомий формат даних графіка.');
  }
  final fact = payload['fact'];
  final data = fact is Map<String, dynamic> ? fact['data'] : null;
  if (fact is! Map<String, dynamic> || data is! Map<String, dynamic>) {
    throw const FormatException('Невідомий формат даних графіка.');
  }
  final days = <ScheduleDay>[];
  for (final entry in data.entries) {
    final seconds = int.tryParse(entry.key.trim());
    final groupsMap = entry.value;
    if (seconds == null || groupsMap is! Map<String, dynamic>) {
      throw const FormatException('Невідомий формат дня графіка.');
    }
    final moment = DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    days.add(ScheduleDay(kyivParts(moment).date, seconds, groupsMap));
  }
  days.sort((a, b) => a.timestamp.compareTo(b.timestamp));
  final attention = payload['attention'];
  final status = payload['lastUpdateStatus'];
  String? text(Object? value) => value is String ? value : null;
  return Schedule(
    days: days,
    updated: text(fact['update']) ?? text(fact['updateFact']),
    mirrorUpdated: text(payload['lastUpdated']),
    attention: attention is Map<String, dynamic> ? text(attention['text']) : null,
    sourceError: status is Map<String, dynamic> && status['ok'] == false
        ? 'Джерелу не вдалося оновити дані ДТЕК. Графік може бути застарілим.'
        : null,
  );
}

class NextChange {
  const NextChange(this.state, this.end, this.next);

  final PowerState state;
  final int end;
  final PowerState? next;

  @override
  bool operator ==(Object other) =>
      other is NextChange &&
      other.state == state &&
      other.end == end &&
      other.next == next;

  @override
  int get hashCode => Object.hash(state, end, next);
}

// Finds when the current state ends, merging today's and tomorrow's intervals across midnight.
NextChange? nextChange(Schedule schedule, String group, String date, int slot) {
  final merged = <Interval>[];
  var day = date;
  for (var offset = 0; offset < 2; offset++, day = addDay(day)) {
    final data = schedule.dayFor(day)?.forGroup(group);
    if (data == null) break;
    for (final item in intervals(data)) {
      final start = item.start + offset * 48;
      final end = item.end + offset * 48;
      if (merged.isNotEmpty &&
          merged.last.state == item.state &&
          merged.last.end == start) {
        merged[merged.length - 1] = Interval(item.state, merged.last.start, end);
      } else {
        merged.add(Interval(item.state, start, end));
      }
    }
  }
  final index = merged.indexWhere((i) => i.start <= slot && i.end > slot);
  if (index < 0) return null;
  return NextChange(
    merged[index].state,
    merged[index].end,
    index + 1 < merged.length ? merged[index + 1].state : null,
  );
}

int secondsUntilSlot(int end, KyivTime now) {
  final seconds = (end * 30 - (now.hour * 60 + now.minute)) * 60 - now.second;
  return seconds < 0 ? 0 : seconds;
}
