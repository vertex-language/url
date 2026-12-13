// Parsing and serializing, case by case, in the style of the WHATWG
// web-platform-tests' urltestdata.json.
package url_tests

import { Url, ParseError } from "url"

func parses(input: &string, expected: &string) {
    match Url.parse(input) {
        Ok(url) => assertEq(url.asStr(), expected, "parsing {:?}", input)
        Err(e) => panic("parsing {:?}: expected {:?}, got {:?}", input, expected, e)
    }
}

func resolves(base: &string, input: &string, expected: &string) {
    let b = Url.parse(base).unwrap()
    match b.resolve(input) {
        Ok(url) => assertEq(url.asStr(), expected, "resolving {:?} against {:?}", input, base)
        Err(e) => panic("resolving {:?} against {:?}: expected {:?}, got {:?}", input, base, expected, e)
    }
}

func fails(input: &string, expected: ParseError) {
    match Url.parse(input) {
        Ok(url) => panic("parsing {:?}: expected {:?}, got {:?}", input, expected, url)
        Err(e) => assertEq(e, expected, "parsing {:?}", input)
    }
}

@test
func schemesAndHostsAreLowercased() {
    parses("HTTP://EXAMPLE.COM/A", "http://example.com/A")
    parses("http://example.com", "http://example.com/")
    parses("Https://Example.Com", "https://example.com/")
}

@test
func defaultPortsAreDropped() {
    parses("http://example.com:80/", "http://example.com/")
    parses("https://example.com:443/", "https://example.com/")
    parses("ws://example.com:80/", "ws://example.com/")
    parses("wss://example.com:443/", "wss://example.com/")
    parses("ftp://example.com:21/", "ftp://example.com/")
    parses("http://example.com:443/", "http://example.com:443/")
    parses("http://example.com:0080/", "http://example.com/")
    parses("http://example.com:/", "http://example.com/")
    parses("foo://example.com:80/", "foo://example.com:80/")
}

@test
func spacesControlsTabsAndNewlinesAreDropped() {
    parses("  http://example.com/  ", "http://example.com/")
    parses("\u{0}\u{1F}http://example.com/\u{7}", "http://example.com/")
    parses("ht\ttp://exa\nmple.com/a\rb", "http://example.com/ab")
}

@test
func backslashesAreSlashesInSpecialUrls() {
    parses("http:\\\\example.com\\a\\b", "http://example.com/a/b")
    parses("http:/example.com/", "http://example.com/")
    parses("http:example.com/", "http://example.com/")
    parses("https:///example.com", "https://example.com/")
    parses("foo:\\\\host\\a", "foo:\\\\host\\a")
}

@test
func theHostIsBeforeABackslashedAt() {
    // A browser connects to evil.test; an RFC 3986 parser reads good.test.
    let url = Url.parse("http://evil.test\\@good.test/").unwrap()
    assertEq(url.hostStr(), Some("evil.test"))
    assertEq(url.asStr(), "http://evil.test/@good.test/")
}

@test
func credentials() {
    parses("http://user:pass@example.com/", "http://user:pass@example.com/")
    parses("http://user@example.com/", "http://user@example.com/")
    parses("http://:pass@example.com/", "http://:pass@example.com/")
    parses("http://user:@example.com/", "http://user@example.com/")
    parses("http://@example.com/", "http://example.com/")
    parses("http://a b:c d@example.com/", "http://a%20b:c%20d@example.com/")
    parses("http://user:p@ss@example.com/", "http://user:p%40ss@example.com/")
    parses("http://us@er:pass@example.com/", "http://us%40er:pass@example.com/")
    parses("http://user:pa:ss@example.com/", "http://user:pa%3Ass@example.com/")
}

