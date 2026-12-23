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
import 'package:pangolin/services/network.dart';
import 'package:pangolin/widgets/field_caption.dart';

/// What [WifiConnectDialog] pops: everything needed to create a profile.
class WifiConnectRequest {
  final String ssid;
  final WifiSecurity security;
  final String? password;
  final EnterpriseCredentials? enterprise;

  const WifiConnectRequest({
    required this.ssid,
    required this.security,
    this.password,
    this.enterprise,
  });
}

/// Security types that can be chosen for a hidden network.
const List<WifiSecurity> hiddenNetworkSecurities = [
  WifiSecurity.wpaPersonal,
  WifiSecurity.sae,
  WifiSecurity.enterprise,
  WifiSecurity.open,
];

String securityLabel(WifiSecurity security) => switch (security) {
      WifiSecurity.open => 'None (open network)',
      WifiSecurity.wpaPersonal => 'WPA/WPA2 Personal',
      WifiSecurity.sae => 'WPA3 Personal',
      WifiSecurity.enterprise => 'WPA/WPA2/WPA3 Enterprise',
      WifiSecurity.wep => 'WEP (not supported)',
    };

/// Asks for the details of a hidden network (when [network] is null) or for
/// the Enterprise login of the visible [network]. Every field is validated
/// before the dialog pops a [WifiConnectRequest]; cancel pops null.
class WifiConnectDialog extends StatefulWidget {
  final WifiNetwork? network;

  const WifiConnectDialog({this.network, super.key});

  @override
  State<WifiConnectDialog> createState() => _WifiConnectDialogState();
}

class _WifiConnectDialogState extends State<WifiConnectDialog> {
  final TextEditingController _ssid = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _identity = TextEditingController();
  final TextEditingController _anonymous = TextEditingController();
  final TextEditingController _domain = TextEditingController();

  late WifiSecurity _security = widget.network?.security ?? WifiSecurity.wpaPersonal;
  EapMethod _method = EapMethod.peap;
  Phase2Auth _phase2 = Phase2Auth.mschapv2;
  bool _obscure = true;
  String? _ssidError;
  String? _error;

  bool get _hidden => widget.network == null;

  @override
  void dispose() {
    for (final c in [_ssid, _password, _identity, _anonymous, _domain]) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final String ssid = _hidden ? _ssid.text : widget.network!.ssid;
    final String? ssidError = _hidden ? validateSsid(ssid) : null;
    String? error;
    EnterpriseCredentials? enterprise;
    String? password;

    if (_security == WifiSecurity.enterprise) {
      enterprise = EnterpriseCredentials(
        method: _method,
        phase2: _phase2,
        identity: _identity.text,
        password: _password.text,
        anonymousIdentity: _anonymous.text.trim().isEmpty ? null : _anonymous.text,
        domainSuffixMatch: _domain.text.trim().toLowerCase(),
      );
      error = validateEnterprise(enterprise);
    } else if (_security.needsPassword) {
      password = _password.text;
      error = validateWifiPassword(_security, password);
    }

    if (ssidError != null || error != null) {
      setState(() {
        _ssidError = ssidError;
        _error = error;
      });
      return;
    }
    Navigator.of(context).pop(
      WifiConnectRequest(
        ssid: ssid,
        security: _security,
        password: password,
        enterprise: enterprise,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool enterprise = _security == WifiSecurity.enterprise;
    return AlertDialog(
      title: Text(_hidden ? 'Connect to a hidden network' : 'Connect to ${widget.network!.ssid}'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_hidden) ...[
                TextField(
                  key: const ValueKey('ssid'),
                  controller: _ssid,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: 'Network name (SSID)',
                    hintText: 'Network name (SSID)',
                    errorText: _ssidError,
                  ),
                ),
                const SizedBox(height: 12),
                FieldCaption(
                  text: 'Security',
                  child: DropdownButtonFormField<WifiSecurity>(
                    key: const ValueKey('security'),
                    initialValue: _security,
                    items: [
                      for (final WifiSecurity s in hiddenNetworkSecurities)
                        DropdownMenuItem(value: s, child: Text(securityLabel(s))),
                    ],
                    onChanged: (s) => setState(() {
                      _security = s!;
                      _error = null;
                    }),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (enterprise) ..._enterpriseFields(),
              if (_security.needsPassword || enterprise)
                TextField(
                  key: const ValueKey('password'),
                  controller: _password,
                  autofocus: !_hidden && !enterprise,
                  obscureText: _obscure,
                  enableSuggestions: false,
                  autocorrect: false,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    hintText: 'Password',
                    suffixIcon: IconButton(
                      tooltip: _obscure ? 'Show password' : 'Hide password',
                      icon: Icon(
                        _obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
              if (_security == WifiSecurity.open)
                const Text(
                  'Anyone nearby can see what you send over an open network.',
                ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  key: const ValueKey('error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Connect')),
      ],
    );
  }

  List<Widget> _enterpriseFields() => [
        Row(
          children: [
            Expanded(
              child: FieldCaption(
                text: 'Authentication',
                child: DropdownButtonFormField<EapMethod>(
                  key: const ValueKey('eap'),
                  initialValue: _method,
                  items: [
                    for (final EapMethod m in EapMethod.values) DropdownMenuItem(value: m, child: Text(m.label)),
                  ],
                  onChanged: (m) => setState(() {
                    _method = m!;
                    if (!_method.phase2Methods.contains(_phase2)) {
                      _phase2 = _method.phase2Methods.first;
                    }
                  }),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FieldCaption(
                text: 'Inner authentication',
                child: DropdownButtonFormField<Phase2Auth>(
                  key: ValueKey('phase2-${_method.name}'),
                  initialValue: _phase2,
                  items: [
                    for (final Phase2Auth p in _method.phase2Methods) DropdownMenuItem(value: p, child: Text(p.label)),
                  ],
                  onChanged: (p) => setState(() => _phase2 = p!),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('domain'),
          controller: _domain,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Server domain',
            hintText: 'radius.example.org',
            helperText: "The server's certificate must match this domain",
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('identity'),
          controller: _identity,
          autofocus: !_hidden,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'User name', hintText: 'User name'),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('anonymous'),
          controller: _anonymous,
          autocorrect: false,
          decoration: const InputDecoration(
              labelText: 'Anonymous identity (optional)', hintText: 'Anonymous identity (optional)'),
        ),
        const SizedBox(height: 12),
      ];
}
