package url

/// A URL as the WHATWG standard models it, while it's being parsed or
/// changed. `Url` holds only the serialization; builders take it apart
/// into a `Record`, change it, and serialize it again.
@derive(Clone, Debug)
struct Record {
    scheme: string
    username: string
    password: string
    host: Option<HostValue>
    port: Option<uint16>
    /// An opaque path as it is, or a list path as `/segment` per segment.
    path: string
    opaquePath: bool
    query: Option<string>
    fragment: Option<string>
}

implement Record {
    func new() -> Record {
        Record {
            scheme: string.new(),
            username: string.new(),
            password: string.new(),
            host: None,
            port: None,
            path: string.new(),
            opaquePath: false,
            query: None,
            fragment: None,
        }
    }

    func includesCredentials(&self) -> bool {
        !self.username.isEmpty() || !self.password.isEmpty()
    }

    /// Whether this URL can't have a username, password or port.
    func cannotHaveCredentialsOrPort(&self) -> bool {
        match &self.host {
            None => true
            Some(HostValue.Empty) => true
            Some(_) => isFile(&self.scheme)
        }
    }

    /// The WHATWG "shorten a URL's path": drops the last segment, but
    /// keeps a `file:` URL's drive letter.
    func shortenPath(&mut self) {
        if isFile(&self.scheme) && segmentCount(&self.path) == 1
            && isNormalizedWindowsDriveLetter(&self.path.asBytes()[1..])
        {
            return
        }
        match self.path.rfind('/') {
            Some(i) => self.path.truncate(i)
            None => {}
        }
    }
}

func isFile(scheme: &string) -> bool { scheme == "file" }

/// http, https, ws, wss, ftp and file.
func isSpecialScheme(scheme: &string) -> bool {
    match scheme {
        "http" | "https" | "ws" | "wss" | "ftp" | "file" => true
        _ => false
    }
}

func defaultPort(scheme: &string) -> Option<uint16> {
    match scheme {
        "http" | "ws" => Some(80)
        "https" | "wss" => Some(443)
        "ftp" => Some(21)
        _ => None
    }
}

func segmentCount(path: &string) -> uint {
    var n: uint = 0
    for b in path.asBytes().iter() {
        if *b == b'/' {
            n += 1
        }
    }
    n
}

func isWindowsDriveLetter(b: &[uint8]) -> bool {
    b.len() == 2 && isAlpha(b[0]) && (b[1] == b':' || b[1] == b'|')
}

func isNormalizedWindowsDriveLetter(b: &[uint8]) -> bool {
    b.len() == 2 && isAlpha(b[0]) && b[1] == b':'
}

/// Whether `input[p..]` starts with a drive letter that ends there or is
/// followed by `/`, `\`, `?` or `#`.
func startsWithWindowsDriveLetter(input: &[uint8], p: uint) -> bool {
    let len = input.len()
    if p + 2 > len || !isWindowsDriveLetter(&input[p..p + 2]) {
        return false
    }
    if p + 2 == len {
        return true
    }
    let c = input[p + 2]
    c == b'/' || c == b'\\' || c == b'?' || c == b'#'
}

func isPercent2e(b: &[uint8], i: uint) -> bool {
    b[i] == b'%' && b[i + 1] == b'2' && (b[i + 2] == b'e' || b[i + 2] == b'E')
}

/// `.` or `%2e`, any case.
func isSingleDot(b: &[uint8]) -> bool {
    (b.len() == 1 && b[0] == b'.') || (b.len() == 3 && isPercent2e(b, 0))
}

/// `..`, `.%2e`, `%2e.` or `%2e%2e`, any case.
func isDoubleDot(b: &[uint8]) -> bool {
    match b.len() {
        2 => b[0] == b'.' && b[1] == b'.'
        4 => (b[0] == b'.' && isPercent2e(b, 1)) || (isPercent2e(b, 0) && b[3] == b'.')
        6 => isPercent2e(b, 0) && isPercent2e(b, 3)
        _ => false
    }
}

@derive(Clone, Copy, PartialEq, Eq, Debug)
enum State {
    SchemeStart
    Scheme
    NoScheme
    SpecialRelativeOrAuthority
    PathOrAuthority
    Relative
    RelativeSlash
    SpecialAuthoritySlashes
    SpecialAuthorityIgnoreSlashes
    Authority
    Host
    Port
    File
    FileSlash
    FileHost
    PathStart
    Path
    OpaquePath
    Query
    Fragment
}

