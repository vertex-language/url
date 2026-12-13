package url

import { Cow } from "borrow"
import { Str, fromUtf8 } from "str"
import { Display, Formatter, Result as FmtResult } from "fmt"
import { Error as CoreError } from "error"

/// The WHATWG percent-encode sets. Each one encodes every byte outside
/// printable ASCII, plus the characters listed, which would otherwise end
/// or change the part of the URL they're in.
@derive(Clone, Copy, PartialEq, Eq, Hash, Debug)
public enum EncodeSet {
    /// One component of anything: what JavaScript's `encodeURIComponent`
    /// encodes. Leaves letters, digits and ``!'()*-._~``.
    Component
    /// A URL path: space `"` `#` `<` `>` `?` `^` `` ` `` `{` `}`. Keeps `/`.
    Path
    /// The query of a non-special URL: space `"` `#` `<` `>`.
    Query
    /// The query of a special URL (`http:`, …): `Query` and `'`.
    SpecialQuery
    /// The fragment: space `"` `<` `>` `` ` ``.
    Fragment
    /// A username or password: `Path` and `/` `:` `;` `=` `@` `[` `\` `]` `|`.
    Userinfo
    /// `application/x-www-form-urlencoded`: `Component` and ``!'()~``,
    /// with space written as `+`.
    Form
}

/// Every set the parser uses: the public ones, the C0 control set (opaque
/// paths and hosts), and the set `joinPath` uses for one path segment.
@derive(Clone, Copy, PartialEq, Eq)
enum Set {
    C0
    Fragment
    Query
    SpecialQuery
    Path
    Segment
    Userinfo
    Component
    Form
}

func setOf(set: EncodeSet) -> Set {
    match set {
        EncodeSet.Component => Set.Component
        EncodeSet.Path => Set.Path
        EncodeSet.Query => Set.Query
        EncodeSet.SpecialQuery => Set.SpecialQuery
        EncodeSet.Fragment => Set.Fragment
        EncodeSet.Userinfo => Set.Userinfo
        EncodeSet.Form => Set.Form
    }
}

func inC0(b: uint8) -> bool { b < 0x20 || b > 0x7E }

func inQuery(b: uint8) -> bool {
    inC0(b) || b == b' ' || b == b'"' || b == b'#' || b == b'<' || b == b'>'
}

func inPath(b: uint8) -> bool {
    inQuery(b) || b == b'?' || b == b'^' || b == b'`' || b == b'{' || b == b'}'
}

func inUserinfo(b: uint8) -> bool {
    inPath(b) || b == b'/' || b == b':' || b == b';' || b == b'=' || b == b'@'
        || b == b'[' || b == b'\\' || b == b']' || b == b'|'
}

func inComponent(b: uint8) -> bool {
    inUserinfo(b) || b == b'$' || b == b'%' || b == b'&' || b == b'+' || b == b','
}

/// Whether `b` is in `set`.
func shouldEncode(b: uint8, set: Set) -> bool {
    match set {
        Set.C0 => inC0(b)
        Set.Fragment => inC0(b) || b == b' ' || b == b'"' || b == b'<' || b == b'>' || b == b'`'
        Set.Query => inQuery(b)
        Set.SpecialQuery => inQuery(b) || b == b'\''
        Set.Path => inPath(b)
        Set.Segment => inPath(b) || b == b'/' || b == b'%' || b == b'\\'
        Set.Userinfo => inUserinfo(b)
        Set.Component => inComponent(b)
        Set.Form => inComponent(b) || b == b'!' || b == b'\'' || b == b'(' || b == b')' || b == b'~'
    }
}

const upperHex: &static [uint8] = b"0123456789ABCDEF"

/// Appends `b` to `out`, percent-encoded if it's in `set`.
func encodeByte(out: &mut string, b: uint8, set: Set) {
    if set == Set.Form && b == b' ' {
        out.push('+')
    } else if shouldEncode(b, set) {
        out.push('%')
        out.push(upperHex[(b >> 4) as uint] as char)
        out.push(upperHex[(b & 0xF) as uint] as char)
    } else {
        out.push(b as char)
    }
}

/// `encodeByte` into a byte buffer.
func encodeByteToVec(out: &mut Vec<uint8>, b: uint8, set: Set) {
    if shouldEncode(b, set) {
        out.push(b'%')
        out.push(upperHex[(b >> 4) as uint])
        out.push(upperHex[(b & 0xF) as uint])
    } else {
        out.push(b)
    }
}

/// Appends `bytes` to `out`, percent-encoding each byte in `set`.
func encodeInto(out: &mut string, bytes: &[uint8], set: Set) {
    for b in bytes.iter() {
        encodeByte(out, *b, set)
    }
}

