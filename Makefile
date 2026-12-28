export ARCHS = arm64 arm64e
export TARGET = iphone:clang:latest:15.0
export THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = Music

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LyricsAlign
LyricsAlign_FILES = Tweak.x LyricsTransform.m
LyricsAlign_CFLAGS = -fobjc-arc
LyricsAlign_FRAMEWORKS = Foundation MediaPlayer

include $(THEOS_MAKE_PATH)/tweak.mk