/// Whether `c` ends the authority, host or port.
func endsAuthority(c: Option<uint8>, special: bool) -> bool {
    match c {
        None | Some(b'/') | Some(b'?') | Some(b'#') => true
        Some(b'\\') => special
        _ => false
    }
}

/// Parses `input` against an optional base, as the WHATWG basic URL parser does.
func parseWithBase(input: &string, base: Option<&Url>) -> Result<Url, ParseError> {
    let baseRecord = match base {
        Some(b) => Some(b.record())
        None => None
    }
    let bytes = input.asBytes()
    var start: uint = 0
    var end = bytes.len()
    while start < end && bytes[start] <= 0x20 {
        start += 1
    }
    while end > start && bytes[end - 1] <= 0x20 {
        end -= 1
    }
    var cleaned: Vec<uint8> = Vec.withCapacity(end - start)
    for b in bytes[start..end].iter() {
        if *b != 0x09 && *b != 0x0A && *b != 0x0D {
            cleaned.push(*b)
        }
    }
    var record = Record.new()
    run(&cleaned, &mut record, &baseRecord, State.SchemeStart, false)?
    serialize(&record)
}

/// Runs the path part of the parser over `input`, as the WHATWG pathname
/// setter does: `?` and `#` are path characters here, so they're encoded.
func setPath(record: &mut Record, input: &string) {
    var cleaned: Vec<uint8> = Vec.withCapacity(input.len())
    for b in input.asBytes().iter() {
        if *b != 0x09 && *b != 0x0A && *b != 0x0D {
            cleaned.push(*b)
        }
    }
    record.path.clear()
    // The path states never fail.
    let _ = run(&cleaned, record, &None, State.PathStart, true)
}

