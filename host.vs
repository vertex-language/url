package url

import { IpAddress, Ipv4Address, Ipv6Address } from "net"

/// The host of a URL, borrowed from it.
@derive(Clone, Copy, PartialEq, Eq, Hash, Debug)
public enum Host<a> {
    /// A domain: ASCII and lowercase, with Punycode for international names.
    Domain(&a string)
    /// An IP address. IPv4 in every form WHATWG accepts (`0x7f.1`,
    /// `2130706433`) arrives here as the address it means.
    Ip(IpAddress)
    /// The host of a non-special scheme (`ssh://`, `git://`), as written,
    /// with bytes outside printable ASCII percent-encoded.
    Opaque(&a string)
    /// An empty host, as in `file:///etc/hosts`.
    Empty
}

/// What kind of host a `Url` has, so `host()` knows how to read the text.
@derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Debug)
enum HostKind {
    NoHost
    Domain
    Ipv4
    Ipv6
    Opaque
    Empty
}

/// A parsed host, owned, while a URL is being built.
@derive(Clone, PartialEq, Eq, Debug)
enum HostValue {
    Domain(string)
    Ipv4(uint32)
    Ipv6([uint16; 8])
    Opaque(string)
    Empty
}

implement HostValue {
    func kind(&self) -> HostKind {
        match self {
            HostValue.Domain(_) => HostKind.Domain
            HostValue.Ipv4(_) => HostKind.Ipv4
            HostValue.Ipv6(_) => HostKind.Ipv6
            HostValue.Opaque(_) => HostKind.Opaque
            HostValue.Empty => HostKind.Empty
        }
    }

    /// Appends the host serializer's output to `out`.
    func writeTo(&self, out: &mut string) {
        match self {
            HostValue.Domain(name) => out.pushStr(name)
            HostValue.Opaque(name) => out.pushStr(name)
            HostValue.Ipv4(bits) => writeIpv4(out, *bits)
            HostValue.Ipv6(pieces) => {
                out.push('[')
                writeIpv6(out, pieces)
                out.push(']')
            }
            HostValue.Empty => {}
        }
    }

    func isLocalhost(&self) -> bool {
        match self {
            HostValue.Domain(name) => name.asStr() == "localhost"
            _ => false
        }
    }
}

func isAlpha(b: uint8) -> bool { (b >= b'a' && b <= b'z') || (b >= b'A' && b <= b'Z') }

func isDigit(b: uint8) -> bool { b >= b'0' && b <= b'9' }

func lower(b: uint8) -> uint8 { if b >= b'A' && b <= b'Z' { b + 32 } else { b } }

func isForbiddenHost(b: uint8) -> bool {
    b == 0 || b == 0x09 || b == 0x0A || b == 0x0D || b == b' ' || b == b'#' || b == b'/'
        || b == b':' || b == b'<' || b == b'>' || b == b'?' || b == b'@' || b == b'['
        || b == b'\\' || b == b']' || b == b'^' || b == b'|'
}

func isForbiddenDomain(b: uint8) -> bool {
    isForbiddenHost(b) || b <= 0x1F || b == b'%' || b == 0x7F
}

/// The WHATWG host parser. `isOpaque` is true for non-special schemes.
func parseHost(input: &[uint8], isOpaque: bool) -> Result<HostValue, ParseError> {
    let len = input.len()
    if len > 0 && input[0] == b'[' {
        if len < 2 || input[len - 1] != b']' {
            return Err(ParseError.InvalidIpv6Address)
        }
        let pieces = parseIpv6(&input[1..len - 1])?
        return Ok(HostValue.Ipv6(pieces))
    }
    if isOpaque {
        return parseOpaqueHost(input)
    }
    var domain: Vec<uint8> = Vec.withCapacity(len)
    decodeInto(&mut domain, input, false)
    let ascii = domainToAscii(domain)?
    if endsInANumber(&ascii) {
        let bits = parseIpv4(&ascii)?
        return Ok(HostValue.Ipv4(bits))
    }
    var name = string.withCapacity(ascii.len())
    pushAscii(&mut name, &ascii)
    Ok(HostValue.Domain(name))
}

