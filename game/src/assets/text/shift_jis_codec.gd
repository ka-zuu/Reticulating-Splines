class_name ShiftJisCodec
extends RefCounted
## 日本語版テキストリソース・新聞文法・チャンク用 CP932 (Shift_JIS) コーデック。
## ネイティブ実装は native/core/assets/src/text/shift_jis.rs にある。


# `at` 位置の Shift_JIS 2バイトペアに対応する Unicode コードポイントを返す。無効時は 0。
static func code_point(bytes: PackedByteArray, at: int) -> int:
	return NativeShiftJis.code_point(bytes, at)


# テキストリソースファイル全体が Shift_JIS か判定する。2バイトペアはレコード境界を跨がない。
static func is_text(bytes: PackedByteArray, record_boundaries := PackedInt32Array()) -> bool:
	return NativeShiftJis.is_text(bytes, record_boundaries)


# Shift_JIS テキストを UTF-8 へデコードする（半角カナは全角へ正規化）。不正バイトは Latin-1 を維持する。
static func decode_text(bytes: PackedByteArray) -> String:
	return NativeShiftJis.decode_text(bytes)


# シナリオ・都市名・看板などの短文チャンクをデコードする。欧州アクセント文字等は Latin-1 を維持する。
static func decode_chunk_text(bytes: PackedByteArray) -> String:
	return NativeShiftJis.decode_chunk_text(bytes)


# 新聞文法が Shift_JIS であるか判定する。
static func is_grammar(grammar: PackedByteArray, offsets: PackedByteArray) -> bool:
	return NativeShiftJis.is_grammar(grammar, offsets)
