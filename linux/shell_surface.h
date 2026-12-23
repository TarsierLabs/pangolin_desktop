// Copyright 2026 The Tarsier Desktop Authors
// SPDX-License-Identifier: Apache-2.0
//
// Places the shell window on the Wayland compositor's layer-shell (top
// layer, all edges) when TARSIER_BACKEND=labwc, and exposes the
// "io.tarsier/shell_surface" method channel so Dart can update the input
// region, keyboard interactivity and the exclusive zone reserved for the
// taskbar.

#ifndef TARSIER_SHELL_SURFACE_H_
#define TARSIER_SHELL_SURFACE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

G_BEGIN_DECLS

// TRUE when TARSIER_BACKEND asks for the compositor backend and this build
// and session support layer-shell.
gboolean tarsier_shell_surface_wants_layer_shell(void);

// Must be called before the window is realised. Returns TRUE if the window
// became a layer surface; FALSE leaves it a normal toplevel.
gboolean tarsier_shell_surface_init_window(GtkWindow* window);

// The desktop (icons, its context menu): a transparent bottom-layer surface
// over the wallpaper and under windows, kept clear of the taskbar's
// exclusive zone, taking the keyboard when clicked. Must be called before
// the window is realised. Returns FALSE (a normal window) without
// layer-shell. Makes |view|'s background transparent when given later with
// tarsier_desktop_surface_set_view.
gboolean tarsier_desktop_surface_init_window(GtkWindow* window);

// A transparent background for the desktop's |view|.
void tarsier_desktop_surface_set_view(FlView* view);

// Registers the method channel for |view| (call after fl_view_new).
void tarsier_shell_surface_register(GtkWindow* window,
                                    FlView* view,
                                    gboolean layer_shell);

G_END_DECLS

#endif  // TARSIER_SHELL_SURFACE_H_
