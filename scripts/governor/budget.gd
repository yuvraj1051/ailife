## Pure budget evaluation (unit-tested). All sizes in MB.
class_name Budget
extends RefCounted

const UNKNOWN_SENTINEL := 1.0e11


## peaks: {peak_total_mb, min_avail_mb, fps_avg, fps_min, fps_samples}
## limits: {budget_mb, headroom_mb, min_fps}
static func evaluate(peaks: Dictionary, limits: Dictionary) -> Dictionary:
	var budget_mb: float = float(limits.get("budget_mb", 4608.0))
	var headroom_mb: float = float(limits.get("headroom_mb", 716.0))
	var min_fps: float = float(limits.get("min_fps", 30.0))

	var peak_total: float = float(peaks.get("peak_total_mb", 0.0))
	var ram_ok: bool = peak_total <= budget_mb

	var min_avail: float = float(peaks.get("min_avail_mb", UNKNOWN_SENTINEL))
	var headroom_known: bool = min_avail < UNKNOWN_SENTINEL
	var headroom_ok: bool = (not headroom_known) or min_avail >= headroom_mb

	var samples: int = int(peaks.get("fps_samples", 0))
	var fps_avg: float = float(peaks.get("fps_avg", 0.0))
	var fps_known: bool = samples > 0
	var fps_ok: bool = fps_known and fps_avg >= min_fps

	return {
		"ram_budget": {"ok": ram_ok, "peak_mb": peak_total, "limit_mb": budget_mb},
		"headroom": {"ok": headroom_ok, "known": headroom_known, "min_avail_mb": min_avail if headroom_known else -1.0, "limit_mb": headroom_mb},
		"fps": {"ok": fps_ok, "known": fps_known, "avg": fps_avg, "min": float(peaks.get("fps_min", 0.0)), "limit": min_fps},
		"all_ok": ram_ok and headroom_ok and fps_ok,
	}
