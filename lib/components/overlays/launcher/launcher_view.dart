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
import 'package:pangolin/core/launcher/launcher_catalog.dart';
import 'package:pangolin/utils/extensions/extensions.dart';
import 'package:pangolin/widgets/resource/auto_image.dart';
import 'package:xdg_desktop/xdg_desktop.dart';

/// What the launcher needs from the shell; the overlay supplies services,
/// tests supply fakes.
class LauncherActions {
  final void Function(DesktopEntry app) launch;
  final void Function(String id) toggleFavourite;
  final void Function(String id) togglePin;
  final bool Function(String id) isPinned;

  /// Null when no Software app is installed to remove apps with.
  final void Function(DesktopEntry app)? uninstall;

  /// The app's icon; the icon theme's by default.
  final Widget Function(DesktopEntry app) icon;

  const LauncherActions({
    required this.launch,
    required this.toggleFavourite,
    required this.togglePin,
    required this.isPinned,
    this.uninstall,
    this.icon = _themeIcon,
  });

  static Widget _themeIcon(DesktopEntry app) => AutoVisualResource(resource: app.icon?.main ?? '', size: 32);
}

/// The launcher's sections: everything, favourites, recents, then the
/// categories that have apps.
@immutable
class LauncherSection {
  final String id;
  final String label;
  final IconData icon;

  const LauncherSection(this.id, this.label, this.icon);

  static const LauncherSection all = LauncherSection('all', 'All apps', Icons.apps_rounded);
  static const LauncherSection favourites = LauncherSection('favourites', 'Favourites', Icons.star_rounded);
  static const LauncherSection recent = LauncherSection('recent', 'Recent', Icons.history_rounded);

  static IconData iconFor(String categoryId) => switch (categoryId) {
        'internet' => Icons.public_rounded,
        'office' => Icons.description_outlined,
        'graphics' => Icons.palette_outlined,
        'media' => Icons.music_video_outlined,
        'games' => Icons.sports_esports_outlined,
        'education' => Icons.school_outlined,
        'development' => Icons.code_rounded,
        'accessories' => Icons.handyman_outlined,
        'system' => Icons.settings_suggest_outlined,
        _ => Icons.more_horiz_rounded,
      };

  @override
  bool operator ==(Object other) => other is LauncherSection && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

String _name(DesktopEntry a, Locale locale) => a.getLocalizedName(locale);

LauncherSearchText _searchText(DesktopEntry a, Locale locale) => LauncherSearchText(
      name: _name(a, locale),
      id: a.id,
      genericName: a.genericName?.main,
      comment: a.getLocalizedComment(locale),
      keywords: a.keywords?.main ?? const [],
    );

/// The apps a section or search shows, in display order. A search covers
/// every app, best match first.
List<DesktopEntry> launcherEntries({
  required List<DesktopEntry> apps,
  required LauncherSection section,
  required LauncherPrefs prefs,
  required String query,
  required Locale locale,
}) {
  int byName(DesktopEntry a, DesktopEntry b) =>
      _name(a, locale).toLowerCase().compareTo(_name(b, locale).toLowerCase());
  if (query.trim().isNotEmpty) {
    final List<(DesktopEntry, int)> scored = [
      for (final DesktopEntry a in apps) (a, searchScore(_searchText(a, locale), query)),
    ].where((e) => e.$2 > 0).toList()
      ..sort((x, y) => x.$2 != y.$2 ? y.$2.compareTo(x.$2) : byName(x.$1, y.$1));
    return [for (final (DesktopEntry, int) e in scored) e.$1];
  }
  final Map<String, DesktopEntry> byId = {for (final DesktopEntry a in apps) a.id: a};
  return switch (section.id) {
    'all' => [...apps]..sort(byName),
    'favourites' => [
        for (final String id in prefs.favourites)
          if (byId[id] != null) byId[id]!
      ],
    'recent' => [
        for (final String id in prefs.recents)
          if (byId[id] != null) byId[id]!
      ],
    _ => apps.where((a) => categoryFor(a.categories).id == section.id).toList()..sort(byName),
  };
}

/// The sections to list for [apps].
List<LauncherSection> launcherSections(List<DesktopEntry> apps, LauncherPrefs prefs) {
  final Set<String> ids = {for (final DesktopEntry a in apps) a.id};
  return [
    LauncherSection.all,
    if (prefs.favourites.any(ids.contains)) LauncherSection.favourites,
    if (prefs.recents.any(ids.contains)) LauncherSection.recent,
    for (final LauncherCategory c in categoriesPresent(apps.map((a) => a.categories)))
      LauncherSection(c.id, c.label, LauncherSection.iconFor(c.id)),
  ];
}

/// Search field, section list and app list.
class LauncherBrowser extends StatefulWidget {
  final List<DesktopEntry> applications;
  final LauncherPrefs prefs;
  final LauncherActions actions;
  final Locale locale;

  const LauncherBrowser({
    required this.applications,
    required this.prefs,
    required this.actions,
    this.locale = const Locale('en'),
    super.key,
  });

