import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/widgets/status/system_status.dart';

UserNotification n(int id, String app,
        {NotificationUrgency urgency = NotificationUrgency.normal}) =>
    ShellNotification(id: id, appName: app, urgency: urgency);

const WifiNetwork home = WifiNetwork(
  ssid: 'Home',
  strength: 80,
  security: WifiSecurity.wpaPersonal,
  active: true,
  accessPointPath: '/ap/1',
);

void main() {
  group('notificationsToEvict', () {
    test('nothing to drop under the limits', () {
      expect(notificationsToEvict([n(1, 'a'), n(2, 'b')]), isEmpty);
    });

    test("per-app cap drops that app's oldest first", () {
      final list = [n(1, 'spam'), n(2, 'mail'), n(3, 'spam'), n(4, 'spam')];
      expect(notificationsToEvict(list, maxPerApp: 2), [1]);
    });

    test('total cap drops the oldest overall', () {
      final list = [for (int i = 1; i <= 5; i++) n(i, 'app$i')];
      expect(notificationsToEvict(list, maxTotal: 3), [1, 2]);
    });
  });

  group('urgency and Do Not Disturb', () {
    test('urgency hint parsing', () {
      expect(NotificationUrgency.fromHint(const DBusByte(0)), NotificationUrgency.low);
      expect(NotificationUrgency.fromHint(const DBusByte(2)), NotificationUrgency.critical);
      expect(NotificationUrgency.fromHint(null), NotificationUrgency.normal);
      expect(NotificationUrgency.fromHint(const DBusString('2')), NotificationUrgency.normal);
    });

    test('DND suppresses pop-ups except critical ones', () {
      final NotificationService service = const NotificationServiceFactory().build();
      int notified = 0;
      service.addListener(() => notified++);

      expect(service.shouldPopUp(n(1, 'a')), isTrue);
      service.doNotDisturb = true;
      service.doNotDisturb = true; // no-op
      expect(notified, 1);
      expect(service.shouldPopUp(n(1, 'a')), isFalse);
      expect(
        service.shouldPopUp(n(2, 'a', urgency: NotificationUrgency.critical)),
        isTrue,
      );
    });

    test('copyWith keeps urgency', () {
      final ShellNotification c = ShellNotification(urgency: NotificationUrgency.critical)
          .copyWith(summary: 'x');
      expect(c.urgency, NotificationUrgency.critical);
    });
  });

  group('airplaneModeActive', () {
    const wifiOn = NetworkState(available: true, wifiDevicePath: '/w', wifiEnabled: true);
    const wifiOff = NetworkState(available: true, wifiDevicePath: '/w');
    const btOn = BluetoothState(available: true, adapterPath: '/a', powered: true);
    const btOff = BluetoothState(available: true, adapterPath: '/a');

    test('null without radios', () {
      expect(airplaneModeActive(NetworkState.unavailable, BluetoothState.unavailable), isNull);
    });

    test('on only when every present radio is off', () {
      expect(airplaneModeActive(wifiOff, btOff), isTrue);
      expect(airplaneModeActive(wifiOn, btOff), isFalse);
      expect(airplaneModeActive(wifiOff, btOn), isFalse);
      expect(airplaneModeActive(wifiOff, BluetoothState.unavailable), isTrue);
    });
  });

  group('status text and icons', () {
    test('Wi-Fi subtitle', () {
      expect(wifiSubtitle(const NetworkState(available: true, wifiDevicePath: '/w')),
          'Hardware switch off');
      expect(
        wifiSubtitle(const NetworkState(
            available: true, wifiDevicePath: '/w', wifiHardwareEnabled: true)),
        'Off',
      );
      expect(
        wifiSubtitle(const NetworkState(
          available: true,
          wifiDevicePath: '/w',
          wifiHardwareEnabled: true,
          wifiEnabled: true,
          networks: [home],
        )),
        'Home',
      );
    });

    test('network icon follows the primary connection', () {
      expect(networkStatusIcon(NetworkState.unavailable), isNull);
      expect(
        networkStatusIcon(const NetworkState(
            available: true, primaryConnectionType: nmEthernetType, primaryConnectionName: 'Wired')),
        Icons.settings_ethernet_rounded,
      );
      expect(
        networkStatusIcon(const NetworkState(
            available: true, wifiDevicePath: '/w', wifiEnabled: true, networks: [home])),
        Icons.signal_wifi_4_bar_rounded,
      );
      expect(
        networkStatusIcon(const NetworkState(available: true, wifiDevicePath: '/w', wifiEnabled: true)),
        Icons.wifi_find_rounded,
      );
    });

    test('Bluetooth icon and subtitle', () {
      const headset = BluetoothDevice(path: '/d', name: 'Headset', connected: true, paired: true);
      expect(bluetoothStatusIcon(const BluetoothState(available: true, adapterPath: '/a')), isNull);
      expect(
        bluetoothStatusIcon(const BluetoothState(
            available: true, adapterPath: '/a', powered: true, devices: [headset])),
        Icons.bluetooth_connected_rounded,
      );
      expect(
        bluetoothSubtitle(const BluetoothState(
            available: true, adapterPath: '/a', powered: true, devices: [headset])),
        'Headset',
      );
      expect(bluetoothSubtitle(const BluetoothState(available: true, adapterPath: '/a')), 'Off');
    });
  });

  test('wifiStrengthIcon buckets', () {
    expect(wifiStrengthIcon(100), Icons.signal_wifi_4_bar_rounded);
    expect(wifiStrengthIcon(60), Icons.network_wifi_3_bar_rounded);
    expect(wifiStrengthIcon(30), Icons.network_wifi_2_bar_rounded);
    expect(wifiStrengthIcon(5), Icons.network_wifi_1_bar_rounded);
  });
}
