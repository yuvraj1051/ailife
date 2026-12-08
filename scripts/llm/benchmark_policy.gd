## Pure decision logic for "the LLM tier is chosen by benchmark".
## Input rows (one per tested model/backend pair):
##   {id, backend, quality_rank, ok, tok_s, ttft_ms, rss_mb, load_s, error}
## Output: {chosen_id, chosen_backend, tier, reason}
##   tier "target"   - meets the preferred speed (best quality that does)
##   tier "floor"    - meets the minimum acceptable speed
##   tier "fallback" - nothing met the floor; fastest working model was picked
##   tier "none"     - nothing worked at all
class_name BenchmarkPolicy
extends RefCounted


static func choose(rows: Array, cfg: Dictionary) -> Dictionary:
	var target_tps: float = float(cfg.get("target_tok_s", 8.0))
	var floor_tps: float = float(cfg.get("floor_tok_s", 4.0))
	var max_ttft: float = float(cfg.get("max_ttft_ms", 2500.0))
	var max_rss: float = float(cfg.get("llm_max_mb", 2900.0))

	var working: Array = []
	for r in rows:
		if bool(r.get("ok", false)):
			working.append(r)
	if working.is_empty():
		return {"chosen_id": "", "chosen_backend": "", "tier": "none", "reason": "no model could be benchmarked successfully"}

	var within: Array = []
	for r in working:
		var rss: float = float(r.get("rss_mb", 0.0))
		if rss <= 0.0 or rss <= max_rss:
			if float(r.get("ttft_ms", 1.0e9)) <= max_ttft:
				within.append(r)

	var tier_target: Array = []
	var tier_floor: Array = []
	for r in within:
		var tps: float = float(r.get("tok_s", 0.0))
		if tps >= target_tps:
			tier_target.append(r)
		if tps >= floor_tps:
			tier_floor.append(r)

	if not tier_target.is_empty():
		var best: Dictionary = _best(tier_target)
		return _result(best, "target", "best quality with >= %.1f tok/s" % target_tps)
	if not tier_floor.is_empty():
		var best2: Dictionary = _best(tier_floor)
		return _result(best2, "floor", "nothing reached %.1f tok/s; best quality with >= %.1f tok/s" % [target_tps, floor_tps])
	var fastest: Dictionary = working[0]
	for r in working:
		if float(r.get("tok_s", 0.0)) > float(fastest.get("tok_s", 0.0)):
			fastest = r
	return _result(fastest, "fallback", "nothing reached %.1f tok/s (or exceeded RAM/latency limits); picked the fastest working model" % floor_tps)


# Highest quality rank wins; ties go to the faster one.
static func _best(candidates: Array) -> Dictionary:
	var best: Dictionary = candidates[0]
	for r in candidates:
		var rank_r: int = int(r.get("quality_rank", 0))
		var rank_b: int = int(best.get("quality_rank", 0))
		if rank_r > rank_b or (rank_r == rank_b and float(r.get("tok_s", 0.0)) > float(best.get("tok_s", 0.0))):
			best = r
	return best


static func _result(row: Dictionary, tier: String, reason: String) -> Dictionary:
	return {"chosen_id": row["id"], "chosen_backend": row.get("backend", "cpu"), "tier": tier, "reason": reason}


static func median(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var sorted: Array = values.duplicate()
	sorted.sort()
	var n: int = sorted.size()
	if n % 2 == 1:
		return float(sorted[n / 2])
	return (float(sorted[n / 2 - 1]) + float(sorted[n / 2])) / 2.0
