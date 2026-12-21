.PHONY: build clean run install icon release

APP     = tuckie
VERSION = $(shell /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)

# Release signing: any unique part of the certificate name works. Override on the
# command line if your keychain holds more than one Developer ID Application identity.
SIGN_ID        ?= Developer ID Application
NOTARY_PROFILE ?= islands-notary

# Apple Silicon only, like the binary that has been soak-tested. Intel isn't tested.
build:
	swift build -c release --triple arm64-apple-macosx13.0
	rm -rf $(APP).app
	mkdir -p $(APP).app/Contents/MacOS $(APP).app/Contents/Resources
	cp .build/arm64-apple-macosx/release/$(APP) $(APP).app/Contents/MacOS/
	cp Resources/Info.plist $(APP).app/Contents/
	cp Resources/$(APP).icns $(APP).app/Contents/Resources/
	codesign --force --sign - $(APP).app

clean:
	rm -rf .build $(APP).app dist

# Relaunches if already running, so `make run` is the iterate loop.
run: build
	-pkill -x $(APP)
	open $(APP).app

# Puts it in /Applications. Enable "Launch at Login" from the menu after this,
# so the login item points at the /Applications copy, not the one in this repo.
install: build
	-pkill -x $(APP)
	rm -rf /Applications/$(APP).app
	cp -R $(APP).app /Applications/
	open /Applications/$(APP).app

# Rebuilds Resources/tuckie.icns from Resources/AppIcon.svg. Needs rsvg-convert
# (brew install librsvg). The .icns is committed, so building doesn't need this.
icon:
	rm -rf dist/$(APP).iconset && mkdir -p dist/$(APP).iconset
	for s in 16 32 128 256 512; do \
		rsvg-convert -w $$s -h $$s Resources/AppIcon.svg -o dist/$(APP).iconset/icon_$${s}x$${s}.png; \
		rsvg-convert -w $$((s*2)) -h $$((s*2)) Resources/AppIcon.svg -o dist/$(APP).iconset/icon_$${s}x$${s}@2x.png; \
	done
	iconutil -c icns dist/$(APP).iconset -o Resources/$(APP).icns

# Developer ID + hardened runtime, a drag-to-install DMG, notarized and stapled.
# Needs the Developer ID certificate in the keychain, a notarytool keychain profile
# (xcrun notarytool store-credentials) and create-dmg (brew install create-dmg).
# Output: dist/tuckie-<version>.dmg, ready for `gh release create`.
release: build
	codesign --force --options runtime --timestamp \
		--entitlements Resources/$(APP).entitlements \
		--sign "$(SIGN_ID)" $(APP).app
	codesign --verify --strict --verbose=2 $(APP).app
	mkdir -p dist && rm -f dist/$(APP)-$(VERSION).dmg
	create-dmg \
		--volname "$(APP)" \
		--window-pos 200 120 \
		--window-size 540 360 \
		--icon-size 110 \
		--icon "$(APP).app" 140 170 \
		--app-drop-link 400 170 \
		--hide-extension "$(APP).app" \
		--no-internet-enable \
		dist/$(APP)-$(VERSION).dmg $(APP).app
	codesign --force --timestamp --sign "$(SIGN_ID)" dist/$(APP)-$(VERSION).dmg
	xcrun notarytool submit dist/$(APP)-$(VERSION).dmg --keychain-profile "$(NOTARY_PROFILE)" --wait
	xcrun stapler staple dist/$(APP)-$(VERSION).dmg
	spctl --assess --type open --context context:primary-signature --verbose dist/$(APP)-$(VERSION).dmg
	shasum -a 256 dist/$(APP)-$(VERSION).dmg
