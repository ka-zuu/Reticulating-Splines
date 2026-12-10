extends SceneTree
## 日本語版テキストリソースおよび短文チャンク用 Shift_JIS (CP932) デコードの検証。

# 「日本語の新聞テストと半角カナ」相当の CP932 バイト列
const JAPANESE := [
	0x93, 0xfa, 0x96, 0x7b, 0x8c, 0xea, 0x82, 0xcc, 0x90, 0x56, 0x95, 0xb7, 0x83, 0x65, 0x83, 0x58, 0x83, 0x67,
	0x82, 0xc6, 0x94, 0xbc, 0x8a, 0x70, 0x83, 0x4a, 0x83, 0x69,
]
const JAPANESE_TEXT := "日本語の新聞テストと半角カナ"


func _initialize() -> void:
	var folder := "user://shift-jis-plain-text-%d" % OS.get_process_id()
	assert(DirAccess.make_dir_recursive_absolute(folder) == OK)

	assert(ShiftJisCodec.code_point(PackedByteArray([0x93, 0xfa]), 0) == "日".unicode_at(0))
	assert(ShiftJisCodec.code_point(PackedByteArray([0x95, 0x5c]), 0) == "表".unicode_at(0))
	assert(ShiftJisCodec.code_point(PackedByteArray([0x81, 0x5b]), 0) == "ー".unicode_at(0))
	assert(ShiftJisCodec.code_point(PackedByteArray([0x96, 0x40]), 0) == "法".unicode_at(0))
	assert(ShiftJisCodec.code_point(PackedByteArray([0x83, 0x7e]), 0) == "ミ".unicode_at(0))
	assert(ShiftJisCodec.code_point(PackedByteArray([0xff, 0xff]), 0) == 0)
	assert(ShiftJisCodec.code_point(PackedByteArray([0x93]), 0) == 0)

	var long_text := PackedByteArray(JAPANESE)
	long_text.append_array(JAPANESE)
	# 半角カタカナ・濁音結合と NUL 終端も正しく全角化される
	long_text.append_array(PackedByteArray([0x20, 0xb1, 0xc4, 0xd7, 0xdd, 0xc0, 0x20, 0xc4, 0xde, 0xd9, 0x0d, 0x0a, 0x00]))
	var expected := JAPANESE_TEXT + JAPANESE_TEXT + " アトランタ ドル\r\n"
	assert(ShiftJisCodec.is_text(long_text))
	assert(ShiftJisCodec.decode_text(long_text) == expected)

	var short_text := PackedByteArray([0x93, 0x8c, 0x8b, 0x9e, 0x00])
	assert(not ShiftJisCodec.is_text(short_text))
	assert(ShiftJisCodec.decode_text(short_text) == "東京")

	var latin := "English: %s @file\\path + - [brackets]\r\n\tEnd".to_ascii_buffer()
	var paths := _store(folder, {10: latin, 20: long_text, 30: short_text, 40: PackedByteArray()})
	# 短いレコードだけ要求しても、ファイル全体の日本語判定により正しくデコードされる
	var short_result := TextUsaResource.load_ids(paths[0], paths[1], PackedInt32Array([30]))
	assert(short_result.ok and short_result.strings[30] == "東京", short_result.error)
	var all := TextUsaResource.load_ids(paths[0], paths[1], PackedInt32Array([10, 20, 30, 40]))
	assert(all.ok and all.strings == {10: latin.get_string_from_ascii(), 20: expected, 30: "東京", 40: ""})

	# チャンク用デコードは欧州アクセント文字を誤検出せず、日本語のみ変換する
	assert(ShiftJisCodec.decode_chunk_text(PackedByteArray([0x54, 0x6f, 0x77, 0x6e, 0xe8])) == "Townè")
	assert(ShiftJisCodec.decode_chunk_text(PackedByteArray([0x53, 0xe3, 0x6f, 0x20, 0x50, 0x61, 0x75, 0x6c, 0x6f])) == "São Paulo")
	assert(ShiftJisCodec.decode_chunk_text(PackedByteArray([0x4d, 0x6f, 0x6e, 0x74, 0x72, 0xe9, 0x61, 0x6c])) == "Montréal")
	assert(ShiftJisCodec.decode_chunk_text(PackedByteArray([0xb1, 0xc4, 0xd7, 0xdd, 0xc0, 0x00])) == "アトランタ")
	assert(ShiftJisCodec.decode_chunk_text(short_text) == "東京")

	# 境界を跨ぐ不正ペア・非 Shift_JIS バイトは元の Latin-1 解釈を維持する
	for tail in [PackedByteArray([0x93]), PackedByteArray([0xff, 0xff])]:
		var malformed := PackedByteArray(JAPANESE)
		malformed.append_array(JAPANESE)
		malformed.append_array(tail)
		assert(not ShiftJisCodec.is_text(malformed))
		assert(ShiftJisCodec.decode_text(malformed) == malformed.get_string_from_ascii())
		paths = _store(folder, {10: malformed, 20: short_text})
		var preserved := TextUsaResource.load_ids(paths[0], paths[1], PackedInt32Array([10, 20]))
		assert(preserved.ok and preserved.strings[10] == malformed.get_string_from_ascii())
		assert(preserved.strings[20] == short_text.get_string_from_ascii())

	assert(OriginalGameInstaller.remove_tree(ProjectSettings.globalize_path(folder)) == OK)
	print("PASS: Shift_JIS whole-file detection, halfwidth normalization, chunk decoding and Latin-1 preservation")
	quit()


func _store(folder: String, records: Dictionary[int, PackedByteArray]) -> PackedStringArray:
	var files := Sc2DataConvert.resource_files(records)
	var paths := PackedStringArray([folder.path_join("TEXT.DAT"), folder.path_join("TEXT.IDX")])
	for index in paths.size():
		FileAccess.open(paths[index], FileAccess.WRITE).store_buffer(files[index])
	return paths
