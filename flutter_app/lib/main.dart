import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:material_ui/material_ui.dart' hide Interval;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'firebase_config.dart';
import 'account_dialog.dart';
import 'account_service.dart';
import 'notification_service.dart';
import 'schedule.dart';
import 'widgets.dart';

const dataUrl =
    'https://raw.githubusercontent.com/Baskerville42/outage-data-ua/main/data/kyiv-region.json';
final dtekUrl = Uri.parse('https://www.dtek-krem.com.ua/ua/shutdowns');
const groupKey = 'kyiv-region-group';
const favoritesKey = 'kyiv-region-favorites';
const refreshEvery = Duration(seconds: 10);
const requestTimeout = Duration(seconds: 9);

@pragma('vm:entry-point')
Future<void> _firebaseBackgroundHandler(RemoteMessage message) async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: FirebaseConfig.android);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: FirebaseConfig.android);
  FirebaseMessaging.onBackgroundMessage(_firebaseBackgroundHandler);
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
  bool _inFlight = false;
  bool _groupChanged = false;
  bool _favoritesChanged = false;
  NotificationService? _notifications;
  String? _pushToken;
  String? _notificationStatus;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _foregroundNotificationSubscription;
  AccountService? _account;
  StreamSubscription<User?>? _authSubscription;
  User? _user;

  int _tab = 0;
  bool _tomorrow = false;
  String _group = '6.1';
  List<String> _favorites = [];
  bool _storageReady = false;
  String? _storageError;
  Schedule? _schedule;
  String? _error;
  DateTime? _checkedAt;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Firebase.apps.isNotEmpty) {
      _account = AccountService();
      _authSubscription = _account!.authChanges.listen(_onAuthChanged);
      _notifications = NotificationService(FirebaseMessaging.instance);
      _tokenSubscription = _notifications!.onRegistered.listen(_onPushToken);
      _foregroundNotificationSubscription = FirebaseMessaging.onMessage.listen((
        message,
      ) {
        final title = message.notification?.title ?? 'Сповіщення про графік';
        final body = message.notification?.body;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(body == null ? title : '$title\n$body')),
          );
        }
      });
    }
    _loadPrefs();
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tokenSubscription?.cancel();
    _foregroundNotificationSubscription?.cancel();
    _authSubscription?.cancel();
    _notifications?.dispose();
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
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    _poller = Timer.periodic(refreshEvery, (_) => _refresh());
    _refresh();
  }

  void _stop() {
    _ticker?.cancel();
    _poller?.cancel();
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
          _favorites = groups.where(saved.contains).toList();
        }
        _pushToken = prefs.getString(fcmTokenKey);
      });
    } catch (_) {
      if (mounted) {
        setState(() => _storageError = 'Не вдалося прочитати збережені дані.');
      }
    } finally {
      if (mounted) setState(() => _storageReady = true);
    }
    if (_pushToken != null) await _syncNotificationGroups();
    final user = _account?.currentUser;
    if (user != null) await _loadCloudFavorites(user);
  }

  Future<void> _onAuthChanged(User? user) async {
    if (!mounted) return;
    setState(() => _user = user);
    if (user != null && _storageReady) await _loadCloudFavorites(user);
  }

  Future<void> _loadCloudFavorites(User user) async {
    final account = _account;
    if (account == null) return;
    try {
      final remote = await account.readFavorites(user.uid);
      if (remote == null) {
        await account.saveFavorites(user.uid, List<String>.of(_favorites));
        return;
      }
      final favorites = groups.where(remote.contains).toList();
      _favoritesChanged = true;
      if (mounted) setState(() => _favorites = favorites);
      await _save((prefs) => prefs.setStringList(favoritesKey, favorites));
      await _syncNotificationGroups();
    } catch (_) {
      if (mounted) {
        setState(
          () => _notificationStatus =
              'Не вдалося завантажити обрані групи з хмари.',
        );
      }
    }
  }

  Future<void> _showAccountDialog() async {
    final account = _account;
    if (account == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AccountDialog(account: account),
    );
  }

  Future<void> _signOut() async {
    try {
      await _account?.signOut();
    } catch (_) {
      if (mounted) {
        setState(() => _notificationStatus = 'Не вдалося вийти з акаунта.');
      }
    }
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
    final next = groups
        .where(
          (g) =>
              g == value ? !_favorites.contains(value) : _favorites.contains(g),
        )
        .toList();
    setState(() => _favorites = next);
    _save((prefs) => prefs.setStringList(favoritesKey, next));
    _syncNotificationGroups();
    final user = _user;
    if (user != null) {
      _account?.saveFavorites(user.uid, next).catchError((_) {
        if (mounted) {
          setState(
            () => _notificationStatus =
                'Не вдалося зберегти обрані групи у хмарі.',
          );
        }
      });
    }
  }

  Future<void> _enableNotifications() async {
    final service = _notifications;
    if (service == null) {
      setState(
        () => _notificationStatus = 'Firebase для Android ще не налаштовано.',
      );
      return;
    }
    try {
      final token = await service.requestPermissionAndToken();
      if (token == null) {
        setState(
          () => _notificationStatus =
              'Дозвольте сповіщення у налаштуваннях телефона.',
        );
        return;
      }
      await _onPushToken(token);
    } catch (_) {
      if (mounted) {
        setState(
          () => _notificationStatus =
              'Не вдалося увімкнути сповіщення. Перевірте з’єднання.',
        );
      }
    }
  }

  Future<void> _onPushToken(String token) async {
    _pushToken = token;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setString(fcmTokenKey, token);
    if (mounted) setState(() {});
    await _syncNotificationGroups();
  }

  Future<void> _syncNotificationGroups() async {
    final service = _notifications;
    final token = _pushToken;
    if (service == null || token == null || !_storageReady) return;
    try {
      await service.sync(token, List<String>.of(_favorites));
      if (mounted) {
        setState(
          () => _notificationStatus = _favorites.isEmpty
              ? 'Сповіщення вимкнено: додайте групи до обраних.'
              : 'Сповіщення увімкнено лише для обраних груп: ${_favorites.join(', ')}.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _notificationStatus =
              'Не вдалося оновити обрані групи сповіщень.',
        );
      }
    }
  }

  void _openGroup(String value) {
    _selectGroup(value);
    setState(() => _tab = 1);
  }

  Future<void> _refresh() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final uri = Uri.parse(
        '$dataUrl?t=${DateTime.now().millisecondsSinceEpoch}',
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
      const SizedBox(height: 12),
      const Text(
        'ДТЕК · КИЇВСЬКА ОБЛАСТЬ',
        style: TextStyle(
          color: Palette.accent,
          fontWeight: FontWeight.w700,
          fontSize: 12,
          letterSpacing: 1.6,
        ),
      ),
      const SizedBox(height: 6),
      const Text(
        'Графік світла',
        style: TextStyle(
          color: Palette.text,
          fontWeight: FontWeight.w800,
          fontSize: 34,
        ),
      ),
      const Text(
        'Час у Києві · оновлення кожні 10 секунд',
        style: TextStyle(color: Palette.muted),
      ),
      ..._notices(schedule),
      if (schedule != null)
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
        'Перевірка кожні 10 секунд не гарантує, що дзеркало оновлюється так само часто.',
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
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: body,
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (value) => setState(() => _tab = value),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.star_border_rounded),
            selectedIcon: const Icon(Icons.star_rounded, color: Palette.accent),
            label: _favorites.isEmpty
                ? 'Обрані'
                : 'Обрані · ${_favorites.length}',
          ),
          const NavigationDestination(
            icon: Icon(Icons.bolt_outlined),
            selectedIcon: Icon(Icons.bolt, color: Palette.accent),
            label: 'Усі групи',
          ),
        ],
      ),
    );
  }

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
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: OutlinedButton.icon(
          onPressed: _enableNotifications,
          icon: const Icon(Icons.notifications_active_outlined),
          label: const Text('Увімкнути сповіщення'),
        ),
      ),
      if (_notificationStatus != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _notificationStatus!,
            style: const TextStyle(color: Palette.muted, fontSize: 12),
          ),
        ),
      if (_account != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _user == null
              ? OutlinedButton.icon(
                  onPressed: _showAccountDialog,
                  icon: const Icon(Icons.account_circle_outlined),
                  label: const Text('Увійти для синхронізації обраних'),
                )
              : Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Синхронізація обраних · ${_user!.email ?? 'Google'}',
                        style: const TextStyle(
                          color: Palette.muted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    TextButton(onPressed: _signOut, child: const Text('Вийти')),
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
      for (final value in _favorites)
        _favoriteCard(schedule, value, now, tomorrow),
    ];
  }

  Interval? _currentInterval(List<Interval>? list, int slot) {
    if (list == null) return null;
    for (final item in list) {
      if (item.start <= slot && item.end > slot) return item;
    }
    return null;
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
            list: tomorrow != null ? tomorrowList : todayList,
            slot: tomorrow != null ? null : now.slot,
          ),
          if (tomorrow != null && tomorrowList != null)
            for (final range in stateRanges(tomorrowList))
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
    final checkedText = checked == null
        ? '—'
        : '${two(checked.hour)}:${two(checked.minute)}:${two(checked.second)}';
    final lines = [
      'Графік ДТЕК: ${schedule.updated ?? 'час не вказано'} (Київ)',
      'Дзеркало оновлено: ${schedule.mirrorUpdated ?? 'час не вказано'}',
      'Остання успішна перевірка: $checkedText',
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
