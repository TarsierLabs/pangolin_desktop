import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/accounts/accounts_client.dart';

import '../fakes/fake_bus.dart';

Map<String, DBusValue> user(int uid, String name, String real,
        {int type = 0, bool system = false}) =>
    {
      'Uid': DBusUint64(uid),
      'UserName': DBusString(name),
      'RealName': DBusString(real),
      'AccountType': DBusInt32(type),
      'Locked': const DBusBoolean(false),
      'SystemAccount': DBusBoolean(system),
    };

void main() {
  test('uid from /proc/self/status', () {
    expect(parseUid('Name:\tx\nUid:\t1000\t1000\t1000\t1000\nGid:\t1000\n'), 1000);
    expect(parseUid('nothing'), isNull);
  });

  test('user and real name rules', () {
    expect(isValidUserName('ana'), isTrue);
    expect(isValidUserName('ana-maria_2'), isTrue);
    expect(isValidUserName('Ana'), isFalse);
    expect(isValidUserName('2ana'), isFalse);
    expect(isValidUserName('a' * 33), isFalse);
    expect(isValidUserName('root;rm'), isFalse);
    expect(suggestUserName('José García'), 'jos');
    expect(suggestUserName('  Ana Maria '), 'ana');
    expect(suggestUserName('42 Team'), '');
    expect(isValidRealName('Ana María'), isTrue);
    expect(isValidRealName('Ana:x'), isFalse);
    expect(isValidRealName('Ana,1,2'), isFalse);
    expect(isValidRealName('Ana\n'), isFalse);
  });

  late FakeBus bus;
  late List<String> calls;
  late AccountsClient client;

  setUp(() {
    bus = FakeBus()
      ..setProps('/u/1000', accountsUserInterface, user(1000, 'ana', 'Ana', type: 1))
      ..setProps('/u/1001', accountsUserInterface, user(1001, 'bob', ''))
      ..setProps('/u/111', accountsUserInterface, user(111, 'gdm', 'Gnome Display', system: true))
      ..setProps('/u/1002', accountsUserInterface, user(1002, 'cy', 'Cy'));
    calls = [];
    bus.onCall = (path, iface, method, args) {
      calls.add('$path $method ${args.map((a) => a.toNative()).join(',')}');
      return switch (method) {
        'ListCachedUsers' => [
            DBusArray.objectPath([
              DBusObjectPath('/u/1001'),
              DBusObjectPath('/u/111'),
              DBusObjectPath('/u/1000'),
            ]),
          ],
        'FindUserById' || 'CreateUser' => [DBusObjectPath('/u/1002')],
        _ => const [],
      };
    };
    client = AccountsClient(bus);
  });

  test('lists human accounts sorted by name', () async {
    final List<UserAccount> users = await client.listUsers();
    expect(users.map((u) => u.displayName), ['Ana', 'bob']);
    expect(users.first.accountType, AccountType.administrator);
    expect(users.first.uid, 1000);
  });

  test('writes are interactive and typed', () async {
    final UserAccount created = await client.createUser(
      userName: 'cy',
      realName: 'Cy',
      type: AccountType.standard,
    );
    expect(created.userName, 'cy');
    await client.setRealName(created, 'Cy Twombly');
    await client.setAccountType(created, AccountType.administrator);
    await client.setPassword(created, r'$6$salt$hash');
    await client.deleteUser(created, removeFiles: true);
    expect(calls, [
      '/org/freedesktop/Accounts CreateUser cy,Cy,0',
      '/u/1002 SetRealName Cy Twombly',
      '/u/1002 SetAccountType 1',
      r'/u/1002 SetPassword $6$salt$hash,',
      '/org/freedesktop/Accounts DeleteUser 1002,true',
    ]);
  });

  test('refuses invalid input before calling the daemon', () async {
    final UserAccount u = await client.findById(1002);
    expect(() => client.createUser(userName: 'Bad Name', realName: 'x', type: AccountType.standard),
        throwsArgumentError);
    expect(() => client.setRealName(u, 'a:b'), throwsArgumentError);
    expect(() => client.setPassword(u, 'clear text'), throwsArgumentError);
    expect(calls.where((c) => !c.contains('FindUserById')), isEmpty);
  });
}