/// The WHATWG basic URL parser's state machine. `pathOnly` is the pathname
/// setter's state override, the only override `Url`'s builders need.
func run(
    input: &Vec<uint8>,
    url: &mut Record,
    base: &Option<Record>,
    initial: State,
    pathOnly: bool,
) -> Result<(), ParseError> {
    let len = input.len()
    var state = initial
    var buffer: Vec<uint8> = Vec.new()
    var special = isSpecialScheme(&url.scheme)
    var atSignSeen = false
    var insideBrackets = false
    var passwordTokenSeen = false
    var p: uint = 0
    loop {
        let c: Option<uint8> = if p < len { Some(input[p]) } else { None }
        // Where the pointer goes after this step: past c by default,
        // `p` to read c again in the new state.
        var next = p + 1
        match state {
            State.SchemeStart => {
                match c {
                    Some(b) if isAlpha(b) => {
                        buffer.push(lower(b))
                        state = State.Scheme
                    }
                    _ => {
                        state = State.NoScheme
                        next = p
                    }
                }
            }
            State.Scheme => {
                match c {
                    Some(b) if isAlpha(b) || isDigit(b) || b == b'+' || b == b'-' || b == b'.' => {
                        buffer.push(lower(b))
                    }
                    Some(b':') => {
                        url.scheme.clear()
                        pushAscii(&mut url.scheme, &buffer)
                        buffer.clear()
                        special = isSpecialScheme(&url.scheme)
                        let baseHasScheme = match base {
                            Some(b) => b.scheme == url.scheme
                            None => false
                        }
                        if isFile(&url.scheme) {
                            state = State.File
                        } else if special && baseHasScheme {
                            state = State.SpecialRelativeOrAuthority
                        } else if special {
                            state = State.SpecialAuthoritySlashes
                        } else if p + 1 < len && input[p + 1] == b'/' {
                            state = State.PathOrAuthority
                            next = p + 2
                        } else {
                            url.opaquePath = true
                            state = State.OpaquePath
                        }
                    }
                    _ => {
                        buffer.clear()
                        state = State.NoScheme
                        next = 0
                    }
                }
            }
            State.NoScheme => {
                let Some(b) = base else { return Err(ParseError.RelativeUrlWithoutBase) }
                if b.opaquePath {
                    if c != Some(b'#') {
                        return Err(ParseError.RelativeUrlWithoutBase)
                    }
                    url.scheme = b.scheme.clone()
                    special = isSpecialScheme(&url.scheme)
                    url.path = b.path.clone()
                    url.opaquePath = true
                    url.query = b.query.clone()
                    url.fragment = Some(string.new())
                    state = State.Fragment
                } else if !isFile(&b.scheme) {
                    state = State.Relative
                    next = p
                } else {
                    state = State.File
                    next = p
                }
            }
            State.SpecialRelativeOrAuthority => {
                if c == Some(b'/') && p + 1 < len && input[p + 1] == b'/' {
                    state = State.SpecialAuthorityIgnoreSlashes
                    next = p + 2
                } else {
                    state = State.Relative
                    next = p
                }
            }
            State.PathOrAuthority => {
                if c == Some(b'/') {
                    state = State.Authority
                } else {
                    state = State.Path
                    next = p
                }
            }
            State.Relative => {
                let Some(b) = base else { return Err(ParseError.RelativeUrlWithoutBase) }
                url.scheme = b.scheme.clone()
                special = isSpecialScheme(&url.scheme)
                if c == Some(b'/') || (special && c == Some(b'\\')) {
                    state = State.RelativeSlash
                } else {
                    url.username = b.username.clone()
                    url.password = b.password.clone()
                    url.host = b.host.clone()
                    url.port = b.port
                    url.path = b.path.clone()
                    url.query = b.query.clone()
                    if c == Some(b'?') {
                        url.query = Some(string.new())
                        state = State.Query
                    } else if c == Some(b'#') {
                        url.fragment = Some(string.new())
                        state = State.Fragment
                    } else if c.isSome() {
                        url.query = None
                        url.shortenPath()
                        state = State.Path
                        next = p
                    }
                }
            }
            State.RelativeSlash => {
                if special && (c == Some(b'/') || c == Some(b'\\')) {
                    state = State.SpecialAuthorityIgnoreSlashes
                } else if c == Some(b'/') {
                    state = State.Authority
                } else {
                    let Some(b) = base else { return Err(ParseError.RelativeUrlWithoutBase) }
                    url.username = b.username.clone()
                    url.password = b.password.clone()
                    url.host = b.host.clone()
                    url.port = b.port
                    state = State.Path
                    next = p
                }
            }
            State.SpecialAuthoritySlashes => {
                state = State.SpecialAuthorityIgnoreSlashes
                if c == Some(b'/') && p + 1 < len && input[p + 1] == b'/' {
                    next = p + 2
                } else {
                    next = p
                }
            }
            State.SpecialAuthorityIgnoreSlashes => {
                if c != Some(b'/') && c != Some(b'\\') {
                    state = State.Authority
                    next = p
                }
            }
            State.Authority => {
                if c == Some(b'@') {
                    if atSignSeen {
                        if passwordTokenSeen {
                            url.password.pushStr("%40")
                        } else {
                            url.username.pushStr("%40")
                        }
                    }
                    atSignSeen = true
                    for b in buffer.iter() {
                        if *b == b':' && !passwordTokenSeen {
                            passwordTokenSeen = true
                            continue
                        }
                        if passwordTokenSeen {
                            encodeByte(&mut url.password, *b, Set.Userinfo)
                        } else {
                            encodeByte(&mut url.username, *b, Set.Userinfo)
                        }
                    }
                    buffer.clear()
                } else if endsAuthority(c, special) {
                    if atSignSeen && buffer.isEmpty() {
                        return Err(ParseError.EmptyHost)
                    }
                    next = p - buffer.len()
                    buffer.clear()
                    state = State.Host
                } else {
                    buffer.push(c.unwrapOr(0))
                }
            }
            State.Host => {
                if c == Some(b':') && !insideBrackets {
                    if buffer.isEmpty() {
                        return Err(ParseError.EmptyHost)
                    }
                    url.host = Some(parseHost(&buffer, !special)?)
                    buffer.clear()
                    state = State.Port
                } else if endsAuthority(c, special) {
                    next = p
                    if special && buffer.isEmpty() {
                        return Err(ParseError.EmptyHost)
                    }
                    url.host = Some(parseHost(&buffer, !special)?)
                    buffer.clear()
                    state = State.PathStart
                } else {
                    let b = c.unwrapOr(0)
                    if b == b'[' {
                        insideBrackets = true
                    } else if b == b']' {
                        insideBrackets = false
                    }
                    buffer.push(b)
                }
            }
            State.Port => {
                match c {
                    Some(b) if isDigit(b) => buffer.push(b)
                    _ => {
                        if !endsAuthority(c, special) {
                            return Err(ParseError.InvalidPort)
                        }
                        if !buffer.isEmpty() {
                            var port: uint32 = 0
                            for d in buffer.iter() {
                                port = port * 10 + (*d - b'0') as uint32
                                if port > 65535 {
                                    return Err(ParseError.InvalidPort)
                                }
                            }
                            let port16 = port as uint16
                            url.port = if defaultPort(&url.scheme) == Some(port16) { None } else { Some(port16) }
                            buffer.clear()
                        }
                        state = State.PathStart
                        next = p
                    }
                }
            }
            State.File => {
                url.scheme.clear()
                url.scheme.pushStr("file")
                special = true
                url.host = Some(HostValue.Empty)
                let fileBase = match base {
                    Some(b) => if isFile(&b.scheme) { Some(b) } else { None }
                    None => None
                }
                if c == Some(b'/') || c == Some(b'\\') {
                    state = State.FileSlash
                } else if let Some(b) = fileBase {
                    url.host = b.host.clone()
                    url.path = b.path.clone()
                    url.query = b.query.clone()
                    if c == Some(b'?') {
                        url.query = Some(string.new())
                        state = State.Query
                    } else if c == Some(b'#') {
                        url.fragment = Some(string.new())
                        state = State.Fragment
                    } else if c.isSome() {
                        url.query = None
                        if !startsWithWindowsDriveLetter(input, p) {
                            url.shortenPath()
                        } else {
                            url.path.clear()
                        }
                        state = State.Path
                        next = p
                    }
                } else {
                    state = State.Path
                    next = p
                }
            }
            State.FileSlash => {
                if c == Some(b'/') || c == Some(b'\\') {
                    state = State.FileHost
                } else {
                    match base {
                        Some(b) => {
                            if isFile(&b.scheme) {
                                url.host = b.host.clone()
                                if !startsWithWindowsDriveLetter(input, p) && segmentCount(&b.path) >= 1 {
                                    let first = firstSegment(&b.path)
                                    if isNormalizedWindowsDriveLetter(first.asBytes()) {
                                        url.path.push('/')
                                        url.path.pushStr(first)
                                    }
                                }
                            }
                        }
                        None => {}
                    }
                    state = State.Path
                    next = p
                }
            }
            State.FileHost => {
                match c {
                    None | Some(b'/') | Some(b'\\') | Some(b'?') | Some(b'#') => {
                        next = p
                        if isWindowsDriveLetter(&buffer) {
                            // The drive letter quirk: the buffer stays, and
                            // the path state reads it as the first segment.
                            state = State.Path
                        } else if buffer.isEmpty() {
                            url.host = Some(HostValue.Empty)
                            state = State.PathStart
                        } else {
                            var host = parseHost(&buffer, false)?
                            if host.isLocalhost() {
                                host = HostValue.Empty
                            }
                            url.host = Some(host)
                            buffer.clear()
                            state = State.PathStart
                        }
                    }
                    Some(b) => buffer.push(b)
                }
            }
            State.PathStart => {
                if special {
                    state = State.Path
                    if c != Some(b'/') && c != Some(b'\\') {
                        next = p
                    }
                } else if !pathOnly && c == Some(b'?') {
                    url.query = Some(string.new())
                    state = State.Query
                } else if !pathOnly && c == Some(b'#') {
                    url.fragment = Some(string.new())
                    state = State.Fragment
                } else if c.isSome() {
                    state = State.Path
                    if c != Some(b'/') {
                        next = p
                    }
                } else if pathOnly && url.host.isNone() {
                    url.path.push('/')
                }
            }
            State.Path => {
                let slash = c == Some(b'/') || (special && c == Some(b'\\'))
                let ends = c.isNone() || slash || (!pathOnly && (c == Some(b'?') || c == Some(b'#')))
                if ends {
                    if isDoubleDot(&buffer) {
                        url.shortenPath()
                        if !slash {
                            url.path.push('/')
                        }
                    } else if isSingleDot(&buffer) {
                        if !slash {
                            url.path.push('/')
                        }
                    } else {
                        if isFile(&url.scheme) && url.path.isEmpty() && isWindowsDriveLetter(&buffer) {
                            buffer[1] = b':'
                        }
                        url.path.push('/')
                        pushAscii(&mut url.path, &buffer)
                    }
                    buffer.clear()
                    if c == Some(b'?') {
                        url.query = Some(string.new())
                        state = State.Query
                    } else if c == Some(b'#') {
                        url.fragment = Some(string.new())
                        state = State.Fragment
                    }
                } else {
                    encodeByteToVec(&mut buffer, c.unwrapOr(0), Set.Path)
                }
            }
            State.OpaquePath => {
                match c {
                    Some(b'?') => {
                        url.query = Some(string.new())
                        state = State.Query
                    }
                    Some(b'#') => {
                        url.fragment = Some(string.new())
                        state = State.Fragment
                    }
                    Some(b' ') => {
                        if p + 1 < len && (input[p + 1] == b'?' || input[p + 1] == b'#') {
                            url.path.pushStr("%20")
                        } else {
                            url.path.push(' ')
                        }
                    }
                    Some(b) => encodeByte(&mut url.path, b, Set.C0)
                    None => {}
                }
            }
            State.Query => {
                if c.isNone() || c == Some(b'#') {
                    let set = if special { Set.SpecialQuery } else { Set.Query }
                    match url.query.asMut() {
                        Some(q) => encodeInto(q, &buffer, set)
                        None => {}
                    }
                    buffer.clear()
                    if c == Some(b'#') {
                        url.fragment = Some(string.new())
                        state = State.Fragment
                    }
                } else {
                    buffer.push(c.unwrapOr(0))
                }
            }
            State.Fragment => {
                match c {
                    Some(b) => {
                        match url.fragment.asMut() {
                            Some(f) => encodeByte(f, b, Set.Fragment)
                            None => {}
                        }
                    }
                    None => {}
                }
            }
        }
        if next > len {
            break
        }
        p = next
    }
    Ok(())
}

