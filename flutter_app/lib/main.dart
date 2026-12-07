import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException;
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';

import 'package:material_ui/material_ui.dart' hide Interval;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'notifications.dart';
import 'schedule.dart';
import 'widgets.dart';

const scheduleApiUrl =
    'https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net/api/schedule';
final dtekUrl = Uri.parse('https://www.dtek-krem.com.ua/ua/shutdowns');
const groupKey = 'kyiv-region-group';
const favoritesKey = 'kyiv-region-favorites';
const functionInterval = Duration(minutes: 10);
const functionProcessingDelay = Duration(seconds: 15);
const requestTimeout = Duration(seconds: 9);
const scheduleChangesApiUrl =
    'https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net/api/changes';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  await ScheduleNotifications.initialize();
  runApp(const LightApp());
}

class LightApp extends StatelessWidget {
  const LightApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Графік світла',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Palette.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Palette.accent,
          brightness: Brightness.dark,
          surface: Palette.background,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: const Color(0xFF0D1426),
          indicatorColor: const Color(0xFF2A2410),
          labelTextStyle: WidgetStateProperty.all(
            const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
          ),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _client = http.Client();
  SharedPreferences? _prefs;
  Timer? _ticker;
  Timer? _poller;
  Timer? _changesPoller;
  bool _inFlight = false;
  bool _changesInFlight = false;
  bool _changesRefreshQueued = false;
  bool _polling = false;
  bool _groupChanged = false;
  bool _favoritesChanged = false;

