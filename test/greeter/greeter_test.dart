import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/accounts/accounts_client.dart';
import 'package:pangolin/core/greetd/greetd.dart';
import 'package:pangolin/core/greetd/login_sessions.dart';
import 'package:pangolin/core/session/session_controller.dart';
import 'package:pangolin/greeter/greeter_app.dart';
import 'package:pangolin/greeter/greeter_controller.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';

import '../core/fakes/fake_logind.dart';
import '../core/greetd/greetd_test.dart' show FakeGreetdConnection;

const LoginSession tarsier = LoginSession(id: 'tarsier', name: 'Tarsier', command: ['tarsier-session']);
const LoginSession labwc = LoginSession(id: 'labwc', name: 'labwc', command: ['labwc']);

Map<String, Object?> secret([String text = 'Password:']) =>
    {'type': 'auth_message', 'auth_message_type': 'secret', 'auth_message': text};
Map<String, Object?> info(String text) => {'type': 'auth_message', 'auth_message_type': 'info', 'auth_message': text};
const Map<String, Object?> ok = {'type': 'success'};
const Map<String, Object?> authError = {'type': 'error', 'error_type': 'auth_error', 'description': 'pam'};

class Harness {
  final FakeGreetdConnection connection;
  final FakeLogind logind = FakeLogind({'CanPowerOff': 'yes', 'CanReboot': 'challenge'});
  int exits = 0;
  late final GreeterBackend backend;
  late final GreeterController controller = GreeterController(backend);

  Harness(List<Map<String, Object?>> replies,
      {List<UserAccount> users = const [], List<LoginSession> sessions = const [tarsier, labwc], bool greetd = true})
      : connection = FakeGreetdConnection(replies) {
    backend = GreeterBackend(
      connect: greetd ? () async => GreetdClient(connection) : null,
      users: () async => users,
      power: SessionController(logind),
      sessions: () async => sessions,
      exit: () => exits++,
    );
  }

  List<Object?> get types => connection.requests.map((r) => r['type']).toList();
}

