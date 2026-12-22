/*
Copyright 2021 The dahliaOS Authors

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

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

//TODO Localize this File
//TODO Remove this pain

List<String> getNetworks() {
  if (kIsWeb) return [];

  final ProcessResult result =
      Process.runSync('nmcli', ['--terse', '-e', 'no', 'dev', 'wifi']);
  final String networks = result.stdout as String;
  final List<String> availableNetworks = networks.split("\n");

  //.forEach((network) {network = network.split(':');});

  return availableNetworks;
}

IconData wifiBars(String nmcliIn, String security) {
  if (nmcliIn == "▂▄▆█" || nmcliIn == "▂▄▆_" || nmcliIn == "▂▄__") {
    if (security == "WPA2") {
      return Icons.signal_wifi_4_bar_lock;
    } else {
      return Icons.signal_wifi_4_bar;
    }
  } else {
    return Icons.signal_wifi_bad;
  }
}

Widget networkTile({
  required String title,
  required bool connected,
  required String strength,
  required String security,
  required BuildContext context,
}) {
  return ListTile(
    //the icons suck but thats going to be all that is here until https://github.com/google/material-design-icons/issues/181 is resolved.
    leading: Icon(wifiBars(strength, security)),
    title: Text(title),
    subtitle: connected
        ? const Text("Connected", style: TextStyle(color: Colors.green))
        : const Text("Not connected"),
    onTap: () {
      final passwordController = TextEditingController();
      if (security == "WPA2" || security == "WPA1 WPA2" || security == "") {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text("Join Wi-Fi network"),
            content: SizedBox(
              height: 125,
              child: Column(
                children: [
                  TextFormField(
                    enabled: false,
                    initialValue: title,
                    decoration: const InputDecoration(
                      //prefixIcon: Icon(Icons.person),
                      border: OutlineInputBorder(),
                      labelText: 'SSID',
                    ),
                  ),
                  Container(
                    height: 15,
                  ),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    enabled: true,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Password',
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  final messenger = ScaffoldMessenger.of(context);
                  // SECURITY (S-01, open): the PSK is still passed in argv.
                  // M3 replaces this with NetworkManager's D-Bus API.
                  // Async so the UI isolate does not freeze while connecting.
                  final ProcessResult result = await Process.run(
                    "nmcli",
                    [
                      "dev",
                      "wifi",
                      "connect",
                      title,
                      "password",
                      passwordController.text,
                    ],
                  );
                  passwordController.clear();
                  // Report nmcli's own result. The former check fetched a
                  // dahliaOS-owned URL after every connect (S-02).
                  final String message = result.exitCode == 0
                      ? "Connected to $title"
                      : "Could not connect to $title: "
                          "${result.stderr.toString().trim()}";
                  messenger.showSnackBar(SnackBar(content: Text(message)));
                },
                child: const Text("Connect"),
              ),
            ],
          ),
        );
      } else {
        final snackBar = SnackBar(
          content: Text(
            "$title does not use a supported security protocol ($security)",
          ),
        );

// Find the ScaffoldMessenger in the widget tree
// and use it to show a SnackBar.
        ScaffoldMessenger.of(context).showSnackBar(snackBar);
      }
    },
  );
}

List<Widget> parseNetworks(BuildContext context) {
  final List<String> input = getNetworks();
  final List<Widget> tiles = [
    Container(
      height: 10,
    ),
  ];
  for (final String network in input) {
    //TODO: Remove channel and frequency duplicate networks
    if (network.split(":").length > 1) {
      //print(network);
      tiles.add(
        networkTile(
          title: network.split(":")[7],
          connected: network.split(":")[0] == "*",
          strength: network.split(":")[12],
          security: network.split(":")[13],
          context: context,
        ),
      );
    }
  }

  return tiles;
}
