import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/settings/pages/input_page.dart';
import 'package:pangolin/settings/settings_app.dart';
import 'package:pangolin/settings/wifi_connect_dialog.dart';

Future<void> openDialog(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<WifiConnectRequest>(
            context: context,
            builder: (_) => const WifiConnectDialog(),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}
void main() {
  testWidgets('hidden WPA network: SSID and password are validated', (tester) async {
    WifiConnectRequest? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<WifiConnectRequest>(
              context: context,
              builder: (_) => const WifiConnectDialog(),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Connect'));
    await tester.pump();
    expect(find.text('Enter the network name.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('ssid')), 'Lab');
    await tester.enterText(find.byKey(const ValueKey('password')), 'short');
    await tester.tap(find.text('Connect'));
    await tester.pump();
    expect(find.byKey(const ValueKey('error')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('password')), 'longenough');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(result?.ssid, 'Lab');
    expect(result?.security, WifiSecurity.wpaPersonal);
    expect(result?.password, 'longenough');
  });

  testWidgets('enterprise network requires the server domain', (tester) async {
    WifiConnectRequest? result;
    const network = WifiNetwork(
      ssid: 'Corp',
      strength: 50,
      security: WifiSecurity.enterprise,
      active: false,
      accessPointPath: '/ap/1',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<WifiConnectRequest>(
              context: context,
              builder: (_) => const WifiConnectDialog(network: network),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to Corp'), findsOneWidget);
    expect(find.byKey(const ValueKey('ssid')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('identity')), 'alice');
    await tester.enterText(find.byKey(const ValueKey('password')), 'pw');
    await tester.tap(find.text('Connect'));
    await tester.pump();
    expect(find.textContaining('authentication server domain'), findsOneWidget);
    expect(result, isNull);

    await tester.enterText(find.byKey(const ValueKey('domain')), 'Radius.Corp.Example');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(result?.enterprise?.domainSuffixMatch, 'radius.corp.example');
    expect(result?.enterprise?.method, EapMethod.peap);
    expect(result?.enterprise?.phase2, Phase2Auth.mschapv2);
  });

  testWidgets('cancel pops null', (tester) async {
    await openDialog(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(WifiConnectDialog), findsNothing);
  });

  test('input page option helpers', () {
    expect(replaceChoice(['grp:alt_shift_toggle', 'caps:escape'], capsLockChoices, 'ctrl:nocaps'),
        ['grp:alt_shift_toggle', 'ctrl:nocaps']);
    expect(replaceChoice(['caps:escape'], capsLockChoices, null), isEmpty);
    expect(currentChoice(['compose:ralt'], composeChoices), 'compose:ralt');
    expect(currentChoice(['grp:x'], capsLockChoices), isNull);
  });

  test('the Keyboard & Mouse page can be opened with --page=input', () {
    expect(initialPageFor(['--page=input']), SettingsPageId.input);
  });
}
