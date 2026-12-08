#!/usr/bin/env python
# AI Companion - Milestone 1 - GDExtension build script (godot-cpp 4.4 branch).
#
# Normally you do NOT run this by hand: the GitHub Actions workflow
# .github/workflows/build-native.yml builds Windows + Android binaries for you.
#
#   git clone --depth 1 --branch 4.4 https://github.com/godotengine/godot-cpp
#   scons platform=windows arch=x86_64 target=template_release
#   scons platform=android arch=arm64  target=template_release
import os

env = SConscript("godot-cpp/SConstruct")

env.Append(CPPPATH=["src/"])
sources = Glob("src/*.cpp")

if env["platform"] == "windows":
    env.Append(LIBS=["ws2_32", "psapi"])

# Output goes to bin/. The file names must match ailife.gdextension.
# env["suffix"] is e.g. ".windows.template_release.x86_64" or ".android.template_release.arm64"
library = env.SharedLibrary(
    "bin/libailife{}{}".format(env["suffix"], env["SHLIBSUFFIX"]),
    source=sources,
)

Default(library)
