.PHONY: bootstrap project test check run release-beta clean strings

# One-time setup on a new Mac
bootstrap:
	brew install xcodegen gh
	xcodegen generate

project:
	xcodegen generate

test:
	cd Kit && swift test

# The Kit's translations: compile Kit/Sources/DexterityCore/Resources/Localizable.xcstrings into .lproj (#41)
strings:
	python3 scripts/strings.py

# Everything CI checks
check:
	./scripts/check.sh

# Build and run the app locally (signed with your Apple Development certificate)
run: project
	xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Debug -derivedDataPath build/dd build -quiet
	open build/dd/Build/Products/Debug/Dexterity.app

release-beta:
	./scripts/release.sh beta

clean:
	rm -rf build Dexterity.xcodeproj Kit/.build