func parseOpaqueHost(input: &[uint8]) -> Result<HostValue, ParseError> {
    if input.isEmpty() {
        return Ok(HostValue.Empty)
    }
    for b in input.iter() {
        if isForbiddenHost(*b) {
            return Err(ParseError.InvalidDomainCharacter)
        }
    }
    var out = string.withCapacity(input.len())
    encodeInto(&mut out, input, Set.C0)
    Ok(HostValue.Opaque(out))
}

/// Domain to ASCII, for ASCII input. A non-ASCII domain needs the UTS 46
/// mapping tables, which aren't here yet, so it's an error rather than a
/// guess. Labels starting `xn--` must be valid Punycode for a non-ASCII label.
func domainToAscii(domain: Vec<uint8>) -> Result<Vec<uint8>, ParseError> {
    var out = domain
    let len = out.len()
    var i: uint = 0
    while i < len {
        if out[i] >= 0x80 {
            return Err(ParseError.Idna)
        }
        out[i] = lower(out[i])
        i += 1
    }
    var start: uint = 0
    i = 0
    while i <= len {
        if i == len || out[i] == b'.' {
            if i - start >= 4 && out[start] == b'x' && out[start + 1] == b'n'
                && out[start + 2] == b'-' && out[start + 3] == b'-'
            {
                if !isValidPunycode(&out[start + 4..i]) {
                    return Err(ParseError.Idna)
                }
            }
            start = i + 1
        }
        i += 1
    }
    if len == 0 {
        return Err(ParseError.Idna)
    }
    for b in out.iter() {
        if isForbiddenDomain(*b) {
            return Err(ParseError.InvalidDomainCharacter)
        }
    }
    Ok(out)
}

func punycodeDigit(b: uint8) -> Option<uint32> {
    if b >= b'a' && b <= b'z' {
        Some((b - b'a') as uint32)
    } else if b >= b'A' && b <= b'Z' {
        Some((b - b'A') as uint32)
    } else if b >= b'0' && b <= b'9' {
        Some((b - b'0') as uint32 + 26)
    } else {
        None
    }
}

func punycodeAdapt(delta: uint32, points: uint32, first: bool) -> uint32 {
    var d = if first { delta / 700 } else { delta / 2 }
    d += d / points
    var k: uint32 = 0
    while d > 455 {
        d /= 35
        k += 36
    }
    k + (36 * d) / (d + 38)
}

/// Whether `label` (without `xn--`) decodes as RFC 3492 Punycode to a
/// non-empty label with at least one non-ASCII code point, as UTS 46 asks.
func isValidPunycode(label: &[uint8]) -> bool {
    let len = label.len()
    var basic: uint = 0
    var hasDelimiter = false
    var j: uint = 0
    while j < len {
        if label[j] == b'-' {
            basic = j
            hasDelimiter = true
        }
        j += 1
    }
    var outputLen: uint32 = if hasDelimiter { basic as uint32 } else { 0 }
    var pos: uint = if hasDelimiter { basic + 1 } else { 0 }
    var n: uint32 = 128
    var bias: uint32 = 72
    var i: uint32 = 0
    var inserted = false
    while pos < len {
        let oldI = i
        var w: uint32 = 1
        var k: uint32 = 36
        loop {
            if pos >= len {
                return false
            }
            let Some(digit) = punycodeDigit(label[pos]) else { return false }
            pos += 1
            let Some(step) = digit.checkedMul(w) else { return false }
            let Some(next) = i.checkedAdd(step) else { return false }
            i = next
            let t = if k <= bias { 1 } else if k >= bias + 26 { 26 } else { k - bias }
            if digit < t {
                break
            }
            let Some(nextW) = w.checkedMul(36 - t) else { return false }
            w = nextW
            k += 36
        }
        outputLen += 1
        bias = punycodeAdapt(i - oldI, outputLen, oldI == 0)
        let Some(nextN) = n.checkedAdd(i / outputLen) else { return false }
        n = nextN
        i %= outputLen
        if n > 0x10FFFF || (n >= 0xD800 && n <= 0xDFFF) {
            return false
        }
        inserted = true
        i += 1
    }
    outputLen > 0 && inserted
}

