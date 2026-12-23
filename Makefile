.PHONY: all test run_unit clean format lint run_web run build check-session install-session install-plymouth version check-version check-vendored deb

PREFIX ?= /usr
DESTDIR ?=
BUNDLE ?= build/linux/x64/release/bundle
SESSION_SCRIPTS := system/session/tarsier-session system/bin/tarsierctl system/bin/tarsier-settings system/bin/tarsier-system-monitor system/bin/tarsier-files system/bin/tarsier-text-editor system/bin/tarsier-software \
	system/libexec/tarsier-wallpaper system/libexec/tarsier-idle system/libexec/tarsier-lock \
	system/libexec/tarsier-polkit-agent system/libexec/tarsier-outputs system/libexec/tarsier-labwc-config \
	system/libexec/tarsier-greeter system/libexec/tarsier-screen-reader system/libexec/tarsier-night-light \
	system/libexec/tarsier-set-locale system/labwc/autostart system/labwc/shutdown
DISTRO_SCRIPTS := distro/build-iso distro/publish-repo distro/sign-release distro/repo-sources \
	distro/live/auto/config distro/live/auto/clean distro/live/config/hooks/normal/*.hook.chroot \
	distro/live/config/includes.chroot/usr/local/bin/tarsier-install \
	distro/live/config/includes.chroot/usr/local/lib/tarsier-installer/finish-install

all: lint test build

test: ## Runs unit and widget tests
	@echo "Running flutter test..."
	@flutter test || (echo "Error while running tests"; exit 1)

run_unit: test

clean: ## Cleans the environment
	@echo "Cleaning the project..."
	@flutter clean

format:
	@echo "Formatting the code"
	@dart format .

lint:
	@echo "Verifying code..."
	@flutter analyze --no-fatal-infos lib test || (echo "Error in project"; exit 1)

run_web:
ifdef browser
	@echo "Running Pangolin Desktop in $(browser)"
	@flutter run -d $(browser)
else
	@echo "no browser target found"
endif

run:
ifdef target
	@echo "Running Pangolin Desktop"
	@flutter config --enable-$(target)-desktop
	@flutter create .
	@flutter run -d $(target)
else
	@echo "no target found"
endif

check-session: ## Syntax-checks the session scripts and XML configuration
	@for f in $(SESSION_SCRIPTS) $(DISTRO_SCRIPTS); do sh -n $$f || exit 1; done
	@sh tool/test-labwc-config
	@xmllint --noout system/labwc/rc.xml system/labwc/menu.xml system/polkit/io.tarsier.set-locale.policy
	@sh tool/validate-desktop-files system/session/tarsier.desktop system/applications/io.tarsier.Settings.desktop system/applications/io.tarsier.SystemMonitor.desktop system/applications/io.tarsier.Files.desktop system/applications/io.tarsier.TextEditor.desktop system/applications/io.tarsier.Software.desktop
	@echo "Session files OK"

# Installs the Linux bundle and the Tarsier session (labwc config, systemd
# user units, scripts). Build first: flutter build linux --release
install-session: check-session
	@test -x $(BUNDLE)/pangolin_desktop || { echo "Build the Linux bundle first"; exit 1; }
	install -d $(DESTDIR)$(PREFIX)/lib/tarsier/shell
	cp -a $(BUNDLE)/. $(DESTDIR)$(PREFIX)/lib/tarsier/shell/
	install -Dm755 system/session/tarsier-session $(DESTDIR)$(PREFIX)/bin/tarsier-session
	install -Dm755 system/bin/tarsierctl $(DESTDIR)$(PREFIX)/bin/tarsierctl
	install -Dm755 system/bin/tarsier-settings $(DESTDIR)$(PREFIX)/bin/tarsier-settings
	install -Dm755 system/bin/tarsier-system-monitor $(DESTDIR)$(PREFIX)/bin/tarsier-system-monitor
	install -Dm755 system/bin/tarsier-files $(DESTDIR)$(PREFIX)/bin/tarsier-files
	install -Dm755 system/bin/tarsier-text-editor $(DESTDIR)$(PREFIX)/bin/tarsier-text-editor
	install -Dm755 system/bin/tarsier-software $(DESTDIR)$(PREFIX)/bin/tarsier-software
	install -Dm644 system/applications/io.tarsier.Settings.desktop $(DESTDIR)$(PREFIX)/share/applications/io.tarsier.Settings.desktop
	install -Dm644 system/applications/io.tarsier.SystemMonitor.desktop $(DESTDIR)$(PREFIX)/share/applications/io.tarsier.SystemMonitor.desktop
	install -Dm644 system/applications/io.tarsier.Files.desktop $(DESTDIR)$(PREFIX)/share/applications/io.tarsier.Files.desktop
	install -Dm644 system/applications/io.tarsier.TextEditor.desktop $(DESTDIR)$(PREFIX)/share/applications/io.tarsier.TextEditor.desktop
	install -Dm644 system/applications/io.tarsier.Software.desktop $(DESTDIR)$(PREFIX)/share/applications/io.tarsier.Software.desktop
	install -Dm755 system/libexec/tarsier-wallpaper $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-wallpaper
	install -Dm755 system/libexec/tarsier-idle $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-idle
	install -Dm755 system/libexec/tarsier-lock $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-lock
	install -Dm755 system/libexec/tarsier-polkit-agent $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-polkit-agent
	install -Dm755 system/libexec/tarsier-outputs $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-outputs
	install -Dm755 system/libexec/tarsier-labwc-config $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-labwc-config
	install -Dm755 system/libexec/tarsier-greeter $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-greeter
	install -Dm755 system/libexec/tarsier-screen-reader $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-screen-reader
	install -Dm755 system/libexec/tarsier-night-light $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-night-light
	install -Dm755 system/libexec/tarsier-set-locale $(DESTDIR)$(PREFIX)/lib/tarsier/tarsier-set-locale
	install -Dm644 system/polkit/io.tarsier.set-locale.policy $(DESTDIR)$(PREFIX)/share/polkit-1/actions/io.tarsier.set-locale.policy
	install -Dm644 system/portals/tarsier-portals.conf $(DESTDIR)$(PREFIX)/share/xdg-desktop-portal/tarsier-portals.conf
	install -Dm644 system/greetd/config.toml $(DESTDIR)$(PREFIX)/share/tarsier/greetd/config.toml
	install -Dm644 system/swaylock/config $(DESTDIR)$(PREFIX)/share/tarsier/swaylock/config
	install -Dm644 system/session/tarsier.desktop $(DESTDIR)$(PREFIX)/share/wayland-sessions/tarsier.desktop
	install -d $(DESTDIR)$(PREFIX)/share/tarsier/labwc
	install -m644 system/labwc/rc.xml system/labwc/menu.xml system/labwc/environment \
		system/labwc/autostart system/labwc/shutdown $(DESTDIR)$(PREFIX)/share/tarsier/labwc/
	install -Dm644 system/themes/Tarsier/labwc/themerc $(DESTDIR)$(PREFIX)/share/themes/Tarsier/labwc/themerc
	install -Dm644 system/icons/hicolor/scalable/apps/tarsier.svg $(DESTDIR)$(PREFIX)/share/icons/hicolor/scalable/apps/tarsier.svg
	for s in 16 24 32 48 64 128 256 512; do \
		install -Dm644 system/icons/hicolor/$${s}x$${s}/apps/tarsier.png \
			$(DESTDIR)$(PREFIX)/share/icons/hicolor/$${s}x$${s}/apps/tarsier.png || exit 1; \
	done
	install -d $(DESTDIR)$(PREFIX)/lib/systemd/user
	install -m644 system/systemd/user/tarsier-session.target system/systemd/user/tarsier-shell.service \
		system/systemd/user/tarsier-wallpaper.service system/systemd/user/tarsier-idle.service \
		system/systemd/user/tarsier-polkit-agent.service system/systemd/user/tarsier-screen-reader.service \
		system/systemd/user/tarsier-night-light.service system/systemd/user/tarsier-desktop.service \
		$(DESTDIR)$(PREFIX)/lib/systemd/user/
	install -Dm644 system/README.md $(DESTDIR)$(PREFIX)/share/doc/tarsier/README.md
	install -Dm644 NOTICE $(DESTDIR)$(PREFIX)/share/doc/tarsier/NOTICE
	install -Dm644 docs/ACCESSIBILITY.md $(DESTDIR)$(PREFIX)/share/doc/tarsier/ACCESSIBILITY.md

# The boot splash. Select it with: plymouth-set-default-theme -R tarsier
install-plymouth:
	install -d $(DESTDIR)$(PREFIX)/share/plymouth/themes/tarsier
	install -m644 system/plymouth/tarsier/tarsier.plymouth system/plymouth/tarsier/tarsier.script \
		system/plymouth/tarsier/progress-box.png system/plymouth/tarsier/progress-bar.png \
		system/plymouth/tarsier/logo.png \
		$(DESTDIR)$(PREFIX)/share/plymouth/themes/tarsier/

version: ## Prints the version from debian/changelog
	@sh tool/tarsier-version

check-version: ## Checks the version scheme and tests the version tool
	@sh tool/tarsier-version >/dev/null
	@sh tool/test-tarsier-version

check-vendored: ## Fails on unreviewed risky APIs in vendored packages (see packages/VENDORED.md)
	@sh tool/audit-vendored

# Builds the tarsier-desktop .deb into the parent directory (Debian 13,
# Flutter SDK on PATH; see debian/README.source).
deb: check-version
	dpkg-buildpackage -us -uc -b

build: clean
ifdef target
	@echo "Building Pangolin Desktop for $(target)."
	@flutter config --enable-$(target)-desktop
	@flutter create .
	@flutter build $(target) --release
else
	@echo "no target found"
endif
