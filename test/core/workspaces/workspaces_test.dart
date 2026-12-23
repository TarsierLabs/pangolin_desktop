import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/components/taskbar/workspaces.dart';
import 'package:pangolin/core/workspaces/workspaces.dart';
import 'package:pangolin/services/workspaces.dart';
import 'package:pangolin/widgets/branding/tarsier_theme.dart';

class FakeWorkspaceChannel implements WorkspaceChannel {
  final StreamController<List<Workspace>> controller = StreamController.broadcast(sync: true);
  final List<int> activated = [];
  bool supported = true;
  List<Workspace> initial = const [];

  @override
  Stream<List<Workspace>> get updates => controller.stream;

  @override
  Future<bool> start() async {
    if (supported) controller.add(initial);
    return supported;
  }

  @override
  Future<void> activate(int id) async => activated.add(id);
}

const List<Workspace> four = [
  Workspace(id: 1, name: '1', active: true, coordinates: [0]),
  Workspace(id: 2, name: '2', coordinates: [1]),
  Workspace(id: 3, name: '3', coordinates: [2]),
  Workspace(id: 4, name: '4', coordinates: [3]),
];

void main() {
  group('wire format', () {
    test('a full workspace', () {
      expect(
        Workspace.fromWire({
          'id': 7,
          'name': 'Mail',
          'active': true,
          'urgent': true,
          'hidden': false,
          'canActivate': true,
          'coordinates': [2],
        }),
        const Workspace(id: 7, name: 'Mail', active: true, urgent: true, coordinates: [2]),
      );
    });

    test('missing fields get defaults; garbage is rejected', () {
      expect(Workspace.fromWire({'id': 1}), const Workspace(id: 1, name: ''));
      expect(Workspace.fromWire({'name': 'x'}), isNull);
      expect(Workspace.fromWire('nope'), isNull);
      expect(Workspace.fromWire({'id': 1, 'coordinates': ['a', 3]})!.coordinates, [3]);
    });

    test('the method channel turns calls into lists', () async {
      const MethodChannel channel = MethodChannel('io.tarsier/workspaces-test');
      TestWidgetsFlutterBinding.ensureInitialized();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'start' ? true : null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final MethodChannelWorkspaces workspaces = MethodChannelWorkspaces(channel);
      final List<List<Workspace>> seen = [];
      final StreamSubscription<List<Workspace>> sub = workspaces.updates.listen(seen.add);
      addTearDown(sub.cancel);
      expect(await workspaces.start(), isTrue);

      Future<void> deliver(String method, Object? args) => messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
            (_) {},
          );
      await deliver('workspaces', [
        {'id': 1, 'name': '1', 'active': true},
        'malformed',
        {'id': 2, 'name': '2'},
      ]);
      await deliver('finished', null);
      expect(seen, [
        [const Workspace(id: 1, name: '1', active: true), const Workspace(id: 2, name: '2')],
        <Workspace>[],
      ]);
    });
  });

  group('ordering and stepping', () {
    test('hidden ones are dropped, the rest sorted by coordinates', () {
      final List<Workspace> v = visibleWorkspaces(const [
        Workspace(id: 3, name: 'c', coordinates: [2]),
        Workspace(id: 9, name: 'h', hidden: true, coordinates: [0]),
        Workspace(id: 1, name: 'a', coordinates: [0]),
        Workspace(id: 2, name: 'b', coordinates: [1]),
        Workspace(id: 5, name: 'no coordinates'),
      ]);
      expect(v.map((w) => w.name), ['no coordinates', 'a', 'b', 'c']);
    });

    test('equal coordinates keep the announcement order', () {
      final List<Workspace> v = visibleWorkspaces(const [
        Workspace(id: 2, name: 'second'),
        Workspace(id: 1, name: 'first'),
      ]);
      expect(v.map((w) => w.name), ['second', 'first']);
    });

    test('neighbours wrap around; nothing with one workspace or none active', () {
      expect(neighbourWorkspace(four, 1)!.id, 2);
      expect(neighbourWorkspace(four, -1)!.id, 4);
      expect(neighbourWorkspace(four.sublist(0, 1), 1), isNull);
      expect(neighbourWorkspace([for (final w in four) Workspace(id: w.id, name: w.name)], 1), isNull);
    });
  });

  group('service', () {
    test('follows the compositor and activates through the channel', () async {
      final FakeWorkspaceChannel channel = FakeWorkspaceChannel()..initial = four;
      final WorkspaceServiceImpl service = WorkspaceServiceImpl(channel: channel, useCompositor: () async => true);
      int notified = 0;
      service.addListener(() => notified++);
      await service.start();
      expect(service.workspaces.length, 4);
      expect(service.active!.id, 1);
      expect(notified, 1);

      await service.activate(service.workspaces[2]);
      await service.activate(service.workspaces[0]); // already active: no request
      await service.step(-1);
      expect(channel.activated, [3, 4]);

      // An identical update does not notify.
      channel.controller.add(four);
      expect(notified, 1);
      channel.controller.add(const []); // finished
      expect(service.workspaces, isEmpty);
      expect(notified, 2);
      await service.stop();
    });

    test('without ext-workspace it stays empty', () async {
      final FakeWorkspaceChannel channel = FakeWorkspaceChannel()..supported = false;
      final WorkspaceServiceImpl service = WorkspaceServiceImpl(channel: channel, useCompositor: () async => true);
      await service.start();
      expect(service.workspaces, isEmpty);
      channel.controller.add(four); // not listening any more
      expect(service.workspaces, isEmpty);
    });

    test('not in a layer-shell session it never starts the channel', () async {
      final FakeWorkspaceChannel channel = FakeWorkspaceChannel()..initial = four;
      final WorkspaceServiceImpl service = WorkspaceServiceImpl(channel: channel, useCompositor: () async => false);
      await service.start();
      expect(service.workspaces, isEmpty);
    });
  });

  group('switcher', () {
    Future<(FakeWorkspaceChannel, WorkspaceServiceImpl)> pump(WidgetTester tester, List<Workspace> initial) async {
      final FakeWorkspaceChannel channel = FakeWorkspaceChannel()..initial = initial;
      final WorkspaceServiceImpl service = WorkspaceServiceImpl(channel: channel, useCompositor: () async => true);
      await service.start();
      await tester.pumpWidget(
        MaterialApp(
          theme: tarsierTheme(),
          home: Scaffold(body: Center(child: WorkspaceSwitcher(service: service))),
        ),
      );
      return (channel, service);
    }

    testWidgets('one button per workspace; a click switches', (tester) async {
      final (FakeWorkspaceChannel channel, _) = await pump(tester, four);
      for (final String n in ['1', '2', '3', '4']) {
        expect(find.text(n), findsOneWidget);
      }
      await tester.tap(find.text('3'));
      expect(channel.activated, [3]);
    });

    testWidgets('hidden with a single workspace', (tester) async {
      await pump(tester, four.sublist(0, 1));
      expect(find.text('1'), findsNothing);
    });

    testWidgets('scrolling steps through workspaces', (tester) async {
      final (FakeWorkspaceChannel channel, _) = await pump(tester, four);
      final TestPointer pointer = TestPointer(1, PointerDeviceKind.mouse);
      final Offset at = tester.getCenter(find.text('2'));
      await tester.sendEventToBinding(pointer.hover(at));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 20)));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -20)));
      expect(channel.activated, [2, 4]);
    });

    testWidgets('screen readers hear the workspace and whether it is current', (tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await pump(tester, four);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Workspace 1')),
        matchesSemantics(label: 'Workspace 1', isButton: true, isSelected: true, hasSelectedState: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Workspace 2')),
        matchesSemantics(label: 'Workspace 2', isButton: true, hasSelectedState: true, hasTapAction: true),
      );
      handle.dispose();
    });

    test('labels: the name, or the number when there is none', () {
      expect(workspaceLabel(const Workspace(id: 1, name: 'Mail'), 0), 'Mail');
      expect(workspaceLabel(const Workspace(id: 1, name: '  '), 2), '3');
    });
  });
}
