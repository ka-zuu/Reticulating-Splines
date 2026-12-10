//! 日本語版オリジナルのテキストリソース・新聞文法・チャンク用 CP932 (Shift_JIS) コーデック。
//! 新聞文法はオペコードを持ち、Shift_JIS の第2バイトと衝突する文字には `0x5c` (`\`) エスケープが付く。

use super::cp932_table::ROWS;
use crate::bytes::{latin1, read_u32_be};
use std::sync::OnceLock;

/// 1バイトの引数を取る新聞文法オペコード。
const ARGUMENT_OPCODES: [u8; 8] = [0x25, 0x26, 0x2a, 0x3c, 0x40, 0x5b, 0x5c, 0x5e];
/// 引数なし・単独で完結する新聞文法オペコード。
const STANDALONE_OPCODES: [u8; 6] = [0x24, 0x2b, 0x2d, 0x3d, 0x3e, 0x7e];
const LITERAL_OPCODE: u8 = 0x5c;
const MINIMUM_JAPANESE_CHARS: usize = 16;
const INVALID_PAIR: char = '\u{fffd}';
const LEADS: usize = 256;
const TRAILS: usize = 256;

/// 半角カナ (`0xa1..=0xdf`) に対応する全角文字テーブル。
#[rustfmt::skip]
const HALFWIDTH_KANA: [char; 63] = [
    '。', '「', '」', '、', '・', 'ヲ', 'ァ', 'ィ', 'ゥ', 'ェ', 'ォ', 'ャ', 'ュ', 'ョ', 'ッ', 'ー',
    'ア', 'イ', 'ウ', 'エ', 'オ', 'カ', 'キ', 'ク', 'ケ', 'コ', 'サ', 'シ', 'ス', 'セ', 'ソ', 'タ',
    'チ', 'ツ', 'テ', 'ト', 'ナ', 'ニ', 'ヌ', 'ネ', 'ノ', 'ハ', 'ヒ', 'フ', 'ヘ', 'ホ', 'マ', 'ミ',
    'ム', 'メ', 'モ', 'ヤ', 'ユ', 'ヨ', 'ラ', 'リ', 'ル', 'レ', 'ロ', 'ワ', 'ン', '゛', '゜',
];

/// 各 `(先行バイト, 後続バイト)` から Unicode コードポイントを引くテーブル。無効ペアは 0。
fn table() -> &'static [[u32; TRAILS]] {
    static TABLE: OnceLock<Vec<[u32; TRAILS]>> = OnceLock::new();

    TABLE.get_or_init(|| {
        let mut table = vec![[0; TRAILS]; LEADS];

        for (lead, row) in ROWS {
            let points = &mut table[usize::from(lead)];

            for (trail, character) in row.chars().enumerate().take(TRAILS) {
                points[trail] = if character == INVALID_PAIR { 0 } else { u32::from(character) };
            }
        }

        table
    })
}

/// CP932 の2バイト文字先行バイトか判定する。
pub fn is_lead_byte(byte: u8) -> bool {
    (0x81..=0x9f).contains(&byte) || (0xe0..=0xfc).contains(&byte)
}

/// 1バイトの半角カタカナ・半角句読点 (`0xa1..=0xdf`) か判定する。
pub fn is_halfwidth_kana(byte: u8) -> bool {
    (0xa1..=0xdf).contains(&byte)
}

/// 半角カタカナを全角文字へ変換する。濁点 (`0xde`)・半濁点 (`0xdf`) が続く場合は結合文字と `true` を返す。
pub fn halfwidth_kana_to_fullwidth(byte: u8, next: Option<u8>) -> Option<(char, bool)> {
    if !is_halfwidth_kana(byte) {
        return None;
    }

    let base = HALFWIDTH_KANA[usize::from(byte - 0xa1)];

    if next == Some(0xde) {
        if (0xb6..=0xc4).contains(&byte) || (0xca..=0xce).contains(&byte) {
            if let Some(voiced) = char::from_u32(u32::from(base) + 1) {
                return Some((voiced, true));
            }
        } else if byte == 0xb3 {
            return Some(('ヴ', true));
        }
    } else if next == Some(0xdf)
        && (0xca..=0xce).contains(&byte)
        && let Some(semi_voiced) = char::from_u32(u32::from(base) + 2)
    {
        return Some((semi_voiced, true));
    }

    Some((base, false))
}

