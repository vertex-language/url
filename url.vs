/// URLs, parsed the way browsers parse them.
///
/// `url` implements the WHATWG URL Standard, which browsers, Node, Deno,
/// Rust's `url` crate and Swift's WebURL follow, so a URL checked here is
/// the URL a browser or HTTP client will fetch. One type, `Url`, holds a
/// parsed URL; `QueryParams`, `Origin` and `Host` read its parts, and
/// `percentEncode` and `percentDecode` work on text outside a URL.
///
///     import { Url } from "url"
///
///     let api = Url.parse("https://api.example.com/v1/")?
///     let search = api.clone().joinPath("search")?.withQueryParam("q", "café & co")
///     assertEq(search.asStr(), "https://api.example.com/v1/search?q=caf%C3%A9+%26+co")
///     assertEq(&*search.queryParam("q").unwrap(), "café & co")
///
/// It does no I/O and depends only on std.
package url

import { Cow } from "borrow"
import { FromStr, Str, Split } from "str"
import { Debug, Display, Formatter, Result as FmtResult } from "fmt"
import { IpAddress, Host as NetHost, HostPort } from "net"
import { Path } from "path"

/// A URL, parsed by the WHATWG URL Standard.
///
/// It's stored as its serialization plus offsets, so reading a part is
/// slicing, and `Display` writes the text. `Eq`, `Ord` and `Hash` compare
/// the serialization, fragment included.
///
/// Builders (`with…`) take the URL and return the changed one. Values are
/// percent-encoded as the part they go in needs; a change the URL can't
/// take, such as a port on `file:` or a host on `mailto:`, is an error.
@derive(Clone, PartialEq, Eq, PartialOrd, Ord, Hash)
public struct Url {
    text: string
    schemeEnd: uint32
    usernameEnd: uint32
    hostStart: uint32
    hostEnd: uint32
    pathStart: uint32
    queryStart: uint32       // 0: no query
    fragmentStart: uint32    // 0: no fragment
    port: Option<uint16>
    hostKind: HostKind
}

