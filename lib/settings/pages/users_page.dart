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

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/core/accounts/accounts_client.dart';
import 'package:pangolin/core/accounts/sha512_crypt.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

const int minPasswordLength = 8;

/// Null when [password] and [confirm] are acceptable, else the reason.
/// The system's PAM policy may still refuse weak passwords later.
String? checkNewPassword(String password, String confirm) {
  if (password.length < minPasswordLength) {
    return 'Use at least $minPasswordLength characters';
  }
  if (password != confirm) return 'The passwords do not match';
  return null;
}

/// Off the UI thread where isolates exist: 100 000 SHA-512 rounds.
Future<String> hashPassword(String password) =>
    compute(Sha512Crypt.hashNew, password);

/// User accounts through accountsservice; polkit decides who may change
/// what (your own name: you; other accounts: an administrator).
class UsersPage extends StatefulWidget {
  const UsersPage({super.key});

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  AccountsClient? _client;
  int? _uid;
  List<UserAccount>? _users;
  Object? _error;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final SettingsBackends backends = SettingsScope.of(context);
    if (backends.accounts == _client) return;
    _client = backends.accounts;
    _load(backends);
  }

  Future<void> _load([SettingsBackends? backends]) async {
    final AccountsClient? client = _client;
    if (client == null) return;
    try {
      final String? status = await (backends ?? SettingsScope.of(context))
          .read
          ?.call('/proc/self/status');
      final List<UserAccount> users = await client.listUsers();
      if (!mounted) return;
      setState(() {
        _uid = status == null ? null : parseUid(status);
        _users = users;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(String verb, Future<void> Function() op) async {
    setState(() => _busy = true);
    await runSettingsAction(context, verb, op);
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final List<UserAccount>? users = _users;
    final UserAccount? me =
        users?.where((u) => u.uid == _uid).firstOrNull;
    final List<UserAccount> others =
        users?.where((u) => u.uid != _uid).toList() ?? const [];
    return SettingsPage(
      title: 'Users',
      actions: [
        if (users != null)
          FilledButton.icon(
            onPressed: _busy ? null : _addUser,
            icon: const Icon(Icons.person_add_alt_rounded),
            label: const Text('Add user'),
          ),
      ],
      children: [
        if (_client == null)
          const SettingsSection(children: [
            SettingsMessage('User accounts can only be managed on Linux.'),
          ])
        else if (_error != null)
          SettingsSection(children: [
            SettingsMessage(
              'accountsservice is not available: $_error',
              icon: Icons.error_outline_rounded,
            ),
          ])
        else if (users == null)
          const SettingsSection(children: [
            ListTile(leading: SmallProgress(), title: Text('Loading…')),
          ])
        else ...[
          if (me != null)
            SettingsSection(
              title: 'Your account',
              children: [
                ListTile(
                  leading: const Icon(Icons.account_circle_rounded),
                  title: Text(me.displayName),
                  subtitle: Text('${me.userName} · ${_typeLabel(me.accountType)}'),
                  trailing: IconButton(
                    tooltip: 'Change your name',
                    icon: const Icon(Icons.edit_rounded),
                    onPressed: _busy ? null : () => _rename(me),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.password_rounded),
                  title: const Text('Change password…'),
                  enabled: !_busy,
                  onTap: () => _setPassword(me),
                ),
              ],
            ),
          SettingsSection(
            title: 'Other users',
            children: [
              if (others.isEmpty) const SettingsMessage('No other users.'),
              for (final UserAccount u in others) _otherTile(u),
            ],
          ),
        ],
      ],
    );
  }

  static String _typeLabel(AccountType t) =>
      t == AccountType.administrator ? 'Administrator' : 'Standard';

  Widget _otherTile(UserAccount u) {
    return ListTile(
      leading: const Icon(Icons.person_outline_rounded),
      title: Text(u.displayName),
      subtitle: Text('${u.userName} · ${_typeLabel(u.accountType)}'
          '${u.locked ? ' · locked' : ''}'),
      trailing: PopupMenuButton<String>(
        enabled: !_busy,
        tooltip: 'Actions',
        onSelected: (action) {
          switch (action) {
            case 'type':
              final AccountType next = u.accountType == AccountType.administrator
                  ? AccountType.standard
                  : AccountType.administrator;
              _run('change the account type of ${u.userName}',
                  () => _client!.setAccountType(u, next));
            case 'password':
              _setPassword(u);
            case 'delete':
              _delete(u);
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'type',
            child: Text(u.accountType == AccountType.administrator
                ? 'Make standard user'
                : 'Make administrator'),
          ),
          const PopupMenuItem(value: 'password', child: Text('Set password…')),
          const PopupMenuItem(value: 'delete', child: Text('Delete…')),
        ],
      ),
    );
  }

  Future<void> _rename(UserAccount me) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(initial: me.realName),
    );
    if (name == null || name == me.realName || !mounted) return;
    await _run('change your name', () => _client!.setRealName(me, name));
  }

  Future<void> _setPassword(UserAccount user) async {
    final String? password = await showDialog<String>(
      context: context,
      builder: (_) => NewPasswordDialog(userName: user.userName),
    );
    if (password == null || !mounted) return;
    await _run('set the password of ${user.userName}', () async {
      await _client!.setPassword(user, await hashPassword(password));
    });
  }

  Future<void> _delete(UserAccount user) async {
    final bool? removeFiles = await showDialog<bool>(
      context: context,
      builder: (_) => _DeleteDialog(user: user),
    );
    if (removeFiles == null || !mounted) return;
    await _run('delete ${user.userName}',
        () => _client!.deleteUser(user, removeFiles: removeFiles));
  }

  Future<void> _addUser() async {
    final NewUserRequest? request = await showDialog<NewUserRequest>(
      context: context,
      builder: (_) => const AddUserDialog(),
    );
    if (request == null || !mounted) return;
    await _run('add ${request.userName}', () async {
      final UserAccount user = await _client!.createUser(
        userName: request.userName,
        realName: request.realName,
        type: request.type,
      );
      await _client!.setPassword(user, await hashPassword(request.password));
    });
  }
}

class _NameDialog extends StatefulWidget {
  final String initial;

  const _NameDialog({required this.initial});

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String name = _c.text.trim();
    final bool valid = name.isNotEmpty && isValidRealName(name);
    return AlertDialog(
      title: const Text('Your name'),
      content: TextField(
        controller: _c,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: 'Full name', hintText: 'Full name',
          errorText: name.isEmpty || valid ? null : 'Do not use : or ,',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: valid ? () => Navigator.of(context).pop(name) : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Pops the new password (clear text, hashed by the caller) or null.
class NewPasswordDialog extends StatefulWidget {
  final String userName;

  const NewPasswordDialog({required this.userName, super.key});

  @override
  State<NewPasswordDialog> createState() => _NewPasswordDialogState();
}

class _NewPasswordDialogState extends State<NewPasswordDialog> {
  final TextEditingController _p = TextEditingController();
  final TextEditingController _c = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _p.dispose();
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final String? error = checkNewPassword(_p.text, _c.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_p.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('New password for ${widget.userName}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        // Filled fields need a gap; they would touch otherwise.
        spacing: 12,
        children: [
          TextField(
            controller: _p,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'New password', hintText: 'New password'),
          ),
          TextField(
            controller: _c,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(labelText: 'Confirm', hintText: 'Confirm', errorText: _error),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Set password')),
      ],
    );
  }
}

class _DeleteDialog extends StatefulWidget {
  final UserAccount user;

  const _DeleteDialog({required this.user});

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  bool _removeFiles = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Delete ${widget.user.displayName}?'),
      content: CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Also delete their home folder and files'),
        value: _removeFiles,
        onChanged: (v) => setState(() => _removeFiles = v ?? false),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_removeFiles),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}

class NewUserRequest {
  final String realName;
  final String userName;
  final AccountType type;
  final String password;

  const NewUserRequest(this.realName, this.userName, this.type, this.password);
}

class AddUserDialog extends StatefulWidget {
  const AddUserDialog({super.key});

  @override
  State<AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends State<AddUserDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _login = TextEditingController();
  final TextEditingController _p = TextEditingController();
  final TextEditingController _c = TextEditingController();
  bool _loginEdited = false;
  AccountType _type = AccountType.standard;
  String? _passwordError;

  @override
  void dispose() {
    for (final TextEditingController c in [_name, _login, _p, _c]) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final String? error = checkNewPassword(_p.text, _c.text);
    setState(() => _passwordError = error);
    if (error != null || !_validNames) return;
    Navigator.of(context).pop(
      NewUserRequest(_name.text.trim(), _login.text, _type, _p.text),
    );
  }

  bool get _validNames =>
      _name.text.trim().isNotEmpty &&
      isValidRealName(_name.text.trim()) &&
      isValidUserName(_login.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add user'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          // Filled fields need a gap; they would touch otherwise.
          spacing: 12,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Full name', hintText: 'Full name'),
              onChanged: (v) => setState(() {
                if (!_loginEdited) _login.text = suggestUserName(v);
              }),
            ),
            TextField(
              controller: _login,
              decoration: InputDecoration(
                labelText: 'User name', hintText: 'User name',
                errorText: _login.text.isEmpty || isValidUserName(_login.text)
                    ? null
                    : 'Lower-case letters, digits, - and _; start with a letter',
              ),
              onChanged: (_) => setState(() => _loginEdited = true),
            ),
            SegmentedButton<AccountType>(
              segments: const [
                ButtonSegment(value: AccountType.standard, label: Text('Standard')),
                ButtonSegment(value: AccountType.administrator, label: Text('Administrator')),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            TextField(
              controller: _p,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Password', hintText: 'Password'),
            ),
            TextField(
              controller: _c,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(labelText: 'Confirm', hintText: 'Confirm', errorText: _passwordError),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _validNames ? _submit : null, child: const Text('Add')),
      ],
    );
  }
}
