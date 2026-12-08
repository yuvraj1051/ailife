// AI Companion - Milestone 1
// Small OS helpers without any Godot dependency (so they are unit-testable):
//  - path of the shared library that contains this code (to locate the Android
//    native-library directory where libllama_server.so is extracted),
//  - resident memory (RSS) and peak RSS of a process (Governor RAM telemetry).
#pragma once

#include <cstdint>
#include <string>

namespace ailife {

// Absolute path of the shared library/DLL containing this function. Empty on failure.
std::string library_path();

// Reads resident set size and peak resident set size of a process, in bytes.
// pid == 0 means "this process". Returns false if the process cannot be queried.
bool process_memory(int64_t pid, uint64_t &rss_bytes, uint64_t &peak_bytes);

} // namespace ailife
