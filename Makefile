.PHONY: build test lint live-test app package release install uninstall icon assets gallery clean

build:
	swift build

test:
	swift test

lint:
	shellcheck Scripts/*.sh

# Switches the selected display's refresh rate and back (main by default).
# Example: RESOLUTE_LIVE_DISPLAY=GM34-CWQ make live-test
live-test:
	RESOLUTE_LIVE_TESTS=1 swift test --filter LiveDisplayTests

app:
	Scripts/build-app.sh

# Packages an ad hoc build as a ZIP and a disk image, to check the packaging, as CI does.
package:
	DRY_RUN=1 Scripts/release.sh

# Cuts a release from a full clone with everything committed and pushed, and prints the
# command that publishes it as a draft. Scripts/release.sh lists the ways to sign and
# notarize, such as XCODE_TEAM=<team id> make release.
release:
	Scripts/release.sh

install: app
	Scripts/install.sh

uninstall:
	Scripts/uninstall.sh

icon:
	swift Scripts/make-icon.swift Design/AppIcon/default.pdf Resources/AppIcon.icns

# Re-embeds the artwork in Design/ into ResoluteDesign after a Figma export.
assets:
	swift Scripts/embed-assets.swift

# Renders every design-system and app scene, in Light and Dark, for comparing with Figma.
gallery:
	Scripts/render-gallery.sh .build/gallery

clean:
	rm -rf .build dist
