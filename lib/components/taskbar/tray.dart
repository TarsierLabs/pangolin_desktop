import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/overlays/tray_overlay.dart';
import 'package:pangolin/components/taskbar/taskbar_element.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/services/tray.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';

class TrayMenuButton extends StatelessWidget with StatelessServiceListener<TrayService> {
  const TrayMenuButton({super.key});

  @override
  Widget buildChild(BuildContext context, TrayService service) {
    final TaskbarPosition position = TaskbarScope.of(context);
    final bool vertical = position.vertical;
    final double end = service.items.isNotEmpty ? 12.0 : 8.0;
    // The arrow points to where the tray opens.
    final double towardsPanel = switch (position) {
      TaskbarPosition.bottom => 0,
      TaskbarPosition.top => 0.5,
      TaskbarPosition.left => 0.25,
      TaskbarPosition.right => -0.25,
    };
    return TaskbarElement(
      overlayID: TrayMenuOverlay.overlayId,
      semanticLabel: 'System tray',
      shrinkWrap: true,
      height: 40.0,
      child: ValueListenableBuilder<bool>(
        valueListenable: ShellService.current.getShowingNotifier(TrayMenuOverlay.overlayId),
        builder: (context, showing, _) {
          return Padding(
            padding: vertical ? EdgeInsets.only(top: 8.0, bottom: end) : EdgeInsets.only(left: 8.0, right: end),
            child: Flex(
              direction: position.axis,
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedRotation(
                  turns: towardsPanel + (showing ? 0.5 : 0),
                  duration: motionDuration(context, Constants.animationDuration),
                  curve: Constants.animationCurve,
                  child: const Icon(Icons.expand_less),
                ),
                if (service.items.isNotEmpty) const SizedBox.square(dimension: 4),
                if (service.items.isNotEmpty) Text(service.items.length.toString()),
              ],
            ),
          );
        },
      ),
      buildShowArgs: () {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return {};

        return {"button": box.localToGlobal(Offset.zero) & box.size};
      },
    );
  }
}