  int _tab = 0;
  bool _tomorrow = false;
  String _group = '6.1';
  List<String> _favorites = [];
  bool _storageReady = false;
  String? _storageError;
  Schedule? _schedule;
  List<ScheduleChange> _changes = [];
  bool _changesLoading = true;
  String? _changesError;
  String? _error;
  DateTime? _checkedAt;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPrefs();
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _client.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _stop();
    }
  }

  void _start() {
    _stop();
    _polling = true;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    unawaited(_refreshAndSchedule());
    unawaited(_refreshChangesAndSchedule());
  }

  Duration _untilNextFunctionRefresh() {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final interval = functionInterval.inMilliseconds;
    final nextBoundary = ((now ~/ interval) + 1) * interval;
    return Duration(
      milliseconds: nextBoundary + functionProcessingDelay.inMilliseconds - now,
    );
  }

  Future<void> _refreshAndSchedule() async {
    await _refresh();
    if (!mounted || !_polling) return;
    _poller = Timer(_untilNextFunctionRefresh(), () {
      unawaited(_refreshAndSchedule());
    });
  }

  Future<void> _refreshChangesAndSchedule() async {
    await _refreshChanges();
    if (!mounted || !_polling) return;
    _changesPoller = Timer(_untilNextFunctionRefresh(), () {
      unawaited(_refreshChangesAndSchedule());
    });
  }

  void _stop() {
    _polling = false;
    _ticker?.cancel();
    _poller?.cancel();
    _changesPoller?.cancel();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      if (!mounted) return;
      setState(() {
        final savedGroup = prefs.getString(groupKey);
        if (!_groupChanged &&
            savedGroup != null &&
            groups.contains(savedGroup)) {
          _group = savedGroup;
        }
        final saved = prefs.getStringList(favoritesKey);
        if (!_favoritesChanged && saved != null) {
          _favorites = groups.where(saved.contains).take(1).toList();
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _storageError = 'Не вдалося прочитати збережені дані.');
      }
    } finally {
      if (mounted) setState(() => _storageReady = true);
    }
    if (_favorites.isNotEmpty) await _refreshChanges();
    unawaited(ScheduleNotifications.syncFavorite(_favorites.isEmpty ? null : _favorites.first));
  }

  Future<void> _save(
    Future<bool> Function(SharedPreferences prefs) write,
  ) async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      await write(prefs);
      if (mounted) setState(() => _storageError = null);
    } catch (_) {
      if (mounted) setState(() => _storageError = 'Не вдалося зберегти зміни.');
    }
  }

  void _selectGroup(String value) {
    _groupChanged = true;
    setState(() => _group = value);
    _save((prefs) => prefs.setString(groupKey, value));
  }

  void _toggleFavorite(String value) {
    _favoritesChanged = true;
    final next = _favorites.contains(value) ? <String>[] : <String>[value];
    setState(() => _favorites = next);
    _save((prefs) => prefs.setStringList(favoritesKey, next));
    unawaited(ScheduleNotifications.syncFavorite(next.isEmpty ? null : next.first));
    unawaited(_refreshChanges());
  }

  void _openGroup(String value) {
    _selectGroup(value);
    setState(() => _tab = 1);
  }

  Future<void> _refreshChanges() async {
    if (_favorites.isEmpty) {
      if (mounted) {
        setState(() {
          _changes = [];
          _changesLoading = false;
          _changesError = null;
        });
      }
      if (_changesInFlight) _changesRefreshQueued = true;
      return;
    }
    if (_changesInFlight) {
      _changesRefreshQueued = true;
      return;
    }

    _changesInFlight = true;
    try {
      final uri = Uri.parse(scheduleChangesApiUrl).replace(
        queryParameters: {'groups': _favorites, 'limit': '100'},
      );
      final response = await _client
          .get(uri, headers: const {'Cache-Control': 'no-cache'})
          .timeout(requestTimeout);
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final payload = jsonDecode(utf8.decode(response.bodyBytes));
      final rows = payload is Map<String, dynamic> ? payload['changes'] : null;
      if (rows is! List) {
        throw const FormatException('Невідомий формат історії змін.');
      }
      final parsed = rows
          .whereType<Map>()
          .map((row) => ScheduleChange.fromJson(Map<String, dynamic>.from(row)))
          .toList();
      if (mounted) {
        setState(() {
          _changes = parsed;
          _changesLoading = false;
          _changesError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _changesLoading = false;
          _changesError = error is HttpException
              ? 'Не вдалося завантажити зміни: ${error.message}.'
              : 'Не вдалося завантажити історію змін.';
        });
      }
    } finally {
      _changesInFlight = false;
      if (_changesRefreshQueued) {
        _changesRefreshQueued = false;
        if (mounted) unawaited(_refreshChanges());
      }
    }
  }

  Future<void> _refreshMonitor() async {
    await Future.wait([_refresh(), _refreshChanges()]);
  }

  Future<void> _refresh() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final uri = Uri.parse(
        '$scheduleApiUrl?t=${DateTime.now().millisecondsSinceEpoch}',
      );
      final response = await _client
          .get(uri, headers: const {'Cache-Control': 'no-cache'})
          .timeout(requestTimeout);
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final parsed = parseSchedule(jsonDecode(utf8.decode(response.bodyBytes)));
      if (!mounted) return;
      setState(() {
        _schedule = parsed;
        _checkedAt = DateTime.now();
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      final reason = err is TimeoutException
          ? 'час очікування минув'
          : err is FormatException
          ? err.message
          : err is HttpException
          ? err.message
          : 'немає з\'єднання';
      setState(() => _error = 'Не вдалося оновити графік: $reason.');
    } finally {
      _inFlight = false;
    }
  }

  Future<void> _openDtek() async {
    var opened = false;
    try {
      opened = await launchUrl(dtekUrl, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      setState(() => _error = 'Не вдалося відкрити сайт ДТЕК.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final schedule = _schedule;
    final now = kyivParts(_now);
    final tomorrowDay = schedule?.dayFor(addDay(now.date));
    final showTomorrow = _tomorrow && tomorrowDay != null;

    final body = <Widget>[
      const SizedBox(height: 8),
      Row(
        children: [
          const BrandLogo(size: 56),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ДТЕК · КИЇВСЬКА ОБЛАСТЬ',
                  style: TextStyle(
                    color: Palette.accent,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    letterSpacing: 1.1,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'Графік світла',
                  style: TextStyle(
                    color: Palette.text,
                    fontWeight: FontWeight.w800,
                    fontSize: 27,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      const Text(
        'Час у Києві · актуальний графік із сервера',
        style: TextStyle(color: Palette.muted),
      ),
      _topTabs(),
      ..._notices(schedule),
      if (_tab == 2)
        ..._changesTab(now)
      else if (schedule != null)
        ...(_tab == 0
            ? _favoritesTab(
                schedule,
                now,
                showTomorrow ? tomorrowDay : null,
                tomorrowDay != null,
              )
            : _allTab(schedule, now, tomorrowDay, showTomorrow)),
      if (schedule != null) ..._meta(schedule),
      const SizedBox(height: 18),
      FilledButton.tonal(
        onPressed: _refresh,
        child: const Text('Оновити зараз'),
      ),
      const SizedBox(height: 18),
      const Text(
        'Дані з публічного стороннього дзеркала outage-data-ua, яке збирає графіки ДТЕК. '
        'Сервер перевіряє джерело графіка кожні 10 хвилин.',
        style: TextStyle(color: Palette.faint, fontSize: 12, height: 1.5),
      ),
      TextButton(
        onPressed: _openDtek,
        style: TextButton.styleFrom(
          alignment: Alignment.centerLeft,
          padding: EdgeInsets.zero,
        ),
        child: const Text('Відкрити офіційний сайт ДТЕК ↗'),
      ),
    ];

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refreshMonitor,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: body,
          ),
        ),
      ),
    );
  }

  Widget _topTabs() => Container(
    margin: const EdgeInsets.only(top: 16),
    padding: const EdgeInsets.all(5),
    decoration: BoxDecoration(
      color: const Color(0xFF0D1426),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Palette.border),
    ),
    child: Row(children: [
      for (final entry in const [(0, '★', 'Моя група'), (1, '⚡', 'Усі групи'), (2, '↻', 'Зміни')])
        Expanded(child: Material(
          color: _tab == entry.$1 ? const Color(0xFF2A2410) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _tab = entry.$1),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(entry.$2, style: TextStyle(color: _tab == entry.$1 ? Palette.accent : Palette.muted)),
                const SizedBox(height: 3),
                Text(entry.$3, style: TextStyle(color: _tab == entry.$1 ? Palette.accent : Palette.muted, fontSize: 11, fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        )),
    ]),
  );

  List<Widget> _notices(Schedule? schedule) {
    Widget warning(String text) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        text,
        style: const TextStyle(color: Color(0xFFFDA4AF), height: 1.4),
      ),
    );
    final attention = schedule?.attention;
    final sourceError = schedule?.sourceError;
    return [
      if (_storageError != null) warning(_storageError!),
      if (schedule == null && _error == null)
        const Padding(
          padding: EdgeInsets.all(30),
          child: Center(
            child: CircularProgressIndicator(color: Palette.accent),
          ),
        ),
      if (_error != null)
        warning(
          '$_error${schedule != null ? ' Показано останні отримані дані.' : ''}',
        ),
      if (sourceError != null) warning(sourceError),
      if (attention != null)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 18),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF3B2A12),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFF78541C)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Повідомлення ДТЕК',
                style: TextStyle(
                  color: Color(0xFFFDE68A),
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                attention,
                style: const TextStyle(color: Color(0xFFFEF3C7), height: 1.4),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Text(
      text,
      style: const TextStyle(
        color: Palette.text,
        fontWeight: FontWeight.w700,
        fontSize: 20,
      ),
    ),
  );

  List<Widget> _favoritesTab(
    Schedule schedule,
    KyivTime now,
    ScheduleDay? tomorrow,
    bool hasTomorrow,
  ) {
    return [
      _sectionTitle('Обрані групи'),
      if (_storageReady && _favorites.isEmpty)
        Panel(
          radius: 22,
          padding: const EdgeInsets.all(28),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              children: [
                const Icon(
                  Icons.star_border_rounded,
                  color: Palette.accent,
                  size: 44,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Поки що немає обраних груп',
                  style: TextStyle(
                    color: Palette.text,
                    fontWeight: FontWeight.w700,
                    fontSize: 17,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Відкрийте «Усі групи» і натисніть зірочку біля потрібної групи.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Palette.muted, height: 1.4),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () => setState(() => _tab = 1),
                  style: FilledButton.styleFrom(
                    backgroundColor: Palette.accent,
                    foregroundColor: Palette.onAccent,
                  ),
                  child: const Text('Обрати групи'),
                ),
              ],
            ),
          ),
        ),
      if (_favorites.isNotEmpty)
        DaySwitch(
          tomorrow: tomorrow != null,
          hasTomorrow: hasTomorrow,
          onChanged: (value) => setState(() => _tomorrow = value),
        ),
      for (final value in _favorites) ...[
        _favoriteCard(schedule, value, now, tomorrow),
        _sectionTitle('Зміни для групи $value'),
        if (_changesLoading && _changes.isEmpty)
          const Center(child: CircularProgressIndicator(color: Palette.accent))
        else if (_changesError != null)
          Text(_changesError!, style: const TextStyle(color: Color(0xFFFDA4AF)))
        else if (_changes.isEmpty)
          const Text('Поки що змін графіка немає.', style: TextStyle(color: Palette.muted))
        else
          for (final change in _changes) _changeCard(change, now),
      ],
    ];
  }

  List<Widget> _changesTab(KyivTime now) {
    return [
      _sectionTitle('Монітор змін'),
      const Padding(
        padding: EdgeInsets.only(bottom: 14),
        child: Text(
          'Зміни для обраних груп · сервер звіряє графік кожні 10 хвилин',
          style: TextStyle(color: Palette.muted, height: 1.4),
        ),
      ),
      if (_favorites.isEmpty)
        Panel(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Icon(Icons.star_border_rounded, color: Palette.accent, size: 42),
              const SizedBox(height: 10),
              const Text(
                'Спершу оберіть групи',
                style: TextStyle(color: Palette.text, fontWeight: FontWeight.w700, fontSize: 17),
              ),
              const SizedBox(height: 6),
              const Text(
                'Тут з’являтимуться зміни графіків для груп, які ви додали в обрані.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Palette.muted, height: 1.4),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () => setState(() => _tab = 1),
                style: FilledButton.styleFrom(backgroundColor: Palette.accent, foregroundColor: Palette.onAccent),
                child: const Text('Знайти групи'),
              ),
            ],
          ),
        )
      else if (_changesLoading && _changes.isEmpty)
        const Padding(
          padding: EdgeInsets.all(28),
          child: Center(child: CircularProgressIndicator(color: Palette.accent)),
        )
      else if (_changesError != null)
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_changesError!, style: const TextStyle(color: Color(0xFFFDA4AF))),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => unawaited(_refreshChanges()),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Спробувати ще'),
                ),
              ),
            ],
          ),
        )
      else if (_changes.isEmpty)
        Panel(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Icon(Icons.check_circle_outline_rounded, color: Color(0xFF22C55E), size: 42),
              const SizedBox(height: 10),
              const Text(
                'Поки без змін',
                style: TextStyle(color: Palette.text, fontWeight: FontWeight.w700, fontSize: 17),
              ),
              const SizedBox(height: 6),
              const Text(
                'Коли графік сьогодні або на завтра оновиться, тут з’явиться зрозумілий опис змін.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Palette.muted, height: 1.4),
              ),
            ],
          ),
        )
      else ...[
        Text(
          'ОСТАННІ ЗМІНИ · ${_changes.length}',
          style: const TextStyle(color: Palette.faint, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1),
        ),
        const SizedBox(height: 12),
        for (final change in _changes) _changeCard(change, now),
      ],
    ];
  }

  Widget _changeCard(ScheduleChange change, KyivTime now) {
    final dateLabel = change.scheduleDate == now.date
        ? 'СЬОГОДНІ'
        : change.scheduleDate == addDay(now.date)
        ? 'ЗАВТРА'
        : formatDate(change.scheduleDate);
    final detected = kyivParts(change.detectedAt);
    final published = change.previousSchedule == null && change.currentSchedule != null;
    final removed = change.currentSchedule == null;
    final badge = published
        ? 'НОВИЙ ГРАФІК'
        : removed
        ? 'ГРАФІК ЗНЯТО'
        : 'ЗМІНА ГРАФІКА';

    return Panel(
      padding: const EdgeInsets.all(17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Група ${change.group}', style: const TextStyle(color: Palette.text, fontWeight: FontWeight.w800, fontSize: 19)),
                    const SizedBox(height: 3),
                    Text('$dateLabel · перевірено о ${twoDigits(detected.hour)}:${twoDigits(detected.minute)}',
                        style: const TextStyle(color: Palette.muted, fontSize: 12)),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: const Color(0xFF2A2410), borderRadius: BorderRadius.circular(20)),
                child: Text(badge, style: const TextStyle(color: Palette.accent, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 13),
            child: Divider(height: 1, color: Palette.border),
          ),
          if (published) ...[
            const Text('Опубліковано графік', style: TextStyle(color: Palette.text, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final range in stateRanges(intervals(change.currentSchedule!)).take(3))
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text('${rangePrefix(range.key)}: ${range.value}', style: TextStyle(color: stateColor(range.key), fontSize: 13, height: 1.35)),
              ),
          ] else if (removed)
            const Text('Графік прибрали з джерела.', style: TextStyle(color: Palette.muted, height: 1.4))
          else ...[
            const Text('Зміни в графіку', style: TextStyle(color: Palette.text, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            for (final transition in scheduleTransitions(change))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(top: 5),
                      decoration: BoxDecoration(color: stateColor(transition.after), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${formatTime(transition.start)}–${formatTime(transition.end)}', style: const TextStyle(color: Palette.text, fontWeight: FontWeight.w700)),
                          Text('${stateShort(transition.before)} → ${stateShort(transition.after)}', style: TextStyle(color: stateColor(transition.after), fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  String twoDigits(int value) => value.toString().padLeft(2, '0');

  Interval? _currentInterval(List<Interval>? list, int slot) {
    if (list == null) return null;
    for (final item in list) {
      if (item.start <= slot && item.end > slot) return item;
    }
    return null;
  }

  String _scheduleHours(List<Interval> list, PowerState state) {
    final minutes = list.where((item) => item.state == state)
        .fold<int>(0, (total, item) => total + (item.end - item.start) * 30);
    final hours = minutes ~/ 60;
    final remainder = minutes % 60;
    if (remainder == 0) return '$hours год';
    if (hours == 0) return '$remainder хв';
    return '$hours год $remainder хв';
  }

  Widget _favoriteCard(
    Schedule schedule,
    String value,
    KyivTime now,
    ScheduleDay? tomorrow,
  ) {
    final today = schedule.dayFor(now.date)?.forGroup(value);
    final todayList = today == null ? null : intervals(today);
    final interval = _currentInterval(todayList, now.slot);
    final tomorrowData = tomorrow?.forGroup(value);
    final tomorrowList = tomorrowData == null ? null : intervals(tomorrowData);
    final visibleList = tomorrow != null ? tomorrowList : todayList;
    final subtitle = tomorrow == null
        ? (interval != null
              ? 'Зараз до ${formatTime(interval.end)}'
              : 'На сьогодні немає даних')
        : (tomorrowList != null ? 'Графік на завтра' : 'На завтра немає даних');
    return Panel(
      onTap: () => _openGroup(value),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Група $value',
                      style: const TextStyle(
                        color: Palette.text,
                        fontWeight: FontWeight.w800,
                        fontSize: 20,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(color: Palette.muted),
                    ),
                  ],
                ),
              ),
              StatusPill(state: interval?.state ?? PowerState.unknown),
              const SizedBox(width: 8),
              StarButton(active: true, onPressed: () => _toggleFavorite(value)),
            ],
          ),
          Countdown(schedule: schedule, group: value, now: now),
          const SizedBox(height: 14),
          Timeline(
            list: visibleList,
            slot: tomorrow != null ? null : now.slot,
          ),
          if (visibleList != null) ...[
            const SizedBox(height: 12),
            Text('Світло є: ${_scheduleHours(visibleList, PowerState.on)} · без світла: ${_scheduleHours(visibleList, PowerState.off)}', style: const TextStyle(color: Palette.text, fontWeight: FontWeight.w700)),
            for (final range in stateRanges(visibleList))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${rangePrefix(range.key)}: ${range.value}',
                  style: TextStyle(
                    color: stateColor(range.key),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            for (final item in visibleList)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: IntrinsicHeight(child: Row(children: [
                  Container(width: 4, decoration: BoxDecoration(color: stateColor(item.state), borderRadius: BorderRadius.circular(2))),
                  const SizedBox(width: 12),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${formatTime(item.start)} – ${formatTime(item.end)}', style: const TextStyle(color: Palette.text, fontWeight: FontWeight.w700, fontSize: 16)),
                    Text(stateLabel(item.state), style: TextStyle(color: stateColor(item.state), fontSize: 13)),
                  ]),
                ])),
              ),
          ] else
            const Padding(padding: EdgeInsets.only(top: 12), child: Text('Немає графіка для цієї групи.', style: TextStyle(color: Palette.muted))),
        ],
      ),
    );
  }

  List<Widget> _allTab(
    Schedule schedule,
    KyivTime now,
    ScheduleDay? tomorrowDay,
    bool showTomorrow,
  ) {
    final today = schedule.dayFor(now.date);
    final todayData = today?.forGroup(_group);
    final todayList = todayData == null ? null : intervals(todayData);
    final current = _currentInterval(todayList, now.slot);
    final state = current?.state ?? PowerState.unknown;
    final shown = showTomorrow ? tomorrowDay : today;
    return [
      _sectionTitle('Усі групи'),
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.5,
          children: [
            for (final value in groups) _groupChip(schedule, value, now),
          ],
        ),
      ),
      Panel(
        color: stateColor(state).withValues(alpha: 0.12),
        borderColor: stateColor(state).withValues(alpha: 0.4),
        radius: 22,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Група $_group',
                        style: const TextStyle(
                          color: Color(0xFFCBD5E1),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        stateLabel(state),
                        style: TextStyle(
                          color: stateColor(state),
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        current != null
                            ? 'До ${formatTime(current.end)}'
                            : 'На сьогодні немає даних',
                        style: const TextStyle(color: Palette.muted),
                      ),
                    ],
                  ),
                ),
                StarButton(
                  large: true,
                  active: _favorites.contains(_group),
                  onPressed: () => _toggleFavorite(_group),
                ),
              ],
            ),
            Countdown(schedule: schedule, group: _group, now: now, large: true),
          ],
        ),
      ),
      const Text(
        'Це прогноз за графіком, а не фактичний стан електропостачання. '
        'Екстрені відключення можуть змінити ситуацію.',
        style: TextStyle(color: Palette.muted, height: 1.4),
      ),
      _sectionTitle('Графік відключень'),
      DaySwitch(
        tomorrow: showTomorrow,
        hasTomorrow: tomorrowDay != null,
        onChanged: (value) => setState(() => _tomorrow = value),
      ),
      if (shown != null)
        _daySchedule(
          shown,
          showTomorrow ? 'Завтра' : 'Сьогодні',
          showTomorrow ? null : now.slot,
        )
      else
        const Text(
          'Графік на сьогодні відсутній.',
          style: TextStyle(color: Color(0xFFFDA4AF)),
        ),
    ];
  }

  Widget _groupChip(Schedule schedule, String value, KyivTime now) {
    final data = schedule.dayFor(now.date)?.forGroup(value);
    final state =
        _currentInterval(
          data == null ? null : intervals(data),
          now.slot,
        )?.state ??
        PowerState.unknown;
    final selected = _group == value;
    return Material(
      color: selected ? const Color(0xFF2A2410) : Palette.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: selected ? Palette.accent : Palette.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _selectGroup(value),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: stateColor(state),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              value,
              style: TextStyle(
                color: selected ? Palette.accent : const Color(0xFFCBD5E1),
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            if (_favorites.contains(value))
              const Padding(
                padding: EdgeInsets.only(left: 4),
                child: Icon(
                  Icons.star_rounded,
                  color: Palette.accent,
                  size: 14,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _daySchedule(ScheduleDay day, String label, int? slot) {
    final data = day.forGroup(_group);
    final list = data == null ? null : intervals(data);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label · ${formatDate(day.date)}',
            style: const TextStyle(
              color: Palette.text,
              fontWeight: FontWeight.w700,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 12),
          Timeline(list: list, slot: slot),
          const SizedBox(height: 14),
          if (list != null)
            for (final item in list)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: IntrinsicHeight(
                  child: Row(
                    children: [
                      Container(
                        width: 4,
                        decoration: BoxDecoration(
                          color: stateColor(item.state),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${formatTime(item.start)} – ${formatTime(item.end)}',
                            style: const TextStyle(
                              color: Palette.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            stateLabel(item.state),
                            style: TextStyle(
                              color: stateColor(item.state),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              )
          else
            const Text(
              'Немає графіка для цієї групи.',
              style: TextStyle(color: Palette.muted),
            ),
        ],
      ),
    );
  }

  List<Widget> _meta(Schedule schedule) {
    String two(int v) => v.toString().padLeft(2, '0');
    final checked = _checkedAt;
    final expectedUtcMs =
        ((_now.toUtc().millisecondsSinceEpoch ~/ functionInterval.inMilliseconds) + 1) *
                functionInterval.inMilliseconds +
            functionProcessingDelay.inMilliseconds;
    final expected = kyivParts(
      DateTime.fromMillisecondsSinceEpoch(expectedUtcMs, isUtc: true),
    );
    final checkedText = checked == null
        ? '—'
        : (() {
            final local = kyivParts(checked);
            return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
          })();
    final lines = [
      'Графік ДТЕК: ${schedule.updated ?? 'час не вказано'} (Київ)',
      'Останнє оновлення сервера: ${schedule.mirrorUpdated ?? 'час не вказано'} (Київ)',
      'Останнє оновлення в застосунку: $checkedText (Київ)',
      'Наступна очікувана перевірка: ${two(expected.hour)}:${two(expected.minute)}:${two(expected.second)} (Київ)',
    ];
    return [
      const SizedBox(height: 8),
      for (final line in lines)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            line,
            style: const TextStyle(color: Palette.faint, fontSize: 12),
          ),
        ),
    ];
  }
}
