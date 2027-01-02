class_name GSRadioFileCache
extends RefCounted

## Track files held in memory, so serving one does not read it from disk again.

## Files kept; the oldest goes first.
var max_files := 4

var _entries: Dictionary = {}
var _task := -1
var _job: Dictionary = {}


## The file stored under [param key] (its content hash), read now if it is not held.
# hot-script: rules serves a download request
func read(key: String, path: String) -> GSResult:
	collect()
	if _entries.has(key):
		return GSResult.success(_entries[key])
	var res := GSPaths.read_bytes(path)
	if res.ok:
		_put(key, res.value)
	return res


func has(key: String) -> bool:
	return _entries.has(key)


## Starts reading a file that will be asked for soon, off the calling thread.
# hot-script: rules starts a worker read
func warm(key: String, path: String) -> void:
	collect()
	if _task >= 0 or _entries.has(key):
		return
	_job = {"key": key}
	_task = WorkerThreadPool.add_task(_read_into.bind(path, _job))


## Takes in a finished read. [param wait] blocks until the running one ends.
# hot-script: rules takes a finished read
func collect(wait: bool = false) -> void:
	if _task < 0 or not (wait or WorkerThreadPool.is_task_completed(_task)):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if _job.has("data"):
		_put(_job["key"], _job["data"])
	_job = {}


# hot-script: rules runs once per file read
func _put(key: String, data: PackedByteArray) -> void:
	_entries[key] = data
	if _entries.size() > maxi(max_files, 1):
		_entries.erase(_entries.keys()[0])


# hot-script: rules one file read on a worker thread
static func _read_into(path: String, job: Dictionary) -> void:
	var res := GSPaths.read_bytes(path)
	if res.ok:
		job["data"] = res.value