void main() {
  test('login names', () {
    expect(isPlausibleLoginName('ana'), isTrue);
    expect(isPlausibleLoginName('Ana.Silva@corp'), isTrue);
    expect(isPlausibleLoginName(''), isFalse);
    expect(isPlausibleLoginName('a b'), isFalse);
    expect(isPlausibleLoginName('a:b'), isFalse);
    expect(isPlausibleLoginName('a\n'), isFalse);
  });

  group('controller', () {
    test('password, then the chosen session starts and the greeter exits', () async {
      final Harness h = Harness([info('Welcome'), secret(), ok, ok]);
      await h.controller.start();
      expect(h.controller.session, tarsier);
      h.controller.selectSession(labwc);
      await h.controller.login('ana');
      expect(h.controller.stage, GreeterStage.prompt);
      expect(h.controller.prompt!.type, GreetdPromptType.secret);
      expect(h.controller.messages, ['Welcome']);
      await h.controller.answer('hunter2');
      expect(h.connection.requests, [
        {'type': 'create_session', 'username': 'ana'},
        {'type': 'post_auth_message_response', 'response': null},
        {'type': 'post_auth_message_response', 'response': 'hunter2'},
        {
          'type': 'start_session',
          'cmd': ['labwc'],
          'env': ['XDG_SESSION_TYPE=wayland', 'XDG_SESSION_DESKTOP=labwc'],
        },
      ]);
      expect(h.controller.stage, GreeterStage.starting);
      expect(h.exits, 1);
    });

    test('a wrong password asks again for the same user', () async {
      final Harness h = Harness([secret(), authError, ok, secret()]);
      await h.controller.start();
      await h.controller.login('ana');
      await h.controller.answer('wrong');
      expect(h.types, ['create_session', 'post_auth_message_response', 'cancel_session', 'create_session']);
      expect(h.controller.stage, GreeterStage.prompt);
      expect(h.controller.error, isNotNull);
      expect(h.exits, 0);
    });

    test('an unknown user or repeated failure goes back to the users', () async {
      final Harness h = Harness([authError, ok]);
      await h.controller.start();
      await h.controller.login('nobody');
      // create_session's own failure is not retried.
      expect(h.types, ['create_session', 'cancel_session']);
      expect(h.controller.stage, GreeterStage.users);
      expect(h.controller.error, 'Login failed.');
    });

    test('greetd refusing the session is shown', () async {
      final Harness h = Harness([
        ok,
        {'type': 'error', 'error_type': 'error', 'description': 'session failed'},
        ok,
      ]);
      await h.controller.start();
      await h.controller.login('ana');
      expect(h.controller.stage, GreeterStage.users);
      expect(h.controller.error, 'session failed');
      expect(h.types.last, 'cancel_session');
      expect(h.exits, 0);
    });

    test('without sessions nobody is logged in', () async {
      final Harness h = Harness([ok, ok], sessions: const []);
      await h.controller.start();
      await h.controller.login('ana');
      expect(h.controller.error, 'No desktop session is installed.');
      expect(h.types, ['create_session', 'cancel_session']);
    });

    test('a lost connection is reported', () async {
      final Harness h = Harness([]);
      await h.controller.start();
      await h.controller.login('ana');
      expect(h.controller.stage, GreeterStage.users);
      expect(h.controller.error, contains('did not answer'));
    });

    test('back cancels the login', () async {
      final Harness h = Harness([secret(), ok]);
      await h.controller.start();
      await h.controller.login('ana');
      await h.controller.back();
      expect(h.types, ['create_session', 'cancel_session']);
      expect(h.controller.stage, GreeterStage.users);
    });

    test('invalid names and a missing greetd do nothing', () async {
      final Harness h = Harness([]);
      await h.controller.start();
      await h.controller.login('  ');
      expect(h.controller.error, 'Enter a user name.');
      expect(h.connection.requests, isEmpty);

      final Harness none = Harness([], greetd: false);
      await none.controller.start();
      expect(none.controller.available, isFalse);
      await none.controller.login('ana');
      expect(none.connection.requests, isEmpty);
    });

    test('power actions go to logind', () async {
      final Harness h = Harness([]);
      await h.controller.start();
      expect(h.controller.powerActions[PowerAction.powerOff], Capability.yes);
      await h.controller.performPower(PowerAction.powerOff);
      expect(h.logind.calls, contains('PowerOff(interactive: true)'));
    });
  });

  group('view', () {
    Future<Harness> pumpGreeter(WidgetTester tester, Harness h) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GreeterApp(backend: h.backend));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // card size animation
      return h;
    }

    testWidgets('choose a user, type the password, log in', (tester) async {
      final Harness h = Harness(
        [secret(), ok, ok],
        users: const [UserAccount(path: '/u/1000', uid: 1000, userName: 'ana', realName: 'Ana Silva')],
      );
      await pumpGreeter(tester, h);
      expect(find.text('Ana Silva'), findsOneWidget);
      expect(find.byTooltip('Shut Down'), findsOneWidget);
      expect(find.byTooltip('Restart'), findsOneWidget);
      // The session menu, besides the wordmark.
      expect(find.text('Tarsier'), findsNWidgets(2));
      expect(find.descendant(of: find.byType(TarsierLockup), matching: find.text('Tarsier')), findsOneWidget);
      await tester.tap(find.text('Ana Silva'));
      await tester.pump();
      // The field shows the prompt as its label and, while empty, as its hint.
      final InputDecoration field = tester.widget<TextField>(find.byType(TextField)).decoration!;
      expect((field.labelText, field.hintText), ('Password', 'Password'));
      await tester.enterText(find.byType(TextField), 'hunter2');
      await tester.tap(find.text('Log In'));
      await tester.pump();
      await tester.pump();
      expect(h.connection.requests[1], {'type': 'post_auth_message_response', 'response': 'hunter2'});
      expect(find.textContaining('Starting Tarsier'), findsOneWidget);
    });

    testWidgets('without users it asks for a name', (tester) async {
      final Harness h = Harness([secret()]);
      await pumpGreeter(tester, h);
      await tester.enterText(find.byType(TextField), 'ana');
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(h.connection.requests.single, {'type': 'create_session', 'username': 'ana'});
    });

    testWidgets('meets the text contrast and labelled tap target guidelines', (tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      final Harness h = Harness(
        [secret()],
        users: const [UserAccount(path: '/u/1000', uid: 1000, userName: 'ana', realName: 'Ana Silva')],
      );
      await pumpGreeter(tester, h);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await tester.tap(find.text('Ana Silva'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });

    testWidgets('without greetd it says so', (tester) async {
      await pumpGreeter(tester, Harness([], greetd: false));
      expect(find.textContaining('greetd) is not available'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });
  });
}
