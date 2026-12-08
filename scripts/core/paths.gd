## Platform paths used across the app (Windows laptop + Android phone).
class_name Paths
extends RefCounted


static func is_android() -> bool:
	return OS.get_name() == "Android"


static func is_windows() -> bool:
	return OS.get_name() == "Windows"


## Real (absolute) path of user://  (internal app storage on Android).
static func user_dir() -> String:
	return ProjectSettings.globalize_path("user://")


## Folder of the project (when run from the editor) or of the exported executable.
static func project_dir() -> String:
	return ProjectSettings.globalize_path("res://")


static func exe_dir() -> String:
	return OS.get_executable_path().get_base_dir()


## Roots searched for external files such as bin/llama and models/llm.
static func search_roots() -> Array:
	var roots: Array = []
	for r in [project_dir(), exe_dir(), user_dir()]:
		var clean: String = str(r).replace("\\", "/").trim_suffix("/")
		if clean != "" and not roots.has(clean):
			roots.append(clean)
	return roots


static func ensure_dir(path: String) -> bool:
	if DirAccess.dir_exists_absolute(path):
		return true
	return DirAccess.make_dir_recursive_absolute(path) == OK


## Logs folder. On Android it lives in the app-specific external folder so the files
## can be fetched with `adb pull` (release builds do not allow `adb run-as`).
static func logs_dir() -> String:
	if is_android():
		var ext_logs: String = android_external_files_dir()
		if ext_logs != "":
			ext_logs += "/logs"
			if ensure_dir(ext_logs):
				return ext_logs
	var p: String = user_dir().replace("\\", "/").trim_suffix("/") + "/logs"
	ensure_dir(p)
	return p


## Directory for the llama-server UNIX socket. Must be SHORT: sockaddr_un allows
## only ~107 bytes. Windows: %LOCALAPPDATA%/AICompanion/run. Android: app files dir.
static func run_dir() -> String:
	var candidates: Array = []
	if is_windows():
		var local_app: String = OS.get_environment("LOCALAPPDATA").replace("\\", "/")
		if local_app != "":
			candidates.append(local_app + "/AICompanion/run")
		var temp: String = OS.get_environment("TEMP").replace("\\", "/")
		if temp != "":
			candidates.append(temp + "/AICompanion")
	candidates.append(user_dir().replace("\\", "/").trim_suffix("/") + "/run")
	candidates.append("/tmp/aicompanion")
	for c in candidates:
		if str(c).length() > 80:
			continue
		if ensure_dir(str(c)):
			return str(c)
	return ""


static func socket_path() -> String:
	var d: String = run_dir()
	if d == "":
		return ""
	return d + "/llama.sock"


## Android package name, parsed from the app-private directory
## (/data/user/0/<package>/files or /data/data/<package>/files). "" elsewhere.
static func android_package_name() -> String:
	if not is_android():
		return ""
	var u: String = user_dir().replace("\\", "/")
	for marker in ["/data/user/0/", "/data/data/"]:
		var i: int = u.find(marker)
		if i >= 0:
			return u.substr(i + marker.length()).get_slice("/", 0)
	return ""


## App-specific external folder (no permission needed; reachable with `adb push/pull`
## or a USB file transfer): /storage/emulated/0/Android/data/<package>/files
static func android_external_files_dir() -> String:
	var pkg: String = android_package_name()
	if pkg == "":
		return ""
	return "/storage/emulated/0/Android/data/%s/files" % pkg


static func android_external_models_dir() -> String:
	var base: String = android_external_files_dir()
	return "" if base == "" else base + "/models/llm"