  @override
  State<LauncherBrowser> createState() => LauncherBrowserState();
}

class LauncherBrowserState extends State<LauncherBrowser> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'Search apps');
  final ScrollController _scroll = ScrollController();
  LauncherSection _section = LauncherSection.all;

  /// Called each time the launcher opens: clears the search and focuses it.
  void reset() {
    _query.clear();
    setState(() => _section = LauncherSection.all);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _searchFocus.requestFocus();
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _select(LauncherSection s) {
    _query.clear();
    setState(() => _section = s);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final List<LauncherSection> sections = launcherSections(widget.applications, widget.prefs);
    final LauncherSection section = sections.contains(_section) ? _section : LauncherSection.all;
    final bool searching = _query.text.trim().isNotEmpty;
    final List<DesktopEntry> entries = launcherEntries(
      apps: widget.applications,
      section: section,
      prefs: widget.prefs,
      query: _query.text,
      locale: widget.locale,
    );
    final ColorScheme colors = Theme.of(context).colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 196,
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              for (final LauncherSection s in sections)
                _SectionTile(
                  section: s,
                  selected: !searching && s == section,
                  onTap: () => _select(s),
                ),
            ],
          ),
        ),
        VerticalDivider(width: 1, color: colors.outlineVariant),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): () {
                      if (_query.text.isNotEmpty) {
                        _query.clear();
                        setState(() {});
                      }
                    },
                  },
                  child: TextField(
                    controller: _query,
                    focusNode: _searchFocus,
                    autofocus: true,
                    onChanged: (_) {
                      setState(() {});
                      if (_scroll.hasClients) _scroll.jumpTo(0);
                    },
                    onSubmitted: (_) {
                      if (entries.isNotEmpty) widget.actions.launch(entries.first);
                    },
                    decoration: InputDecoration(
                      hintText: 'Search apps',
                      prefixIcon: const Icon(Icons.search_rounded),
                      isDense: true,
                      suffixIcon: _query.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _query.clear();
                                setState(() {});
                              },
                            ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Text(
                          searching
                              ? 'No apps match "${_query.text.trim()}"'
                              : section == LauncherSection.favourites
                                  ? 'Star an app to add it here'
                                  : 'No apps',
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        itemCount: entries.length,
                        itemBuilder: (context, i) => LauncherAppTile(
                          application: entries[i],
                          locale: widget.locale,
                          favourite: widget.prefs.isFavourite(entries[i].id),
                          actions: widget.actions,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionTile extends StatelessWidget {
  final LauncherSection section;
  final bool selected;
  final VoidCallback onTap;

  const _SectionTile({required this.section, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        selected: selected,
        selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.14),
        selectedColor: Theme.of(context).colorScheme.primary,
        leading: Icon(section.icon, size: 20),
        title: Text(section.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onTap,
      ),
    );
  }
}

enum _AppMenu { open, favourite, pin, uninstall }

/// One app: click to start; star to favourite; right-click (or long press)
/// for the menu.
class LauncherAppTile extends StatelessWidget {
  final DesktopEntry application;
  final Locale locale;
  final bool favourite;
  final LauncherActions actions;

  const LauncherAppTile({
    required this.application,
    required this.locale,
    required this.favourite,
    required this.actions,
    super.key,
  });

  Future<void> _menu(BuildContext context, Offset position) async {
    final bool pinned = actions.isPinned(application.id);
    final RenderBox overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final _AppMenu? choice = await showMenu<_AppMenu>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        const PopupMenuItem(value: _AppMenu.open, child: Text('Open')),
        PopupMenuItem(
          value: _AppMenu.favourite,
          child: Text(favourite ? 'Remove from favourites' : 'Add to favourites'),
        ),
        PopupMenuItem(value: _AppMenu.pin, child: Text(pinned ? 'Unpin from taskbar' : 'Pin to taskbar')),
        if (actions.uninstall != null && application.filePath != null) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(value: _AppMenu.uninstall, child: Text('Uninstall…')),
        ],
      ],
    );
    switch (choice) {
      case _AppMenu.open:
        actions.launch(application);
      case _AppMenu.favourite:
        actions.toggleFavourite(application.id);
      case _AppMenu.pin:
        actions.togglePin(application.id);
      case _AppMenu.uninstall:
        actions.uninstall?.call(application);
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final String name = application.getLocalizedName(locale);
    final String? comment = application.getLocalizedComment(locale);
    return GestureDetector(
      onSecondaryTapUp: (d) => _menu(context, d.globalPosition),
      onLongPressStart: (d) => _menu(context, d.globalPosition),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.only(left: 12, right: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        leading: SizedBox.square(
          dimension: 32,
          child: actions.icon(application),
        ),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: comment == null ? null : Text(comment, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: IconButton(
          tooltip: favourite ? 'Remove $name from favourites' : 'Add $name to favourites',
          isSelected: favourite,
          icon: const Icon(Icons.star_outline_rounded, size: 20),
          selectedIcon: Icon(Icons.star_rounded, size: 20, color: Theme.of(context).colorScheme.primary),
          onPressed: () => actions.toggleFavourite(application.id),
        ),
        onTap: () => actions.launch(application),
      ),
    );
  }
}
