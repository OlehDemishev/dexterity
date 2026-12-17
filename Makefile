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

# Without a team (DEXTERITY_TEAM_ID unset) the app is signed to run locally and without the keychain group
# of rule approvals, which needs a provisioning profile (ADR-0034). Override: make run DEXTERITY_ENTITLEMENTS=…
ifeq ($(strip $(DEXTERITY_TEAM_ID)),)
DEXTERITY_ENTITLEMENTS ?= App/Resources/DexterityNoTeam.entitlements
endif
ENTITLEMENTS_SETTING = $(if $(DEXTERITY_ENTITLEMENTS),DEXTERITY_ENTITLEMENTS=$(DEXTERITY_ENTITLEMENTS))

# Build and run the app locally (signed with your Apple Development certificate). The keychain group needs a
# development profile: Xcode makes it, and registers this Mac in your team the first time.
run: project
	xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Debug -derivedDataPath build/dd \
	  -allowProvisioningUpdates -allowProvisioningDeviceRegistration $(ENTITLEMENTS_SETTING) build -quiet
	open build/dd/Build/Products/Debug/Dexterity.app

release-beta:
	./scripts/release.sh beta

clean:
	rm -rf build Dexterity.xcodeproj Kit/.build
