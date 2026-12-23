import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/launcher/show_in.dart';

void main() {
  test('current desktops come from XDG_CURRENT_DESKTOP plus our names', () {
    expect(currentDesktops('Tarsier:wlroots'), ['Tarsier', 'wlroots', 'Pangolin']);
    expect(currentDesktops(null), ['Tarsier', 'Pangolin']);
    expect(currentDesktops('GNOME'), ['GNOME', 'Tarsier', 'Pangolin']);
  });

  test('OnlyShowIn / NotShowIn', () {
    final List<String> d = currentDesktops('Tarsier:wlroots');
    expect(shownIn(d), isTrue);
    expect(shownIn(d, onlyShowIn: ['Tarsier']), isTrue);
    expect(shownIn(d, onlyShowIn: ['wlroots']), isTrue);
    expect(shownIn(d, onlyShowIn: ['GNOME', 'KDE']), isFalse);
    expect(shownIn(d, notShowIn: ['wlroots']), isFalse);
    expect(shownIn(d, onlyShowIn: ['Tarsier'], notShowIn: ['Pangolin']), isFalse);
  });
}
