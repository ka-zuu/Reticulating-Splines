extends SceneTree
## 日本語版新聞文法・0x5c エスケープ・TEXT_JPN/DATA_JPN 取り込み正規化の検証。

const JAPANESE := [
	0x93, 0xfa, 0x96, 0x7b, 0x8c, 0xea, 0x82, 0xcc, 0x90, 0x56, 0x95, 0xb7, 0x83, 0x65, 0x83, 0x58, 0x83, 0x67,
	0x82, 0xc6, 0x94, 0xbc, 0x8a, 0x70, 0x83, 0x4a, 0x83, 0x69,
]
const JAPANESE_TEXT := "日本語の新聞テストと半角カナ"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var grammar := PackedByteArray([0])
	grammar.append_array(PackedByteArray(JAPANESE))
	# ー (81 5c 5b), 表 (95 5c 5c), 法 (96 5c 40), ミ (83 5c 7e), 無エスケープ 欲 (97 7e) と '+' '-' 区切り
	grammar.append_array(PackedByteArray([0x81, 0x5c, 0x5b, 0x95, 0x5c, 0x5c, 0x96, 0x5c, 0x40, 0x83, 0x5c, 0x7e, 0x97, 0x7e, 0x2b, 0x2d]))
	grammar.append_array(PackedByteArray(JAPANESE))
	# 半角カタカナ + 濁点 + 都市(=) + 市長(~) + 引数($) + ランダムテーブル(*) + 短縮トークン(0x01) + 末尾 '%' (0x25)
	grammar.append_array(PackedByteArray([
		0x20, 0xb1, 0xc4, 0xd7, 0xdd, 0xc0, 0x20, 0xc4, 0xde, 0xd9,
		0x20, 0x3d, 0x20, 0x7e, 0x20, 0x24, 0x20, 0x2a, 200, 0x20, 0x01, 0x25, 0,
	]))
	var subphrase := grammar.size()
	grammar.append_array(PackedByteArray([0x90, 0x56, 0x95, 0xb7, 0]))
	var short_token_phrase := grammar.size()
	grammar.append_array("Lane".to_ascii_buffer())
	grammar.append(0)

	var offsets := PackedByteArray()
	offsets.resize(DataUsaResource.PHRASE_COUNT * 4)
	BinaryData.write_u32_be(offsets, 1 * 4, short_token_phrase)
	BinaryData.write_u32_be(offsets, 100 * 4, 1)
	BinaryData.write_u32_be(offsets, 101 * 4, subphrase)

	var bases := PackedByteArray()
	var counts := PackedByteArray()
	bases.resize(DataUsaResource.TABLE_ENTRY_COUNT * 2)
	counts.resize(DataUsaResource.TABLE_ENTRY_COUNT * 2)
	BinaryData.write_u16_be(bases, 2 * 2, 100)
	BinaryData.write_u16_be(counts, 2 * 2, 1)
	# 実 Win95 日本語版 DATA_JPN.DAT と同様に、空テーブル (count == 0) へ 0xFFFF を設定する
	BinaryData.write_u16_be(bases, 124 * 2, 0xffff)
	BinaryData.write_u16_be(bases, 200 * 2, 101)
	BinaryData.write_u16_be(counts, 200 * 2, 1)

	var records: Dictionary[int, PackedByteArray] = {1000: bases, 1001: counts, 1002: offsets, 1003: grammar}
	assert(ShiftJisCodec.is_grammar(grammar, offsets))
	assert(not JohabCodec.is_grammar(grammar, offsets))
	assert(not Sc2DataConvert.uses_shifted_tokens(records))

	var converted := Sc2DataConvert.windows_newspaper(records)
	assert(not converted.is_empty())
	assert(converted[1003] == grammar and converted[1002] == offsets, "日本語新聞バイト列とオフセットはそのまま保持される")

	var folder := "user://shift-jis-news-test-%d" % OS.get_process_id()
	var global_folder := ProjectSettings.globalize_path(folder)
	OriginalGameInstaller.remove_tree(global_folder)
	var src_dir := global_folder.path_join("src")
	var pack_dir := global_folder.path_join("pack")
	assert(DirAccess.make_dir_recursive_absolute(src_dir.path_join("DATA")) == OK)

	# TEXT_JPN / DATA_JPN（空テーブルに 0xFFFF を含む生ファイル）を配置し、Sc2DataExport と DataPack が読み込めるか検証
	var credits_bytes := PackedByteArray(JAPANESE)
	credits_bytes.append_array(JAPANESE)
	credits_bytes.append(0)
	var text_files := Sc2DataConvert.resource_files({128: credits_bytes})
	_store(src_dir.path_join("DATA/TEXT_JPN.DAT"), text_files[0])
	_store(src_dir.path_join("DATA/TEXT_JPN.IDX"), text_files[1])
	var news_files := Sc2DataConvert.resource_files(records)
	_store(src_dir.path_join("DATA/DATA_JPN.DAT"), news_files[0])
	_store(src_dir.path_join("DATA/DATA_JPN.IDX"), news_files[1])

	var exporter := Sc2DataExport.new()
	exporter.export_pack(src_dir, pack_dir, "JP Test Data", "Windows")
	assert(exporter.error.is_empty(), exporter.error)
	assert(FileAccess.file_exists(pack_dir.path_join("DATA/TEXT_USA.DAT")))
	assert(FileAccess.file_exists(pack_dir.path_join("DATA/DATA_USA.DAT")))

	var loaded_pack := DataPack.load_folder(pack_dir)
	assert(loaded_pack.is_loaded(), loaded_pack.error)
	assert(loaded_pack.text.original_credits == JAPANESE_TEXT + JAPANESE_TEXT)
	assert(loaded_pack.text.newspaper_data != null and loaded_pack.text.newspaper_data.is_valid())
	assert(loaded_pack.text.newspaper_data.bases[124] == 0)
	assert(loaded_pack.text.newspaper_data.is_shift_jis and not loaded_pack.text.newspaper_data.is_johab)

	var source := loaded_pack.text.newspaper_data
	var record := NewsQueue.StoryRecord.new(2, 27, PackedByteArray([255, 255, 255]))
	var before := source.grammar.duplicate()
	var result := NewspaperText.render_story(source, record, 471, "東京", "山田", PackedStringArray())
	assert(result.ok, result.error)
	assert(result.headline == JAPANESE_TEXT + "ー表法ミ欲", result.headline)
	assert(result.article.strip_edges() == JAPANESE_TEXT + " アトランタ ドル 東京 山田 27 新聞 Lane%", result.article)
	assert(source.grammar == before and record.auxiliary == PackedByteArray([255, 255, 255]))

	var again := NewspaperText.render_story(source, record, 471, "東京", "山田", PackedStringArray())
	assert(again.headline == result.headline and again.article == result.article and again.random_state == result.random_state)
	var headline := NewspaperText.render_headline(source, record, 471, "東京", "山田", PackedStringArray())
	assert(headline.ok and headline.headline == result.headline)

	# 短い欧州バイト列を誤検出しないこと
	assert(not ShiftJisCodec.is_grammar(PackedByteArray([0, 0x80, 0x20, 0xee, 0xff, 0]), offsets))
	source.grammar[1] = 0xff
	assert(not NewspaperText.render_story(source, record, 471, "東京", "山田", PackedStringArray()).ok)

	assert(OriginalGameInstaller.remove_tree(global_folder) == OK)
	print("PASS: Shift_JIS grammar, backslash escapes, TEXT_JPN/DATA_JPN import, halfwidth normalization and deterministic rendering")
	quit()


func _store(path: String, bytes: PackedByteArray) -> void:
	FileAccess.open(path, FileAccess.WRITE).store_buffer(bytes)
