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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pangolin/services/bluetooth.dart';

/// Human names for the Bluetooth service UUIDs a device most often asks
/// for in `AuthorizeService`.
String bluetoothServiceName(String uuid) {
  final String short = uuid.length >= 8 ? uuid.substring(4, 8).toLowerCase() : uuid;
  return switch (short) {
    '110a' || '110b' || '110d' => 'audio',
    '110c' || '110e' || '110f' => 'media controls',
    '1108' || '1112' || '111e' || '111f' => 'calls (headset)',
    '1124' => 'keyboard/mouse input',
    '1105' => 'file transfer (OBEX Object Push)',
    '1106' => 'file transfer (OBEX FTP)',
    '1115' || '1116' => 'network sharing',
    '112f' || '1130' => 'phone book access',
    '1132' || '1133' || '1134' => 'message access',
    _ => 'the service $uuid',
  };
}

/// Shows BlueZ pairing prompts as dialogs above the Bluetooth page. Only
/// one prompt is open at a time; [cancel] closes it.
class DialogPairingUi implements PairingUi {
  final BuildContext Function() context;

  DialogPairingUi(this.context);

  Route<Object?>? _route;
  NavigatorState? _navigator;
  ValueNotifier<int>? _entered;

  Future<T?> _show<T>(Widget Function(BuildContext) builder) {
    cancel();
    final BuildContext ctx = context();
    final NavigatorState navigator = Navigator.of(ctx);
    final DialogRoute<T> route = DialogRoute<T>(
      context: ctx,
      barrierDismissible: false,
      builder: builder,
    );
    _route = route;
    _navigator = navigator;
    return navigator.push(route).whenComplete(() {
      // A newer prompt may already be showing; leave its handle alone.
      if (identical(_route, route)) {
        _route = null;
        _entered = null;
      }
    });
  }

  @override
  void cancel() {
    final Route<Object?>? route = _route;
    final NavigatorState? navigator = _navigator;
    _route = null;
    _entered = null;
    if (route != null && navigator != null && navigator.mounted && route.isActive) {
      navigator.removeRoute(route);
    }
  }
  @override
  Future<String?> requestPinCode(String device) => _show<String>(
        (_) => _CodeEntryDialog(
          title: 'Pair with $device',
          message: 'Enter the PIN code for $device. It is often 0000 or 1234, '
              "or printed in the device's manual.",
          label: 'PIN code',
          validate: (s) => isValidPinCode(s) ? null : 'Enter 1 to 16 characters.',
        ),
      );

  @override
  Future<int?> requestPasskey(String device) async {
    final String? code = await _show<String>(
      (_) => _CodeEntryDialog(
        title: 'Pair with $device',
        message: 'Enter the 6-digit code shown on $device.',
        label: 'Code',
        digitsOnly: true,
        validate: (s) => RegExp(r'^\d{6}$').hasMatch(s) ? null : 'Enter all 6 digits.',
      ),
    );
    return code == null ? null : int.parse(code);
  }

  @override
  Future<bool> confirmPasskey(String device, int passkey) async =>
      await _show<bool>(
        (c) => _ConfirmDialog(
          title: 'Pair with $device',
          message: 'Check that $device shows this code, then confirm on both devices.',
          code: formatPasskey(passkey),
          confirm: 'Pair',
        ),
      ) ??
      false;

  @override
  Future<bool> authorizePairing(String device) async =>
      await _show<bool>(
        (c) => _ConfirmDialog(
          title: 'Pair with $device?',
          message: '$device will be able to connect to this computer.',
          confirm: 'Pair',
        ),
      ) ??
      false;

  @override
  Future<bool> authorizeService(String device, String uuid) async =>
      await _show<bool>(
        (c) => _ConfirmDialog(
          title: 'Allow $device?',
          message: '$device wants to use ${bluetoothServiceName(uuid)}.',
          confirm: 'Allow',
        ),
      ) ??
      false;

  @override
  void displayPinCode(String device, String pin) {
    _show<void>(
      (_) => _DisplayCodeDialog(device: device, code: pin, entered: null),
    );
  }

  @override
  void displayPasskey(String device, int passkey, int entered) {
    // BlueZ repeats this call as digits are typed: update, do not reopen.
    final ValueNotifier<int>? current = _entered;
    if (current != null && _route != null) {
      current.value = entered;
      return;
    }
    final ValueNotifier<int> notifier = ValueNotifier(entered);
    _show<void>(
      (_) => _DisplayCodeDialog(device: device, code: formatPasskey(passkey), entered: notifier),
    );
    _entered = notifier;
  }
}

class _CodeEntryDialog extends StatefulWidget {
  final String title;
  final String message;
  final String label;
  final bool digitsOnly;
  final String? Function(String) validate;

  const _CodeEntryDialog({
    required this.title,
    required this.message,
    required this.label,
    required this.validate,
    this.digitsOnly = false,
  });

  @override
  State<_CodeEntryDialog> createState() => _CodeEntryDialogState();
}

class _CodeEntryDialogState extends State<_CodeEntryDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String? error = widget.validate(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: widget.digitsOnly ? TextInputType.number : null,
            inputFormatters: [
              if (widget.digitsOnly) FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(widget.digitsOnly ? 6 : 16),
            ],
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(labelText: widget.label, hintText: widget.label, errorText: _error),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Pair')),
      ],
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  final String title;
  final String message;
  final String? code;
  final String confirm;

  const _ConfirmDialog({
    required this.title,
    required this.message,
    required this.confirm,
    this.code,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message),
          if (code != null) ...[
            const SizedBox(height: 16),
            _Code(code!),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirm),
        ),
      ],
    );
  }
}

class _DisplayCodeDialog extends StatelessWidget {
  final String device;
  final String code;
  final ValueNotifier<int>? entered;

  const _DisplayCodeDialog({required this.device, required this.code, required this.entered});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Pair with $device'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Type this code on $device, then press Enter on it.'),
          const SizedBox(height: 16),
          _Code(code),
          if (entered != null)
            ValueListenableBuilder<int>(
              valueListenable: entered!,
              builder: (context, n, _) => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('$n of ${code.length} digits typed'),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hide'),
        ),
      ],
    );
  }
}

class _Code extends StatelessWidget {
  final String code;
  const _Code(this.code);

  @override
  Widget build(BuildContext context) => SelectableText(
        code,
        style: Theme.of(context)
            .textTheme
            .headlineMedium
            ?.copyWith(letterSpacing: 6, fontFeatures: const [FontFeature.tabularFigures()]),
      );
}
