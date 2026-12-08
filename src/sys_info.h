// AI Companion - Milestone 1 - Godot class exposing process memory (RSS) to the Governor.
// GDScript usage:
//     var si = ClassDB.instantiate("AiSysInfo")
//     var d = si.get_process_memory(pid)   # {"ok": bool, "rss": int, "peak": int}
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>

namespace godot {

class AiSysInfo : public RefCounted {
	GDCLASS(AiSysInfo, RefCounted)

protected:
	static void _bind_methods();

public:
	// pid == 0 means this process. Values are bytes.
	Dictionary get_process_memory(int64_t p_pid) const;
};

} // namespace godot
