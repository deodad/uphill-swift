PREFIX ?= $(HOME)/.local
.PHONY: build install check smoke demo study guardrails

build:
	swift build -c release --product uphill-swift

install: build
	@set -eu; \
	bin="$$(swift build -c release --show-bin-path)"; \
	test -f "$$bin/UphillSwift_UphillSwift.bundle/Resources/Probe.swift" || test -f "$$bin/UphillSwift_UphillSwift.bundle/Contents/Resources/Resources/Probe.swift"; \
	mkdir -p "$(PREFIX)/bin"; \
	ditto "$$bin/UphillSwift_UphillSwift.bundle" "$(PREFIX)/bin/UphillSwift_UphillSwift.bundle"; \
	install -m 755 "$$bin/uphill-swift" "$(PREFIX)/bin/uphill-swift"; \
	echo "Installed $(PREFIX)/bin/uphill-swift"

check:
	swift test
	$(MAKE) install PREFIX="$(CURDIR)/.build/check"
	bash Tests/cli.sh "$(CURDIR)/.build/check/bin/uphill-swift"

smoke: check
	bash Tests/simulator.sh "$(CURDIR)/.build/check/bin/uphill-swift"

demo: build
	bash Tests/demo.sh "$(CURDIR)/.build/release/uphill-swift"

study: build
	bash Tests/study.sh "$(CURDIR)/.build/release/uphill-swift"

guardrails: build
	bash Tests/guardrails.sh "$(CURDIR)/.build/release/uphill-swift"
