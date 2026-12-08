# Milestone 1 gate results — copy this file, fill it in, send it back with the log files

| Item | Laptop (Windows) | Phone (Android) |
|---|---|---|
| Device (CPU / GPU / RAM, phone model + SoC) | | |
| App boots (yes/no) | | |
| Avatar file used | | |
| Avatar audit: skeleton_ok / fingers L,R / triangles | | |
| F2 overlay shows spine (red) + fingers (yellow) | | |
| Model loaded (id, backend) | | |
| LLM load time (s) | | |
| TTFT (ms) — median of 3 chats | | |
| Tokens/s — median of 3 chats | | |
| Benchmark decision (model, backend, tier) | | |
| Self-test result (PASS/FAIL + failed checks) | | |
| Socket audit (PASS/FAIL) / Android manifest audit | | |
| Works in airplane mode (yes/no) | | |
| Peak app+LLM RAM (MB) vs budget | | |
| Min free RAM (MB) | | |
| Average / minimum FPS | | |
| Anything odd (errors, glitches, crashes) | | |

Files to attach (Windows: `%APPDATA%\Godot\app_userdata\AI Companion\logs\`; Android: `adb pull /sdcard/Android/data/org.aicompanion.local/files/logs`):
`m1_selftest.json`, `m1_report.json`, `benchmark.json`, `chat_metrics.csv`, `hardware.json`, `app.log`, `llama-server.log`, and the text printed by `tools\audit_sockets.ps1` / `tools\audit_android.ps1`.