/// The first segment of a list path (`/a/b` gives `a`).
func firstSegment(path: &string) -> &string {
    let rest = &path[1..]
    match rest.find('/') {
        Some(i) => &rest[..i]
        None => rest
    }
}

/// The WHATWG URL serializer, writing the offsets `Url` reads parts with.
func serialize(record: &Record) -> Result<Url, ParseError> {
    var text = string.withCapacity(record.scheme.len() + record.path.len() + 16)
    text.pushStr(&record.scheme)
    let schemeEnd = text.len()
    text.push(':')
    var usernameEnd = text.len()
    var hostStart = text.len()
    var hostEnd = text.len()
    var kind = HostKind.NoHost
    match &record.host {
        Some(host) => {
            text.pushStr("//")
            usernameEnd = text.len()
            if record.includesCredentials() {
                text.pushStr(&record.username)
                usernameEnd = text.len()
                if !record.password.isEmpty() {
                    text.push(':')
                    text.pushStr(&record.password)
                }
                text.push('@')
            }
            hostStart = text.len()
            host.writeTo(&mut text)
            hostEnd = text.len()
            match record.port {
                Some(port) => {
                    text.push(':')
                    pushDecimal(&mut text, port as uint32)
                }
                None => {}
            }
            kind = host.kind()
        }
        None => {
            // A path starting `//` with no host would read back as one.
            if !record.opaquePath && record.path.len() > 1 && record.path.asBytes()[1] == b'/' {
                text.pushStr("/.")
            }
        }
    }
    let pathStart = text.len()
    text.pushStr(&record.path)
    var queryStart: uint = 0
    match &record.query {
        Some(q) => {
            queryStart = text.len()
            text.push('?')
            text.pushStr(q)
        }
        None => {}
    }
    var fragmentStart: uint = 0
    match &record.fragment {
        Some(f) => {
            fragmentStart = text.len()
            text.push('#')
            text.pushStr(f)
        }
        None => {}
    }
    if text.len() > uint32.MAX as uint {
        return Err(ParseError.TooLong)
    }
    Ok(Url {
        text: text,
        schemeEnd: schemeEnd as uint32,
        usernameEnd: usernameEnd as uint32,
        hostStart: hostStart as uint32,
        hostEnd: hostEnd as uint32,
        pathStart: pathStart as uint32,
        queryStart: queryStart as uint32,
        fragmentStart: fragmentStart as uint32,
        port: record.port,
        hostKind: kind,
    })
}