implement Url {
    /// Parses an absolute URL. Leading and trailing spaces and controls
    /// are dropped, and tabs and newlines anywhere, as browsers do.
    public func parse(input: &string) -> Result<Url, ParseError> {
        parseWithBase(input, None)
    }

    /// Resolves `reference` against this URL, as a browser resolves a link
    /// on the page at this URL. An absolute `reference` stands alone.
    ///
    ///     let page = Url.parse("https://example.com/docs/intro")?
    ///     assertEq(page.resolve("../img/a.png")?.asStr(), "https://example.com/img/a.png")
    public func resolve(&self, reference: &string) -> Result<Url, ParseError> {
        parseWithBase(reference, Some(self))
    }

    /// A `file:` URL for an absolute path. A relative path is
    /// `RelativeUrlWithoutBase`.
    public func fromFilePath(path: &Path) -> Result<Url, ParseError> {
        if !path.isAbsolute() {
            return Err(ParseError.RelativeUrlWithoutBase)
        }
        var text = string.withCapacity(path.asStr().len() + 8)
        text.pushStr("file://")
        // Each segment is encoded whole: `%` and `\` in a file name are
        // characters, not escapes or separators.
        for b in path.asStr().asBytes().iter() {
            if *b == b'/' {
                text.push('/')
            } else {
                encodeByte(&mut text, *b, Set.Segment)
            }
        }
        Url.parse(&text)
    }

    /// The whole URL.
    public func asStr(&self) -> &string { &self.text }

    public func intoString(self) -> string { self.text }

    /// `https`: lowercase, without the `:`.
    public func scheme(&self) -> &string { &self.text[..self.schemeEnd as uint] }

    /// Whether the scheme is http, https, ws, wss, ftp or file, which the
    /// standard parses with hosts, default ports and `\` as `/`.
    public func isSpecial(&self) -> bool { isSpecialScheme(self.scheme()) }

    /// Whether there's a host, even an empty one (`file:///`).
    public func hasHost(&self) -> bool { self.hostKind != HostKind.NoHost }

    /// The username, percent-encoded, or `""` when there's none.
    public func username(&self) -> &string {
        let start = self.schemeEnd as uint + 3
        if self.hasHost() && self.usernameEnd as uint > start {
            &self.text[start..self.usernameEnd as uint]
        } else {
            ""
        }
    }

    /// The password, percent-encoded.
    public func password(&self) -> Option<&string> {
        let end = self.usernameEnd as uint
        if self.hasHost() && end < self.hostStart as uint && self.text.asBytes()[end] == b':' {
            Some(&self.text[end + 1..self.hostStart as uint - 1])
        } else {
            None
        }
    }

    /// The host, typed. `None` for a URL without one (`mailto:`).
    public func host<a>(&a self) -> Option<Host<a>> {
        let text = self.hostText()
        match self.hostKind {
            HostKind.NoHost => None
            HostKind.Domain => Some(Host.Domain(text))
            HostKind.Opaque => Some(Host.Opaque(text))
            HostKind.Empty => Some(Host.Empty)
            HostKind.Ipv4 | HostKind.Ipv6 => Some(Host.Ip(self.ipAddress()))
        }
    }

    /// The host as serialized: `example.com`, `10.0.0.1`, `[::1]`.
    public func hostStr(&self) -> Option<&string> {
        if self.hasHost() { Some(self.hostText()) } else { None }
    }

    /// The port, or `None` when there's none or it's the scheme's default.
    public func port(&self) -> Option<uint16> { self.port }

    /// The port, or the scheme's default: `https://example.com` gives 443.
    public func portOrDefault(&self) -> Option<uint16> {
        match self.port {
            Some(p) => Some(p)
            None => defaultPort(self.scheme())
        }
    }

    /// `host[:port]`, never with a username or password: what goes in a
    /// `Host` header.
    public func authority(&self) -> Option<&string> {
        if self.hasHost() {
            Some(&self.text[self.hostStart as uint..self.pathStart as uint])
        } else {
            None
        }
    }

    /// The path, percent-encoded: `/a/b%20c`. An opaque path is everything
    /// between the scheme's `:` and the query or fragment.
    public func path(&self) -> &string {
        &self.text[self.pathStart as uint..self.pathEnd()]
    }

    /// The path's segments, still percent-encoded, or `None` for an opaque path.
    ///
    ///     let segments: Vec<&string> = url.pathSegments().unwrap().collect()
    public func pathSegments<a>(&a self) -> Option<Split<a, char>> {
        if self.hasOpaquePath() {
            return None
        }
        let path = self.path()
        if path.isEmpty() {
            Some(path.split('/'))
        } else {
            Some(path[1..].split('/'))
        }
    }

    /// Whether the path is opaque, as in `mailto:`, `data:` and `urn:`
    /// URLs: one string rather than segments.
    public func hasOpaquePath(&self) -> bool {
        !self.hasHost() && !self.path().startsWith("/")
    }

    /// The query, raw, without the `?`.
    public func query(&self) -> Option<&string> {
        if self.queryStart == 0 {
            return None
        }
        let end = if self.fragmentStart != 0 { self.fragmentStart as uint } else { self.text.len() }
        Some(&self.text[self.queryStart as uint + 1..end])
    }

    /// The first value of the query parameter `name`, decoded. Borrowed
    /// when there was nothing to decode.
    public func queryParam<a>(&a self, name: &string) -> Option<Cow<a, Str>> {
        let query = self.query()?
        for pair in QueryScanner.new(query) {
            let pairName: &string = &pair.0
            if pairName == name {
                return Some(pair.1)
            }
        }
        None
    }

    /// Every query parameter, decoded.
    public func queryParams(&self) -> QueryParams {
        match self.query() {
            Some(q) => QueryParams.parse(q)
            None => QueryParams.new()
        }
    }

    /// The fragment, raw, without the `#`.
    public func fragment(&self) -> Option<&string> {
        if self.fragmentStart == 0 {
            None
        } else {
            Some(&self.text[self.fragmentStart as uint + 1..])
        }
    }

    /// The origin, for same-origin checks.
    public func origin(&self) -> Origin {
        let scheme = self.scheme()
        match scheme {
            "http" | "https" | "ws" | "wss" | "ftp" => {
                Origin.Tuple(
                    scheme.toString(),
                    self.hostText().toString(),
                    self.portOrDefault().unwrapOr(0),
                )
            }
            "blob" => {
                match Url.parse(self.path()) {
                    Ok(inner) => {
                        if inner.scheme() == "http" || inner.scheme() == "https" {
                            inner.origin()
                        } else {
                            Origin.Opaque(OpaqueOrigin.new())
                        }
                    }
                    Err(_) => Origin.Opaque(OpaqueOrigin.new())
                }
            }
            _ => Origin.Opaque(OpaqueOrigin.new())
        }
    }

    /// The host and port to connect to, with the default port filled in,
    /// for `net` and `tls`. `None` without a host, with an empty host, or
    /// with no port and no default.
    public func hostPort(&self) -> Option<HostPort> {
        let port = self.portOrDefault()?
        let host = match self.hostKind {
            HostKind.Domain | HostKind.Opaque => NetHost.Name(self.hostText().toString())
            HostKind.Ipv4 | HostKind.Ipv6 => NetHost.Ip(self.ipAddress())
            _ => return None
        }
        Some(HostPort.new(host, port))
    }

    /// The path of a `file:` URL with an empty host, decoded. `None` for
    /// other schemes, for a host (a UNC path isn't a Unix path), and for a
    /// path that decodes to a NUL byte or to bytes that aren't UTF-8.
    public func toFilePath(&self) -> Option<Path> {
        if self.scheme() != "file" || self.hostKind != HostKind.Empty {
            return None
        }
        let bytes = percentDecodeBytes(self.path())
        for b in bytes.iter() {
            if *b == 0 {
                return None
            }
        }
        let decoded = match percentDecode(self.path()) {
            Ok(s) => s
            Err(_) => return None
        }
        let text: &string = &decoded
        Some(Path.from(text))
    }

    // Building.

    /// Changes the scheme. Changing between a special scheme (http, https,
    /// ws, wss, ftp, file) and any other is `InvalidScheme`, as in browsers.
    public func withScheme(self, scheme: &string) -> Result<Url, ParseError> {
        let bytes = scheme.asBytes()
        if bytes.isEmpty() || !isAlpha(bytes[0]) {
            return Err(ParseError.InvalidScheme)
        }
        var lowered = string.withCapacity(bytes.len())
        for b in bytes.iter() {
            if !(isAlpha(*b) || isDigit(*b) || *b == b'+' || *b == b'-' || *b == b'.') {
                return Err(ParseError.InvalidScheme)
            }
            lowered.push(lower(*b) as char)
        }
        if isSpecialScheme(&lowered) != self.isSpecial() {
            return Err(ParseError.InvalidScheme)
        }
        var record = self.record()
        if isFile(&lowered) {
            if record.includesCredentials() {
                return Err(ParseError.CannotHaveCredentials)
            }
            if record.port.isSome() {
                return Err(ParseError.CannotHavePort)
            }
        }
        if isFile(&record.scheme) && record.host == Some(HostValue.Empty) && !isFile(&lowered) {
            return Err(ParseError.EmptyHost)
        }
        if record.port.isSome() && record.port == defaultPort(&lowered) {
            record.port = None
        }
        record.scheme = lowered
        serialize(&record)
    }

    /// Changes the host: a domain, an IPv4 address in any form, or an IPv6
    /// address in `[…]`. A port doesn't belong here: `withPort` sets it.
    public func withHost(self, host: &string) -> Result<Url, ParseError> {
        if self.hasOpaquePath() {
            return Err(ParseError.CannotHaveHost)
        }
        var record = self.record()
        let special = self.isSpecial()
        let bytes = host.asBytes()
        let value = if bytes.isEmpty() {
            if (special && !isFile(&record.scheme)) || record.includesCredentials() || record.port.isSome() {
                return Err(ParseError.EmptyHost)
            }
            HostValue.Empty
        } else {
            var parsed = parseHost(bytes, !special)?
            if isFile(&record.scheme) && parsed.isLocalhost() {
                parsed = HostValue.Empty
            }
            parsed
        }
        record.host = Some(value)
        serialize(&record)
    }

    /// Sets the port. The scheme's default port leaves the URL without one.
    public func withPort(self, port: uint16) -> Result<Url, ParseError> {
        var record = self.record()
        if record.cannotHaveCredentialsOrPort() {
            return Err(ParseError.CannotHavePort)
        }
        record.port = if defaultPort(&record.scheme) == Some(port) { None } else { Some(port) }
        serialize(&record)
    }

    public func withoutPort(self) -> Url {
        if self.port.isNone() {
            return self
        }
        var record = self.record()
        record.port = None
        build(&record)
    }

    /// Sets the username, percent-encoding it.
    public func withUsername(self, name: &string) -> Result<Url, ParseError> {
        var record = self.record()
        if record.cannotHaveCredentialsOrPort() {
            return Err(ParseError.CannotHaveCredentials)
        }
        record.username.clear()
        encodeInto(&mut record.username, name.asBytes(), Set.Userinfo)
        serialize(&record)
    }

    /// Sets the password, percent-encoding it.
    public func withPassword(self, password: &string) -> Result<Url, ParseError> {
        var record = self.record()
        if record.cannotHaveCredentialsOrPort() {
            return Err(ParseError.CannotHaveCredentials)
        }
        record.password.clear()
        encodeInto(&mut record.password, password.asBytes(), Set.Userinfo)
        serialize(&record)
    }

    /// Drops the username and password, as before logging a URL.
    public func withoutCredentials(self) -> Url {
        if self.usernameEnd == self.hostStart {
            return self
        }
        var record = self.record()
        record.username.clear()
        record.password.clear()
        build(&record)
    }

    /// Replaces the path. `/` separates segments, `.` and `..` segments are
    /// resolved, and `?` and `#` are encoded as part of the path. On a URL
    /// with an opaque path, the text replaces the opaque path.
    public func withPath(self, path: &string) -> Url {
        var record = self.record()
        if record.opaquePath {
            record.path.clear()
            for b in path.asBytes().iter() {
                if *b == b'?' || *b == b'#' {
                    encodeByte(&mut record.path, *b, Set.Component)
                } else {
                    encodeByte(&mut record.path, *b, Set.C0)
                }
            }
        } else {
            setPath(&mut record, path)
        }
        build(&record)
    }

    /// Adds one segment to the path, encoding every `/`, `\`, `?`, `#` and
    /// `%` in it, so a value can't climb out of the path it's put in. A
    /// trailing slash is filled rather than kept: `/v1/` and `/v1` both
    /// give `/v1/users`. `.` and `..` are `DotSegment`.
    ///
    ///     let user = api.clone().joinPath("users")?.joinPath(id)?
    public func joinPath(self, segment: &string) -> Result<Url, ParseError> {
        if self.hasOpaquePath() {
            return Err(ParseError.OpaquePath)
        }
        if segment == "." || segment == ".." {
            return Err(ParseError.DotSegment)
        }
        var record = self.record()
        if !record.path.endsWith("/") {
            record.path.push('/')
        }
        encodeInto(&mut record.path, segment.asBytes(), Set.Segment)
        serialize(&record)
    }

    /// Replaces the query with `query`, raw, encoding only what a query
    /// can't hold. `withQuery("")` leaves an empty query (`?`).
    public func withQuery(self, query: &string) -> Url {
        var record = self.record()
        let set = if self.isSpecial() { Set.SpecialQuery } else { Set.Query }
        var q = string.withCapacity(query.len())
        encodeInto(&mut q, query.asBytes(), set)
        record.query = Some(q)
        build(&record)
    }

    public func withoutQuery(self) -> Url {
        if self.queryStart == 0 {
            return self
        }
        var record = self.record()
        record.query = None
        build(&record)
    }

    /// Sets the query parameter `name` to `value`: the first pair named
    /// `name` keeps its place, and the others go. The rest of the query is
    /// kept as written.
    public func withQueryParam(self, name: &string, value: &string) -> Url {
        var out = string.new()
        var replaced = false
        match self.query() {
            Some(query) => {
                for raw in query.split('&') {
                    if raw.isEmpty() {
                        continue
                    }
                    if rawPairHasName(raw, name) {
                        if !replaced {
                            appendFormPair(&mut out, name, value)
                            replaced = true
                        }
                        continue
                    }
                    if !out.isEmpty() {
                        out.push('&')
                    }
                    out.pushStr(raw)
                }
            }
            None => {}
        }
        if !replaced {
            appendFormPair(&mut out, name, value)
        }
        var record = self.record()
        record.query = Some(out)
        build(&record)
    }

    /// Adds a query parameter on the end, whatever is already there.
    public func withAppendedQueryParam(self, name: &string, value: &string) -> Url {
        var out = match self.query() {
            Some(q) => q.toString()
            None => string.new()
        }
        appendFormPair(&mut out, name, value)
        var record = self.record()
        record.query = Some(out)
        build(&record)
    }

    /// Removes every query parameter named `name`. The rest of the query is
    /// kept as written, and a query left empty goes.
    public func withoutQueryParam(self, name: &string) -> Url {
        let Some(query) = self.query() else { return self }
        var out = string.new()
        var removed = false
        for raw in query.split('&') {
            if raw.isEmpty() {
                continue
            }
            if rawPairHasName(raw, name) {
                removed = true
                continue
            }
            if !out.isEmpty() {
                out.push('&')
            }
            out.pushStr(raw)
        }
        if !removed {
            return self
        }
        var record = self.record()
        record.query = if out.isEmpty() { None } else { Some(out) }
        build(&record)
    }

    /// Replaces the query with `params`, form-encoded. Empty `params`
    /// leave no query.
    public func withQueryParams(self, params: &QueryParams) -> Url {
        var record = self.record()
        record.query = if params.isEmpty() { None } else { Some(params.toString()) }
        build(&record)
    }

    /// Sets the fragment, percent-encoding what a fragment can't hold.
    public func withFragment(self, fragment: &string) -> Url {
        var record = self.record()
        var f = string.withCapacity(fragment.len())
        encodeInto(&mut f, fragment.asBytes(), Set.Fragment)
        record.fragment = Some(f)
        build(&record)
    }

    public func withoutFragment(self) -> Url {
        if self.fragmentStart == 0 {
            return self
        }
        var text = self.text
        text.truncate(self.fragmentStart as uint)
        Url {
            text: text,
            schemeEnd: self.schemeEnd,
            usernameEnd: self.usernameEnd,
            hostStart: self.hostStart,
            hostEnd: self.hostEnd,
            pathStart: self.pathStart,
            queryStart: self.queryStart,
            fragmentStart: 0,
            port: self.port,
            hostKind: self.hostKind,
        }
    }

    // Internal.

    func hostText(&self) -> &string {
        &self.text[self.hostStart as uint..self.hostEnd as uint]
    }

    func pathEnd(&self) -> uint {
        if self.queryStart != 0 {
            self.queryStart as uint
        } else if self.fragmentStart != 0 {
            self.fragmentStart as uint
        } else {
            self.text.len()
        }
    }

    /// The address of an IPv4 or IPv6 host, read back from its canonical text.
    func ipAddress(&self) -> IpAddress {
        let text = self.hostText().asBytes()
        if self.hostKind == HostKind.Ipv6 {
            ipv6Address(parseIpv6(&text[1..text.len() - 1]).unwrapOr([0, 0, 0, 0, 0, 0, 0, 0]))
        } else {
            ipv4Address(parseIpv4(text).unwrapOr(0))
        }
    }

    /// Takes this URL apart for the parser or a builder.
    func record(&self) -> Record {
        let text = self.hostText()
        let host = match self.hostKind {
            HostKind.NoHost => None
            HostKind.Domain => Some(HostValue.Domain(text.toString()))
            HostKind.Opaque => Some(HostValue.Opaque(text.toString()))
            HostKind.Empty => Some(HostValue.Empty)
            HostKind.Ipv4 => Some(HostValue.Ipv4(parseIpv4(text.asBytes()).unwrapOr(0)))
            HostKind.Ipv6 => {
                let bytes = text.asBytes()
                Some(HostValue.Ipv6(parseIpv6(&bytes[1..bytes.len() - 1]).unwrapOr([0, 0, 0, 0, 0, 0, 0, 0])))
            }
        }
        Record {
            scheme: self.scheme().toString(),
            username: self.username().toString(),
            password: self.password().unwrapOr("").toString(),
            host: host,
            port: self.port,
            path: self.path().toString(),
            opaquePath: self.hasOpaquePath(),
            query: match self.query() { Some(q) => Some(q.toString()); None => None },
            fragment: match self.fragment() { Some(f) => Some(f.toString()); None => None },
        }
    }
}

