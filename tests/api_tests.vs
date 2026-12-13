// Reading a URL's parts, building on it, and the types around it.
package url_tests

import { Url, Host, Origin, QueryParams, ParseError, EncodeSet, IntoUrl, QueryScanner } from "url"
import { percentEncode, percentDecode, percentDecodeBytes } from "url"
import { IpAddress, Ipv4Address, Ipv6Address } from "net"
import { Path } from "path"

func url(s: &string) -> Url { Url.parse(s).unwrap() }

@test
func readingParts() {
    let u = url("https://user:secret@Example.COM:8443/a/b%20c?x=1&y=2#frag")
    assertEq(u.scheme(), "https")
    assertEq(u.username(), "user")
    assertEq(u.password(), Some("secret"))
    assertEq(u.hostStr(), Some("example.com"))
    assertEq(u.host(), Some(Host.Domain("example.com")))
    assertEq(u.port(), Some(8443))
    assertEq(u.portOrDefault(), Some(8443))
    assertEq(u.authority(), Some("example.com:8443"))
    assertEq(u.path(), "/a/b%20c")
    assertEq(u.query(), Some("x=1&y=2"))
    assertEq(u.fragment(), Some("frag"))
    assert(u.isSpecial())
    assert(!u.hasOpaquePath())
    let segments: Vec<&string> = u.pathSegments().unwrap().collect()
    assertEq(segments, vec["a", "b%20c"])
}

@test
func partsThatAreAbsent() {
    let u = url("http://example.com")
    assertEq(u.username(), "")
    assertEq(u.password(), None)
    assertEq(u.port(), None)
    assertEq(u.portOrDefault(), Some(80))
    assertEq(u.path(), "/")
    assertEq(u.query(), None)
    assertEq(u.fragment(), None)
    let e = url("http://example.com/?#")
    assertEq(e.query(), Some(""))
    assertEq(e.fragment(), Some(""))
    let m = url("mailto:a@b.test")
    assertEq(m.host(), None)
    assertEq(m.authority(), None)
    assert(m.pathSegments().isNone())
    assertEq(m.portOrDefault(), None)
}

@test
func typedHosts() {
    assertEq(url("http://10.0.0.1/").host(), Some(Host.Ip(IpAddress.V4(Ipv4Address.new(10, 0, 0, 1)))))
    assertEq(url("http://0x7f.1/").host(), Some(Host.Ip(IpAddress.V4(Ipv4Address.new(127, 0, 0, 1)))))
    let v6 = Ipv6Address.fromSegments([0x2001, 0xdb8, 0, 0, 0, 0, 0, 1])
    assertEq(url("http://[2001:db8::1]/").host(), Some(Host.Ip(IpAddress.V6(v6))))
    assertEq(url("http://[2001:db8::1]/").hostStr(), Some("[2001:db8::1]"))
    assertEq(url("ssh://Git.Example/").host(), Some(Host.Opaque("Git.Example")))
    assertEq(url("file:///etc").host(), Some(Host.Empty))
}

@test
func hostPortForConnecting() {
    assertEq(url("https://example.com/").hostPort().unwrap().toString(), "example.com:443")
    assertEq(url("http://[::1]:8080/").hostPort().unwrap().toString(), "[::1]:8080")
    assertEq(url("ws://127.1/").hostPort().unwrap().toString(), "127.0.0.1:80")
    assert(url("foo://host/").hostPort().isNone())
    assertEq(url("foo://host:9/").hostPort().unwrap().toString(), "host:9")
    assert(url("file:///etc").hostPort().isNone())
    assert(url("mailto:a@b.test").hostPort().isNone())
}

@test
func queryParamsDecode() {
    let u = url("https://example.com/search?q=caf%C3%A9+au+lait&tag=a&tag=b&empty=&flag")
    assertEq(&*u.queryParam("q").unwrap(), "café au lait")
    assertEq(&*u.queryParam("tag").unwrap(), "a")
    assertEq(&*u.queryParam("empty").unwrap(), "")
    assertEq(&*u.queryParam("flag").unwrap(), "")
    assert(u.queryParam("missing").isNone())
    assert(u.queryParam("tag").unwrap().isBorrowed())
    let params = u.queryParams()
    assertEq(params.len(), 5)
    assertEq(params.getAll("tag"), vec["a", "b"])
    assert(url("https://example.com/").queryParam("q").isNone())
}

