#!/usr/bin/env python3
"""Patches the Godot Android build template so native libraries are EXTRACTED to disk.

Why: llama-server ships as libllama_server.so inside the APK and is started as a
process. Android can only execute it from the app's native-library directory,
which requires extractNativeLibs=true / useLegacyPackaging.

Run once after  Project > Install Android Build Template...  (and again if you
reinstall the template):
    python tools/patch_android_build.py
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(ROOT, "android", "build")
manifest_path = os.path.join(BUILD, "AndroidManifest.xml")
gradle_path = os.path.join(BUILD, "build.gradle")

if not os.path.exists(manifest_path) or not os.path.exists(gradle_path):
    print("android/build not found. In the Godot editor use: Project > Install Android Build Template...")
    sys.exit(2)

# --- AndroidManifest.xml -------------------------------------------------------
m = open(manifest_path, encoding="utf-8").read()
if re.search(r'android:extractNativeLibs\s*=\s*"true"', m):
    print("manifest: extractNativeLibs already true")
elif re.search(r'android:extractNativeLibs\s*=\s*"false"', m):
    m = re.sub(r'android:extractNativeLibs\s*=\s*"false"', 'android:extractNativeLibs="true"', m)
    print("manifest: extractNativeLibs false -> true")
else:
    new, n = re.subn(r"<application\b", '<application\n        android:extractNativeLibs="true"', m, count=1)
    if n == 0:
        print("manifest: <application> tag not found, patch it by hand (add android:extractNativeLibs=\"true\")")
        sys.exit(1)
    m = new
    print("manifest: added extractNativeLibs=true")
open(manifest_path, "w", encoding="utf-8").write(m)

# --- build.gradle ---------------------------------------------------------------
g = open(gradle_path, encoding="utf-8").read()
if "useLegacyPackaging" in g:
    g = re.sub(r"useLegacyPackaging\s*=\s*false", "useLegacyPackaging = true", g)
    print("gradle: useLegacyPackaging already present (ensured true)")
else:
    block = "\n    packaging {\n        jniLibs {\n            useLegacyPackaging = true\n        }\n    }\n"
    new, n = re.subn(r"(\nandroid\s*\{)", r"\1" + block.replace("\\", "\\\\"), g, count=1)
    if n == 0:
        print("gradle: 'android {' block not found, add the packaging block by hand (see README)")
        sys.exit(1)
    g = new
    print("gradle: added packaging { jniLibs { useLegacyPackaging = true } }")
open(gradle_path, "w", encoding="utf-8").write(g)
print("done. Now export the Android release APK.")