/// Serializes a builder's record. Only a URL over 4 GiB fails, and a
/// builder that can't return an error panics then.
func build(record: &Record) -> Url {
    match serialize(record) {
        Ok(url) => url
        Err(_) => panic("url: URL longer than 4 GiB")
    }
}

/// Whether the raw `name=value` pair `raw` decodes to the name `name`.
func rawPairHasName(raw: &string, name: &string) -> bool {
    let (rawName, _) = splitOnce(raw, '=')
    let decoded = formDecode(rawName)
    let decodedName: &string = &decoded
    decodedName == name
}

implement FromStr for Url {
    type Err = ParseError
    func fromStr(s: &string) -> Result<Url, ParseError> {
        Url.parse(s)
    }
}

/// The whole URL.
implement Display for Url {
    func fmt(&self, f: &mut Formatter) -> FmtResult {
        f.writeStr(&self.text)
    }
}

/// The whole URL, quoted, with the password as `***`.
implement Debug for Url {
    func fmt(&self, f: &mut Formatter) -> FmtResult {
        match self.password() {
            Some(_) => {
                var masked = string.withCapacity(self.text.len())
                masked.pushStr(&self.text[..self.usernameEnd as uint + 1])
                masked.pushStr("***")
                masked.pushStr(&self.text[self.hostStart as uint - 1..])
                write(f, "{:?}", masked)
            }
            None => write(f, "{:?}", self.text)
        }
    }
}

/// What functions that take a URL accept: `&string`, `string`, `Url` and
/// `&Url`. `http.get("https://…")` and `http.get(url)` both work.
public trait IntoUrl {
    func intoUrl(self) -> Result<Url, ParseError>
}

implement<a> IntoUrl for &a string {
    func intoUrl(self) -> Result<Url, ParseError> { Url.parse(self) }
}

implement IntoUrl for string {
    func intoUrl(self) -> Result<Url, ParseError> { Url.parse(&self) }
}

implement IntoUrl for Url {
    func intoUrl(self) -> Result<Url, ParseError> { Ok(self) }
}

implement<a> IntoUrl for &a Url {
    func intoUrl(self) -> Result<Url, ParseError> { Ok(self.clone()) }
}
