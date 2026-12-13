ARCHS = arm64 arm64e
TARGET = iphone:clang:16.5:14.0

include $(THEOS)/makefiles/common.mk

# Modern ld no longer supports Theos's legacy duplicate-symbol option.
_THEOS_TARGET_LDFLAGS := $(subst -multiply_defined suppress,,$(_THEOS_TARGET_LDFLAGS))

TWEAK_NAME = TGExtra

TGEXTRA_VERSION := $(shell sed -n 's/^Version:[[:space:]]*//p' layout/DEBIAN/control)
TGEXTRA_COMMIT := $(shell git rev-parse --short HEAD)
Sources/tgapi/UI/TGExtra.m_CFLAGS = -DTGEXTRA_VERSION=\"$(TGEXTRA_VERSION)\" -DTGEXTRA_COMMIT=\"$(TGEXTRA_COMMIT)\"

$(TWEAK_NAME)_FILES = $(shell find Sources \( -name '*.swift' -o -name '*.m' -o -name '*.x' -o -name '*.xm' \))
$(TWEAK_NAME)_SWIFTFLAGS = -ISources/tgapiC/include
$(TWEAK_NAME)_CFLAGS = -fobjc-arc -ISources/tgapiC/include -Wno-deprecated-declarations
# Keep Swift and Objective-C class metadata signing consistent on arm64e.
ifeq ($(THEOS_CURRENT_ARCH),arm64e)
$(TWEAK_NAME)_CFLAGS += -fptrauth-objc-class-ro
$(TWEAK_NAME)_SWIFTFLAGS += -Xfrontend -sign-class-ro -Xcc -fptrauth-objc-class-ro
endif
$(TWEAK_NAME)_FRAMEWORKS = CoreServices UIKit QuartzCore CoreLocation MapKit AVFoundation Photos Intents CryptoKit UniformTypeIdentifiers UserNotifications ImageIO
$(TWEAK_NAME)_LIBRARIES = z sqlite3
$(TWEAK_NAME)_LOGOS_DEFAULT_GENERATOR = internal

TGEXTRA_EXTENSION_DYLIB ?= .build/extensions/TGExtraExtension.dylib

# Copy TGExtra.bundle manually during the packaging step
after-stage::
	@echo ">>> Copying TGExtra.bundle into .deb package..."
	@mkdir -p $(THEOS_STAGING_DIR)/Library/Application\ Support/TGExtra
	@cp -a TGExtra.bundle $(THEOS_STAGING_DIR)/Library/Application\ Support/TGExtra
ifeq ($(TGEXTRA_PREBUILT_EXTENSION),1)
	@test -f "$(TGEXTRA_EXTENSION_DYLIB)"
else
	@python3 Tools/Extensions/build.py $(foreach arch,$(ARCHS),--arch $(arch)) --output "$(TGEXTRA_EXTENSION_DYLIB)"
endif
	@mkdir -p $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries
	@cp "$(TGEXTRA_EXTENSION_DYLIB)" TGExtraExtension.plist $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/

include $(THEOS_MAKE_PATH)/tweak.mk
