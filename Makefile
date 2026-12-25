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

.PHONY: help generate build build-unfiltered app app-unfiltered \
				test test-unfiltered test-ui test-ui-unfiltered \
				run run-interactive format lint clean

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

app:     ## Same, with raw unfiltered output
	./scripts/make-app.sh 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

app-dev:     ## Same, with raw unfiltered output
	./scripts/make-app.sh dev 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

run: build          ## Build and run the Debug .app
	open $(DERIVED_DATA)/Build/Products/Debug/Protem.app

format:             ## Auto-format Swift sources
	swift format --in-place --recursive .

lint:               ## Check formatting without modifying files
	swift format lint --recursive --strict .

clean:              ## Remove build artifacts
	rm -rf $(DERIVED_DATA); rm -rf .build; rm -rf release/*
