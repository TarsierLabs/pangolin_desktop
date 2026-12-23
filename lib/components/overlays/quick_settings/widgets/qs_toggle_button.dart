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
import 'package:pangolin/widgets/branding/tarsier_theme.dart';
import 'package:zenit_ui/zenit_ui.dart';

class QsToggleButton extends StatefulWidget {
  final ToggleProperty<String> title;
  final ToggleProperty<String?>? subtitle;
  final ToggleProperty<IconData> icon;
  final bool enabled;
  final ValueChanged<bool>? onPressed;
  final VoidCallback? onMenuPressed;

  const QsToggleButton({
    super.key,
    required this.title,
    this.subtitle,
    required this.icon,
    this.enabled = false,
    this.onPressed,
    this.onMenuPressed,
  });

  @override
  State<QsToggleButton> createState() => _QsToggleButtonState();
}

class _QsToggleButtonState extends State<QsToggleButton> {
  /// Keyboard focus, drawn as an outline: the accent fill of an active tile
  /// hides the usual focus tint.
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bool enabled = widget.enabled;
    final ToggleProperty<String> title = widget.title;
    final ToggleProperty<IconData> icon = widget.icon;
    final ValueChanged<bool>? onPressed = widget.onPressed;

    final Color color = enabled ? theme.primaryColor : theme.colorScheme.surface;
    final String? subtitle = widget.subtitle?.resolve(enabled: enabled);

    const OutlinedBorder shape = Constants.mediumShape;
    final BorderSide focusSide = BorderSide(color: focusOutlineColor(theme.colorScheme), width: focusOutlineWidth);
    // Announced as a switch with its state; the chevron is a separate button.
    // At least 160 × 56; taller when large text wraps the title, which is
    // never cut off mid-word (it ends with an ellipsis past two lines).
    return Semantics(
      container: true,
      toggled: enabled,
      child: SizedBox(
        width: 160,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Material(
            color: color,
            shape: _focused ? shape.copyWith(side: focusSide) : shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onPressed?.call(!enabled),
              onFocusChange: (value) => setState(() => _focused = value),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: Row(
                  children: [
                    Icon(
                      icon.resolve(enabled: enabled),
                      size: 20,
                      color: theme.computedForegroundColor(color),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title.resolve(enabled: enabled),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: theme.computedForegroundColor(color),
                            ),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 10,
                                color: theme.computedForegroundColor(color),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (widget.onMenuPressed.isNotNull)
                      Tooltip(
                        message: '${widget.title.base} settings',
                        child: Material(
                          color: theme.accentForegroundColor.op(0.2),
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: widget.onMenuPressed,
                            child: Padding(
                              padding: const EdgeInsets.all(6.0),
                              child: Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: theme.computedForegroundColor(color),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ToggleProperty<T> {
  final T base;
  final T? active;

  const ToggleProperty({required this.base, this.active});

  const ToggleProperty.singleState(this.base) : active = null;

  // ignore: avoid_positional_boolean_parameters
  T resolve({required bool enabled}) => enabled ? active ?? base : base;
}