/// The WHATWG IPv4 number parser: decimal, `0x` hex or `0` octal. Values
/// too big for any address saturate, so the caller still rejects them.
func parseIpv4Number(s: &[uint8]) -> Option<uint64> {
    if s.isEmpty() {
        return None
    }
    var input = s
    var radix: uint64 = 10
    if input.len() >= 2 && input[0] == b'0' && (input[1] == b'x' || input[1] == b'X') {
        input = &input[2..]
        radix = 16
    } else if input.len() >= 2 && input[0] == b'0' {
        input = &input[1..]
        radix = 8
    }
    var value: uint64 = 0
    for b in input.iter() {
        let digit: uint64 = if isDigit(*b) {
            (*b - b'0') as uint64
        } else if radix == 16 && isHex(*b) {
            hexValue(*b) as uint64
        } else {
            return None
        }
        if digit >= radix {
            return None
        }
        value = value.saturatingMul(radix).saturatingAdd(digit)
    }
    Some(value)
}

/// Whether the host parser should read `domain` as an IPv4 address: its
/// last label is all digits, or `0x` and hex.
func endsInANumber(domain: &[uint8]) -> bool {
    var s = domain
    if s.isEmpty() {
        return false
    }
    if s[s.len() - 1] == b'.' {
        s = &s[..s.len() - 1]
    }
    var start: uint = 0
    var i: uint = 0
    while i < s.len() {
        if s[i] == b'.' {
            start = i + 1
        }
        i += 1
    }
    let last = &s[start..]
    if last.isEmpty() {
        return false
    }
    var allDigits = true
    for b in last.iter() {
        if !isDigit(*b) {
            allDigits = false
        }
    }
    allDigits || parseIpv4Number(last).isSome()
}

/// The WHATWG IPv4 parser: one to four parts, each decimal, hex or
/// octal, the last filling the bytes the others leave.
func parseIpv4(input: &[uint8]) -> Result<uint32, ParseError> {
    let err = ParseError.InvalidIpv4Address
    var s = input
    if !s.isEmpty() && s[s.len() - 1] == b'.' {
        s = &s[..s.len() - 1]
    }
    var numbers: [uint64; 4] = [0, 0, 0, 0]
    var count: uint = 0
    var start: uint = 0
    var i: uint = 0
    while i <= s.len() {
        if i == s.len() || s[i] == b'.' {
            if count == 4 {
                return Err(err)
            }
            let Some(n) = parseIpv4Number(&s[start..i]) else { return Err(err) }
            numbers[count] = n
            count += 1
            start = i + 1
        }
        i += 1
    }
    var j: uint = 0
    while j + 1 < count {
        if numbers[j] > 255 {
            return Err(err)
        }
        j += 1
    }
    let last = numbers[count - 1]
    if last >= (1 as uint64) << (8 * (5 - count) as uint64) {
        return Err(err)
    }
    var bits = last
    j = 0
    while j + 1 < count {
        bits += numbers[j] << (8 * (3 - j) as uint64)
        j += 1
    }
    Ok(bits as uint32)
}