@test
func ipv4InEveryForm() {
    parses("http://127.0.0.1/", "http://127.0.0.1/")
    parses("http://127.1/", "http://127.0.0.1/")
    parses("http://127.0.1/", "http://127.0.0.1/")
    parses("http://0x7f.0.0.1/", "http://127.0.0.1/")
    parses("http://0x7F000001/", "http://127.0.0.1/")
    parses("http://0177.0.0.1/", "http://127.0.0.1/")
    parses("http://2130706433/", "http://127.0.0.1/")
    parses("http://1.2.3.4./", "http://1.2.3.4/")
    parses("http://0/", "http://0.0.0.0/")
    parses("http://0x/", "http://0.0.0.0/")
    parses("http://4294967295/", "http://255.255.255.255/")
    parses("http://%31%32%37.0.0.1/", "http://127.0.0.1/")
    parses("http://1.2.3.09.com/", "http://1.2.3.09.com/")
}

@test
func badIpv4() {
    fails("http://256.0.0.1/", ParseError.InvalidIpv4Address)
    fails("http://1.2.3.4.5/", ParseError.InvalidIpv4Address)
    fails("http://4294967296/", ParseError.InvalidIpv4Address)
    fails("http://0x100000000/", ParseError.InvalidIpv4Address)
    fails("http://1.2.3.08/", ParseError.InvalidIpv4Address)
    fails("http://foo.09/", ParseError.InvalidIpv4Address)
    fails("http://foo.0x4/", ParseError.InvalidIpv4Address)
    fails("http://1..2/", ParseError.InvalidIpv4Address)
    fails("http://999999999999999999999/", ParseError.InvalidIpv4Address)
}

@test
func ipv6() {
    parses("http://[::1]/", "http://[::1]/")
    parses("http://[0:0:0:0:0:0:0:1]/", "http://[::1]/")
    parses("http://[2001:DB8::1]:8080/", "http://[2001:db8::1]:8080/")
    parses("http://[::]/", "http://[::]/")
    parses("http://[1::]/", "http://[1::]/")
    parses("http://[::ffff:192.168.0.1]/", "http://[::ffff:c0a8:1]/")
    parses("http://[1:0:0:2::3:0]/", "http://[1::2:0:0:3:0]/")
    parses("http://[1:0:0:0:2:0:0:0]/", "http://[1::2:0:0:0]/")
    parses("http://[0001:0002:0003:0004:0005:0006:0007:0008]/", "http://[1:2:3:4:5:6:7:8]/")
    parses("foo://[::1]/", "foo://[::1]/")
}

@test
func badIpv6() {
    fails("http://[::1/", ParseError.InvalidIpv6Address)
    fails("http://[1:2:3:4:5:6:7:8:9]/", ParseError.InvalidIpv6Address)
    fails("http://[1::2::3]/", ParseError.InvalidIpv6Address)
    fails("http://[::1.2.3]/", ParseError.InvalidIpv6Address)
    fails("http://[::1.2.3.4.5]/", ParseError.InvalidIpv6Address)
    fails("http://[::01.2.3.4]/", ParseError.InvalidIpv6Address)
    fails("http://[:1]/", ParseError.InvalidIpv6Address)
    fails("http://[1:]/", ParseError.InvalidIpv6Address)
    fails("http://[12345::]/", ParseError.InvalidIpv6Address)
    fails("http://[1:2:3:4:5:6:7:1.2.3.4]/", ParseError.InvalidIpv6Address)
}

@test
func domains() {
    parses("http://EXAMPLE.com./", "http://example.com./")
    parses("http://%41%42.com/", "http://ab.com/")
    parses("http://xn--nxasmq6b.com/", "http://xn--nxasmq6b.com/")
    parses("http://a..b/", "http://a..b/")
    fails("http://exa mple.com/", ParseError.InvalidDomainCharacter)
    fails("http://exa%20mple.com/", ParseError.InvalidDomainCharacter)
    fails("http://a<b/", ParseError.InvalidDomainCharacter)
    fails("http://a%25b/", ParseError.InvalidDomainCharacter)
    fails("http://a^b/", ParseError.InvalidDomainCharacter)
}

@test
func internationalDomainsWaitForPhaseTwo() {
    fails("http://café.example/", ParseError.Idna)
    fails("http://caf%C3%A9.example/", ParseError.Idna)
    fails("http://xn--/", ParseError.Idna)
    fails("http://xn--abc-/", ParseError.Idna)
    fails("http://a.XN--ABC-.b/", ParseError.Idna)
    fails("http://xn--a!/", ParseError.Idna)
}

