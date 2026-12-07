//! Inspect note bytes after a platform adapter has already authorized reading.
//! No filesystem access, newline rewriting, encoding guesses, or write support.

pub const MAX_NOTE_BYTES: usize = 512 * 1024;
const UTF8_BOM: &[u8] = &[0xef, 0xbb, 0xbf];

#[derive(Debug, PartialEq, Eq)]
pub enum ReadError { TooLarge }

#[derive(Debug, PartialEq, Eq)]
pub enum Eol { None, Lf, Crlf, Cr, Mixed }

#[derive(Debug, PartialEq, Eq)]
pub enum Format<'a> {
    Utf8 { text: &'a str, bom: bool, eol: Eol },
    UnsupportedEncoding,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Note<'a> {
    pub original: &'a [u8],
    pub format: Format<'a>,
}

fn detect_eol(bytes: &[u8]) -> Eol {
    let mut flags = 0;
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'\r' if bytes.get(i + 1) == Some(&b'\n') => {
                flags |= 2;
                i += 1;
            }
            b'\n' => flags |= 1,
            b'\r' => flags |= 4,
            _ => {}
        }
        i += 1;
    }
    match flags {
        0 => Eol::None,
        1 => Eol::Lf,
        2 => Eol::Crlf,
        4 => Eol::Cr,
        _ => Eol::Mixed,
    }
}

pub fn inspect(bytes: &[u8]) -> Result<Note<'_>, ReadError> {
    if bytes.len() > MAX_NOTE_BYTES {
        return Err(ReadError::TooLarge);
    }

    let payload = bytes.strip_prefix(UTF8_BOM);
    let bom = payload.is_some();
    let raw = payload.unwrap_or(bytes);
    // UTF-16 without a BOM can appear as valid UTF-8 bytes containing NUL.
    // Do not guess its text or admit NUL-laden binary files to the editor.
    let format = match std::str::from_utf8(raw) {
        Ok(text) if !raw.contains(&0) => Format::Utf8 { text, bom, eol: detect_eol(raw) },
        _ => Format::UnsupportedEncoding,
    };
    Ok(Note { original: bytes, format })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exact_original_preserved_with_bom_crlf_and_unicode() {
        let bytes = "\u{feff}# Русский\r\nе\u{308} 😄\r\n".as_bytes();
        let note = inspect(bytes).unwrap();
        assert_eq!(note.original, bytes);
        assert!(std::ptr::eq(note.original.as_ptr(), bytes.as_ptr()));
        assert_eq!(note.format, Format::Utf8 {
            text: "# Русский\r\nе\u{308} 😄\r\n", bom: true, eol: Eol::Crlf
        });
    }

    #[test]
    fn empty_file_and_bom_only_differ() {
        assert_eq!(inspect(b"").unwrap().format, Format::Utf8 { text: "", bom: false, eol: Eol::None });
        assert_eq!(inspect(UTF8_BOM).unwrap().format, Format::Utf8 { text: "", bom: true, eol: Eol::None });
    }

    #[test]
    fn detects_mixed_newlines_without_normalizing_them() {
        for (text, eol) in [("a\nb", Eol::Lf), ("a\rb", Eol::Cr), ("a\r\nb\n", Eol::Mixed),
            ("a\r\nb\rc", Eol::Mixed), ("a\nb\rc", Eol::Mixed), ("a\r\nb", Eol::Crlf)] {
            assert_eq!(inspect(text.as_bytes()).unwrap().format, Format::Utf8 { text, bom: false, eol });
        }
    }

    #[test]
    fn only_a_leading_bom_is_metadata() {
        let text = "a\u{feff}b";
        assert_eq!(inspect(text.as_bytes()).unwrap().format, Format::Utf8 { text, bom: false, eol: Eol::None });
    }

    #[test]
    fn unsupported_encoding_keeps_bytes_but_exposes_no_editable_text() {
        let samples: &[&[u8]] = &[&[0xc0, 0xff], b"\xff\xfeA\0", b"A\0B\0", b"\xef\xbb\xbf\xff"];
        for bytes in samples {
            let note = inspect(bytes).unwrap();
            assert_eq!(note.original, *bytes);
            assert_eq!(note.format, Format::UnsupportedEncoding);
        }
    }

    #[test]
    fn byte_limit_includes_bom_and_never_partially_decodes() {
        let mut bytes = vec![b'a'; MAX_NOTE_BYTES];
        bytes[..3].copy_from_slice(UTF8_BOM);
        assert!(inspect(&bytes).is_ok());
        bytes.push(b'a');
        assert_eq!(inspect(&bytes), Err(ReadError::TooLarge));
    }
}
