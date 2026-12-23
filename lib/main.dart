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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import "package:intl/locale.dart" as intl;
import 'package:pangolin/components/shell/desktop.dart';
import 'package:pangolin/components/shell/secondary_panel.dart';
import 'package:pangolin/components/shell/shell_views.dart';
import 'package:pangolin/core/shell_surface/shell_surface.dart' show ShellModality;
import 'package:pangolin/desktop/desktop_app.dart';
import 'package:pangolin/files/files_app.dart';
import 'package:pangolin/greeter/greeter_app.dart';
import 'package:pangolin/services/application.dart';
import 'package:pangolin/services/audio.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/services/color_scheme.dart';
import 'package:pangolin/services/date_time.dart';
import 'package:pangolin/services/icon.dart';
import 'package:pangolin/services/langpacks.dart';
import 'package:pangolin/services/launcher_prefs.dart';
import 'package:pangolin/services/lid.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/services/power.dart';
import 'package:pangolin/services/privacy.dart';
import 'package:pangolin/services/search.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/services/shell_dbus.dart';
import 'package:pangolin/services/shell_surface.dart';
import 'package:pangolin/services/taskbar_prefs.dart';
import 'package:pangolin/services/tray.dart';
import 'package:pangolin/services/update_notifier.dart';
import 'package:pangolin/services/window_list.dart';
import 'package:pangolin/services/wm.dart';
import 'package:pangolin/services/workspaces.dart';
import 'package:pangolin/settings/settings_app.dart';
import 'package:pangolin/software/software_app.dart';
import 'package:pangolin/system_monitor/system_monitor_app.dart';
import 'package:pangolin/text_editor/text_editor_app.dart';
import 'package:pangolin/utils/other/logging.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/shell/input_region.dart';
import 'package:yatl_flutter/yatl_flutter.dart';
import 'package:zenit_ui/zenit_ui.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // Same bundle, separate process: see linux/main.cc.
  if (args.contains('--settings')) {
    runSettings(args);
    return;
  }
  if (args.contains('--system-monitor')) {
    await runSystemMonitor(args);
    return;
  }
  if (args.contains('--files')) {
    runFiles(args);
    return;
  }
  if (args.contains('--text-editor')) {
    runTextEditor(args);
    return;
  }
  if (args.contains('--software')) {
    runSoftware(args);
    return;
  }
  if (args.contains('--desktop')) {
    await runDesktop(args);
    return;
  }
  if (args.contains('--greeter')) {
    runGreeter(args);
    return;
  }

  setupLogger();

  // runWidget, not runApp: the shell renders into one view per output
  // (see ShellViews and linux/shell_surface.cc).
  runWidget(
    ServiceBuilderWidget(
      services: const [
        ServiceEntry<ShellService>.critical(ShellServiceFactory()),
        ServiceEntry<LocaleService>.critical(LocaleServiceFactory()),
        ServiceEntry<SearchService>(SearchServiceFactory()),
        ServiceEntry<WindowManagerService>.critical(
          WindowManagerServiceFactory(),
        ),
        ServiceEntry<LangPacksService>(LangPacksServiceFactory()),
        ServiceEntry<ApplicationService>(ApplicationServiceFactory()),
        ServiceEntry<LauncherPrefsService>(LauncherPrefsServiceFactory()),
        ServiceEntry<IconService>(IconServiceFactory()),
        ServiceEntry<PreferencesService>.critical(PreferencesServiceFactory()),
        ServiceEntry<PrivacyService>.critical(PrivacyServiceFactory()),
        ServiceEntry<TaskbarPrefsService>.critical(TaskbarPrefsServiceFactory()),
        ServiceEntry<TrayService>(TrayServiceFactory()),
        ServiceEntry<NotificationService>(NotificationServiceFactory()),
        ServiceEntry<PowerService>(PowerServiceFactory()),
        ServiceEntry<LidService>(LidServiceFactory()),
        ServiceEntry<SessionService>(SessionServiceFactory()),
        ServiceEntry<NetworkService>.critical(NetworkServiceFactory()),
        ServiceEntry<BluetoothService>.critical(BluetoothServiceFactory()),
        ServiceEntry<AudioService>.critical(AudioServiceFactory()),
        ServiceEntry<BrightnessService>.critical(BrightnessServiceFactory()),
        ServiceEntry<CustomizationService>.critical(
          CustomizationServiceFactory(),
        ),
        ServiceEntry<ColorSchemeService>(ColorSchemeServiceFactory()),
        ServiceEntry<DateTimeService>.critical(DateTimeServiceFactory()),
        ServiceEntry<ShellSurfaceService>.critical(ShellSurfaceServiceFactory()),
        ServiceEntry<WindowListService>.critical(WindowListServiceFactory()),
        ServiceEntry<WorkspaceService>(WorkspaceServiceFactory()),
        ServiceEntry<ShellDBusService>(ShellDBusServiceFactory()),
        ServiceEntry<UpdateNotifierService>(UpdateNotifierServiceFactory()),
      ],
      builder: (context, loaded, child) {
        if (!loaded) {
          return ShellViews(
            primary: (_) => const ColoredBox(color: Colors.black),
            secondary: (_, __) => const SizedBox.shrink(),
          );
        }
        if (kIsWeb) BrowserContextMenu.disableContextMenu();

        return ListenableServiceBuilder<CustomizationService>(
          builder: (context, child) {
            final CustomizationService service = CustomizationService.current;
            return YatlApp(
              core: yatl,
              getLocale: () => intl.Locale.tryParse(service.locale)?.toFlutterLocale(),
              setLocale: (locale) => service.locale = locale?.toString(),
              // One accessibility scope for every output's view.
              child: AccessibilityScope(child: child!),
            );
          },
          child: child,
        );
      },
      child: ShellViews(
        primary: (_) => const Pangolin(),
        secondary: (_, viewId) => Pangolin(viewId: viewId, home: const SecondaryPanel()),
      ),
    ),
  );
}

/// The app in one view: the whole shell ([Desktop]) on the primary panel,
/// a [SecondaryPanel] on other outputs.
class Pangolin extends StatelessWidget {
  final int viewId;
  final Widget home;

  const Pangolin({
    this.viewId = ShellModality.primaryView,
    this.home = const Desktop(),
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableServiceBuilder<CustomizationService>(
      builder: (context, child) {
        return MaterialApp(
          home: child,
          theme: AccessibilityScope.themeOf(
            context,
            accent: CustomizationService.current.accentColor.resolve(),
          ),
          darkTheme: AccessibilityScope.themeOf(
            context,
            brightness: Brightness.dark,
            accent: CustomizationService.current.accentColor.resolve(),
          ),
          builder: accessibilityBuilder,
          themeMode: CustomizationService.current.darkMode ? ThemeMode.dark : ThemeMode.light,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          localizationsDelegates: [
            GlobalWidgetsLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            context.localizationsDelegate,
          ],
          debugShowCheckedModeBanner: false,
          // Dialogs make the layer surface take all input while open.
          navigatorObservers: [ShellModalityObserver(viewId: viewId)],
        );
      },
      child: home,
    );
  }
}
