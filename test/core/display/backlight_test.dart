import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/display/backlight.dart';

import '../fakes/fake_logind.dart';

class FakeSysfs implements SysfsReader {
  final Map<String, String> files;

  FakeSysfs(this.files);

  @override
  List<String> list(String path) => files.keys
      .where((k) => k.startsWith('$path/'))
      .map((k) => k.substring(path.length + 1).split('/').first)
      .toSet()
      .toList();

  @override
  String? read(String path) => files[path];
}

const String root = '/sys/class/backlight';

void main() {
  test('no backlight (desktop / VM)', () {
    expect(findBacklight(FakeSysfs({})), isNull);
  });

  test('firmware beats platform beats raw; actual_brightness preferred', () {
    final Backlight? b = findBacklight(FakeSysfs({
      '$root/intel_backlight/type': 'raw',
      '$root/intel_backlight/max_brightness': '96000',
      '$root/intel_backlight/brightness': '48000',
      '$root/acpi_video0/type': 'firmware',
      '$root/acpi_video0/max_brightness': '100',
      '$root/acpi_video0/brightness': '10',
      '$root/acpi_video0/actual_brightness': '25',
    }));

    expect(b!.name, 'acpi_video0');
    expect(b.brightness, 25);
    expect(b.fraction, 0.25);
  });

  test('skips entries with an unusable max_brightness', () {
    final Backlight? b = findBacklight(FakeSysfs({
      '$root/broken/max_brightness': '0',
      '$root/broken/type': 'firmware',
      '$root/amdgpu_bl0/max_brightness': '255',
      '$root/amdgpu_bl0/brightness': '255',
    }));
    expect(b!.name, 'amdgpu_bl0');
    expect(b.type, 'raw');
    expect(b.fraction, 1.0);
  });

  test('brightnessValueFor never turns the panel off', () {
    expect(brightnessValueFor(0, 255), 1);
    expect(brightnessValueFor(-1, 255), 1);
    expect(brightnessValueFor(0.5, 255), 128);
    expect(brightnessValueFor(2, 255), 255);
  });

  test('setFraction goes through logind Session.SetBrightness', () async {
    final logind = FakeLogind({});
    const b = Backlight(name: 'intel_backlight', type: 'raw', maxBrightness: 1000, brightness: 0);
    await BacklightControl(logind, fs: FakeSysfs({})).setFraction(b, 0.3);
    expect(logind.calls, ['Session.SetBrightness(backlight, intel_backlight, 300)']);
  });
}
