//! 日本語版テキストリソースおよび新聞文法用の CP932 (Shift_JIS) コーデックブリッジ。

use godot::prelude::*;
use sc2k_assets::text::shift_jis;

/// 日本語版テキストリソース・新聞文法・チャンク用の Shift_JIS (CP932) コーデック。
#[derive(GodotClass)]
#[class(base=Object, no_init)]
pub struct NativeShiftJis {}

#[godot_api]
impl NativeShiftJis {
    /// `at` 位置の Shift_JIS 2バイトペアに対応する Unicode コードポイントを返す。無効時は 0。
    #[func]
    fn code_point(bytes: PackedByteArray, at: i64) -> i64 {
        usize::try_from(at).map_or(0, |at| i64::from(shift_jis::code_point(bytes.as_slice(), at)))
    }

    /// リソースファイル全体が Shift_JIS テキストであるか判定する。
    #[func]
    fn is_text(bytes: PackedByteArray, record_boundaries: PackedInt32Array) -> bool {
        let boundaries: Option<Vec<usize>> = record_boundaries.as_slice().iter().map(|&end| usize::try_from(end).ok()).collect();

        boundaries.is_some_and(|boundaries| shift_jis::is_text(bytes.as_slice(), &boundaries))
    }

    /// Shift_JIS テキストを UTF-8 へデコードする（半角カナは全角へ正規化）。
    #[func]
    fn decode_text(bytes: PackedByteArray) -> GString {
        GString::from(shift_jis::decode_text(bytes.as_slice()).as_str())
    }

    /// シナリオ・都市名・看板などの短文チャンクを安全にデコードする。
    #[func]
    fn decode_chunk_text(bytes: PackedByteArray) -> GString {
        GString::from(shift_jis::decode_chunk_text(bytes.as_slice()).as_str())
    }

    /// 新聞文法が Shift_JIS であるか判定する。
    #[func]
    fn is_grammar(grammar: PackedByteArray, offsets: PackedByteArray) -> bool {
        shift_jis::is_grammar(grammar.as_slice(), offsets.as_slice())
    }
}