@test
func queryParamsType() {
    var params = QueryParams.parse("?b=2&a=1&b=3&%zz=%F0")
    assertEq(params.get("b"), Some("2"))
    assertEq(params.get("%zz"), Some("\u{FFFD}"))
    params.insert("b", "x y")
    assertEq(params.getAll("b"), vec["x y"])
    params.append("c", "&=")
    params.remove("%zz")
    assertEq(params.toString(), "b=x+y&a=1&c=%26%3D")
    params.sort()
    assertEq(params.toString(), "a=1&b=x+y&c=%26%3D")
    assert(params.containsKey("a"))
    assert(!params.containsKey("z"))
    let names: Vec<&string> = params.iter().map(func(pair) { pair.0 }).collect()
    assertEq(names, vec["a", "b", "c"])
    let collected: QueryParams = vec[("k", "v"), ("k", "w")].intoIter().collect()
    assertEq(collected.toString(), "k=v&k=w")
    assert(QueryParams.parse("&&").isEmpty())
    assertEq(QueryParams.parse("a=b=c").get("a"), Some("b=c"))
    assertEq(QueryParams.new().toString(), "")
}

@test
func formEncodingLeavesOnlyTheSafeCharacters() {
    var params = QueryParams.new()
    params.append("k", "*-._ !'()~é+/")
    assertEq(params.toString(), "k=*-._+%21%27%28%29%7E%C3%A9%2B%2F")
}

@test
func queryScannerBorrows() {
    var pairs: Vec<(string, string)> = Vec.new()
    for pair in QueryScanner.new("a=1&&b=x+y&c") {
        pairs.push((pair.0.intoOwned(), pair.1.intoOwned()))
    }
    assertEq(pairs.len(), 3)
    assertEq(pairs[1].1, "x y")
    assertEq(pairs[2].0, "c")
}

@test
func origins() {
    let a = url("https://example.com/a").origin()
    let b = url("https://EXAMPLE.com:443/b?q").origin()
    assertEq(a, b)
    assertEq(a.toString(), "https://example.com")
    assertEq(url("http://example.com:8080/").origin().toString(), "http://example.com:8080")
    assert(url("http://example.com/").origin() != url("https://example.com/").origin())
    assertEq(url("blob:https://example.com/uuid").origin(), a)
    let opaque = url("data:text/plain,x").origin()
    assert(opaque.isOpaque())
    assertEq(opaque.toString(), "null")
    assertEq(opaque.clone(), opaque)
    assert(url("data:text/plain,x").origin() != opaque)
    assert(url("file:///etc").origin().isOpaque())
    match a {
        Origin.Tuple(scheme, host, port) => {
            assertEq(scheme, "https")
            assertEq(host, "example.com")
            assertEq(port, 443)
        }
        Origin.Opaque(_) => panic("expected a tuple origin")
    }
}

@test
func buildingAnApiCall() {
    let api = url("https://api.example.com/v1/")
    let search = api.clone().joinPath("search").unwrap().withQueryParam("q", "café & co")
    assertEq(search.asStr(), "https://api.example.com/v1/search?q=caf%C3%A9+%26+co")
    assertEq(&*search.queryParam("q").unwrap(), "café & co")
    let user = api.joinPath("users").unwrap().joinPath("a/../b?c#d").unwrap()
    assertEq(user.asStr(), "https://api.example.com/v1/users/a%2F..%2Fb%3Fc%23d")
}

@test
func joinPath() {
    assertEq(url("https://h/v1").joinPath("x").unwrap().asStr(), "https://h/v1/x")
    assertEq(url("https://h/v1/").joinPath("x").unwrap().asStr(), "https://h/v1/x")
    assertEq(url("https://h").joinPath("x").unwrap().asStr(), "https://h/x")
    assertEq(url("https://h/a?q#f").joinPath("x").unwrap().asStr(), "https://h/a/x?q#f")
    assertEq(url("https://h/a").joinPath("100%").unwrap().asStr(), "https://h/a/100%25")
    assertEq(url("https://h/a").joinPath("%2e%2e").unwrap().asStr(), "https://h/a/%252e%252e")
    assertEq(url("https://h/a").joinPath("a\\b").unwrap().asStr(), "https://h/a/a%5Cb")
    assertEq(url("foo://h").joinPath("x").unwrap().asStr(), "foo://h/x")
    assertEq(url("https://h/a").joinPath(".").unwrapErr(), ParseError.DotSegment)
    assertEq(url("https://h/a").joinPath("..").unwrapErr(), ParseError.DotSegment)
    assertEq(url("mailto:a@b.test").joinPath("x").unwrapErr(), ParseError.OpaquePath)
}

