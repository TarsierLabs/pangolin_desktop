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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/services/app_window.dart';
import 'package:pangolin/services/audio.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/pages/about_page.dart';
import 'package:pangolin/settings/pages/accessibility_page.dart';
import 'package:pangolin/settings/pages/appearance_page.dart';
import 'package:pangolin/settings/pages/bluetooth_page.dart';
import 'package:pangolin/settings/pages/datetime_page.dart';
import 'package:pangolin/settings/pages/default_apps_page.dart';
import 'package:pangolin/settings/pages/display_page.dart';
import 'package:pangolin/settings/pages/firewall_page.dart';
import 'package:pangolin/settings/pages/input_page.dart';
import 'package:pangolin/settings/pages/network_page.dart';
import 'package:pangolin/settings/pages/power_page.dart';
import 'package:pangolin/settings/pages/privacy_page.dart';
import 'package:pangolin/settings/pages/sound_page.dart';
import 'package:pangolin/settings/pages/updates_page.dart';
import 'package:pangolin/settings/pages/users_page.dart';
import 'package:pangolin/utils/other/logging.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:zenit_ui/zenit_ui.dart';

/// The pages, in sidebar order. [id] is what `--page=<id>` selects.
enum SettingsPageId {
  network('network', 'Network', Icons.wifi_rounded),
  bluetooth('bluetooth', 'Bluetooth', Icons.bluetooth_rounded),
  sound('sound', 'Sound', Icons.volume_up_rounded),
  display('display', 'Display', Icons.brightness_6_rounded),
  input('input', 'Keyboard & Mouse', Icons.keyboard_rounded),
  appearance('appearance', 'Appearance', Icons.palette_rounded),
  accessibility('accessibility', 'Accessibility', Icons.accessibility_new_rounded),
  power('power', 'Power & Lock', Icons.power_settings_new_rounded),
  privacy('privacy', 'Privacy', Icons.privacy_tip_outlined),
  firewall('firewall', 'Firewall', Icons.shield_outlined),
  defaultApps('apps', 'Default Apps', Icons.apps_rounded),
  users('users', 'Users', Icons.people_alt_outlined),
  datetime('datetime', 'Date & Time', Icons.schedule_rounded),
  updates('updates', 'Updates', Icons.system_update_alt_rounded),
  about('about', 'About', Icons.info_outline_rounded);

  final String id;
  final String label;
  final IconData icon;

  const SettingsPageId(this.id, this.label, this.icon);

  static SettingsPageId? fromId(String id) {
    for (final SettingsPageId page in values) {
      if (page.id == id) return page;
    }
    return null;
  }
}

/// The page named by `--page=<id>` in [args], if any.
SettingsPageId? pageFromArgs(List<String> args) {
  for (final String arg in args) {
    if (arg.startsWith('--page=')) {
      final SettingsPageId? page = SettingsPageId.fromId(arg.substring('--page='.length));
      if (page != null) return page;
    }
  }
  return null;
}

/// The first page to show for the process arguments (`--page=<id>`).
SettingsPageId initialPageFor(List<String> args) => pageFromArgs(args) ?? SettingsPageId.network;

/// Entry point of Tarsier Settings (`pangolin_desktop --settings`).
/// A separate process from the shell, with only the services it needs; it
/// changes shell-owned state only through `io.tarsier.Shell`.
void runSettings(List<String> args) {
  // No shell notifications in this process: errors are shown inline.
  setupLogger(Level.ALL, Level.OFF);
  runApp(
    ServiceBuilderWidget(
      services: const [
        ServiceEntry<NetworkService>.critical(NetworkServiceFactory()),
        ServiceEntry<BluetoothService>.critical(BluetoothServiceFactory()),
        ServiceEntry<AudioService>.critical(AudioServiceFactory()),
        ServiceEntry<BrightnessService>.critical(BrightnessServiceFactory()),
        ServiceEntry<SessionService>.critical(SessionServiceFactory()),
      ],
      builder: (context, loaded, child) => loaded ? child! : const ColoredBox(color: Color(0xFF202020)),
      child: SettingsApp(
        backends: SettingsBackends.forPlatform(),
        initialPage: initialPageFor(args),
        window: AppWindow(),
      ),
    ),
  );
}

