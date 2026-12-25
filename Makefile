SHELL := /bin/bash
.DEFAULT_GOAL := help

# XcodeGen is the source of truth for the project (project.yml);
# Protem.xcodeproj is generated. All xcodebuild invocations share one
# fixed derived-data path so `make clean` removes everything.
# Keep DerivedData out of the project: the project lives under
# ~/Documents, and ad-hoc-signed test binaries launched from there
# trigger TCC file-access prompts that interrupt UI tests. $(HOME)
# is imported from the environment by make.
DERIVED_DATA := $(HOME)/Library/Developer/Xcode/DerivedData/Protem

.PHONY: help generate build build-unfiltered \
				app app-unfiltered app-dev app-dev-unfiltered \
				test test-unfiltered test-ui test-ui-unfiltered \
				run format lint clean

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  %-18s %s\n", $$1, $$2}'

generate:           ## Regenerate Protem.xcodeproj from project.yml
	xcodegen generate

build: generate     ## Debug build (condensed output)
	xcodebuild -project Protem.xcodeproj -scheme Protem -configuration Debug \
		-derivedDataPath $(DERIVED_DATA) build 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

build-unfiltered: generate ## Debug build with raw, unfiltered output
	xcodebuild -project Protem.xcodeproj -scheme Protem -configuration Debug \
		-derivedDataPath $(DERIVED_DATA) build

test: generate      ## Run unit tests (condensed output)
	xcodebuild -project Protem.xcodeproj -scheme Protem -configuration Debug \
		-derivedDataPath $(DERIVED_DATA) -only-testing:ProtemTests test 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

test-unfiltered: generate ## Run unit tests with raw, unfiltered output
	xcodebuild -project Protem.xcodeproj -scheme Protem -configuration Debug \
		-derivedDataPath $(DERIVED_DATA) -only-testing:ProtemTests test

test-ui: generate   ## Run UI tests against the .uitest flavour (condensed output)
	xcodebuild -project Protem.xcodeproj -scheme ProtemUITest -configuration UITest \
		-derivedDataPath $(DERIVED_DATA) -only-testing:ProtemUITests test 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

test-ui-unfiltered: generate ## Run UI tests with raw, unfiltered output
	xcodebuild -project Protem.xcodeproj -scheme ProtemUITest -configuration UITest \
		-derivedDataPath $(DERIVED_DATA) -only-testing:ProtemUITests test

# Distribution builds: xcodebuild produces the .app (Debug arm64 for
# dev, Release arm64 for prod); scripts/package-app.sh only copies
# it into release/ and zips it.
app: generate       ## Release (arm64) build + .app bundle + zip (condensed output)
	xcodebuild -project Protem.xcodeproj -scheme Protem -configuration Release \
		-derivedDataPath $(DERIVED_DATA) \
		ARCHS="arm64" ONLY_ACTIVE_ARCH=YES build 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}
	./scripts/package-app.sh prod $(DERIVED_DATA)/Build/Products/Release/Protem.app

app-unfiltered: generate ## Release (arm64) build + .app bundle + zip (raw output)
	xcodebuild -project Protem.xcodeproj -scheme Protem -configuration Release \
		-derivedDataPath $(DERIVED_DATA) \
		ARCHS="arm64" ONLY_ACTIVE_ARCH=YES build
	./scripts/package-app.sh prod $(DERIVED_DATA)/Build/Products/Release/Protem.app

app-dev: generate   ## Debug build + .app bundle + zip (condensed output)
	xcodebuild -project Protem.xcodeproj -scheme Protem -configuration Debug \
		-derivedDataPath $(DERIVED_DATA) build 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}
	./scripts/package-app.sh dev $(DERIVED_DATA)/Build/Products/Debug/Protem.app

app-dev-unfiltered: generate ## Debug build + .app bundle + zip (raw output)
	xcodebuild -project Protem.xcodeproj -scheme Protem -configuration Debug \
		-derivedDataPath $(DERIVED_DATA) build
	./scripts/package-app.sh dev $(DERIVED_DATA)/Build/Products/Debug/Protem.app

run: build          ## Build and run the Debug .app
	open $(DERIVED_DATA)/Build/Products/Debug/Protem.app

format:             ## Auto-format Swift sources
	swift format --in-place --recursive .

lint:               ## Check formatting without modifying files
	swift format lint --recursive --strict .

clean:              ## Remove build artifacts
	rm -rf $(DERIVED_DATA); rm -rf .build; rm -rf release/*
