import 'package:flutter_test/flutter_test.dart';
import 'package:kyiv_light/schedule.dart';

Map<String, dynamic> full(String value) =>
    {for (var i = 1; i <= 24; i++) '$i': value};

Schedule scheduleOf(Map<String, Map<String, dynamic>> byDate) => Schedule(
      days: [
        for (final entry in byDate.entries)
          ScheduleDay(entry.key, 0, {'GPV1.1': entry.value}),
      ],
    );

void main() {
  test('DTEK values map to the correct half hours', () {
    expect(halves('yes'), [PowerState.on, PowerState.on]);
    expect(halves('first'), [PowerState.off, PowerState.on]);
    expect(halves('second'), [PowerState.on, PowerState.off]);
    expect(halves('mfirst'), [PowerState.maybe, PowerState.on]);
    expect(halves('unexpected'), [PowerState.unknown, PowerState.unknown]);
    expect(halves(null), [PowerState.unknown, PowerState.unknown]);
  });

  test('intervals merge adjacent half hours', () {
    final day = full('yes')
      ..['3'] = 'second'
      ..['4'] = 'no';
    expect(intervals(day).take(3).toList(), const [
      Interval(PowerState.on, 0, 5),
      Interval(PowerState.off, 5, 8),
      Interval(PowerState.on, 8, 48),
    ]);
    expect(formatTime(47), '23:30');
    expect(formatTime(48), '24:00');
  });

  test('Kyiv time follows daylight saving rules', () {
    expect(kyivParts(DateTime.utc(2026, 12, 1, 14, 30, 5)).hour, 16);
    expect(kyivParts(DateTime.utc(2026, 7, 1, 21, 30)).date, '2026-07-02');
    expect(kyivParts(DateTime.utc(2026, 3, 29, 0, 59)).hour, 2);
    expect(kyivParts(DateTime.utc(2026, 3, 29, 1, 0)).hour, 4);
    expect(kyivParts(DateTime.utc(2026, 10, 25, 0, 59)).hour, 3);
    expect(kyivParts(DateTime.utc(2026, 10, 25, 1, 0)).hour, 3);
    expect(addDay('2026-12-31'), '2027-01-01');
  });

  test('parseSchedule reads days and rejects invalid payloads', () {
    final parsed = parseSchedule({
      'fact': {
        'update': '01.12.2026 08:07',
        'data': {
          '1796076000': {'GPV1.1': full('yes')},
        },
      },
      'lastUpdated': 'now',
      'attention': {'text': 'warn'},
      'lastUpdateStatus': {'ok': false},
    });
    expect(parsed.days.single.date, '2026-12-01');
    expect(parsed.updated, '01.12.2026 08:07');
    expect(parsed.attention, 'warn');
    expect(parsed.sourceError, isNotNull);
    expect(parsed.days.single.forGroup('1.1'), isNotNull);
    expect(parsed.days.single.forGroup('9.9'), isNull);
    expect(() => parseSchedule(null), throwsFormatException);
    expect(() => parseSchedule({'fact': {'data': []}}), throwsFormatException);
    expect(
      () => parseSchedule({'fact': {'data': {'x': {}}}}),
      throwsFormatException,
    );
  });

  test('nextChange merges across midnight and counts down', () {
    final schedule = scheduleOf({
      '2026-12-01': full('yes')..['24'] = 'no',
      '2026-12-02': full('yes')
        ..['1'] = 'no'
        ..['2'] = 'second',
    });
    expect(
      nextChange(schedule, '1.1', '2026-12-01', 10),
      const NextChange(PowerState.on, 46, PowerState.off),
    );
    expect(
      nextChange(schedule, '1.1', '2026-12-01', 46),
      const NextChange(PowerState.off, 50, PowerState.on),
    );
    final onlyToday = scheduleOf({'2026-12-01': full('yes')..['24'] = 'no'});
    expect(
      nextChange(onlyToday, '1.1', '2026-12-01', 47),
      const NextChange(PowerState.off, 48, null),
    );
    expect(nextChange(onlyToday, '9.9', '2026-12-01', 10), isNull);
    expect(secondsUntilSlot(46, const KyivTime('d', 22, 45, 20)), 880);
    expect(secondsUntilSlot(2, const KyivTime('d', 1, 10, 0)), 0);
  });
}
