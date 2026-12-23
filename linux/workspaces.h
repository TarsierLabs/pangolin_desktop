// Copyright 2026 The Tarsier Desktop Authors
// SPDX-License-Identifier: Apache-2.0
//
// The compositor's workspaces (virtual desktops) through ext-workspace-v1,
// for the taskbar's workspace switcher. Method channel
// "io.tarsier/workspaces":
//
//   Dart -> native: start() -> bool supported, activate(id)
//   native -> Dart: workspaces([{id, name, active, urgent, hidden,
//                   coordinates}]) after each atomic update, finished()

#ifndef TARSIER_WORKSPACES_H_
#define TARSIER_WORKSPACES_H_

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS

void tarsier_workspaces_register(FlView* view);

G_END_DECLS

#endif  // TARSIER_WORKSPACES_H_