/// `at` 位置にある CP932 2バイトペアの Unicode コードポイントを返す。無効な場合は 0。
pub fn code_point(bytes: &[u8], at: usize) -> u32 {
    match (bytes.get(at), bytes.get(at + 1)) {
        (Some(&lead), Some(&trail)) if is_lead_byte(lead) => table()[usize::from(lead)][usize::from(trail)],
        _ => 0,
    }
}

fn is_japanese_fullwidth(point: u32) -> bool {
    (0x3040..=0x309f).contains(&point) || (0x30a0..=0x30ff).contains(&point) || (0x4e00..=0x9fff).contains(&point)
}

fn is_japanese_chunk_symbol_or_kana(point: u32) -> bool {
    is_japanese_fullwidth(point) || (0x3000..=0x303f).contains(&point) || (0xff01..=0xff60).contains(&point)
}

/// テキストリソース全体が CP932 として妥当かつ十分な日本語全角文字を含むか判定する。
/// 全角文字や2バイトペアは `record_boundaries` を跨げない。
pub fn is_text(bytes: &[u8], record_boundaries: &[usize]) -> bool {
    let mut cursor = 0;
    let mut japanese = 0;

    for &end in record_boundaries.iter().chain([bytes.len()].iter()) {
        if end < cursor || end > bytes.len() {
            return false;
        }

        while cursor < end {
            let value = bytes[cursor];

            if value < 0x80 || is_halfwidth_kana(value) {
                cursor += 1;
                continue;
            }

            if !is_lead_byte(value) || cursor + 1 >= end {
                return false;
            }

            let point = code_point(bytes, cursor);

            if point == 0 {
                return false;
            }

            japanese += usize::from(is_japanese_fullwidth(point));
            cursor += 2;
        }
    }

    japanese >= MINIMUM_JAPANESE_CHARS
}

/// CP932 バイト列を UTF-8 文字列へデコードする（半角カナは全角へ正規化）。
/// 最初の `0x00` バイトで終端し、不正なバイト列がある場合は `latin1(bytes)` を返す。
pub fn decode_text(bytes: &[u8]) -> String {
    let end = bytes.iter().position(|&byte| byte == 0).unwrap_or(bytes.len());
    let slice = &bytes[..end];
    let mut text = String::new();
    let mut cursor = 0;

    while cursor < slice.len() {
        let value = slice[cursor];

        if value < 0x80 {
            text.push(char::from(value));
            cursor += 1;
            continue;
        }

        if let Some((kana, consumed_next)) = halfwidth_kana_to_fullwidth(value, slice.get(cursor + 1).copied()) {
            text.push(kana);
            cursor += if consumed_next { 2 } else { 1 };
            continue;
        }

        if !is_lead_byte(value) {
            return latin1(bytes);
        }

        match char::from_u32(code_point(slice, cursor)) {
            Some(character) if character != '\0' => text.push(character),
            _ => return latin1(bytes),
        }

        cursor += 2;
    }

    text
}

/// シナリオ説明文・都市名・看板などの短文チャンクをデコードする。
/// 全バイトが CP932 として妥当で、かつ日本語文字とみなせる特徴を含む場合のみ日本語化し、
/// 欧州アクセント文字等の場合は従来の `latin1` を維持する。
pub fn decode_chunk_text(bytes: &[u8]) -> String {
    let end = bytes.iter().position(|&byte| byte == 0).unwrap_or(bytes.len());
    let slice = &bytes[..end];

    if slice.iter().all(|&byte| byte < 0x80) {
        return latin1(slice);
    }

    let mut cursor = 0;
    let mut lead_common_jp = 0;
    let mut kanji_ext = 0;
    let mut halfwidth_run = 0;
    let mut max_halfwidth_run = 0;

    while cursor < slice.len() {
        let value = slice[cursor];

        if value < 0x80 {
            halfwidth_run = 0;
            cursor += 1;
            continue;
        }

        if is_halfwidth_kana(value) {
            // 濁点・半濁点や記号を除いた半角カタカナ本体の連続で誤検出を防ぐ
            if (0xa6..=0xdd).contains(&value) {
                halfwidth_run += 1;
                max_halfwidth_run = max_halfwidth_run.max(halfwidth_run);
            }
            cursor += 1;
            continue;
        }

        halfwidth_run = 0;

        if !is_lead_byte(value) || cursor + 1 >= slice.len() {
            return latin1(slice);
        }

        let point = code_point(slice, cursor);

        if point == 0 {
            return latin1(slice);
        }

        if (0x81..=0x9f).contains(&value) && is_japanese_chunk_symbol_or_kana(point) {
            lead_common_jp += 1;
        } else if (0xe0..=0xfc).contains(&value) && (0x4e00..=0x9fff).contains(&point) {
            kanji_ext += 1;
        }

        cursor += 2;
    }

    if lead_common_jp >= 1 || kanji_ext >= 2 || max_halfwidth_run >= 2 {
        decode_text(slice)
    } else {
        latin1(slice)
    }
}

