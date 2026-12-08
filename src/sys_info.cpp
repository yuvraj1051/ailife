// AI Companion - Milestone 1 - Godot class exposing process memory (RSS).
#include "sys_info.h"

#include "sys_core.hpp"

using namespace godot;

void AiSysInfo::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_process_memory", "pid"), &AiSysInfo::get_process_memory);
}

Dictionary AiSysInfo::get_process_memory(int64_t p_pid) const {
	Dictionary d;
	uint64_t rss = 0;
	uint64_t peak = 0;
	bool ok = ailife::process_memory(p_pid, rss, peak);
	d["ok"] = ok;
	d["rss"] = static_cast<int64_t>(rss);
	d["peak"] = static_cast<int64_t>(peak);
	return d;
}
