# Whip — Automation, harnessed.
#
# `make` on its own lists the targets.

SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

DERIVED := .build/xcode
APP := $(DERIVED)/Build/Products/Release/Whip.app

.PHONY: help
help: ## List the available targets
	@echo "Whip — Automation, harnessed."
	@echo
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[1;34m%-12s\033[0m %s\n", $$1, $$2}'

.PHONY: test
test: ## Run the WhipKit suite and both agent bridge/gate tests
	swift run WhipKitTests
	./scripts/test-statusline.sh
	./scripts/test-codex-support.sh

.PHONY: hooks
hooks: ## Install the local secret/PII scan git hooks
	./scripts/install-hooks.sh

.PHONY: project
project: ## Regenerate Whip.xcodeproj from project.yml
	xcodegen generate

.PHONY: build
build: project ## Build the app (Release)
	xcodebuild build -project Whip.xcodeproj -scheme Whip \
		-configuration Release -destination 'platform=macOS' \
		-derivedDataPath $(DERIVED) \
		CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" WHIP_APP_GROUP="" -quiet
	@echo "built $(APP)"

.PHONY: run
run: build ## Build and launch the app
	open $(APP)

.PHONY: install
install: ## Build, install to /Applications, and wire up the statusline bridge
	./scripts/install.sh

.PHONY: uninstall
uninstall: ## Remove the app, the bridge and the setting
	./scripts/uninstall.sh

.PHONY: ui
ui: ## Render the views to .build/ui for design review
	./scripts/render-ui.sh

.PHONY: icon
icon: ## Regenerate the app icon from the brand geometry
	swift scripts/make-app-icon.swift

.PHONY: scan
scan: ## Run the secret and PII scanner over tracked files and history
	python3 .github/secret-scan.py --tracked
	python3 .github/secret-scan.py --history

.PHONY: lint
lint: ## Shellcheck the scripts, exactly as CI does
	shellcheck scripts/*.sh

.PHONY: check
check: test lint scan ## Everything CI runs that does not need Xcode

.PHONY: clean
clean: ## Remove build output
	rm -rf .build Whip.xcodeproj
