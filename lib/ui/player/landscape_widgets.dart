part of 'landscape_player_page.dart';

String _two(int value) => value.toString().padLeft(2, '0');

class _FullSystemStatus extends StatefulWidget {
  const _FullSystemStatus({required this.active, required this.showClock});
  final bool active;
  final bool showClock;

  @override
  State<_FullSystemStatus> createState() => _FullSystemStatusState();
}

class _FullSystemStatusState extends State<_FullSystemStatus> {
  static const _interval = Duration(seconds: 20);
  Timer? _clockTimer;
  DateTime _now = DateTime.now();
  DateTime? _lastBatteryAt;
  bool _batteryLoading = false;
  ({int level, bool charging})? _battery;

  @override
  void initState() {
    super.initState();
    _sync(fromLifecycle: true);
  }

  @override
  void didUpdateWidget(_FullSystemStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _sync(fromLifecycle: true);
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  void _sync({required bool fromLifecycle}) {
    if (!widget.active) {
      _clockTimer?.cancel();
      _clockTimer = null;
      return;
    }
    _tick(notify: !fromLifecycle);
    _clockTimer ??= Timer.periodic(_interval, (_) => _tick(notify: true));
  }

  void _tick({required bool notify}) {
    final now = DateTime.now();
    if (now.hour != _now.hour || now.minute != _now.minute) {
      if (notify && mounted) {
        setState(() => _now = now);
      } else {
        _now = now;
      }
    }
    if (!_batteryLoading &&
        (_lastBatteryAt == null ||
            now.difference(_lastBatteryAt!) >= _interval)) {
      _lastBatteryAt = now;
      _batteryLoading = true;
      unawaited(_pollBattery());
    }
  }

  Future<void> _pollBattery() async {
    try {
      final battery = await AppDevice.battery();
      if (!mounted) return;
      if (battery != _battery) {
        if (widget.active) {
          setState(() => _battery = battery);
        } else {
          _battery = battery;
        }
      }
    } finally {
      _batteryLoading = false;
    }
  }

  Widget _batteryMark(({int level, bool charging}) battery) {
    const levels = [
      Icons.battery_0_bar_rounded,
      Icons.battery_1_bar_rounded,
      Icons.battery_2_bar_rounded,
      Icons.battery_3_bar_rounded,
      Icons.battery_4_bar_rounded,
      Icons.battery_5_bar_rounded,
      Icons.battery_6_bar_rounded,
      Icons.battery_full_rounded,
    ];
    final level = battery.level.clamp(0, 100);
    return Semantics(
      label: tr('电量 {0}%', [level]),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          Icon(
            battery.charging
                ? Icons.battery_charging_full_rounded
                : levels[(level * 7 / 100).round()],
            size: 18,
            color: Colors.white,
          ),
          Text(
            '$level%',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final battery = _battery;
    if (battery == null && !widget.showClock) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (battery != null) ...[
          _batteryMark(battery),
          const SizedBox(width: 12),
        ],
        if (widget.showClock)
          Text(
            '${_two(_now.hour)}:${_two(_now.minute)}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }
}

class _Shade extends StatelessWidget {
  const _Shade({required this.height, required this.top});
  final double height;
  final bool top;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: height,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: top ? Alignment.topCenter : Alignment.bottomCenter,
          end: top ? Alignment.bottomCenter : Alignment.topCenter,
          colors: const [Color(0x99000000), Color(0x00000000)],
        ),
      ),
    ),
  );
}