/// 新聞文法が CP932 (Shift_JIS) であるか判定する。
/// `0x5c` エスケープを挟んだ2バイトペアを結合しながら、全フレーズの整合性を検証する。
pub fn is_grammar(grammar: &[u8], offsets: &[u8]) -> bool {
    let mut visited = std::collections::HashSet::new();
    let mut japanese = 0;
    let mut invalid = 0;

    for at in (0..offsets.len().saturating_sub(3)).step_by(4) {
        let mut cursor = read_u32_be(offsets, at) as usize;

        if !visited.insert(cursor) {
            continue;
        }

        let mut pending_lead: Option<u8> = None;

        while cursor < grammar.len() && grammar[cursor] != 0 {
            let value = grammar[cursor];

            if value == LITERAL_OPCODE {
                let Some(&escaped) = grammar.get(cursor + 1) else {
                    invalid += 1;
                    break;
                };

                if escaped == 0 {
                    invalid += 1;
                    break;
                }

                feed_grammar_byte(escaped, &mut pending_lead, &mut japanese, &mut invalid);
                cursor += 2;
                continue;
            }

            // 先行バイト受信済みの場合は、未エスケープの第2バイト（例: 実データ内の 0x97 0x7e「欲」）をオペコードより優先して結合する
            if pending_lead.is_some() {
                feed_grammar_byte(value, &mut pending_lead, &mut japanese, &mut invalid);
                cursor += 1;
                continue;
            }

            if ARGUMENT_OPCODES.contains(&value) {
                if grammar.get(cursor + 1).is_none_or(|&byte| byte == 0) {
                    // 日本語版原盤フレーズ末尾の無エスケープ '%' (0x25) のみ許容する
                    if value == 0x25 {
                        cursor += 1;
                        continue;
                    }
                    invalid += 1;
                    break;
                }
                cursor += 2;
                continue;
            }

            if STANDALONE_OPCODES.contains(&value) || (1..=31).contains(&value) {
                cursor += 1;
                continue;
            }

            feed_grammar_byte(value, &mut pending_lead, &mut japanese, &mut invalid);
            cursor += 1;
        }

        if pending_lead.is_some() {
            invalid += 1;
        }
    }

    japanese >= MINIMUM_JAPANESE_CHARS && invalid == 0
}

