# url

URLs for Vertex, parsed the way browsers parse them.

- **One value type.** Parse a `Url` once, then read its parts, build on it, and pass it around. Reading a part slices the stored text; `Display` writes it back.
- **WHATWG, not RFC 3986.** `url` follows the [WHATWG URL Standard](https://url.spec.whatwg.org/), as browsers, Node, Deno, Rust's `url` crate and Swift's WebURL do. A service that checks a URL with `url` checks the URL the browser will fetch.
- **Builders that encode for you.** `joinPath`, `withQueryParam` and the other builders percent-encode each value for the part it goes in, so a user's input can't add a path segment or a query parameter.
- **No I/O, std only.** `http`, `websocket` and `dns` take `Url`. `net` and `tls` take what `hostPort()` returns.

## Installation

Install Vertex, if you haven't yet:

```bash
curl -fsSL https://vertex-language.github.io/install.sh | sh
```

On Windows, run it in [WSL](https://learn.microsoft.com/windows/wsl/install) for now: Vertex can't link programs on Windows yet.

Then add `url` to your module:

```bash
vertex add url --git https://github.com/vertex-language/url
```

That writes this line to your `vs.mod`:

```
require url git https://github.com/vertex-language/url
```

## Run the examples

The programs in [`examples/`](examples) build against this checkout. From the repo root:

```bash
vertex run ./examples/parse -- 'HTTP://user:pw@Example.COM:80/a/./b/../c?q=caf%C3%A9#top'
vertex run ./examples/parse -- '../img/a.png' 'https://example.com/docs/intro'
vertex run ./examples/build
```

| Example | Shows |
| --- | --- |
| `parse` | every part of a URL, optionally resolved against a base, with its query parameters and origin |
| `build` | `joinPath` and query builders on an API URL, a form body, redirect origin checks, and logging a URL safely |

## Examples

### Reading a URL

```vertex
import { Url, Host } from "url"

let url = Url.parse("HTTPS://user:pw@Example.COM:443/a/./b/../c%20d?q=caf%C3%A9+au+lait#top")?

url.asStr()               // "https://user:pw@example.com/a/c%20d?q=caf%C3%A9+au+lait#top"
url.scheme()              // "https"
url.hostStr()             // Some("example.com")
url.port()                // None: 443 is https's default
url.portOrDefault()       // Some(443)
url.path()                // "/a/c%20d"
url.query()               // Some("q=caf%C3%A9+au+lait"): raw
url.queryParam("q")       // Some("café au lait"): decoded
url.fragment()            // Some("top")
```

### Building an API call

Each builder takes the URL and returns the changed one. Values go in as text, and are encoded for the part they land in:

```vertex
let api = Url.parse("https://api.example.com/v1/")?

let user = api.clone().joinPath("users")?.joinPath("ada/lovelace")?
// https://api.example.com/v1/users/ada%2Flovelace

let search = api.clone().joinPath("search")?.withQueryParam("q", "café & co")
// https://api.example.com/v1/search?q=caf%C3%A9+%26+co
```

`joinPath` returns a `Result`: a segment of `.` or `..` is `ParseError.DotSegment`, because encoding can't make it safe, and a URL with an opaque path (`mailto:`) has no segments to join.

### Links, redirects and origins

```vertex
let page = Url.parse("https://example.com/docs/intro")?
page.resolve("../img/a.png")?        // https://example.com/img/a.png
page.resolve("//cdn.example.com/x")? // https://cdn.example.com/x

// Keep the Authorization header only while a redirect stays on the same origin.
let next = page.resolve(location)?
let keepCredentials = next.origin() == page.origin()
```

### Connecting

```vertex
let url = Url.parse("https://[2001:db8::1]:8443/")?
let target = url.hostPort().unwrap()   // [2001:db8::1]:8443, ready for net and tls
match url.host() {
    Some(Host.Ip(ip)) => { /* no SNI for an IP literal */ }
    Some(Host.Domain(name)) => { /* SNI and certificate name */ }
    _ => {}
}
```

### Query strings and form bodies

```vertex
import { QueryParams } from "url"

var params = QueryParams.parse("tag=a&tag=b&q=x+y")
params.getAll("tag")              // ["a", "b"]
params.insert("page", "2")        // replaces every "page", or adds one
params.toString()                 // "tag=a&tag=b&q=x+y&page=2"
```

`QueryParams` is `application/x-www-form-urlencoded`, so the same type reads and writes POST form bodies.

### Percent-encoding by hand

```vertex
import { percentEncode, percentDecode, EncodeSet } from "url"

percentEncode("a b/c", EncodeSet.Component)   // "a%20b%2Fc"
percentEncode("a b/c", EncodeSet.Path)        // "a%20b/c"
percentDecode("caf%C3%A9")?                   // "café"
```

Both return `Cow`: when there's nothing to change, the input comes back borrowed.

## Why WHATWG parsing matters

When a service checks a URL with one parser and a browser or HTTP client fetches it with another, the two can disagree about where it points. SSRF holes and open redirects come from those disagreements. `url` reads each of these the way a browser does:

| Input | Browser and `url` | A typical RFC 3986 parser |
| --- | --- | --- |
| `http://evil.test\@good.test/` | host `evil.test` (`\` is `/`) | host `good.test` |
| `http://exa<TAB>mple.com/` | host `example.com` (tabs and newlines are dropped) | an error, or a host with a tab in it |
| `http://127.1/`, `http://0x7f.0.0.1/`, `http://2130706433/` | `127.0.0.1` | a domain name |
| `https://example.com:443/` | the same URL as `https://example.com/` | a different string |

## API reference

### `Url`

| Function | Description |
| --- | --- |
| `Url.parse(input)` | Parses an absolute URL. |
| `url.resolve(reference)` | Resolves a relative reference against this URL, as a browser resolves a link. |
| `Url.fromFilePath(path)` / `url.toFilePath()` | `file:` URLs to and from absolute `Path`s (Unix paths for now). |
| `asStr`, `intoString`, `Display` | The whole URL. `Debug` writes it quoted, with the password as `***`. |
| `scheme`, `username`, `password` | `username` is `""` when there's none; `password` is an `Option`. |
| `host`, `hostStr` | The host typed (`Host.Domain`, `Host.Ip`, `Host.Opaque`, `Host.Empty`) or as text. |
| `port`, `portOrDefault` | `port` is `None` for the scheme's default port. |
| `authority` | `host[:port]`, never with credentials: what goes in a `Host` header. |
| `path`, `pathSegments`, `hasOpaquePath` | The path stays percent-encoded. `pathSegments` is `None` for `mailto:`, `data:` and other opaque paths. |
| `query`, `queryParam`, `queryParams` | The raw query, one decoded parameter, or all of them. |
| `fragment` | Raw, without the `#`. |
| `origin` | An `Origin`, for same-origin checks. |
| `hostPort` | A `net.HostPort` with the default port filled in, for `net` and `tls`. |
| `isSpecial` | Whether the scheme is http, https, ws, wss, ftp or file. |
| `withScheme`, `withHost`, `withPort`, `withUsername`, `withPassword` | Return `Result`: a URL that can't take the change is an error. |
| `withoutPort`, `withoutCredentials`, `withPath`, `withQuery`, `withoutQuery`, `withFragment`, `withoutFragment` | Always succeed. |
| `joinPath(segment)` | Adds one encoded path segment. |
| `withQueryParam`, `withAppendedQueryParam`, `withoutQueryParam`, `withQueryParams` | Change parameters, keeping the rest of the query as written. |

`Url` is `Clone`, `Eq`, `Ord` and `Hash` (all by its text, fragment included), and `FromStr`. Functions that take a URL can take `IntoUrl`, which `&string`, `string`, `Url` and `&Url` implement.

### Around it

| Item | Description |
| --- | --- |
| `Host<a>` | `Domain(&string)`, `Ip(IpAddress)`, `Opaque(&string)` or `Empty`. |
| `Origin` | `Tuple(scheme, host, port)` or `Opaque`. An opaque origin equals only its own copies. `Display` writes `https://example.com:8443` or `null`. |
| `QueryParams` | Ordered, decoded pairs: `parse`, `get`, `getAll`, `containsKey`, `insert`, `append`, `remove`, `sort`, `iter`, `FromIterator`. `Display` is form encoding. |
| `QueryScanner` | Iterates a raw query's pairs, decoding only those that need it. |
| `percentEncode`, `percentDecode`, `percentDecodeBytes` | Encoding with any `EncodeSet`: `Component`, `Path`, `Query`, `SpecialQuery`, `Fragment`, `Userinfo`, `Form`. |
| `ParseError` | Why a URL didn't parse or a builder refused. Never holds the input, so it's safe to log. |

## Status

Version 0.1.0 is phase 1 of [`proposed_url_package.md`](https://github.com/vertex-language/todo/blob/main/proposed_url_package.md), plus file paths:

- The parser, serializer, `resolve`, builders, `Origin`, `QueryParams`, percent-encoding, `IntoUrl` and `hostPort` are done.
- Domains must be ASCII. A non-ASCII domain is `ParseError.Idna`, and an `xn--` label is checked only for valid Punycode. UTS 46 mapping, with `Host.toUnicode()`, comes in phase 2.
- `tests/` holds hand-written cases in the style of the web-platform-tests' `urltestdata.json`. The WPT data files themselves aren't checked in yet.
- The parser hasn't been benchmarked against Ada or rust-url yet.

## Tests

```bash
vertex test
```
