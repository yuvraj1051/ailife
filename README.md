# AI Companion — Milestone 1: Foundation, Message Bus & Embodied Stage

An **offline, local-AI companion**: a full-body 3D female avatar (VRM) standing in a cozy room that you can chat with, powered by a language model running **entirely on your own device** through `llama.cpp`'s `llama-server`. Built with **Godot 4.7** for **Windows** (simple Intel i3/i5 laptop, UHD graphics, 8 GB RAM) and **Android** (8 GB phone).

This is **Milestone 1 of 5**. It delivers the foundation everything else plugs into. Voice, lip-sync, facial expressions, memory and personality arrive in Milestones 2–5.

---

## Contents

1. [What the companion can do right now](#1-what-the-companion-can-do-right-now)
2. [What it cannot do yet](#2-what-it-cannot-do-yet)
3. [How it works (architecture)](#3-how-it-works-architecture)
4. [Setup on Windows (step by step)](#4-setup-on-windows-step-by-step)
5. [Running and using it](#5-running-and-using-it)
6. [Milestone-1 gate: how to test everything](#6-milestone-1-gate-how-to-test-everything)
7. [Android build and test](#7-android-build-and-test)
8. [Configuration reference](#8-configuration-reference)
9. [The message bus contract](#9-the-message-bus-contract)
10. [Troubleshooting](#10-troubleshooting)
11. [Verification status: what was and was not tested](#11-verification-status-what-was-and-was-not-tested)
12. [Licences and assets](#12-licences-and-assets)
13. [Roadmap](#13-roadmap)
14. [Repository layout](#14-repository-layout)

---

## 1. What the companion can do right now

| Capability | Details |
|---|---|
| **Lives in a 3D room** | A full-body VRM avatar stands on the floor of a procedurally built cozy room (sofa, shelf, rug, window, lamps). Orbit with right-mouse drag / one-finger drag, zoom with wheel / pinch. |
| **Breathes and idles** | Procedural breathing (about 13 breaths/min) plus subtle Perlin-noise sway of hips, spine, chest, neck and head. Breathing gets faster and deeper when she is excited. |
| **Hair and cloth physics** | Uses the VRM spring bones created by the importer addon. If the importer made none, a built-in verlet spring-bone solver (stiffness, drag, gravity, angle limit) animates hair/skirt/tail/ribbon bones. |
| **Chats with you by typing** | Your text goes to a local LLM. Replies **stream in token by token**. Replies are short and spoken-style (1–3 sentences). Nothing leaves the device. |
| **Emotion and body tags** | The model writes inline tags such as `[emo:warm\|0.6]`, `[g:head_tilt]`, `[nv:chuckle]`, `[gaze:away_up_left]`. They are stripped from the visible text, parsed (even when split across stream chunks) and routed as **intents** to the body and voice modules. You can see them live in the *intents* line under the chat. Her breathing already reacts to her emotion. |
| **Picks the right model for your machine** | *Run benchmark* tests every installed model on every installed backend (CPU, optional Vulkan for the iGPU) and picks the best-quality one that is fast enough (default: ≥ 8 tokens/s, first token ≤ 2.5 s, within the RAM limit). |
| **Watches your RAM** | The **Governor** shows FPS, app + LLM memory and free RAM live, logs them, checks them against a budget, refuses to load a model that would not fit in free RAM, and automatically tries a smaller model instead. |
| **Hot-swap** | Change avatar, language model, backend and voice *while running* from the Settings tab — no restart. |
| **Import models** | *Load model file…* picker: on desktop the file is linked (not copied, saving disk); on Android it is copied into app storage. |
| **Air-gapped by design** | `llama-server` listens on a **UNIX domain socket**, not a network port. The Android manifest requests **no INTERNET permission**. Works in airplane mode. |
| **Self-diagnosing** | One-click **self-test** (Diagnostics tab or `--selftest`) runs the automatable gate checks and writes a JSON report. Also hardware probe, socket audit, navmesh probe, avatar audit, bus history. |

## 2. What it cannot do yet

No voice input or output, no lip-sync, no facial expressions (the 52 ARKit blendshapes are authored in Milestone 4), no gesture animation (tags are parsed and routed but not animated yet), no walking (only a navmesh *stub* exists), no memory between sessions, no personality/mood engine, no desktop-overlay mode, no camera/microphone sensing. See the [roadmap](#13-roadmap).

## 3. How it works (architecture)

```
 typed text ──► Bus: user.text ──► Brain (ChatSession) ──HTTP over UNIX socket──► llama-server
                                       │   (separate process, loads the .gguf model)
              streamed tokens ◄────────┘
                    │  TagParser: splits "[emo:warm|0.6]Hello" into text + tags
                    ▼
       Bus: brain.text / brain.tag ──► IntentRouter ──► body.emotion / body.gesture / body.gaze
                                                    └─► voice.nonverbal / voice.speak
                                                              │            │
                                          AvatarController ◄──┘            └─► (Milestone 2: TTS)
 Governor: RAM/FPS telemetry · budget · on-demand load/unload · hardware probe · benchmark
```

* **Godot 4.7.2 (GDScript)** — rendering, UI, avatar, orchestration. Mobile renderer (works on UHD graphics and phones; `-Compat` switch for the OpenGL fallback on very old Intel drivers).
* **GDExtension `ailife` (C++, built by GitHub Actions)** — a tiny UNIX-socket client (Godot has none) and a process-memory reader. Loaded *dynamically*, so the project still opens without it.
* **llama.cpp `llama-server`** — Windows: prebuilt release downloaded by the setup script. Android: built by GitHub Actions for arm64 and shipped as `libllama_server.so` (the only place Android lets an app execute a binary from).
* **Models** — `Qwen3.5` (Apache-2.0) 4B / 2B / 0.8B, 4-bit GGUF. Thinking mode is switched off; a `<think>` filter is a second safety net.
* **Avatar** — CC0 VRoid-Project sample female models + the `godot-vrm` importer addon.

**Socket policy.** The only inter-process channel is an AF_UNIX socket file (`%LOCALAPPDATA%\AICompanion\run\llama.sock` on Windows, the app's private files directory on Android). If the native extension is missing the app **refuses to start the LLM** and tells you why — unless you explicitly allow the loopback fallback (`--allow-loopback` / `net.allow_loopback_fallback`), which opens a local TCP port protected by a random API key and is **not** air-gapped (the self-test then reports the air-gap check as FAILED, on purpose).

## 4. Setup on Windows (step by step)

**Target:** Windows 10 1803+ / Windows 11, Intel i3/i5, 8 GB RAM, about **8 GB free disk** (see table). Internet is needed **once**, for setup.

| Item | Approx. size |
|---|---|
| Godot 4.7.2 (portable) | 0.15 GB |
| godot-vrm addon, llama.cpp CPU build | 0.1 GB |
| Models: Qwen3.5-4B Q4 + 2B Q4 | ≈ 4 GB |
| Avatars (CC0) | 0.05–0.15 GB |
| `.godot` import cache | < 0.5 GB |
| *Optional:* Godot export templates (Windows + Android only) | ≈ 0.5 GB |
| *Android only:* JDK + Android SDK (+ NDK/CMake if the editor asks) | 2–5 GB |

> Tip: keep the folder path **short** (e.g. `C:\ai-companion`). After setup you can delete `tools\_cache`.

### Step 1 — Requirements
* Windows PowerShell 5.1+ (built in). `curl.exe` (built into Windows 10+).
* A free GitHub account (only to build the native extension in Step 4; free for public repositories).

### Step 2 — Get the project
Unzip `ai-companion.zip` to `C:\ai-companion`. Open **PowerShell** in that folder.

### Step 3 — One-command setup
```powershell
powershell -ExecutionPolicy Bypass -File tools\setup_windows.ps1
```
It downloads (inside the folder, nothing system-wide): Godot 4.7.2, the **godot-vrm** addon, `llama-server` (CPU build), the Qwen3.5 4B and 2B models, and the CC0 avatars; then imports the project and runs the unit tests. Options:

```powershell
-Vulkan          # also install the llama.cpp Vulkan build (lets the benchmark try your Intel iGPU)
-SkipModels      # no model download (use your own .gguf)
-IncludeTiny     # also fetch Qwen3.5-0.8B (fallback for very low RAM)
-WithTemplates   # Godot export templates, Windows + Android only
-GodotExe C:\path\Godot_v4.7.2-stable_win64.exe   # use an existing Godot
```
If an automatic download cannot find something (release asset or model file names change over time) the script says exactly what to fetch manually:

* **godot-vrm manually:** download https://github.com/V-Sekai/godot-vrm (green *Code → Download ZIP*), copy its `addons\*` into `C:\ai-companion\addons\` so that `addons\vrm\plugin.cfg` exists.
* **llama.cpp manually:** from https://github.com/ggml-org/llama.cpp/releases download the Windows **CPU x64** zip (and optionally the **Vulkan x64** zip). Extract to `bin\llama\cpu\` (and `bin\llama\vulkan\`) so `bin\llama\cpu\llama-server.exe` exists.

### Step 4 — Build the native extension (GitHub Actions, no compiler on your laptop)
1. Create a new **public** repository on GitHub and push this folder to it (or upload the files).
2. Open the repository → **Actions → build-native → Run workflow** (leave the defaults).
3. When it finishes (about 10–20 minutes), open the run and download the artifact **`ailife-native-bundle`** (a zip).
4. Install it:
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\install_native_bundle.ps1 -Zip $HOME\Downloads\ailife-native-bundle.zip
   ```
   You should now have `bin\libailife.windows.template_release.x86_64.dll` (and the Android files for Step 7).

If the workflow fails, open the failing step, copy the log and send it to me — the first run of a new CI pipeline sometimes needs a one-line tweak.

*Until the bundle is installed*, you can still test everything with the **TEST-ONLY loopback mode** (`tools\run_windows.ps1 -Loopback`). It is not air-gapped and the socket audit will (correctly) flag it.

### Step 5 — Models (manual alternative)
Any GGUF placed in `models\llm\` is detected. Recognised by file name: `Qwen3.5-4B…`, `Qwen3.5-2B…`, `Qwen3.5-0.8B…` (4-bit, e.g. `Q4_K_M`). Other `.gguf` files appear as *custom* models. Download from Hugging Face (search “Qwen3.5-4B GGUF”, pick the `Q4_K_M` file; **not** `mmproj`). On an 8 GB laptop the 4B model needs ≈ 3 GB; the app automatically falls back to 2B when free RAM is short.

### Step 6 — Avatars and the editor import
Avatars are `.vrm` files in `avatars\`. The setup script fetches the CC0 **VRoid Project** samples from OpenGameArt. **Use only the CC0 ones** (do *not* use the samples bundled inside current VRoid Studio — their terms differ). Godot must **import** each `.vrm` once; setup does this (`godot --headless --import`). To add your own later: drop the `.vrm` in `avatars\`, run `tools\run_windows.ps1 -Editor` once (or the `--import` command), restart.

Which avatar? The app lists every avatar and loads the first one; pick another in **Settings → Avatar**. Check the **Avatar audit** (Diagnostics) for each: `skeleton_ok`, finger counts, triangle count and blendshape count — choose a female model with `skeleton_ok: true`, fingers ≥ 15 per hand and a sane triangle count (aim < 70k for phones). Put the winner in `config.json` as `avatar.path` (or it simply remembers your last pick).

## 5. Running and using it

```powershell
powershell -ExecutionPolicy Bypass -File tools\run_windows.ps1            # normal
powershell -ExecutionPolicy Bypass -File tools\run_windows.ps1 -Compat    # OpenGL renderer (old Intel drivers)
powershell -ExecutionPolicy Bypass -File tools\run_windows.ps1 -Editor    # open the Godot editor
```
1. The window opens with the room and the avatar; the top-left HUD shows `LLM: starting…` and, after the model has loaded (10–60 s on an i3/i5), `LLM: ready (qwen3.5-4b, cpu)`.
2. **Chat tab** — type a message, press Enter. The reply streams in. Under the chat you see the parsed *intents* (`emo:warm 0.6 | g:head_tilt …`) and the measured **TTFT / tokens per second**. *Stop* cancels a reply.
3. **Settings tab** — avatar, model, backend (`auto`/`cpu`/`vulkan`), voice (stored only), skeleton overlay (**F2**: red = spine chain, yellow = fingers, cyan = other bones), *Load model file…*, *Run benchmark*, *Restart / Stop language model*.
4. **Diagnostics tab** — *Run self-test*, *Hardware probe*, *Socket audit*, *Nav probe*, *Avatar audit*, *Write report*, *Bus history*.

Things to try: ask “Hi! How was your day?”, “Tell me a joke”, “I feel tired” and watch the intents line; change the model in Settings while chatting; press F2 to see her skeleton.

Where files go (Windows): `%APPDATA%\Godot\app_userdata\AI Companion\` → `config.json`, `benchmark.json`, `logs\` (`app.log`, `llama-server.log`, `chat_metrics.csv`, `telemetry.csv`, `hardware.json`, `m1_report.json`, `m1_selftest.json`, `benchmark.json`).

## 6. Milestone-1 gate: how to test everything

Run these on the laptop, then on the phone, and **send me the files** listed at the end.

| # | Gate item | How to test | PASS looks like |
|---|---|---|---|
| 1 | Windows build boots; VRM renders with full skeleton (fingers + spine) | Run the app. Press **F2**. Diagnostics → *Avatar audit*. | Avatar visible. Red line along the spine, yellow lines in both hands. Audit: `skeleton_ok: true`, `fingers_left/right ≥ 15`, `spine_chain` has hips…head. |
| 2 | Typed chat streams; record tok/s and TTFT | Chat a few messages. Read the line under the chat. | Text appears progressively. `logs\chat_metrics.csv` has one row per reply (ttft_ms, tok_s). |
| 3 | LLM tier chosen by benchmark | Settings → *Run benchmark* (a few minutes). | Diagnostics shows a table row per model/backend and a decision `{chosen_id, chosen_backend, tier, reason}`; saved in `benchmark.json`; the chosen model starts automatically. |
| 4 | Socket audit: no listening TCP/UDP sockets | While the app is running (game mode): `powershell -ExecutionPolicy Bypass -File tools\audit_sockets.ps1`. Also Diagnostics → *Socket audit*. | `SOCKET AUDIT: PASS`. |
| 5 | Everything works in airplane mode | Turn on Windows **Airplane mode** (or unplug network), restart the app, chat, run the self-test. | Same results as with network. |
| 6 | Peak RAM and FPS logged against budgets | `tools\run_windows.ps1 -SelfTest` (about 1–5 minutes, exits by itself) or Diagnostics → *Run self-test*. | Checks `budget_ram`, `budget_headroom`, `budget_fps` PASS. Details in `m1_report.json`, `telemetry.csv`. |
| 7 | Android manifest has no INTERNET permission; Android build works | See [section 7](#7-android-build-and-test). | `tools\audit_android.ps1` → PASS. |

**Budgets** (editable in `config.json` → `budget`): app + LLM memory ≤ 4.5 GB on the laptop / 3.5 GB on the phone, ≥ 0.7 GB free RAM kept as headroom, average FPS ≥ 30 after a 10-second warm-up.

**Self-test checks:** `avatar_skeleton`, `avatar_renders`, `spring_bones`, `avatar_blendshapes` (info), `navmesh_stub`, `llm_ready`, `chat_streaming`, `model_followed_tag_protocol` (info — very small models sometimes forget tags), `governor_on_demand_api`, `socket_policy`, `native_uds_client`, `air_gapped_mode`, `budget_ram`, `budget_headroom`, `budget_fps`. It prints `SELFTEST PASS` / `SELFTEST FAIL` and the process exit code is 0 / 1.

**Unit tests (no model needed):**
```powershell
tools\_godot\Godot_v4.7.2-stable_win64_console.exe --headless --path . --import
tools\_godot\Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tests/run_tests.gd
```

**Please send me after testing** (from `%APPDATA%\Godot\app_userdata\AI Companion\logs\`): `m1_selftest.json`, `m1_report.json`, `benchmark.json`, `chat_metrics.csv`, `hardware.json`, `app.log`, `llama-server.log`, plus the audit output text. On Android: `adb pull /sdcard/Android/data/org.aicompanion.local/files/logs`.

## 7. Android build and test

You need: the Godot editor (Step 3 installs it), **JDK 17**, the **Android SDK** and the native bundle from Step 4 (it contains the Android extension and `libllama_server.so`).

1. **Install the Android tooling** as described for Godot 4.7: https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_android.html — install JDK 17 and the SDK components the editor asks for (platform-tools, build-tools, platform, cmdline-tools; NDK/CMake only if the exporter complains). In the editor: *Editor → Editor Settings → Export → Android*: set **Android SDK Path** and **Java SDK Path**.
2. **Export templates:** re-run setup with `-WithTemplates`, or *Editor → Manage Export Templates*.
3. Make sure these exist (from the native bundle): `bin\libailife.android.template_release.arm64.so`, `bin\libailife.android.template_debug.arm64.so`, `bin\android\libllama_server.so`.
4. In the editor: **Project → Install Android Build Template…** then run:
   ```powershell
   python tools\patch_android_build.py
   ```
   (makes Android *extract* native libraries so `llama-server` can be executed).
5. **Signing key** (local sideloading): `powershell -ExecutionPolicy Bypass -File tools\make_keystore.ps1`, then run the three `$env:GODOT_ANDROID_KEYSTORE_RELEASE_…` lines it prints, **in the same window**, and start the editor from that window (`tools\run_windows.ps1 -Editor`).
6. **Export the RELEASE APK:** *Project → Export… → Android → Export Project* (untick *Export With Debug*) → `build\android\AICompanion.apk`. (Godot may add INTERNET to *debug* builds for remote debugging — audit the release build.)
7. **Audit:** `powershell -ExecutionPolicy Bypass -File tools\audit_android.ps1 -Apk build\android\AICompanion.apk` → must print `ANDROID AUDIT: PASS` (no INTERNET, extractNativeLibs on, extension + llama-server inside the APK).
8. **Install:** enable *Developer options → USB debugging* on the phone, then `adb install -r build\android\AICompanion.apk`. Start the app once (it creates its folders).
9. **Put a model on the phone** (use **Qwen3.5-2B Q4** on 8 GB phones; 4B only if the benchmark shows it fits):
   ```
   adb shell mkdir -p /sdcard/Android/data/org.aicompanion.local/files/models/llm
   adb push Qwen3.5-2B-Q4_K_M.gguf /sdcard/Android/data/org.aicompanion.local/files/models/llm/
   ```
   or use **Settings → Load model file…** (copies the file into app storage).
10. Restart the app → wait for `LLM: ready` → chat. Run **Settings → Run benchmark** and **Diagnostics → Run self-test**. Turn on **airplane mode** and repeat.
11. Fetch the logs: `adb pull /sdcard/Android/data/org.aicompanion.local/files/logs` and send them to me.

Notes: on Android the *socket audit* cannot read `/proc/net` (the OS blocks it) — the manifest audit plus the airplane-mode test are the proof. If `llama-server` fails to start on the phone, `logs\llama-server.log` and `app.log` say why.

## 8. Configuration reference

Defaults live in `config/defaults.json`; your overrides in `config.json` (see section 5). Dotted keys:

| Key | Default | Meaning |
|---|---|---|
| `companion.name`, `companion.user_name` | `Mira`, `""` | Names used in the system prompt. |
| `avatar.path` | `""` | Avatar to load (`res://avatars/x.vrm` or `user://avatars/x.vrm`). |
| `avatar.breathing`, `avatar.skeleton_debug` | `true`, `false` | Idle breathing; skeleton overlay. |
| `avatar.spring_fallback` | `"auto"` | `auto` = own spring solver only if the importer made none; `on`; `off`. |
| `avatar.yaw_degrees` | `0` | Extra rotation if an avatar faces the wrong way. |
| `llm.model_id` | `"auto"` | `auto` = benchmark winner / best fit, or a catalog id like `qwen3.5-2b`. |
| `llm.model_path` | `""` | Force one specific `.gguf` file. |
| `llm.backend` | `"auto"` | `auto`, `cpu`, `vulkan`. |
| `llm.ctx`, `llm.threads`, `llm.ngl`, `llm.ngl_vulkan` | `4096`, `0` (auto), `0`, `99` | Context size; CPU threads (auto = half the logical cores, 2–6); GPU layers. |
| `llm.temperature`, `llm.top_p`, `llm.max_tokens`, `llm.history_turns` | `0.8`, `0.95`, `400`, `12` | Sampling and memory of the conversation. |
| `llm.extra_args` | `[]` | Extra `llama-server` arguments. |
| `llm.server_path` | `""` | Use a specific `llama-server` executable (CPU backend). |
| `llm.extra_model_dirs`, `llm.linked_models` | `[]` | More folders / linked model files. |
| `llm.autostart` | `true` | Start the LLM when the app starts. |
| `net.allow_loopback_fallback` | `false` | **Only for testing**: allow loopback TCP when the native extension is missing. |
| `governor.force_llm_load` | `false` | Load the LLM even if the Governor thinks free RAM is too low. |
| `budget.total_gb` | `0` (auto 4.5 / 3.5) | App + LLM memory budget. |
| `budget.headroom_gb`, `budget.min_fps`, `budget.llm_max_gb` | `0.7`, `30`, `2.8` | Free-RAM headroom, FPS floor, per-model RAM limit used by the benchmark. |
| `benchmark.target_tok_s`, `.floor_tok_s`, `.max_ttft_ms`, `.try_vulkan` | `8`, `4`, `2500`, `true` | Benchmark decision thresholds. |
| `voice.id` | `af_heart` | Stored now, used in Milestone 2. |
| `render.shadows`, `render.max_fps` | `true`, `60` | Rendering. |

Command-line flags (after `--`): `--selftest`, `--benchmark`, `--allow-loopback` (session only).

## 9. The message bus contract

Body, Voice and Brain **never call each other**. They publish/subscribe on the `Bus` autoload; every payload is validated (`scripts/core/messages.gd`). Full details: [`docs/BUS_CONTRACT.md`](docs/BUS_CONTRACT.md). Summary:

| Topic | Payload | Producer → consumer |
|---|---|---|
| `user.text` | `{text, source?}` | UI / STT (M2) → Brain |
| `brain.cancel` | `{}` | UI → Brain |
| `brain.turn_started` / `brain.token` / `brain.text` / `brain.tag` / `brain.turn_done` / `brain.error` | see doc | Brain → everyone |
| `body.emotion` `{name, intensity}`, `body.gesture` `{name}`, `body.gaze` `{target}` | | IntentRouter → Avatar (animation in M4) |
| `voice.nonverbal` `{name}`, `voice.speak` `{turn_id, text}` | | IntentRouter → TTS (M2) |
| `system.llm_state`, `system.telemetry`, `system.config_changed`, `system.capability` | | Brain / Governor / Config → UI |

**Inline tag grammar** (what the LLM writes): `[kind:name]` or `[kind:name|value]`, `kind ∈ {emo, g, nv, gaze}`, `name = [a-z0-9_]{1,24}`, `value` = 0…1 (default 1). Vocabulary — emotions: neutral, warm, joy, excited, amused, curious, thoughtful, concerned, sad, embarrassed, surprised, sleepy, playful, annoyed · gestures: nod, head_tilt, open_palms, shrug, hand_on_heart, cover_mouth, cross_arms, wave, point, lean_in, eye_roll, smirk · non-verbals: chuckle, laugh, sigh, gasp, hmm, uhhuh, breath · gaze: user, away_up_left, away_up_right, away_down, room. Anything else in brackets is shown as normal text; out-of-vocabulary tags are dropped and counted.

## 10. Troubleshooting

| Symptom | Fix |
|---|---|
| `LLM: error — native extension (UNIX socket client) missing…` | Do Step 4 (build + install the native bundle), or test with `run_windows.ps1 -Loopback`. |
| `llama-server (cpu) not found` | Re-run `setup_windows.ps1` or install it manually (Step 3). |
| `no .gguf model found` | Put a model in `models\llm` (Step 5) or use *Load model file…*. |
| `LLM: error — llama-server exited during startup. Last log: …` | Open `logs\llama-server.log`. Common causes: model file incomplete, a `llama.cpp` build too old for the model (re-run setup to fetch the latest), not enough RAM (use the 2B model). If a flag is rejected, tell me the message. |
| `not enough free RAM … trying smaller model` | Expected on tight RAM; close other programs or accept the smaller model. Override with `governor.force_llm_load`. |
| No avatar / “Could not load avatar” | `addons\vrm\plugin.cfg` must exist; run `godot --headless --path . --import`; check the `.vrm` is in `avatars\`. |
| Avatar faces away or floats / sinks | Set `avatar.yaw_degrees` (e.g. 180). Grounding uses toe/foot bones; send me the Avatar audit if it is wrong. |
| Black window / crash on an old Intel iGPU | Run with `-Compat` (OpenGL). Update the Intel graphics driver. |
| After a crash `llama-server.exe` is still running | The next start cleans it up; or end it in Task Manager. |
| Android: `llama-server not found` | The APK lacks `libllama_server.so` or native libs are not extracted: redo steps 3–7 of section 7 and run `audit_android.ps1`. |
| Godot prints “GDExtension … library not found” | Harmless before Step 4 on Windows; for Android export the native bundle must be present. |

## 11. Verification status: what was and was not tested

I built this in an environment **without Godot, Windows, an Android device or internet access**, so I tested what could be tested and I am being explicit about the rest.

**Verified here**
* **Native layer (C++):** the UNIX-socket client and the memory reader compile with `-Wall -Wextra` and pass **24 automated tests** on Linux against a fake server (round trip, 5 MiB streamed payload, peer-close detection, error codes, non-blocking behaviour, process memory). Run them with `bash native_tests/run.sh`.
* **Algorithms:** the streaming tag parser, the HTTP chunked/SSE decoder (300 random packet splits incl. UTF-8 characters split across packets) and the spring-bone math were prototyped and fuzz-tested in Python (`tests/python_mirror/`), then ported line by line to GDScript.
* **Static checks:** `tools/lint_gd.py` (indentation, brackets, block headers, Variant type-inference traps, and that every `Class.member` / `Autoload.member` reference exists) is clean on all 42 scripts. JSON configs and CI YAML parse.

**Not verified here — please test and send me the output**
* Running the GDScript inside Godot 4.7.2 for the first time. The unit tests (`tests/run_tests.gd`) and the self-test exist precisely so any slip shows up immediately.
* The `godot-vrm` addon integration and the specific avatar files (I could not open them from here — hence the in-app Avatar audit and the three avatar choices).
* The GitHub Actions builds (Windows MSVC branch of the native code, Android NDK, llama.cpp for Android) and the Android APK packaging / executing `libllama_server.so` from the native-library directory.
* `llama-server` command-line flags against your exact llama.cpp build, Windows `AF_UNIX` behaviour inside `llama-server`, and Qwen3.5's chat-template switch for “thinking off”.
* Download automation: GitHub release asset names, Hugging Face repository/file names and the OpenGameArt page layout can change; the scripts print what they could not find and the manual alternatives are above.
* The PowerShell scripts (written carefully, not executed).
* Performance on your hardware (that is what the gate measures).

## 12. Licences and assets

* This project: MIT (see `LICENSE`).
* Godot (MIT), godot-vrm (MIT), llama.cpp (MIT), Qwen3.5 models (Apache-2.0).
* Avatars: VRoid Project **CC0** samples from OpenGameArt — the setup script copies their licence/readme text to `licenses\vroid-cc0\`. Verify before redistributing. Do not use the VRoid Studio built-in samples “A–C”.
* Later milestones add: sherpa-onnx (Apache-2.0), Kokoro-82M (Apache-2.0), SQLite3 Multiple Ciphers (MIT), sqlite-vec — all open source. Note: the espeak-ng phonemizer data used for lip-sync/TTS is GPL-3, so the project stays open source.

## 13. Roadmap

| Milestone | Delivers |
|---|---|
| **M1 (this)** | Foundation, message bus, avatar + room, llama-server over UNIX socket, typed chat, Governor v1, hardware probe, benchmark, hot-swap, Android smoke test. |
| M2 | Voice: VAD + STT, Kokoro TTS, streaming speech, lip-sync, interruption, voice profiles, non-verbal sounds, breaths. |
| M3 | Mind: personality, emotion engine, conversation intelligence, encrypted long-term memory. |
| M4 | Body & face: 52 ARKit blendshapes, gaze, blinking, gestures, locomotion, IK, touch reactions. |
| M5 | Desktop overlay, optional camera/audio sensing, mini-games, journaling, thermal management, packaging, full acceptance. |

## 14. Repository layout

```
ai-companion/
├─ project.godot, export_presets.cfg, icon.svg, LICENSE
├─ ailife.gdextension, SConstruct, src/            C++ native layer (UNIX-socket client, RSS reader)
├─ native_tests/                                   C++ tests + fake llama-server (Python)
├─ config/                                         defaults.json, models.json (catalog), voices.json
├─ scenes/main.tscn                                (UI and world are built in code)
├─ scripts/
│  ├─ core/        Bus, Messages (contract), TagParser, Config, Paths, IntentRouter, SelfTest, AppLog
│  ├─ llm/         LlamaHost (lifecycle), transports, HttpExchange, parsers, ChatSession, benchmark
│  ├─ governor/    Governor, Budget, ProcessMem, HardwareProbe, SocketAudit
│  ├─ avatar/      AvatarController, BoneResolver, BreathingIdle, SimpleSpringBones, SkeletonDebug
│  ├─ world/       Room (+ navmesh stub), CameraRig
│  ├─ platform/    FileImport
│  └─ brain.gd, main.gd
├─ tests/          run_tests.gd (Godot) + python_mirror/
├─ tools/          setup_windows.ps1, run_windows.ps1, audit_*.ps1, patch_android_build.py, lint_gd.py …
├─ docs/           BUS_CONTRACT.md
└─ .github/workflows/   build-native.yml, ci-tests.yml
```
