// AI Companion - Milestone 1 - OS helpers (Windows + Linux/Android).
#include "sys_core.hpp"

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <psapi.h>
#else
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#endif

namespace ailife {

namespace {
// Address inside this library, used to ask the OS "which library is this in?".
void anchor_function() {}
} // namespace

#ifdef _WIN32

std::string library_path() {
	HMODULE module = nullptr;
	if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
				reinterpret_cast<LPCWSTR>(&anchor_function), &module)) {
		return std::string();
	}
	wchar_t wide[4096];
	DWORD len = GetModuleFileNameW(module, wide, 4096);
	if (len == 0 || len >= 4096) {
		return std::string();
	}
	int needed = WideCharToMultiByte(CP_UTF8, 0, wide, static_cast<int>(len), nullptr, 0, nullptr, nullptr);
	if (needed <= 0) {
		return std::string();
	}
	std::string out(static_cast<size_t>(needed), '\0');
	WideCharToMultiByte(CP_UTF8, 0, wide, static_cast<int>(len), &out[0], needed, nullptr, nullptr);
	return out;
}

bool process_memory(int64_t pid, uint64_t &rss_bytes, uint64_t &peak_bytes) {
	HANDLE handle = nullptr;
	bool close_handle = false;
	if (pid == 0) {
		handle = GetCurrentProcess();
	} else {
		handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, FALSE, static_cast<DWORD>(pid));
		if (handle == nullptr) {
			handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, static_cast<DWORD>(pid));
		}
		close_handle = true;
	}
	if (handle == nullptr) {
		return false;
	}
	PROCESS_MEMORY_COUNTERS counters;
	counters.cb = sizeof(counters);
	BOOL ok = GetProcessMemoryInfo(handle, &counters, sizeof(counters));
	if (close_handle) {
		CloseHandle(handle);
	}
	if (!ok) {
		return false;
	}
	rss_bytes = static_cast<uint64_t>(counters.WorkingSetSize);
	peak_bytes = static_cast<uint64_t>(counters.PeakWorkingSetSize);
	return true;
}

#else

std::string library_path() {
	Dl_info info;
	if (dladdr(reinterpret_cast<void *>(&anchor_function), &info) == 0 || info.dli_fname == nullptr) {
		return std::string();
	}
	return std::string(info.dli_fname);
}

bool process_memory(int64_t pid, uint64_t &rss_bytes, uint64_t &peak_bytes) {
	char path[64];
	if (pid == 0) {
		pid = static_cast<int64_t>(getpid());
	}
	snprintf(path, sizeof(path), "/proc/%lld/status", static_cast<long long>(pid));
	FILE *f = fopen(path, "r");
	if (f == nullptr) {
		return false;
	}
	char line[256];
	unsigned long long rss_kb = 0;
	unsigned long long hwm_kb = 0;
	bool have_rss = false;
	while (fgets(line, sizeof(line), f) != nullptr) {
		if (strncmp(line, "VmRSS:", 6) == 0) {
			if (sscanf(line + 6, "%llu", &rss_kb) == 1) {
				have_rss = true;
			}
		} else if (strncmp(line, "VmHWM:", 6) == 0) {
			sscanf(line + 6, "%llu", &hwm_kb);
		}
	}
	fclose(f);
	if (!have_rss) {
		return false;
	}
	rss_bytes = static_cast<uint64_t>(rss_kb) * 1024ULL;
	peak_bytes = static_cast<uint64_t>(hwm_kb > rss_kb ? hwm_kb : rss_kb) * 1024ULL;
	return true;
}

#endif

} // namespace ailife
