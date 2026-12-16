CC ?= clang
MINGW_CC ?= x86_64-w64-mingw32-gcc
CFLAGS ?= -std=c17 -O2 -Wall -Wextra -Werror
MACOS_ARCHS ?= -arch arm64 -arch x86_64 -mmacosx-version-min=12.0

SRC_DIR := src
BUILD_DIR := build
PLUGIN_DIR := plugin
TEST_DIR := tests

APP_NAME := NotProtonRPCConfig.app
APP_BUNDLE := $(BUILD_DIR)/$(APP_NAME)
APP_VERSION ?= $(shell git describe --tags --always --dirty 2>/dev/null || echo 0.0.0)
APP_BUILD ?= $(shell git rev-list --count HEAD 2>/dev/null || echo 1)
APP_MIN_MACOS ?= 14.0
APP_ARCHS ?= arm64 x86_64

NOTPROTON_PLUGINS_DIR ?= $(HOME)/Library/Application Support/notproton/plugins
PLUGIN_TARGET_DIR := $(NOTPROTON_PLUGINS_DIR)/discord-rpc

DYLIB_TARGET := $(BUILD_DIR)/discord_bridge.dylib
HELPER_TARGET := $(BUILD_DIR)/notproton-discord.exe
HOST_TARGET := $(BUILD_DIR)/discord-host
TEST_CLIENT := $(BUILD_DIR)/test-client.exe

.PHONY: all clean check wine-check test install uninstall config-ui

all: $(DYLIB_TARGET) $(HELPER_TARGET) $(HOST_TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(DYLIB_TARGET): $(SRC_DIR)/bridge.c $(SRC_DIR)/protocol.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(MACOS_ARCHS) -shared -fPIC -I $(SRC_DIR) $< -o $@
	codesign -f -s - --identifier com.notproton.plugin.discord.bridge $@

$(HOST_TARGET): $(SRC_DIR)/bridge.c $(SRC_DIR)/protocol.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(MACOS_ARCHS) -DBUILD_HOST_CLI -I $(SRC_DIR) $< -o $@
	codesign -f -s - --identifier com.notproton.plugin.discord.host $@

$(HELPER_TARGET): $(SRC_DIR)/pipe.c $(SRC_DIR)/protocol.h | $(BUILD_DIR)
	$(MINGW_CC) $(CFLAGS) -mwindows -I $(SRC_DIR) $< -lws2_32 -o $@

$(TEST_CLIENT): $(TEST_DIR)/client.c $(SRC_DIR)/protocol.h | $(BUILD_DIR)
	$(MINGW_CC) $(CFLAGS) -I $(SRC_DIR) $< -o $@

check: all config-ui $(TEST_CLIENT)
	python3 $(TEST_DIR)/test_host.py $(HOST_TARGET)
	python3 $(TEST_DIR)/test_plugin.py
	python3 $(TEST_DIR)/test_autopresence.py
	python3 $(TEST_DIR)/test_config_port.py "$(APP_BUNDLE)/Contents/MacOS/NotProtonRPCConfig"

wine-check: all $(TEST_CLIENT)
	python3 $(TEST_DIR)/test_wine.py

test: check

install: all
	@mkdir -p "$(NOTPROTON_PLUGINS_DIR)"
	@mkdir -p "$(PLUGIN_TARGET_DIR)"
	cp -f "$(PLUGIN_DIR)/discord-rpc.conf" "$(NOTPROTON_PLUGINS_DIR)/discord-rpc.conf"
	cp -f "$(DYLIB_TARGET)" "$(PLUGIN_TARGET_DIR)/discord_bridge.dylib"
	cp -f "$(HELPER_TARGET)" "$(PLUGIN_TARGET_DIR)/notproton-discord.exe"
	@if [ ! -f "$(PLUGIN_TARGET_DIR)/config.conf" ] && [ -f "$(PLUGIN_DIR)/config.conf" ]; then cp "$(PLUGIN_DIR)/config.conf" "$(PLUGIN_TARGET_DIR)/config.conf"; fi
	@echo "==> Successfully installed Discord RPC Plugin to $(NOTPROTON_PLUGINS_DIR)"
	@echo "    - Plugin config: $(NOTPROTON_PLUGINS_DIR)/discord-rpc.conf"
	@echo "    - Plugin binaries: $(PLUGIN_TARGET_DIR)/"

uninstall:
	rm -f "$(NOTPROTON_PLUGINS_DIR)/discord-rpc.conf"
	rm -rf "$(PLUGIN_TARGET_DIR)"
	@echo "==> Successfully uninstalled Discord RPC Plugin."

clean:
	rm -rf $(BUILD_DIR)

config-ui: | $(BUILD_DIR)
	@mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0"><dict>' \
		'<key>CFBundleExecutable</key><string>NotProtonRPCConfig</string>' \
		'<key>CFBundleIdentifier</key><string>com.notproton.plugin.discord.config</string>' \
		'<key>CFBundleName</key><string>NotProton Discord RPC Config</string>' \
		'<key>CFBundlePackageType</key><string>APPL</string>' \
		'<key>CFBundleShortVersionString</key><string>$(APP_VERSION)</string>' \
		'<key>CFBundleVersion</key><string>$(APP_BUILD)</string>' \
		'<key>LSMinimumSystemVersion</key><string>$(APP_MIN_MACOS)</string>' \
		'<key>NSHighResolutionCapable</key><true/>' \
		'</dict></plist>' > "$(APP_BUNDLE)/Contents/Info.plist"
	@set -e; \
	bins=""; \
	for arch in $(APP_ARCHS); do \
		out="$(BUILD_DIR)/NotProtonRPCConfig-$$arch"; \
		swiftc -O -target $$arch-apple-macosx$(APP_MIN_MACOS) -framework SwiftUI -framework AppKit tools/main.swift tools/NotProtonRPCConfig.swift -o "$$out"; \
		bins="$$bins $$out"; \
	done; \
	lipo -create $$bins -output "$(APP_BUNDLE)/Contents/MacOS/NotProtonRPCConfig"; \
	rm -f $$bins
	codesign -f -s - --identifier com.notproton.plugin.discord.config "$(APP_BUNDLE)"
	@echo "==> Built $(APP_BUNDLE) ($(APP_VERSION))"
