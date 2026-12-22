.PHONY: all debug release edge clean clean-debug clean-release clean-edge run package publish ship upload downloads patch minor swift-build-debug swift-build-release

all: debug

swift-build-debug:
	@if command -v swift >/dev/null 2>&1; then \
		Frameworks/OakSwiftUI/build.sh debug build-debug; \
	else \
		echo "Swift not found — skipping OakSwiftUI build"; \
	fi

swift-build-release:
	@if command -v swift >/dev/null 2>&1; then \
		Frameworks/OakSwiftUI/build.sh release build-release; \
	else \
		echo "Swift not found — skipping OakSwiftUI build"; \
	fi

debug: swift-build-debug
	cmake -B build-debug -G Ninja -DCMAKE_BUILD_TYPE=Debug
	ninja -C build-debug

CS_IDENTITY ?= -

release: swift-build-release
	cmake -B build-release -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DCS_IDENTITY="$(CS_IDENTITY)"
	ninja -C build-release

# Experimental: with Ruby 4, and has its own bundle ID, see vendor/bundles/ruby4
edge:
	Frameworks/OakSwiftUI/build.sh release build-edge
	cmake -B build-edge -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DTEXTMATE_EDGE=ON -DCS_IDENTITY="$(CS_IDENTITY)"
	ninja -C build-edge

package:
	@set -- $(filter patch minor,$(MAKECMDGOALS)); \
	if [ "$$#" -gt 1 ]; then \
		echo "ERROR: pass only one bump target: patch or minor"; \
		exit 1; \
	fi; \
	ruby scripts/prepare_release.rb "$${1:-patch}"
	@bash scripts/package.sh
	@bash scripts/publish.sh

publish:
	@bash scripts/publish.sh

ship:
	@bash scripts/package.sh
	@bash scripts/publish.sh

upload:
	@bash scripts/upload.sh

downloads:
	@bash scripts/upload.sh --counts

patch minor:
	@:

run: debug
	open build-debug/Applications/TextMate/TextMate.app

clean: clean-debug clean-release clean-edge

clean-debug:
	rm -rf build-debug

clean-release:
	rm -rf build-release

clean-edge:
	rm -rf build-edge
