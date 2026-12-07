import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide Interval;

import 'schedule.dart';

class Palette {
  static const background = Color(0xFF080D19);
  static const card = Color(0xFF111A2E);
  static const border = Color(0xFF1E2A44);
  static const muted = Color(0xFF94A3B8);
  static const faint = Color(0xFF64748B);
  static const accent = Color(0xFFFACC15);
  static const onAccent = Color(0xFF1C1400);
  static const text = Color(0xFFF8FAFC);
}

class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 48});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF17233B), Color(0xFF0D1426)],
        ),
        border: Border.all(color: Palette.border),
        boxShadow: const [
          BoxShadow(color: Color(0x3322D3EE), blurRadius: 18, offset: Offset(0, 5)),
        ],
      ),
      child: CustomPaint(painter: _BrandLogoPainter()),
    );
  }
}

class _BrandLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final unit = size.shortestSide;
    canvas.drawCircle(center, unit * 0.38, Paint()..color = const Color(0x33FACC15));
    canvas.drawCircle(center, unit * 0.30, Paint()..color = const Color(0xFF19B7C9));

    final ray = Paint()
      ..color = Palette.accent
      ..strokeWidth = unit * 0.045
      ..strokeCap = StrokeCap.round;
    for (var index = 0; index < 12; index++) {
      final angle = index * math.pi / 6;
      final inner = unit * 0.39;
      final outer = unit * 0.46;
      canvas.drawLine(
        Offset(center.dx + inner * math.cos(angle), center.dy + inner * math.sin(angle)),
        Offset(center.dx + outer * math.cos(angle), center.dy + outer * math.sin(angle)),
        ray,
      );
    }

    final bolt = Path()
      ..moveTo(size.width * 0.56, size.height * 0.20)
      ..lineTo(size.width * 0.34, size.height * 0.54)
      ..lineTo(size.width * 0.48, size.height * 0.54)
      ..lineTo(size.width * 0.41, size.height * 0.80)
      ..lineTo(size.width * 0.68, size.height * 0.43)
      ..lineTo(size.width * 0.54, size.height * 0.43)
      ..close();
    canvas.drawPath(bolt, Paint()..color = const Color(0xFF080D19));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

Color stateColor(PowerState state) => switch (state) {
      PowerState.on => const Color(0xFF22C55E),
      PowerState.off => const Color(0xFFEF4444),
      PowerState.maybe => const Color(0xFFF59E0B),
      PowerState.unknown => const Color(0xFF475569),
    };

String stateLabel(PowerState state) => switch (state) {
      PowerState.on => 'За графіком світло є',
      PowerState.off => 'За графіком світла немає',
      PowerState.maybe => 'Можливе відключення',
      PowerState.unknown => 'Немає даних за графіком',
    };

String stateShort(PowerState state) => switch (state) {
      PowerState.on => 'Світло є',
      PowerState.off => 'Світла немає',
      PowerState.maybe => 'Можливо вимкнуть',
      PowerState.unknown => 'Немає даних',
    };

String rangePrefix(PowerState state) => switch (state) {
      PowerState.off => 'Без світла',
      PowerState.maybe => 'Можливе відключення',
      PowerState.on => 'Світло є',
      PowerState.unknown => 'Немає даних',
    };

String countdownLabel(PowerState next) => switch (next) {
      PowerState.off => 'До відключення',
      PowerState.maybe => 'До можливого відключення',
      PowerState.on => 'До появи світла',
      PowerState.unknown => 'До зміни графіка',
    };