@test
func ports() {
    parses("http://example.com:65535/", "http://example.com:65535/")
    fails("http://example.com:65536/", ParseError.InvalidPort)
    fails("http://example.com:8a/", ParseError.InvalidPort)
    fails("http://example.com:-1/", ParseError.InvalidPort)
    fails("http://example.com:99999999999999999999/", ParseError.InvalidPort)
}

@test
func emptyHosts() {
    fails("http://", ParseError.EmptyHost)
    fails("http:///", ParseError.EmptyHost)
    fails("http://user@/", ParseError.EmptyHost)
    fails("http://:80/", ParseError.EmptyHost)
    fails("http://?q", ParseError.EmptyHost)
    parses("foo://", "foo://")
    parses("foo:///bar", "foo:///bar")
}

@test
func relativeWithoutBase() {
    fails("", ParseError.RelativeUrlWithoutBase)
    fails("/path", ParseError.RelativeUrlWithoutBase)
    fails("example.com", ParseError.RelativeUrlWithoutBase)
    fails("1http://example.com/", ParseError.RelativeUrlWithoutBase)
}

@test
func pathsAreNormalized() {
    parses("http://example.com/a/./b/../c", "http://example.com/a/c")
    parses("http://example.com/a/%2e%2E/b", "http://example.com/b")
    parses("http://example.com/a/.%2e/b", "http://example.com/b")
    parses("http://example.com/a/..", "http://example.com/")
    parses("http://example.com/a/.", "http://example.com/a/")
    parses("http://example.com/../../a", "http://example.com/a")
    parses("http://example.com/a/...", "http://example.com/a/...")
    parses("http://example.com//a//", "http://example.com//a//")
    parses("foo://host/a/../b", "foo://host/b")
}

@test
func pathsArePercentEncoded() {
    parses("http://example.com/foo bar", "http://example.com/foo%20bar")
    parses("http://example.com/é", "http://example.com/%C3%A9")
    parses("http://example.com/a\"b<c>d`e{f}g", "http://example.com/a%22b%3Cc%3Ed%60e%7Bf%7Dg")
    parses("http://example.com/%zz%41", "http://example.com/%zz%41")
    parses("http://example.com/a|b", "http://example.com/a|b")
}

@test
func queriesAndFragments() {
    parses("http://example.com/?a b#c d", "http://example.com/?a%20b#c%20d")
    parses("http://example.com/?'", "http://example.com/?%27")
    parses("foo://host/?'", "foo://host/?'")
    parses("http://example.com/?q=é", "http://example.com/?q=%C3%A9")
    parses("http://example.com/#a#b", "http://example.com/#a#b")
    parses("http://example.com/#`", "http://example.com/#%60")
    parses("http://example.com/?#", "http://example.com/?#")
    parses("http://example.com?q", "http://example.com/?q")
    parses("http://example.com#f", "http://example.com/#f")
}

@test
func opaquePaths() {
    parses("mailto:Someone@Example.com", "mailto:Someone@Example.com")
    parses("urn:isbn:0451450523", "urn:isbn:0451450523")
    parses("data:text/plain,hello world", "data:text/plain,hello world")
    parses("data:text/plain,a #f", "data:text/plain,a%20#f")
    parses("javascript:alert(1)", "javascript:alert(1)")
    parses("sc:é", "sc:%C3%A9")
    let url = Url.parse("mailto:a@b.test?subject=hi").unwrap()
    assert(url.hasOpaquePath())
    assertEq(url.path(), "a@b.test")
    assertEq(url.query(), Some("subject=hi"))
    assertEq(url.hostStr(), None)
}

@test
func nonSpecialUrls() {
    parses("ssh://git@example.com:22/repo", "ssh://git@example.com:22/repo")
    parses("git://Example.COM/a", "git://Example.COM/a")
    parses("foo://h%C3%A9/", "foo://h%C3%A9/")
    parses("foo://hé/", "foo://h%C3%A9/")
    parses("foo:/a/b", "foo:/a/b")
    parses("web+demo:/.//not-a-host/", "web+demo:/.//not-a-host/")
    parses("web+demo://a/..//b", "web+demo://a//b")
    fails("foo://a b/", ParseError.InvalidDomainCharacter)
}

