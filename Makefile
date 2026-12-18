# scalk-ios Makefile (Standard Project Contract)
# Pure POSIX shell + Rust + XcodeGen + xcodebuild (zero Python dependencies)

SHELL := /bin/sh
CORE_DIR := Core/scalk-core
PROJECT := scalk.xcodeproj
SCHEME := ScalkApp
PREFIX ?= $(HOME)/.local
DESTDIR ?=

.PHONY: all build test sanitize lint man-lint install uninstall clean \
        core-lint core-test rust-check rust-test xcframework project build-sim test-sim

all: build

build:
	cd "$(CORE_DIR)" && cargo build --release

test: core-test

sanitize: core-test

lint: core-lint

man-lint:
	groff -ww -z -man docs/scalk-ios.1

core-lint:
	cd "$(CORE_DIR)" && cargo clippy --all-targets -- -D warnings

core-test:
	cd "$(CORE_DIR)" && cargo test

rust-check: core-lint
rust-test: core-test

xcframework:
	./scripts/build-xcframework.sh

project:
	xcodegen generate

build-sim: xcframework project
	@SIM_ID="$$(xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | contains("iOS")) | .value[] | select(.isAvailable == true and (.name | startswith("iPhone")))] | first | .udid')"; \
	if [ -z "$$SIM_ID" ] || [ "$$SIM_ID" = "null" ]; then echo "No available iPhone Simulator found" >&2; exit 1; fi; \
	xcodebuild build \
		-project "$(PROJECT)" \
		-scheme "$(SCHEME)" \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$SIM_ID" \
		CODE_SIGNING_ALLOWED=NO

test-sim: xcframework project
	@SIM_ID="$$(xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | contains("iOS")) | .value[] | select(.isAvailable == true and (.name | startswith("iPhone")))] | first | .udid')"; \
	if [ -z "$$SIM_ID" ] || [ "$$SIM_ID" = "null" ]; then echo "No available iPhone Simulator found" >&2; exit 1; fi; \
	xcodebuild test \
		-project "$(PROJECT)" \
		-scheme "$(SCHEME)" \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$$SIM_ID" \
		CODE_SIGNING_ALLOWED=NO

install: build
	install -Dm644 "$(CORE_DIR)/target/release/libscalk_core.a" "$(DESTDIR)$(PREFIX)/lib/libscalk_core.a"
	install -Dm644 "$(CORE_DIR)/include/scalk_core.h" "$(DESTDIR)$(PREFIX)/include/scalk_core.h"
	install -Dm644 docs/scalk-ios.1 "$(DESTDIR)$(PREFIX)/share/man/man1/scalk-ios.1"
	install -Dm644 README.md "$(DESTDIR)$(PREFIX)/share/doc/scalk-ios/README.md"
	install -Dm644 LICENSE "$(DESTDIR)$(PREFIX)/share/doc/scalk-ios/LICENSE"
	install -Dm644 NOTICE "$(DESTDIR)$(PREFIX)/share/doc/scalk-ios/NOTICE"

uninstall:
	rm -f "$(DESTDIR)$(PREFIX)/lib/libscalk_core.a" \
	      "$(DESTDIR)$(PREFIX)/include/scalk_core.h" \
	      "$(DESTDIR)$(PREFIX)/share/man/man1/scalk-ios.1"
	rm -rf "$(DESTDIR)$(PREFIX)/share/doc/scalk-ios"

clean:
	rm -rf "$(PROJECT)" build DerivedData Core/ScalkCore.xcframework "$(CORE_DIR)/target"