@test
func buildersForTheAuthority() {
    let u = url("http://example.com/p")
    assertEq(u.clone().withScheme("HTTPS").unwrap().asStr(), "https://example.com/p")
    assertEq(u.clone().withScheme("foo").unwrapErr(), ParseError.InvalidScheme)
    assertEq(u.clone().withScheme("1x").unwrapErr(), ParseError.InvalidScheme)
    assertEq(url("http://h:443/").withScheme("https").unwrap().asStr(), "https://h/")
    assertEq(url("foo://h/").withScheme("bar").unwrap().asStr(), "bar://h/")
    assertEq(url("file:///etc").withScheme("http").unwrapErr(), ParseError.EmptyHost)
    assertEq(url("http://u@h/").withScheme("file").unwrapErr(), ParseError.CannotHaveCredentials)

    assertEq(u.clone().withHost("EXAMPLE.org").unwrap().asStr(), "http://example.org/p")
    assertEq(u.clone().withHost("0x7f.1").unwrap().asStr(), "http://127.0.0.1/p")
    assertEq(u.clone().withHost("[::1]").unwrap().asStr(), "http://[::1]/p")
    assertEq(u.clone().withHost("").unwrapErr(), ParseError.EmptyHost)
    assertEq(u.clone().withHost("a b").unwrapErr(), ParseError.InvalidDomainCharacter)
    assertEq(u.clone().withHost("h:80").unwrapErr(), ParseError.InvalidDomainCharacter)
    assertEq(url("mailto:a@b.test").withHost("h").unwrapErr(), ParseError.CannotHaveHost)
    assertEq(url("file:///etc").withHost("localhost").unwrap().asStr(), "file:///etc")
    assertEq(url("file:///etc").withHost("server").unwrap().asStr(), "file://server/etc")
    assertEq(url("foo:/a").withHost("h").unwrap().asStr(), "foo://h/a")

    assertEq(u.clone().withPort(8080).unwrap().asStr(), "http://example.com:8080/p")
    assertEq(url("http://h:8080/").withPort(80).unwrap().asStr(), "http://h/")
    assertEq(url("http://h:8080/").withoutPort().asStr(), "http://h/")
    assertEq(url("file:///etc").withPort(1).unwrapErr(), ParseError.CannotHavePort)
    assertEq(url("foo:/a").withPort(1).unwrapErr(), ParseError.CannotHavePort)

    let creds = u.clone().withUsername("a b").unwrap().withPassword("p@ss:w").unwrap()
    assertEq(creds.asStr(), "http://a%20b:p%40ss%3Aw@example.com/p")
    assertEq(creds.username(), "a%20b")
    assertEq(creds.password(), Some("p%40ss%3Aw"))
    assertEq(creds.withoutCredentials().asStr(), "http://example.com/p")
    assertEq(url("http://u@h/").withPassword("").unwrap().asStr(), "http://u@h/")
    assertEq(url("http://u:p@h/").withUsername("").unwrap().asStr(), "http://:p@h/")
    assertEq(url("file:///etc").withUsername("u").unwrapErr(), ParseError.CannotHaveCredentials)
}

@test
func buildersForPathQueryAndFragment() {
    let u = url("https://h/a/b?q=1#f")
    assertEq(u.clone().withPath("/x y/./z/../w").asStr(), "https://h/x%20y/w?q=1#f")
    assertEq(u.clone().withPath("rel").asStr(), "https://h/rel?q=1#f")
    assertEq(u.clone().withPath("").asStr(), "https://h/?q=1#f")
    assertEq(u.clone().withPath("/a?b#c").asStr(), "https://h/a%3Fb%23c?q=1#f")
    assertEq(u.clone().withPath("\\x\\y").asStr(), "https://h/x/y?q=1#f")
    assertEq(url("foo://h/a").withPath("").asStr(), "foo://h")
    assertEq(url("foo:/a").withPath("//x").asStr(), "foo:/.//x")
    assertEq(url("mailto:a@b.test").withPath("c@d.test?x").asStr(), "mailto:c@d.test%3Fx")

    assertEq(u.clone().withQuery("a b#'").asStr(), "https://h/a/b?a%20b%23%27#f")
    assertEq(url("foo://h/").withQuery("'").asStr(), "foo://h/?'")
    assertEq(u.clone().withQuery("").asStr(), "https://h/a/b?#f")
    assertEq(u.clone().withoutQuery().asStr(), "https://h/a/b#f")

    assertEq(u.clone().withFragment("a b`").asStr(), "https://h/a/b?q=1#a%20b%60")
    assertEq(u.clone().withoutFragment().asStr(), "https://h/a/b?q=1")
    assertEq(u.clone().withoutFragment().fragment(), None)
    assertEq(u.clone().withoutFragment(), url("https://h/a/b?q=1"))
}

