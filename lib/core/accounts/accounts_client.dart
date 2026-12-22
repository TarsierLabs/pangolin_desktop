/*
Copyright 2026 The Tarsier Desktop Authors

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

import 'package:dbus/dbus.dart';
import 'package:pangolin/core/dbus/bus.dart';

const String accountsBusName = 'org.freedesktop.Accounts';
const String accountsPath = '/org/freedesktop/Accounts';
const String accountsInterface = 'org.freedesktop.Accounts';
const String accountsUserInterface = 'org.freedesktop.Accounts.User';

enum AccountType {
  standard,
  administrator;

  static AccountType fromCode(int code) =>
      code == 1 ? AccountType.administrator : AccountType.standard;

  int get code => this == administrator ? 1 : 0;
}

class UserAccount {
  final String path;
  final int uid;
  final String userName;
  final String realName;
  final AccountType accountType;
  final bool locked;
  final bool systemAccount;

  const UserAccount({
    required this.path,
    required this.uid,
    required this.userName,
    this.realName = '',
    this.accountType = AccountType.standard,
    this.locked = false,
    this.systemAccount = false,
  });

  String get displayName => realName.isNotEmpty ? realName : userName;
}

/// The real uid of this process, from `/proc/self/status` (`Uid:` real,
/// effective, saved, fs).
int? parseUid(String status) {
  final RegExpMatch? m =
      RegExp(r'^Uid:\s+(\d+)', multiLine: true).firstMatch(status);
  return m == null ? null : int.parse(m.group(1)!);
}

/// Debian's default `adduser` NAME_REGEX, and the 32-character limit of
/// useradd.
bool isValidUserName(String name) =>
    name.length <= 32 && RegExp(r'^[a-z][-a-z0-9_]*$').hasMatch(name);

/// A login name suggested from a full name, as account dialogs do:
/// first word, lower-case, ASCII letters and digits only.
String suggestUserName(String fullName) {
  final String first = fullName.trim().split(RegExp(r'\s+')).first.toLowerCase();
  final String cleaned = first.replaceAll(RegExp('[^a-z0-9]'), '');
  final String start = cleaned.replaceFirst(RegExp('^[0-9]+'), '');
  return start.length > 32 ? start.substring(0, 32) : start;
}

/// Full names end up in the passwd GECOS field: no `:`, `,` or control
/// characters (accountsservice rejects them).
bool isValidRealName(String name) =>
    name.length <= 255 && !RegExp(r'[:,\x00-\x1f\x7f]').hasMatch(name);

/// accountsservice. Changes are authorized by polkit
/// (`org.freedesktop.accounts.change-own-user-data`, `.user-administration`),
/// so every call is interactive.
class AccountsClient {
  final Bus _bus;
  final BusObject _manager;

  AccountsClient(this._bus)
      : _manager = _bus.object(accountsBusName, accountsPath);

  Stream<void> get changed => _manager.changed;

  Future<UserAccount> readUser(String path) async {
    final Map<String, DBusValue> p = await _bus
        .object(accountsBusName, path)
        .getAllProperties(accountsUserInterface);
    String str(String k) => p[k] is DBusString ? (p[k]! as DBusString).value : '';
    bool flag(String k) => p[k] is DBusBoolean && (p[k]! as DBusBoolean).value;
    final DBusValue? uid = p['Uid'];
    final DBusValue? type = p['AccountType'];
    return UserAccount(
      path: path,
      uid: uid is DBusUint64 ? uid.value : -1,
      userName: str('UserName'),
      realName: str('RealName'),
      accountType: AccountType.fromCode(type is DBusInt32 ? type.value : 0),
      locked: flag('Locked'),
      systemAccount: flag('SystemAccount'),
    );
  }

  /// Human (non-system) accounts, sorted by display name.
  Future<List<UserAccount>> listUsers() async {
    final List<DBusValue> reply =
        await _manager.call(accountsInterface, 'ListCachedUsers');
    final List<UserAccount> users = [];
    for (final DBusValue v in reply.isEmpty ? const <DBusValue>[] : reply.first.asArray()) {
      final UserAccount u = await readUser(v.asObjectPath().value);
      if (!u.systemAccount) users.add(u);
    }
    users.sort((a, b) =>
        a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return users;
  }

  Future<UserAccount> findById(int uid) async {
    final List<DBusValue> reply = await _manager
        .call(accountsInterface, 'FindUserById', [DBusInt64(uid)]);
    return readUser(reply.first.asObjectPath().value);
  }

  Future<UserAccount> createUser({
    required String userName,
    required String realName,
    required AccountType type,
  }) async {
    if (!isValidUserName(userName)) {
      throw ArgumentError.value(userName, 'userName', 'not a valid user name');
    }
    if (!isValidRealName(realName)) {
      throw ArgumentError.value(realName, 'realName', 'contains : , or control characters');
    }
    final List<DBusValue> reply = await _manager.call(
      accountsInterface,
      'CreateUser',
      [DBusString(userName), DBusString(realName), DBusInt32(type.code)],
      true,
    );
    return readUser(reply.first.asObjectPath().value);
  }

  Future<void> deleteUser(UserAccount user, {required bool removeFiles}) =>
      _manager.call(
        accountsInterface,
        'DeleteUser',
        [DBusInt64(user.uid), DBusBoolean(removeFiles)],
        true,
      );

  Future<void> setRealName(UserAccount user, String name) {
    if (!isValidRealName(name)) {
      throw ArgumentError.value(name, 'name', 'contains : , or control characters');
    }
    return _user(user).call(
      accountsUserInterface,
      'SetRealName',
      [DBusString(name)],
      true,
    );
  }

  Future<void> setAccountType(UserAccount user, AccountType type) =>
      _user(user).call(
        accountsUserInterface,
        'SetAccountType',
        [DBusInt32(type.code)],
        true,
      );

  /// [crypted] is a `crypt(3)` hash (see `Sha512Crypt`), never clear text.
  Future<void> setPassword(UserAccount user, String crypted) {
    if (!crypted.startsWith(r'$')) {
      throw ArgumentError('setPassword takes a crypt(3) hash');
    }
    return _user(user).call(
      accountsUserInterface,
      'SetPassword',
      [DBusString(crypted), const DBusString('')],
      true,
    );
  }

  BusObject _user(UserAccount user) => _bus.object(accountsBusName, user.path);
}
