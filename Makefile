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

# The entitlements follow the team (project.yml): without DEXTERITY_TEAM_ID the app is signed to run locally,
# without the keychain group of rule approvals, which needs a provisioning profile (ADR-0034). Choose by hand
# with make run DEXTERITY_ENTITLEMENTS=App/Resources/…  With a team, Xcode makes the development profile and
# registers this Mac in the team the first time.
ENTITLEMENTS_SETTING = $(if $(DEXTERITY_ENTITLEMENTS),DEXTERITY_ENTITLEMENTS=$(DEXTERITY_ENTITLEMENTS))
PROVISIONING_FLAGS = $(if $(strip $(DEXTERITY_TEAM_ID)),-allowProvisioningUpdates -allowProvisioningDeviceRegistration)

# Build and run the app locally (signed with your Apple Development certificate)
run: project
	xcodebuild -project Dexterity.xcodeproj -scheme Dexterity -configuration Debug -derivedDataPath build/dd \
	  $(PROVISIONING_FLAGS) $(ENTITLEMENTS_SETTING) build -quiet
	open build/dd/Build/Products/Debug/Dexterity.app

release-beta:
	./scripts/release.sh beta

clean:
	rm -rf build Dexterity.xcodeproj Kit/.build