@test
func queryParamBuilders() {
    let u = url("https://h/?keep=%41&x=1&x=2&last")
    assertEq(u.clone().withQueryParam("x", "3").asStr(), "https://h/?keep=%41&x=3&last")
    assertEq(u.clone().withQueryParam("new", "a b").asStr(), "https://h/?keep=%41&x=1&x=2&last&new=a+b")
    assertEq(u.clone().withAppendedQueryParam("x", "3").asStr(), "https://h/?keep=%41&x=1&x=2&last&x=3")
    assertEq(u.clone().withoutQueryParam("x").asStr(), "https://h/?keep=%41&last")
    assertEq(u.clone().withoutQueryParam("absent"), u)
    assertEq(url("https://h/?x=1").withoutQueryParam("x").asStr(), "https://h/")
    assertEq(url("https://h/").withQueryParam("a", "1").asStr(), "https://h/?a=1")
    assertEq(url("https://h/?a+b=1").withQueryParam("a b", "2").asStr(), "https://h/?a+b=2")

    var params = QueryParams.new()
    params.append("z", "1")
    params.append("a", "é")
    assertEq(u.clone().withQueryParams(&params).asStr(), "https://h/?z=1&a=%C3%A9")
    assertEq(u.clone().withQueryParams(&QueryParams.new()).asStr(), "https://h/")
}

@test
func traits() {
    let parsed: Url = "HTTP://h/".parse<Url>().unwrap()
    assertEq(parsed.toString(), "http://h/")
    assertEq(format("{}", parsed), "http://h/")
    assertEq(format("{:?}", url("http://u:secret@h/")), "\"http://u:***@h/\"")
    assertEq(format("{:?}", url("http://u@h/")), "\"http://u@h/\"")
    assertEq(format("{:?}", url("http://:secret@h/")), "\"http://:***@h/\"")
    assert(url("http://a/") < url("http://b/"))
    assert(url("http://h/#a") != url("http://h/#b"))
    assertEq(ParseError.InvalidPort.toString(), "invalid port number")
}

func takesAnyUrl<U: IntoUrl>(u: U) -> string {
    u.intoUrl().unwrap().intoString()
}

@test
func intoUrl() {
    let u = url("http://h/")
    assertEq(takesAnyUrl("http://h/"), "http://h/")
    assertEq(takesAnyUrl("http://h/".toString()), "http://h/")
    assertEq(takesAnyUrl(&u), "http://h/")
    assertEq(takesAnyUrl(u), "http://h/")
    assert("not a url".intoUrl().isErr())
}

@test
func percentEncoding() {
    assertEq(&*percentEncode("a b/c?d", EncodeSet.Component), "a%20b%2Fc%3Fd")
    assertEq(&*percentEncode("a b/c?d", EncodeSet.Path), "a%20b/c%3Fd")
    assertEq(&*percentEncode("a b", EncodeSet.Form), "a+b")
    assertEq(&*percentEncode("é", EncodeSet.Fragment), "%C3%A9")
    assertEq(&*percentEncode("'", EncodeSet.Query), "'")
    assertEq(&*percentEncode("'", EncodeSet.SpecialQuery), "%27")
    assertEq(&*percentEncode("u@h:p", EncodeSet.Userinfo), "u%40h%3Ap")
    assert(percentEncode("plain-text_1.0~", EncodeSet.Component).isBorrowed())
    assertEq(&*percentEncode("!'()*-._~", EncodeSet.Component), "!'()*-._~")
}

@test
func percentDecoding() {
    assertEq(&*percentDecode("caf%C3%A9%2F%zz%").unwrap(), "café/%zz%")
    assertEq(&*percentDecode("a+b").unwrap(), "a+b")
    assert(percentDecode("plain").unwrap().isBorrowed())
    let err = percentDecode("ok%FF").unwrapErr()
    assertEq(err.validUpTo(), 2)
    let bytes = percentDecodeBytes("%FF%00a")
    let expected: [uint8; 3] = [0xFF, 0x00, b'a']
    assertEq(&*bytes, &expected[..])
}

@test
func filePaths() {
    let u = Url.fromFilePath(&Path.from("/tmp/a b/100%/c#d")).unwrap()
    assertEq(u.asStr(), "file:///tmp/a%20b/100%25/c%23d")
    assertEq(u.toFilePath().unwrap().asStr(), "/tmp/a b/100%/c#d")
    assertEq(Url.fromFilePath(&Path.from("relative")).unwrapErr(), ParseError.RelativeUrlWithoutBase)
    assertEq(url("file:///caf%C3%A9").toFilePath().unwrap().asStr(), "/café")
    assertEq(url("file://localhost/etc").toFilePath().unwrap().asStr(), "/etc")
    assert(url("file://server/share").toFilePath().isNone())
    assert(url("file:///a%00b").toFilePath().isNone())
    assert(url("http://h/a").toFilePath().isNone())
}
