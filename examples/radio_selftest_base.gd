extends Node

## [code]radio_selftest.gd[/code]'s helpers and its library section: the counters, the fake library and clock, and the report lines.

const BASE := "user://radio_selftest"
const FIX := "res://examples/fixtures/"

var _passed := 0
var _failed := 0
var _section_count := 0
var _mp3 := PackedByteArray()
var _ogg := PackedByteArray()


# Bytes that pass the magic check; the fake probe reads the length from the size (10 bytes per second).
func _fake(seconds: int, kind: String = "mp3") -> PackedByteArray:
	var b := PackedByteArray([0x49, 0x44, 0x33] if kind == "mp3" else [0x4F, 0x67, 0x67, 0x53])
	b.resize(seconds * 10)
	return b


func _fake_library(sub: String) -> GSRadioLibrary:
	var lib := GSRadioLibrary.new()
	lib.root = BASE.path_join(sub)
	lib.probe = func(b: PackedByteArray, _k: String) -> float: return b.size() / 10.0
	return lib


func _code(res: GSResult) -> String:
	return "" if res.ok else res.error.code


func _clock(t: Array) -> Callable:
	return func() -> float: return t[0]


func _station(sub: String, t: Array, names: Array = ["a", "b", "c"], secs: Array = [10, 20, 30]) -> GSRadioStation:
	var lib := _fake_library(sub)
	for i in names.size():
		lib.add(names[i] + ".mp3", _fake(secs[i]))
	var st := GSRadioStation.new(lib, 7)
	st.clock = _clock(t)
	st.gap_sec = 2.0
	st.set_playlist(names)
	return st


func _play_order(st: GSRadioStation, t: Array, n: int) -> Array:
	var order: Array = []
	st.start()
	order.append(st.current_id())
	while order.size() < n:
		var np := st.now_playing()
		t[0] = float(np["started_at"]) + float(np["duration"])
		st.update()
		order.append(st.current_id())
	return order


