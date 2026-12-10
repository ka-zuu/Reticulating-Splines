#!/usr/bin/env python3
"""Python標準のCP932 (Shift_JIS) コーデックからUnicode変換テーブルを生成する。

このテーブルは文字コードの対応表のみを含み、原作ゲームテキストは含まない。
外部コーデックに依存せずエクスポート版でも動作するようRust定数として埋め込む。
"""
import unicodedata
from pathlib import Path


def rust_literal(text):
    """`text` のRust文字列リテラルを返す。"""
    characters = []
    for character in text:
        if character in '"\\':
            characters.append('\\' + character)
        elif unicodedata.category(character) in ('Cc', 'Cf'):
            characters.append('\\u{%x}' % ord(character))
        else:
            characters.append(character)
    return '"' + ''.join(characters) + '"'


def main():
    root = Path(__file__).resolve().parents[1]
    output = root / 'native/core/assets/src/text/cp932_table.rs'
    rows = []
    count = 0
    lead_ranges = list(range(0x81, 0xA0)) + list(range(0xE0, 0xFD))
    for lead in lead_ranges:
        characters = []
        valid = 0
        for trail in range(256):
            try:
                character = bytes((lead, trail)).decode('cp932')
            except UnicodeDecodeError:
                character = '\ufffd'
            if len(character) != 1 or ord(character) < 0x20:
                character = '\ufffd'
            valid += character != '\ufffd'
            characters.append(character)
        if valid:
            rows.append(f'    ({lead}, {rust_literal("".join(characters))}),')
            count += valid
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(
        '//! tools/generate_cp932_table.py により標準CP932コーデックから自動生成。\n'
        f'//! {count} 個の2バイト文字マッピング; U+FFFD は無効なペアを表す。\n\n'
        '/// 有効なペアを持つ各先行バイトと、全後続バイトに対応する文字一覧。\n'
        '#[rustfmt::skip]\n'
        f'pub const ROWS: [(u8, &str); {len(rows)}] = [\n'
        + '\n'.join(rows) + '\n];\n',
        encoding='utf-8',
    )
    print(f'{output}: {count} mappings in {len(rows)} lead-byte rows')


if __name__ == '__main__':
    main()
