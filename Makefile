APP_NAME    = upto
BUNDLE_NAME = UpTo
BUNDLE_DIR  = $(BUNDLE_NAME).app
SIGN_IDENTITY ?= -

-include .env

.PHONY: build test verify bundle sign notarize-app dmg notarize-dmg release run clean

# ── Build ──────────────────────────────────────────────

build:
	swift build -c release

# ── Check ──────────────────────────────────────────────
#    test: unit tests. verify: TLA+ models in formal/ (needs Java)

test:
	swift test

verify:
	formal/check.sh

# ── Bundle ─────────────────────────────────────────────

bundle: build
	@rm -rf $(BUNDLE_DIR)
	@mkdir -p $(BUNDLE_DIR)/Contents/MacOS
	cp .build/release/$(BUNDLE_NAME) $(BUNDLE_DIR)/Contents/MacOS/$(BUNDLE_NAME)
	@# SwiftPM records the oldest supported macOS as the SDK. macOS would then draw the app the way it looked back then.
	vtool -set-build-version macos 14.0 $$(xcrun --sdk macosx --show-sdk-version) -replace \
		-output $(BUNDLE_DIR)/Contents/MacOS/$(BUNDLE_NAME) $(BUNDLE_DIR)/Contents/MacOS/$(BUNDLE_NAME)
	cp SupportFiles/Info.plist $(BUNDLE_DIR)/Contents/
	@if [ -f SupportFiles/AppIcon.icns ]; then \
		mkdir -p $(BUNDLE_DIR)/Contents/Resources; \
		cp SupportFiles/AppIcon.icns $(BUNDLE_DIR)/Contents/Resources/AppIcon.icns; \
	fi
	@echo "Bundled: $(BUNDLE_DIR)"

# ── Sign ───────────────────────────────────────────────

#    Only a signed copy gets the installer, with which it can update itself

sign: bundle
	cp install.sh $(BUNDLE_DIR)/Contents/Resources/
	codesign --force --options runtime --entitlements SupportFiles/$(BUNDLE_NAME).entitlements --sign "$(SIGN_IDENTITY)" $(BUNDLE_DIR)
	@echo "Signed: $(BUNDLE_DIR)"

# ── Notarize .app ─────────────────────────────────────
#    Submit .app as zip → notarize → staple ticket onto .app
#    This ensures the .app itself passes Gatekeeper after
#    users drag it out of the DMG.

notarize-app: sign
	@rm -f $(BUNDLE_NAME).zip
	ditto -c -k --keepParent $(BUNDLE_DIR) $(BUNDLE_NAME).zip
	xcrun notarytool submit $(BUNDLE_NAME).zip \
		--keychain-profile "hallidai-notarize" \
		--wait
	xcrun stapler staple $(BUNDLE_DIR)
	@rm -f $(BUNDLE_NAME).zip
	@echo "Notarized: $(BUNDLE_DIR)"

# ── DMG ────────────────────────────────────────────────
#    Built from the already-notarized + stapled .app

dmg: notarize-app
	@rm -f $(APP_NAME).dmg
	create-dmg \
		--volname "$(APP_NAME)" \
		--window-size 500 340 \
		--icon-size 80 \
		--icon "$(BUNDLE_DIR)" 130 150 \
		--app-drop-link 370 150 \
		--hide-extension "$(BUNDLE_DIR)" \
		$(APP_NAME).dmg $(BUNDLE_DIR)
	codesign --force --sign "$(SIGN_IDENTITY)" $(APP_NAME).dmg
	@echo "Created: $(APP_NAME).dmg"

# ── Notarize DMG ──────────────────────────────────────
#    Submit DMG to Apple → staple ticket onto DMG
#    Without this, users get a Gatekeeper warning on download.

notarize-dmg: dmg
	xcrun notarytool submit $(APP_NAME).dmg \
		--keychain-profile "hallidai-notarize" \
		--wait
	xcrun stapler staple $(APP_NAME).dmg
	@echo "Notarized: $(APP_NAME).dmg"

# ── Release (full chain) ──────────────────────────────
#    build → bundle → sign → notarize .app → dmg → notarize dmg

release: build bundle sign notarize-app dmg notarize-dmg

# ── Dev ────────────────────────────────────────────────

run: bundle
	codesign --force --entitlements SupportFiles/$(BUNDLE_NAME).entitlements --sign - $(BUNDLE_DIR)
	open $(BUNDLE_DIR)

# ── Clean ──────────────────────────────────────────────

clean:
	rm -rf .build $(BUNDLE_DIR) $(APP_NAME).dmg $(BUNDLE_NAME).zip
