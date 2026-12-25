SHELL := /bin/bash
.DEFAULT_GOAL := help

# Known-noise linker warnings to drop entirely.
LD_NOISE := 'ld: warning: search path .*CommandLineTools.*not found'

# Condense build output for agents:
#  1. drop LD_NOISE lines
#  2. cut everything after "Command line:" and swallow the wrapped
#     continuation lines until the next error/warning
#  3. truncate FixIt(...) blobs down to the plain diagnostic

.PHONY: help build build-unfiltered app app-unfiltered \
				test test-unfiltered run run-interactive format lint clean

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  %-18s %s\n", $$1, $$2}'

build:              ## Debug build (condensed output)
	swift build 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

build-unfiltered:   ## Debug build with raw, unfiltered output
	swift build

test:               ## Run unit tests (condensed output)
	swift test 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

test-unfiltered:    ## Run unit tests with raw, unfiltered output
	swift test

app:     ## Same, with raw unfiltered output
	./scripts/make-app.sh 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

app-dev:     ## Same, with raw unfiltered output
	./scripts/make-app.sh dev 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

run:                ## Build and run (condensed output, exit status preserved)
	swift run 2>&1 | scripts/condense-build-noise.sh; exit $${PIPESTATUS[0]}

format:             ## Auto-format Swift sources
	swift format --in-place --recursive .

lint:               ## Check formatting without modifying files
	swift format lint --recursive --strict .

clean:              ## Remove build artifacts
	rm -rf .build; rm -rf release/*
