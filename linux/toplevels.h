// Copyright 2026 The Tarsier Desktop Authors
// SPDX-License-Identifier: Apache-2.0
//
// Lists and controls the compositor's application windows through
// wlr-foreign-toplevel-management-unstable-v1, for the taskbar, overview
// and window switcher. Method channel "io.tarsier/toplevels":
//
//   Dart -> native: start() -> bool supported, activate(id), close(id),
//                   setMinimized([id, bool]), setMaximized([id, bool]),
//                   setFullscreen([id, bool])
//   native -> Dart: changed({id, title, appId, maximized, minimized,
//                   activated, fullscreen, parent}), closed(id), finished()

#ifndef TARSIER_TOPLEVELS_H_
#define TARSIER_TOPLEVELS_H_

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS

void tarsier_toplevels_register(FlView* view);

G_END_DECLS

#endif  // TARSIER_TOPLEVELS_H_