func needsEncoding(bytes: &[uint8], set: Set) -> bool {
    for b in bytes.iter() {
        if shouldEncode(*b, set) || (set == Set.Form && *b == b' ') {
            return true
        }
    }
    false
}

/// Appends ASCII bytes to `out` as they are.
func pushAscii(out: &mut string, bytes: &[uint8]) {
    for b in bytes.iter() {
        out.push(*b as char)
    }
}

func isHex(b: uint8) -> bool {
    (b >= b'0' && b <= b'9') || (b >= b'a' && b <= b'f') || (b >= b'A' && b <= b'F')
}

func hexValue(b: uint8) -> uint8 {
    if b >= b'0' && b <= b'9' {
        b - b'0'
    } else if b >= b'a' && b <= b'f' {
        b - b'a' + 10
    } else {
        b - b'A' + 10
    }
}

/// Appends `bytes` to `out` with each valid `%XX` decoded. A `%` without
/// two hex digits after it stays as it is. With `plusIsSpace`, `+` is a space.
func decodeInto(out: &mut Vec<uint8>, bytes: &[uint8], plusIsSpace: bool) {
    let len = bytes.len()
    var i: uint = 0
    while i < len {
        let b = bytes[i]
        if b == b'%' && i + 2 < len && isHex(bytes[i + 1]) && isHex(bytes[i + 2]) {
            out.push(hexValue(bytes[i + 1]) * 16 + hexValue(bytes[i + 2]))
            i += 3
        } else if plusIsSpace && b == b'+' {
            out.push(b' ')
            i += 1
        } else {
            out.push(b)
            i += 1
        }
    }
}

/// Decodes `application/x-www-form-urlencoded` text: `%XX` and `+`.
/// Invalid UTF-8 becomes U+FFFD, as browsers do. Borrows when there's
/// nothing to decode.
func formDecode<a>(s: &a string) -> Cow<a, Str> {
    let bytes = s.asBytes()
    var plain = true
    for b in bytes.iter() {
        if *b == b'%' || *b == b'+' {
            plain = false
            break
        }
    }
    if plain {
        return Cow.Borrowed(s)
    }
    var out: Vec<uint8> = Vec.withCapacity(bytes.len())
    decodeInto(&mut out, bytes, true)
    Cow.Owned(string.fromUtf8Lossy(&out).intoOwned())
}

/// Percent-encodes `s` with `set`. Borrows `s` when nothing in it needs
/// encoding. With `EncodeSet.Form`, a space becomes `+`.
///
///     assertEq(percentEncode("a b/c", EncodeSet.Component), "a%20b%2Fc")
public func percentEncode<a>(s: &a string, set: EncodeSet) -> Cow<a, Str> {
    let internalSet = setOf(set)
    if !needsEncoding(s.asBytes(), internalSet) {
        return Cow.Borrowed(s)
    }
    var out = string.withCapacity(s.len() + s.len() / 2)
    encodeInto(&mut out, s.asBytes(), internalSet)
    Cow.Owned(out)
}

/// Decodes each `%XX` in `s`. A `%` without two hex digits after it stays
/// as it is, and `+` stays `+` (form decoding is `QueryParams`'s job).
/// Decoded bytes that aren't UTF-8 are an error; `percentDecodeBytes`
/// returns them as they are.
public func percentDecode<a>(s: &a string) -> Result<Cow<a, Str>, DecodeError> {
    if s.find('%').isNone() {
        return Ok(Cow.Borrowed(s))
    }
    var out: Vec<uint8> = Vec.withCapacity(s.len())
    decodeInto(&mut out, s.asBytes(), false)
    match fromUtf8(&out) {
        Ok(_) => {}
        Err(e) => return Err(DecodeError { validUpTo: e.validUpTo() })
    }
    Ok(Cow.Owned(string.fromUtf8Lossy(&out).intoOwned()))
}

/// Decodes each `%XX` in `s` into bytes. Borrows when there's no `%`.
public func percentDecodeBytes<a>(s: &a string) -> Cow<a, [uint8]> {
    if s.find('%').isNone() {
        return Cow.Borrowed(s.asBytes())
    }
    var out: Vec<uint8> = Vec.withCapacity(s.len())
    decodeInto(&mut out, s.asBytes(), false)
    Cow.Owned(out)
}

/// What `percentDecode` returns when the decoded bytes aren't UTF-8.
@derive(Clone, Copy, PartialEq, Eq, Hash, Debug)
public struct DecodeError {
    validUpTo: uint
}

implement DecodeError {
    /// How many decoded bytes were valid UTF-8 before the first bad one.
    public func validUpTo(&self) -> uint { self.validUpTo }
}

implement Display for DecodeError {
    func fmt(&self, f: &mut Formatter) -> FmtResult {
        write(f, "percent-decoded bytes aren't UTF-8 (valid up to byte {})", self.validUpTo)
    }
}

implement CoreError for DecodeError {}
