APP_NAME := HermesDeck
BUNDLE_ID := ai.hermes.deck
BIN := .build/release/$(APP_NAME)
APP_DIR := build/$(APP_NAME).app
INSTALL_APP := $(HOME)/Applications/$(APP_NAME).app
ICON_PNG := Sources/HermesDeck/Resources/AppIcon.png
ICON_ICNS := Sources/HermesDeck/Resources/AppIcon.icns
ICONSET := .build/AppIcon.iconset
LAUNCH_AGENT := $(HOME)/Library/LaunchAgents/ai.hermes.menubar.plist

.PHONY: all build icon app test install screenshots clean ios-project ios-sim ios-ipa

all: app

build:
	swift build -c release
	codesign --force --sign - $(BIN)

icon: $(ICON_ICNS)

$(ICON_ICNS): $(ICON_PNG)
	@rm -rf $(ICONSET)
	@mkdir -p $(ICONSET)
	@for sz in 16 32 128 256 512; do \
		sips -z $$sz $$sz $(ICON_PNG) --out $(ICONSET)/icon_$${sz}x$${sz}.png >/dev/null; \
		sz2=$$((sz * 2)); \
		sips -z $$sz2 $$sz2 $(ICON_PNG) --out $(ICONSET)/icon_$${sz}x$${sz}@2x.png >/dev/null; \
	done
	iconutil -c icns $(ICONSET) -o $(ICON_ICNS)
	@rm -rf $(ICONSET)

app: build icon
	@rm -rf $(APP_DIR)
	@mkdir -p $(APP_DIR)/Contents/MacOS $(APP_DIR)/Contents/Resources
	@cp -f $(BIN) $(APP_DIR)/Contents/MacOS/$(APP_NAME)
	@chmod +x $(APP_DIR)/Contents/MacOS/$(APP_NAME)
	@cp -f $(ICON_PNG) $(APP_DIR)/Contents/Resources/AppIcon.png
	@cp -f $(ICON_ICNS) $(APP_DIR)/Contents/Resources/AppIcon.icns
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0">' \
		'<dict>' \
		'  <key>CFBundleName</key><string>$(APP_NAME)</string>' \
		'  <key>CFBundleDisplayName</key><string>$(APP_NAME)</string>' \
		'  <key>CFBundleIdentifier</key><string>$(BUNDLE_ID)</string>' \
		'  <key>CFBundleExecutable</key><string>$(APP_NAME)</string>' \
		'  <key>CFBundleIconFile</key><string>AppIcon</string>' \
		'  <key>CFBundlePackageType</key><string>APPL</string>' \
		'  <key>CFBundleShortVersionString</key><string>3.2.0</string>' \
		'  <key>CFBundleVersion</key><string>320</string>' \
		'  <key>LSMinimumSystemVersion</key><string>14.0</string>' \
		'  <key>LSUIElement</key><true/>' \
		'  <key>NSHighResolutionCapable</key><true/>' \
		'</dict>' \
		'</plist>' > $(APP_DIR)/Contents/Info.plist
	codesign --force --deep --sign - $(APP_DIR)

test:
	swift test

install: app
	@mkdir -p $(HOME)/Applications $(HOME)/.hermes/bin
	-launchctl bootout "gui/$$(id -u)/ai.hermes.menubar" 2>/dev/null || true
	sleep 1
	@rm -rf $(INSTALL_APP)
	@cp -R $(APP_DIR) $(INSTALL_APP)
	@cp -f $(ICON_PNG) $(HOME)/.hermes/bin/HermesDeckIcon.png
	codesign --force --deep --sign - $(INSTALL_APP)
	@if [ -f $(LAUNCH_AGENT) ]; then \
		if [ ! -f "$(LAUNCH_AGENT).bak-pre-app" ]; then \
			cp "$(LAUNCH_AGENT)" "$(LAUNCH_AGENT).bak-pre-app"; \
		fi; \
		/usr/libexec/PlistBuddy -c "Set :ProgramArguments:0 $(INSTALL_APP)/Contents/MacOS/$(APP_NAME)" "$(LAUNCH_AGENT)"; \
		/usr/libexec/PlistBuddy -c "Set :KeepAlive false" "$(LAUNCH_AGENT)" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :KeepAlive bool false" "$(LAUNCH_AGENT)"; \
		launchctl bootstrap "gui/$$(id -u)" "$(LAUNCH_AGENT)"; \
	else \
		mkdir -p "$(HOME)/Library/LaunchAgents"; \
		DECK_AGENT="$(HOME)/Library/LaunchAgents/$(BUNDLE_ID).plist"; \
		launchctl bootout "gui/$$(id -u)/$(BUNDLE_ID)" 2>/dev/null || true; \
		printf '%s\n' \
			'<?xml version="1.0" encoding="UTF-8"?>' \
			'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
			'<plist version="1.0">' \
			'<dict>' \
			'  <key>KeepAlive</key><false/>' \
			'  <key>Label</key><string>$(BUNDLE_ID)</string>' \
			'  <key>ProgramArguments</key><array><string>$(INSTALL_APP)/Contents/MacOS/$(APP_NAME)</string></array>' \
			'  <key>RunAtLoad</key><true/>' \
			'</dict>' \
			'</plist>' > "$$DECK_AGENT"; \
		launchctl bootstrap "gui/$$(id -u)" "$$DECK_AGENT"; \
	fi

screenshots: app
	@mkdir -p .build/screenshots
	$(APP_DIR)/Contents/MacOS/$(APP_NAME) --render-screenshots .build/screenshots

ios-project:
	xcodegen generate --spec iOS/project.yml --project iOS

ios-sim: ios-project
	xcodebuild -project iOS/HermesDeckIOS.xcodeproj \
		-scheme HermesDeckIOS \
		-configuration Debug \
		-destination 'generic/platform=iOS Simulator' \
		-derivedDataPath .build/ios-sim \
		CODE_SIGNING_ALLOWED=NO \
		build

ios-ipa: ios-project
	@rm -rf .build/ios-device build/Payload build/HermesDeckIOS-unsigned.ipa
	xcodebuild -project iOS/HermesDeckIOS.xcodeproj \
		-scheme HermesDeckIOS \
		-configuration Release \
		-destination 'generic/platform=iOS' \
		-sdk iphoneos \
		-derivedDataPath .build/ios-device \
		CODE_SIGNING_ALLOWED=NO \
		build
	@mkdir -p build/Payload
	@cp -R .build/ios-device/Build/Products/Release-iphoneos/HermesDeckIOS.app build/Payload/
	@cd build && zip -qr HermesDeckIOS-unsigned.ipa Payload && rm -rf Payload
	@ls -lh build/HermesDeckIOS-unsigned.ipa

clean:
	swift package clean
	rm -rf build .build/screenshots .build/AppIcon.iconset .build/ios-sim .build/ios-device
