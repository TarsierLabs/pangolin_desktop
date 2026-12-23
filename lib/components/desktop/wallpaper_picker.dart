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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:pangolin/core/apps/mime_apps.dart' show listFilesRecursively;
import 'package:pangolin/core/wallpaper/local_wallpapers.dart';
import 'package:pangolin/services/privacy.dart';
import 'package:pangolin/utils/api_models/bing_wallpaper_api_model.dart';
import 'package:pangolin/utils/api_models/wallpaper_api_model.dart';
import 'package:pangolin/utils/data/globals.dart';
import 'package:pangolin/widgets/resource/image/image.dart';
import 'package:pangolin/widgets/surface/surface_layer.dart';
import 'package:xdg_directories/xdg_directories.dart' as xdg;
import 'package:zenit_ui/zenit_ui.dart';

/// Wallpaper picker. Bundled and system wallpapers are always offered;
/// online sources (a wallpaper repository on GitHub, Bing's image of the
/// day, URLs) only after the user allows them (Settings › Privacy or the
/// switch here): nothing is fetched before that.
class WallpaperPicker extends StatefulWidget {
  const WallpaperPicker({super.key});

  @override
  _WallpaperPickerState createState() => _WallpaperPickerState();
}

class _WallpaperPickerState extends State<WallpaperPicker>
    with
        TickerProviderStateMixin,
        StateServiceListener<CustomizationService, WallpaperPicker> {
  final TextEditingController _controller = TextEditingController();
  late TabController tabController;
  Future<List<Wallpaper>?>? _online;
  late final List<ImageResource> _local = [
    for (final String asset in bundledWallpapers)
      ImageResource(type: ImageResourceType.dahlia, value: asset),
    if (!kIsWeb && Platform.isLinux)
      for (final String file in findLocalWallpapers(
        wallpaperDirs(
          dataHome: xdg.dataHome.path,
          dataDirs: xdg.dataDirs.map((d) => d.path).toList(),
        ),
        listFilesRecursively,
      ))
        ImageResource(type: ImageResourceType.file, value: file),
  ];

  PrivacyService get _privacy => PrivacyService.current;

  @override
  void initState() {
    super.initState();
    tabController = TabController(length: 2, vsync: this);
    _privacy.addListener(_onPrivacy);
  }

  @override
  void dispose() {
    _privacy.removeListener(_onPrivacy);
    tabController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onPrivacy() {
    if (!_privacy.onlineWallpapers) _online = null;
    if (mounted) setState(() {});
  }

  /// Fetched once, the first time it is shown with online sources allowed.
  Future<List<Wallpaper>?> get _onlineWallpapers => _online ??= getWallpapers();

  void _use(CustomizationService service, ImageResource wallpaper) {
    service.wallpaper = wallpaper;
    service.addRecentWallpaper(wallpaper);
  }

  bool _isHttps(String text) => Uri.tryParse(text.trim())?.scheme == 'https';

  @override
  Widget buildChild(
    BuildContext context,
    CustomizationService service,
  ) {
    // Bundled pictures that are no longer shipped (saved by an older
    // version) are left out of the history.
    final List<ImageResource> recentWallpapers = service.recentWallpapers.reversed
        .where((w) => w.subtype != ImageResourceType.dahlia || bundledWallpapers.contains(w.value))
        .toList();
    final bool online = _privacy.onlineWallpapers;

    return GestureDetector(
      onTap: () => Navigator.pop(context),
      child: SurfaceLayer(
        shape: Constants.mediumShape,
        margin: const EdgeInsets.symmetric(horizontal: 300, vertical: 100),
        width: MediaQuery.of(context).size.width - 300,
        height: MediaQuery.of(context).size.height - 300,
        child: GestureDetector(
          onTap: () {},
          child: AlertDialog(
            insetPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            elevation: 0.0,
            backgroundColor: Colors.transparent,
            title: TabBar(
              enableFeedback: true,
              physics: const BouncingScrollPhysics(),
              indicatorColor: Theme.of(context).colorScheme.secondary,
              labelColor: Theme.of(context).colorScheme.secondary,
              labelStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
              unselectedLabelColor:
                  Theme.of(context).textTheme.bodyLarge?.color,
              unselectedLabelStyle:
                  Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.normal,
                      ),
              controller: tabController,
              tabs: const [
                Tab(text: "Wallpapers"),
                Tab(text: "Recent Wallpapers"),
              ],
            ),
            content: SizedBox(
              width: MediaQuery.of(context).size.width - 300,
              height: MediaQuery.of(context).size.height - 100,
              child: TabBarView(
                physics: const BouncingScrollPhysics(),
                controller: tabController,
                children: [
                  CustomScrollView(
                    physics: const BouncingScrollPhysics(),
                    slivers: [
                      _grid(service, _local),
                      if (online)
                        FutureBuilder<List<Wallpaper>?>(
                          future: _onlineWallpapers,
                          builder: (context, snapshot) {
                            if (snapshot.hasError) {
                              return const SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Text(
                                    "Could not load the online wallpaper list.",
                                  ),
                                ),
                              );
                            }
                            final List<Wallpaper>? data = snapshot.data;
                            if (data == null) {
                              return const SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Text("Loading online wallpapers…"),
                                ),
                              );
                            }
                            return _grid(service, [
                              for (final Wallpaper w in data)
                                ImageResource(
                                  type: ImageResourceType.network,
                                  value: w.downloadUrl,
                                ),
                            ]);
                          },
                        ),
                    ],
                  ),
                  GridView.builder(
                    physics: const BouncingScrollPhysics(),
                    itemCount: recentWallpapers.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      childAspectRatio: 16 / 9,
                    ),
                    itemBuilder: (context, index) {
                      final ImageResource w = recentWallpapers[index];
                      // Online images in the history stay unloaded while
                      // online sources are off.
                      final bool blocked =
                          w.subtype == ImageResourceType.network && !online;
                      return Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: InkWell(
                          mouseCursor: SystemMouseCursors.click,
                          onTap: blocked ? null : () => service.wallpaper = w,
                          child: blocked
                              ? ColoredBox(
                                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                  child: const Center(
                                    child: Text(
                                      "Online wallpaper\n(online sources are off)",
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                )
                              : ResourceImage(
                                  errorBuilder: (context, url, _) => ColoredBox(
                                    color: Theme.of(context).colorScheme.secondary,
                                    child: const Center(
                                      child: Text(
                                        "Error\nImage does not exist anymore",
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ),
                                  resource: w,
                                  fit: BoxFit.cover,
                                ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            actions: [
              Row(
                children: [
                  Expanded(
                    child: SwitchListTile(
                      title: const Text("Online wallpapers"),
                      subtitle: const Text(
                        "Loads lists and images from GitHub and Bing",
                      ),
                      value: online,
                      onChanged: (v) => _privacy.onlineWallpapers = v,
                    ),
                  ),
                  if (online) ...[
                    const SizedBox(width: 16),
                    Expanded(
                      child: ZenitTextField(
                        decoration: const InputDecoration(
                          contentPadding:
                              EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                          hintText: "https://…",
                          labelText: "Wallpaper URL",
                        ),
                        controller: _controller,
                        onSubmitted: (text) => _submitUrl(service, text),
                      ),
                    ),
                    const SizedBox(width: 16),
                    FloatingActionButton.extended(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      onPressed: () async {
                        final BingImageOfTheDay? wallpaper =
                            await getBingWallpaper();
                        if (wallpaper == null) return;
                        _use(
                          service,
                          ImageResource(
                            type: ImageResourceType.network,
                            value: wallpaper.images.first.url.toString(),
                          ),
                        );
                        if (mounted) Navigator.pop(context);
                      },
                      label: const Text("Use Bing Wallpaper"),
                      icon: const Icon(Icons.image_outlined),
                    ),
                    const SizedBox(width: 16),
                    FloatingActionButton.extended(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      onPressed: () => _submitUrl(service, _controller.text),
                      label: const Text("Save"),
                      icon: const Icon(Icons.save_outlined),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _submitUrl(CustomizationService service, String text) {
    // The background service only downloads https wallpapers.
    if (_isHttps(text)) {
      _use(
        service,
        ImageResource(type: ImageResourceType.network, value: text.trim()),
      );
    }
    Navigator.pop(context);
  }

  Widget _grid(CustomizationService service, List<ImageResource> items) {
    return SliverGrid.builder(
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        childAspectRatio: 16 / 9,
      ),
      itemBuilder: (context, index) {
        final ImageResource w = items[index];
        return Padding(
          padding: const EdgeInsets.all(8.0),
          child: InkWell(
            onTap: () => _use(service, w),
            child: Stack(
              children: [
                Positioned.fill(
                  child: ResourceImage(resource: w, fit: BoxFit.cover),
                ),
                if (service.wallpaper == w)
                  Positioned(
                    bottom: 5,
                    right: 5,
                    child: CircleAvatar(
                      backgroundColor: Theme.of(context).colorScheme.secondary,
                      foregroundColor: Colors.white,
                      child: const Icon(Icons.check),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}