List<MapEntry<PowerState, String>> stateRanges(List<Interval> list) {
  final result = <MapEntry<PowerState, String>>[];
  for (final state in [PowerState.off, PowerState.maybe, PowerState.on]) {
    final text = list
        .where((i) => i.state == state)
        .map((i) => '${formatTime(i.start)}–${formatTime(i.end)}')
        .join(', ');
    if (text.isNotEmpty) result.add(MapEntry(state, text));
  }
  return result;
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.color = Palette.card,
    this.borderColor = Palette.border,
    this.radius = 20,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
  });

  final Widget child;
  final Color color;
  final Color borderColor;
  final double radius;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: borderColor),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class Timeline extends StatelessWidget {
  const Timeline({super.key, required this.list, this.slot});

  final List<Interval>? list;
  final int? slot;

  @override
  Widget build(BuildContext context) {
    final items = list;
    if (items == null) return const SizedBox.shrink();
    return Column(
      children: [
        SizedBox(
          height: 14,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final marker = slot;
              return Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: Row(
                      children: [
                        for (final item in items)
                          Expanded(
                            flex: item.end - item.start,
                            child: ColoredBox(
                              color: stateColor(item.state),
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (marker != null)
                    Positioned(
                      left: constraints.maxWidth * marker / 48 - 1.5,
                      top: 0,
                      bottom: 0,
                      width: 3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final hour in ['00', '06', '12', '18', '24'])
              Text(hour, style: const TextStyle(color: Palette.faint, fontSize: 11)),
          ],
        ),
      ],
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.state});

  final PowerState state;

  @override
  Widget build(BuildContext context) {
    final color = stateColor(state);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            stateShort(state),
            style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class StarButton extends StatelessWidget {
  const StarButton({
    super.key,
    required this.active,
    required this.onPressed,
    this.large = false,
  });

  final bool active;
  final VoidCallback onPressed;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(active ? Icons.star_rounded : Icons.star_border_rounded);
    final tooltip = active ? 'Прибрати з обраних' : 'Додати в обрані';
    if (large) {
      return FilledButton.icon(
        onPressed: onPressed,
        icon: icon,
        label: Text(active ? 'В обраних' : 'В обрані'),
        style: FilledButton.styleFrom(
          backgroundColor: active ? Palette.accent : const Color(0xFF1E293B),
          foregroundColor: active ? Palette.onAccent : const Color(0xFFCBD5E1),
        ),
      );
    }
    return IconButton.filled(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: icon,
      style: IconButton.styleFrom(
        backgroundColor: active ? Palette.accent : const Color(0xFF1E293B),
        foregroundColor: active ? Palette.onAccent : const Color(0xFFCBD5E1),
      ),
    );
  }
}

class DaySwitch extends StatelessWidget {
  const DaySwitch({
    super.key,
    required this.tomorrow,
    required this.hasTomorrow,
    required this.onChanged,
  });

  final bool tomorrow;
  final bool hasTomorrow;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(value: false, label: Text('Сьогодні')),
            ButtonSegment(
              value: true,
              enabled: hasTomorrow,
              label: Text(hasTomorrow ? 'Завтра' : 'Завтра · немає графіка'),
            ),
          ],
          selected: {tomorrow},
          onSelectionChanged: (value) => onChanged(value.first),
          style: SegmentedButton.styleFrom(
            backgroundColor: Palette.card,
            foregroundColor: const Color(0xFFCBD5E1),
            selectedBackgroundColor: Palette.accent,
            selectedForegroundColor: Palette.onAccent,
            side: const BorderSide(color: Palette.border),
          ),
        ),
      ),
    );
  }
}

class Countdown extends StatelessWidget {
  const Countdown({
    super.key,
    required this.schedule,
    required this.group,
    required this.now,
    this.large = false,
  });

  final Schedule schedule;
  final String group;
  final KyivTime now;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final change = nextChange(schedule, group, now.date, now.slot);
    if (change == null) return const SizedBox.shrink();
    final next = change.next;
    if (next == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
          'Графік на завтра ще не опубліковано · дані до ${formatTime(change.end)}',
          style: const TextStyle(color: Palette.muted, fontSize: 12),
        ),
      );
    }
    final total = secondsUntilSlot(change.end, now);
    String two(int v) => v.toString().padLeft(2, '0');
    final clock = '${two(total ~/ 3600)}:${two(total % 3600 ~/ 60)}:${two(total % 60)}';
    return Container(
      width: double.infinity,
      margin: EdgeInsets.only(top: large ? 16 : 14),
      padding: EdgeInsets.only(top: large ? 14 : 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x1AFFFFFF))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${countdownLabel(next)} · ${formatTime(change.end % 48)}',
            style: const TextStyle(
              color: Palette.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            clock,
            style: TextStyle(
              color: stateColor(next),
              fontSize: large ? 38 : 24,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
