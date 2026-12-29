THEOS_PACKAGE_SCHEME ?= rootless
TARGET := iphone:clang:16.5:15.0

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
ARCHS = arm64e
else
ARCHS = arm64 arm64e
endif

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = DynamicIslandAIPreferences
DynamicIslandAIPreferences_FILES = DIAPrefController.m
DynamicIslandAIPreferences_INSTALL_PATH = /Library/PreferenceBundles
DynamicIslandAIPreferences_CFLAGS = -fobjc-arc
DynamicIslandAIPreferences_FRAMEWORKS = UIKit
DynamicIslandAIPreferences_PRIVATE_FRAMEWORKS = Preferences
include $(THEOS_MAKE_PATH)/bundle.mk