fn feed_grammar_byte(byte: u8, pending_lead: &mut Option<u8>, japanese: &mut usize, invalid: &mut usize) {
    if let Some(lead) = pending_lead.take() {
        let point = code_point(&[lead, byte], 0);

        if point > 0 {
            *japanese += usize::from(is_japanese_fullwidth(point));
        } else {
            *invalid += 1;
        }
        return;
    }

    if is_lead_byte(byte) {
        *pending_lead = Some(byte);
    } else if byte >= 0x80 && !is_halfwidth_kana(byte) {
        *invalid += 1;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // 「日本語の新聞テストと半角カナ」相当の CP932 バイト列
    const JAPANESE_BYTES: [u8; 28] = [
        0x93, 0xfa, 0x96, 0x7b, 0x8c, 0xea, 0x82, 0xcc, 0x90, 0x56, 0x95, 0xb7, 0x83, 0x65, 0x83, 0x58, 0x83, 0x67, 0x82, 0xc6, 0x94, 0xbc,
        0x8a, 0x70, 0x83, 0x4a, 0x83, 0x69,
    ];

    #[test]
    fn pairs_and_halfwidth_kana_map_correctly() {
        assert_eq!(code_point(&[0x93, 0xfa], 0), u32::from('日'));
        assert_eq!(code_point(&[0x95, 0x5c], 0), u32::from('表'));
        assert_eq!(code_point(&[0x81, 0x5b], 0), u32::from('ー'));
        assert_eq!(code_point(&[0x96, 0x40], 0), u32::from('法'));
        assert_eq!(code_point(&[0x83, 0x7e], 0), u32::from('ミ'));
        assert_eq!(code_point(&[0xff, 0xff], 0), 0);
        assert_eq!(code_point(&[0x81], 0), 0);
        assert_eq!(code_point(&[0x41, 0x41], 0), 0);

        assert_eq!(halfwidth_kana_to_fullwidth(0xb1, None), Some(('ア', false)));
        assert_eq!(halfwidth_kana_to_fullwidth(0xc4, Some(0xde)), Some(('ド', true)));
        assert_eq!(halfwidth_kana_to_fullwidth(0xca, Some(0xdf)), Some(('パ', true)));
        assert_eq!(halfwidth_kana_to_fullwidth(0xb3, Some(0xde)), Some(('ヴ', true)));
        assert_eq!(halfwidth_kana_to_fullwidth(0xb0, None), Some(('ー', false)));
        assert_eq!(halfwidth_kana_to_fullwidth(0x41, None), None);
    }

    #[test]
    fn text_detection_and_decoding_work_safely() {
        let mut long = JAPANESE_BYTES.to_vec();
        long.extend_from_slice(&JAPANESE_BYTES);
        assert!(is_text(&long, &[]));
        assert!(!is_text(&long, &[1]), "境界を跨ぐペアは拒否する");
        assert!(!is_text(&[0x93, 0xfa], &[]), "短すぎる日本語テキストは判定しない");

        // 半角カタカナ混在と末尾の NUL 終端を正しくデコードして全角化する
        let mut mixed = b"20,000\xc4\xde\xd9 ".to_vec();
        mixed.extend_from_slice(&[0xb1, 0xc4, 0xd7, 0xdd, 0xc0, 0xb0, 0x00, 0xff]);
        assert_eq!(decode_text(&mixed), "20,000ドル アトランター");

        // 不正バイトを含む場合は latin1 にフォールバックする
        assert_eq!(decode_text(&[b'A', 0xff, 0xff]), "A\u{ff}\u{ff}");
    }

    #[test]
    fn chunk_decoding_preserves_european_names_and_decodes_japanese() {
        assert_eq!(decode_chunk_text(b"Town\xe8"), "Townè");
        assert_eq!(decode_chunk_text(b"S\xe3o Paulo"), "São Paulo");
        assert_eq!(decode_chunk_text(b"Montr\xe9al"), "Montréal");
        assert_eq!(decode_chunk_text(b"Stra\xdfe"), "Straße");
        assert_eq!(decode_chunk_text(b"\xc9vry"), "Évry");
        assert_eq!(decode_chunk_text(b"\xb1\xc4\xd7\xdd\xc0"), "アトランタ");
        assert_eq!(decode_chunk_text(&[0x93, 0x8c, 0x8b, 0x9e, 0x00]), "東京");
    }

    #[test]
    fn grammar_detection_handles_backslash_escaped_pairs() {
        // 81 5c 5b (ー), 95 5c 5c (表), 96 5c 40 (法), 83 5c 7e (ミ), 無エスケープ 97 7e (欲) を含む 16 文字以上のフレーズ
        let mut phrase = vec![0];
        phrase.extend_from_slice(&JAPANESE_BYTES);
        phrase.extend_from_slice(&JAPANESE_BYTES);
        phrase.extend_from_slice(&[
            0x81, 0x5c, 0x5b, 0x95, 0x5c, 0x5c, 0x96, 0x5c, 0x40, 0x83, 0x5c, 0x7e, 0x97, 0x7e, 0x2b, 0x2d, 0,
        ]);
        let mut offsets = vec![0u8; 40];
        offsets[0..4].copy_from_slice(&1u32.to_be_bytes());
        assert!(is_grammar(&phrase, &offsets));

        // 0x2b ('+') は CP932 の有効な第2バイトではないため不正ペアとして拒否される
        let mut bad_trail = phrase.clone();
        let bad_pos = bad_trail.len() - 4;
        bad_trail[bad_pos] = 0x2b;
        assert!(!is_grammar(&bad_trail, &offsets));

        // フレーズ末尾の無エスケープ '%' (0x25) は許容し、末尾 '*' (0x2a) 等は拒否する
        let mut trailing_percent = phrase.clone();
        let nul_pos = trailing_percent.len() - 1;
        trailing_percent.insert(nul_pos, 0x25);
        assert!(is_grammar(&trailing_percent, &offsets));

        let mut trailing_star = phrase.clone();
        trailing_star.insert(nul_pos, 0x2a);
        assert!(!is_grammar(&trailing_star, &offsets));

        let invalid_english = b"\0English+Article.\0";
        assert!(!is_grammar(invalid_english, &offsets));
    }
}