/// The WHATWG IPv6 parser, for the text between `[` and `]`.
func parseIpv6(input: &[uint8]) -> Result<[uint16; 8], ParseError> {
    let err = ParseError.InvalidIpv6Address
    let len = input.len()
    var address: [uint16; 8] = [0, 0, 0, 0, 0, 0, 0, 0]
    var pieceIndex: uint = 0
    var compress: Option<uint> = None
    var p: uint = 0
    if len > 0 && input[0] == b':' {
        if len < 2 || input[1] != b':' {
            return Err(err)
        }
        p = 2
        pieceIndex = 1
        compress = Some(1)
    }
    while p < len {
        if pieceIndex == 8 {
            return Err(err)
        }
        if input[p] == b':' {
            if compress.isSome() {
                return Err(err)
            }
            p += 1
            pieceIndex += 1
            compress = Some(pieceIndex)
            continue
        }
        var value: uint32 = 0
        var length: uint = 0
        while length < 4 && p < len && isHex(input[p]) {
            value = value * 16 + hexValue(input[p]) as uint32
            p += 1
            length += 1
        }
        if p < len && input[p] == b'.' {
            if length == 0 {
                return Err(err)
            }
            p -= length
            if pieceIndex > 6 {
                return Err(err)
            }
            var numbersSeen: uint = 0
            while p < len {
                var piece: Option<uint32> = None
                if numbersSeen > 0 {
                    if input[p] == b'.' && numbersSeen < 4 {
                        p += 1
                    } else {
                        return Err(err)
                    }
                }
                if p >= len || !isDigit(input[p]) {
                    return Err(err)
                }
                while p < len && isDigit(input[p]) {
                    let number = (input[p] - b'0') as uint32
                    let next = match piece {
                        None => number
                        Some(0) => return Err(err)
                        Some(v) => v * 10 + number
                    }
                    if next > 255 {
                        return Err(err)
                    }
                    piece = Some(next)
                    p += 1
                }
                address[pieceIndex] = address[pieceIndex] * 0x100 + piece.unwrapOr(0) as uint16
                numbersSeen += 1
                if numbersSeen == 2 || numbersSeen == 4 {
                    pieceIndex += 1
                }
            }
            if numbersSeen != 4 {
                return Err(err)
            }
            break
        } else if p < len && input[p] == b':' {
            p += 1
            if p >= len {
                return Err(err)
            }
        } else if p < len {
            return Err(err)
        }
        address[pieceIndex] = value as uint16
        pieceIndex += 1
    }
    match compress {
        Some(c) => {
            var swaps = pieceIndex - c
            pieceIndex = 7
            while pieceIndex != 0 && swaps > 0 {
                let other = c + swaps - 1
                let tmp = address[pieceIndex]
                address[pieceIndex] = address[other]
                address[other] = tmp
                pieceIndex -= 1
                swaps -= 1
            }
        }
        None => {
            if pieceIndex != 8 {
                return Err(err)
            }
        }
    }
    Ok(address)
}

func pushDecimal(out: &mut string, v: uint32) {
    if v >= 10 {
        pushDecimal(out, v / 10)
    }
    out.push((b'0' + (v % 10) as uint8) as char)
}

const lowerHex: &static [uint8] = b"0123456789abcdef"

func writeIpv4(out: &mut string, bits: uint32) {
    pushDecimal(out, bits >> 24)
    out.push('.')
    pushDecimal(out, (bits >> 16) & 0xFF)
    out.push('.')
    pushDecimal(out, (bits >> 8) & 0xFF)
    out.push('.')
    pushDecimal(out, bits & 0xFF)
}

/// The WHATWG IPv6 serializer: lowercase hex, the first longest run of two
/// or more zero pieces as `::`, and no IPv4 notation, even for mapped addresses.
func writeIpv6(out: &mut string, pieces: &[uint16; 8]) {
    var bestStart: uint = 8
    var bestLen: uint = 1
    var i: uint = 0
    while i < 8 {
        if pieces[i] == 0 {
            var j = i
            while j < 8 && pieces[j] == 0 {
                j += 1
            }
            if j - i > bestLen {
                bestLen = j - i
                bestStart = i
            }
            i = j
        } else {
            i += 1
        }
    }
    i = 0
    while i < 8 {
        if i == bestStart {
            out.pushStr(if i == 0 { "::" } else { ":" })
            i += bestLen
            continue
        }
        let v = pieces[i]
        var started = false
        var shift: int32 = 12
        while shift >= 0 {
            let digit = ((v >> (shift as uint16)) & 0xF) as uint
            if digit != 0 || started || shift == 0 {
                out.push(lowerHex[digit] as char)
                started = true
            }
            shift -= 4
        }
        if i != 7 {
            out.push(':')
        }
        i += 1
    }
}

func ipv4Address(bits: uint32) -> IpAddress {
    IpAddress.V4(Ipv4Address.fromBits(bits))
}

func ipv6Address(pieces: [uint16; 8]) -> IpAddress {
    IpAddress.V6(Ipv6Address.fromSegments(pieces))
}
