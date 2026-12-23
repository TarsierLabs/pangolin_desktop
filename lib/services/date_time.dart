import 'dart:async';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:intl/intl.dart';

class DateTimeServiceFactory extends ServiceFactory<DateTimeService> {
  const DateTimeServiceFactory();

  @override
  DateTimeService build() => _DateTimeServiceImpl();
}

abstract class DateTimeService extends ListenableService {
  DateTimeService();

  static DateTimeService get current {
    return ServiceManager.getService<DateTimeService>()!;
  }

  DateTime get date;

  String get formattedDate;
  String get formattedTime;
}

class _DateTimeServiceImpl extends DateTimeService {
  CustomizationService get customization => CustomizationService.current;

  Timer? _timer;
  late DateTime _lastDate;

  @override
  DateTime get date => _lastDate;

  @override
  String get formattedDate => DateFormat("dd.MM.yyyy").format(date);

  @override
  String get formattedTime => DateFormat("Hms").format(date);

  @override
  Future<void> start() async {
    await ServiceManager.waitForService<CustomizationService>();

    _lastDate = DateTime.now();
    // Wake once per second, just after each second boundary, instead of
    // every 200 ms. Re-aligns on every tick, so it can't drift.
    _scheduleNextTick();

    CustomizationService.current.addListener(notifyListeners);
  }

  @override
  void stop() {
    _timer?.cancel();
    CustomizationService.current.removeListener(notifyListeners);
  }

  void _scheduleNextTick() {
    _timer = Timer(durationUntilNextSecond(DateTime.now()), _tick);
  }

  void _tick() {
    _lastDate = DateTime.now();
    notifyListeners();
    _scheduleNextTick();
  }
}

/// Time from [now] until just after the next whole second (5 ms slack so the
/// tick lands after the boundary rather than a hair before it).
Duration durationUntilNextSecond(DateTime now) {
  final int intoSecondUs = now.millisecond * 1000 + now.microsecond;
  return Duration(microseconds: 1000000 - intoSecondUs + 5000);
}