@test
func fileUrls() {
    parses("file:///etc/hosts", "file:///etc/hosts")
    parses("file://localhost/etc/hosts", "file:///etc/hosts")
    parses("file://LOCALHOST/etc", "file:///etc")
    parses("file:/etc/hosts", "file:///etc/hosts")
    parses("file:etc", "file:///etc")
    parses("file://server/share/a", "file://server/share/a")
    parses("file:///C:/x", "file:///C:/x")
    parses("file:///C|/x", "file:///C:/x")
    parses("file:c:\\foo\\bar", "file:///c:/foo/bar")
    parses("file://C|/x", "file:///C:/x")
    parses("file:///C:/../x", "file:///C:/x")
    parses("FILE:///a", "file:///a")
    // A file: host can't have a port, so the colon is part of the host.
    fails("file://example.com:/", ParseError.InvalidDomainCharacter)
}

@test
func relativeReferences() {
    let base = "http://example.com/a/b/c?q#f"
    resolves(base, "d", "http://example.com/a/b/d")
    resolves(base, "./d", "http://example.com/a/b/d")
    resolves(base, "../d", "http://example.com/a/d")
    resolves(base, "../../../../d", "http://example.com/d")
    resolves(base, "/d", "http://example.com/d")
    resolves(base, "//other.test/x", "http://other.test/x")
    resolves(base, "\\\\other.test\\x", "http://other.test/x")
    resolves(base, "?z", "http://example.com/a/b/c?z")
    resolves(base, "#g", "http://example.com/a/b/c?q#g")
    resolves(base, "", "http://example.com/a/b/c?q")
    resolves(base, ".", "http://example.com/a/b/")
    resolves(base, "..", "http://example.com/a/")
    resolves(base, "http:d", "http://example.com/a/b/d")
    resolves(base, "https:x", "https://x/")
    resolves(base, "foo:bar", "foo:bar")
    resolves(base, "  /d  ", "http://example.com/d")
    resolves("http://user:pw@example.com:8080/a", "b", "http://user:pw@example.com:8080/b")
    resolves("http://user:pw@example.com:8080/a", "//h/b", "http://h/b")
}

@test
func relativeReferencesOnNonSpecialAndOpaqueBases() {
    resolves("foo://host/a/b", "c", "foo://host/a/c")
    resolves("foo://host/a/b", "/c", "foo://host/c")
    resolves("foo:/a/b", "../../c", "foo:/c")
    resolves("mailto:a@b.test", "#top", "mailto:a@b.test#top")
    let opaque = Url.parse("mailto:a@b.test").unwrap()
    assertEq(opaque.resolve("other"), Err(ParseError.RelativeUrlWithoutBase))
}

@test
func relativeFileReferences() {
    resolves("file:///C:/a/b", "/x", "file:///C:/x")
    resolves("file:///C:/a", "..", "file:///C:/")
    resolves("file:///C:/a", "D|/y", "file:///D:/y")
    // A drive letter with a colon reads as a scheme, as in browsers.
    resolves("file:///C:/a", "D:/y", "d:/y")
    resolves("file:///etc/hosts", "passwd", "file:///etc/passwd")
    resolves("file://server/share/a", "b", "file://server/share/b")
    resolves("file://server/share/a", "/b", "file://server/b")
    resolves("file:///etc/hosts?q", "", "file:///etc/hosts?q")
}

@test
func serializationParsesBackToItself() {
    let inputs = vec[
        "http://example.com/a/b?c#d",
        "web+demo:/.//not-a-host/",
        "http://[::ffff:1.2.3.4]/",
        "http://user:p@ss@0x7f.1:8080/a b/../c?d e#f g",
        "file:///C|/x/../y",
        "data:text/plain,a #f",
        "foo://h%C3%A9/",
        "mailto:a@b.test?x#y",
    ]
    for input in inputs.iter() {
        let once = Url.parse(input).unwrap()
        let twice = Url.parse(once.asStr()).unwrap()
        assertEq(once, twice, "reparsing {:?}", input)
    }
}