class SettingsApp extends StatefulWidget {
  final SettingsBackends backends;
  final SettingsPageId initialPage;

  /// The native window; a second `tarsier-settings --page=<id>` switches
  /// to that page through it.
  final AppWindow? window;

  const SettingsApp({
    required this.backends,
    this.initialPage = SettingsPageId.network,
    this.window,
    super.key,
  });

  @override
  State<SettingsApp> createState() => _SettingsAppState();
}

class _SettingsAppState extends State<SettingsApp> {
  late final AppearanceController _appearance = AppearanceController(widget.backends.appearance)..start();
  late SettingsPageId _page = widget.initialPage;

  @override
  void initState() {
    super.initState();
    widget.window?.onArguments = (args) {
      final SettingsPageId? page = pageFromArgs(args);
      if (page != null && mounted) _select(page);
    };
  }

  @override
  void dispose() {
    widget.window?.dispose();
    _appearance.dispose();
    super.dispose();
  }

  void _select(SettingsPageId page) {
    if (page == SettingsPageId.appearance || page == SettingsPageId.privacy) {
      _appearance.refresh();
    }
    setState(() => _page = page);
  }

  @override
  Widget build(BuildContext context) {
    // The same store the Accessibility page writes, so changes show at once.
    return AccessibilityScope(
      store: widget.backends.accessibility,
      child: ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) {
          final Appearance? a = _appearance.appearance;
          // The brand green until the shell is reachable or names an accent.
          final Color accent =
              (a == null ? null : BuiltinColor.getFromName(a.accentColor)?.value) ?? TarsierColors.green;
          return MaterialApp(
            title: 'Settings',
            debugShowCheckedModeBanner: false,
            theme: AccessibilityScope.themeOf(context, accent: accent),
            darkTheme: AccessibilityScope.themeOf(context, brightness: Brightness.dark, accent: accent),
            builder: accessibilityBuilder,
            // Follows the shell; the system default until it is reachable.
            themeMode: a == null ? ThemeMode.system : (a.darkMode ? ThemeMode.dark : ThemeMode.light),
            home: SettingsScope(
              backends: widget.backends,
              child: Scaffold(
                // Separate traversal groups: Tab walks the whole sidebar,
                // then the page. Without them, Flutter orders focus by
                // position, jumping between sidebar rows and page rows that
                // sit at the same height.
                body: Row(
                  children: [
                    FocusTraversalGroup(
                      child: _Sidebar(selected: _page, onSelected: _select),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: FocusTraversalGroup(
                        child: KeyedSubtree(
                          key: ValueKey(_page),
                          child: _pageWidget(_page),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _pageWidget(SettingsPageId page) => switch (page) {
        SettingsPageId.network => const NetworkPage(),
        SettingsPageId.bluetooth => const BluetoothPage(),
        SettingsPageId.sound => const SoundPage(),
        SettingsPageId.display => const DisplayPage(),
        SettingsPageId.input => const InputPage(),
        SettingsPageId.appearance => AppearancePage(controller: _appearance),
        SettingsPageId.accessibility => const AccessibilityPage(),
        SettingsPageId.power => const PowerPage(),
        SettingsPageId.privacy => PrivacyPage(controller: _appearance),
        SettingsPageId.firewall => const FirewallPage(),
        SettingsPageId.defaultApps => const DefaultAppsPage(),
        SettingsPageId.users => const UsersPage(),
        SettingsPageId.datetime => const DateTimePage(),
        SettingsPageId.updates => const UpdatesPage(),
        SettingsPageId.about => const AboutPage(),
      };
}

class _Sidebar extends StatelessWidget {
  final SettingsPageId selected;
  final ValueChanged<SettingsPageId> onSelected;

  const _Sidebar({required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    // Wider with larger text, so labels are not cut off; at most 40 % of
    // the window, and wrapping beyond that.
    final double width =
        MediaQuery.textScalerOf(context).scale(240).clamp(240.0, MediaQuery.sizeOf(context).width * 0.4);
    return SizedBox(
      width: width,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        children: [
          for (final SettingsPageId page in SettingsPageId.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: ListTile(
                leading: Icon(page.icon),
                title: Text(page.label),
                selected: page == selected,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                onTap: () => onSelected(page),
              ),
            ),
        ],
      ),
    );
  }
}