func _test_library() -> void:
	_section("library")
	_check(GSRadioCodec.kind_of(_mp3) == "mp3" and GSRadioCodec.kind_of(_ogg) == "ogg", "kind is read from the magic bytes")
	_check(GSRadioCodec.kind_of("hello world".to_utf8_buffer()) == "" and GSRadioCodec.kind_of(PackedByteArray([0xFF, 0xFB, 0x90, 0x00])) == "mp3", "text is neither; a bare MP3 frame is MP3")
	_check(GSRadioCodec.kind_of(PackedByteArray([0xFF, 0xE1, 0, 0])) == "", "a reserved layer is not MP3")
	var lib := GSRadioLibrary.new()
	lib.root = BASE.path_join("lib")
	var added := lib.add("Sunrise Tone.mp3", _mp3, {"artist": "Test"})
	_check(added.ok and added.value["id"] == "sunrise_tone" and added.value["kind"] == "mp3", "an MP3 is accepted and named from its file")
	_check(absf(float(added.value["duration"]) - 3.0) < 0.2, "the duration is read from the audio (%s)" % str(added.value.get("duration")))
	var o := lib.add("beep.ogg", _ogg, {"title": "Beep"})
	_check(o.ok and absf(float(o.value["duration"]) - 2.0) < 0.2 and o.value["title"] == "Beep", "an OGG is accepted with its own title")
	_check(FileAccess.file_exists(lib.root.path_join("tracks/sunrise_tone.mp3")) and added.value["sha256"] == GSHash.sha256_bytes(_mp3), "the file is stored with its hash")
	_check(_code(lib.add("again.mp3", _mp3, {"id": "Sunrise Tone"})) == GSError.CODE_CONFLICT, "a second track with the same id conflicts")
	_check(_code(lib.add("x.mp3", PackedByteArray())) == GSError.CODE_INVALID, "an empty upload is refused")
	_check(_code(lib.add("notes.mp3", "this is not audio at all".to_utf8_buffer())) == GSError.CODE_INVALID, "a file with the right name and the wrong bytes is refused")
	var junk := PackedByteArray([0x49, 0x44, 0x33, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	_check(_code(lib.add("junk.mp3", junk)) == GSError.CODE_INVALID, "right magic but not decodable is refused")
	lib.max_track_bytes = 1000
	_check(_code(lib.add("big.mp3", _mp3)) == GSError.CODE_INVALID, "a file over the size cap is refused")
	lib.max_track_bytes = 20 * 1024 * 1024
	lib.max_track_seconds = 2.5
	_check(_code(lib.add("long.mp3", _mp3, {"id": "long"})) == GSError.CODE_INVALID, "a track over the length cap is refused")
	lib.max_track_seconds = 3600.0
	lib.max_tracks = 2
	_check(_code(lib.add("third.ogg", _ogg, {"id": "third"})) == GSError.CODE_QUOTA, "the track count is capped")
	lib.max_tracks = 500
	lib.max_total_bytes = _mp3.size()
	_check(_code(lib.add("third.ogg", _ogg, {"id": "third"})) == GSError.CODE_QUOTA, "the total size is capped")
	_check(_code(lib.add("!!!.mp3", _mp3)) == GSError.CODE_INVALID and not FileAccess.file_exists(lib.root.path_join("tracks/.mp3")), "a name with no letters or digits is refused")
	var again := GSRadioLibrary.new()
	again.root = lib.root
	_check(again.load_index().ok and again.has("sunrise_tone") and again.has("beep") and again.list().size() == 2, "a new library reads the index back")
	DirAccess.remove_absolute(lib.root.path_join("tracks/beep.ogg"))
	var gone := GSRadioLibrary.new()
	gone.root = lib.root
	gone.load_index()
	_check(not gone.has("beep") and gone.has("sunrise_tone"), "a track whose file went missing is dropped on load")
	_check(lib.update("sunrise_tone", {"title": "Dawn"}).ok and lib.get_track("sunrise_tone")["title"] == "Dawn", "the title can be edited")
	var removed := [0]
	lib.track_removed.connect(func(_id: String) -> void: removed.append(1))
	_check(lib.remove("sunrise_tone").ok and not lib.has("sunrise_tone") and not FileAccess.file_exists(lib.root.path_join("tracks/sunrise_tone.mp3")) and removed.size() == 2, "remove deletes the file and signals")
	_check(_code(lib.remove("sunrise_tone")) == GSError.CODE_INVALID, "removing a missing track is invalid")


func _clean() -> void:
	GSPaths.remove_tree(BASE)


func _section(title: String) -> void:
	_section_count += 1
	_line("")
	_line("== %s ==" % title)


func _check(condition: bool, what: String) -> void:
	if condition:
		_passed += 1
		_line("   ok   %s" % what)
	else:
		_failed += 1
		_line("  FAIL  %s" % what)


func _line(text: String) -> void:
	print(text)


# A save that is cut off part way leaves the previous file whole.
func _test_cut_off_saves(st: GSRadioStation) -> void:
	var index := st.library.root.path_join(GSRadioLibrary.INDEX)
	var before := [FileAccess.get_file_as_string(st.state_path), FileAccess.get_file_as_string(index)]
	st.shuffle = false
	GSPaths._fault_short_write = 5
	var failed := [not st.save_state().ok, not st.library._save_index().ok]
	GSPaths._fault_short_write = -1
	st.shuffle = true
	_check(failed[0] and FileAccess.get_file_as_string(st.state_path) == before[0], "a cut-off station save keeps the old file")
	_check(failed[1] and FileAccess.get_file_as_string(index) == before[1], "a cut-off library save keeps the old index")


# Runs the server's poll while the client side of a socket exchange completes; returns {status, head, body}.
func _raw(h: GSRadioHttp, method: String, path: String, token: String = "s3cret", body: PackedByteArray = PackedByteArray(), claim: int = -1) -> Dictionary:
	var head := "%s %s HTTP/1.1\r\nHost: x\r\nContent-Length: %d\r\n" % [method, path, body.size() if claim < 0 else claim]
	if token != "":
		head += "Authorization: Bearer %s\r\n" % token
	var c := StreamPeerTCP.new()
	c.connect_to_host("127.0.0.1", h.server.port())
	var out := PackedByteArray()
	var sent := false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 5000:
		c.poll()
		if not sent and c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			c.put_data((head + "\r\n").to_utf8_buffer() + body)
			sent = true
		h.poll()
		c.poll()
		if c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			var n := c.get_available_bytes()
			if n > 0:
				out.append_array(c.get_data(n)[1])
		elif sent:
			break
		OS.delay_msec(1)
	var text := out.get_string_from_utf8()
	var i := out.size()
	for k in range(out.size() - 3):
		if out[k] == 13 and out[k + 1] == 10 and out[k + 2] == 13 and out[k + 3] == 10:
			i = k
			break
	var head_text := out.slice(0, i).get_string_from_utf8()
	var payload := out.slice(i + 4) if i < out.size() else PackedByteArray()
	var parsed: Variant = JSON.parse_string(payload.get_string_from_utf8()) if not payload.is_empty() and payload[0] == 0x7B else null
	return {"status": int(text.split(" ")[1]) if text.length() > 12 else -1, "head": head_text, "body": payload, "json": parsed if parsed is Dictionary else {}}


# The public routes: what the list tells, how often a file can be asked for, and what is held in memory.
func _test_public_reads(h: GSRadioHttp) -> void:
	var rows: Array = _raw(h, "GET", "/tracks", "")["json"]["tracks"]
	_check(rows.size() > 0 and not (rows[0] as Dictionary).has("added_by"), "the public track list does not name uploaders")
	_check(h.files.has(GSHash.sha256_bytes(_mp3)), "a served track is held in memory")
	h.downloads = GSRateLimiter.new(0.001, 2.0)
	var req := GSHttpRequest.new()
	req.rest = "sunrise"
	req.remote_address = "203.0.113.5"
	var statuses := [h._on_file(req).status, h._on_file(req).status, h._on_file(req).status]
	req.remote_address = "203.0.113.6"
	statuses.append(h._on_file(req).status)
	req.remote_address = "127.0.0.1"
	for i in 3:
		statuses.append(h._on_file(req).status)
	_check(statuses == [200, 200, 429, 200, 200, 200, 200], "downloads are rate limited per address, loopback excepted")
	var cache := GSRadioFileCache.new()
	cache.max_files = 1
	var path := h.api.library.path_of("sunrise")
	cache.warm("one", path)
	cache.collect(true)
	var warmed := cache.has("one")
	var other := cache.read("two", path)
	_check(warmed and other.ok and other.value == _mp3 and cache.has("two") and not cache.has("one"), "a warmed file is held, and the oldest makes way past the file limit")
