# url

WHATWG-compliant URL parsing, resolution, building, query handling, and percent-encoding for [Vertex](https://github.com/vertex-language/vertex), with zero I/O and no external dependencies.

## Installation

Install [Vertex](https://github.com/vertex-language/vertex) if you haven't yet:

```bash
# Linux and macOS
curl -fsSL https://vertex-language.github.io/install.sh | sh
```

```powershell
# Windows (PowerShell)
irm https://vertex-language.github.io/install.ps1 | iex
```

Then add `url` to your module:

```bash
vertex add url
```

## Usage

```vertex
import { Url } from "url"

func main() -> Result<(), url.ParseError> {
    let u = Url.parse("HTTPS://user:pw@Example.COM:443/a/./b/../c%20d?q=caf%C3%A9+au+lait#top")?

    println("{}", u.asStr())            // "https://user:pw@example.com/a/c%20d?q=caf%C3%A9+au+lait#top"
    println("{}", u.scheme())           // "https"
    println("{:?}", u.hostStr())        // Some("example.com")
    println("{:?}", u.portOrDefault())  // Some(443)
    println("{:?}", u.queryParam("q"))  // Some("café au lait")
    Ok(())
}
```

Or add `url` manually in `vs.mod`:

```pkl
deps {
    url = "*"
}
```

### Building URLs and Resolving Links

Builders percent-encode each value for the URL component it belongs in, and `resolve` handles relative links and same-origin checks:

```vertex
import { Url } from "url"

func main() -> Result<(), url.ParseError> {
    let api = Url.parse("https://api.example.com/v1/")?
    let user = api.clone().joinPath("users")?.joinPath("ada/lovelace")?
    // https://api.example.com/v1/users/ada%2Flovelace

    let search = api.clone().joinPath("search")?.withQueryParam("q", "café & co")
    // https://api.example.com/v1/search?q=caf%C3%A9+%26+co

    let page = Url.parse("https://example.com/docs/intro")?
    let next = page.resolve("../img/a.png")?
    assert(next.origin() == page.origin())
    Ok(())
}
```

### Query Strings, Form Bodies, and Percent-Encoding

Use `QueryParams` for `application/x-www-form-urlencoded` queries or form bodies, and `percentEncode` / `percentDecode` for manual encoding:

```vertex
import { QueryParams, percentEncode, percentDecode, EncodeSet } from "url"

func main() -> Result<(), url.ParseError> {
    var params = QueryParams.parse("tag=a&tag=b&q=x+y")
    params.insert("page", "2")
    println("{}", params.toString()) // "tag=a&tag=b&q=x+y&page=2"

    let encoded = percentEncode("a b/c", EncodeSet.Component) // "a%20b%2Fc"
    let decoded = percentDecode("caf%C3%A9")?                 // "café"
    println("{encoded} -> {decoded}")
    Ok(())
}
```

## Examples

```bash
vertex run ./examples/parse -- 'HTTP://user:pw@Example.COM:80/a/./b/../c?q=caf%C3%A9#top'
vertex run ./examples/parse -- '../img/a.png' 'https://example.com/docs/intro'
vertex run ./examples/build
```

## Testing

```bash
vertex test
```
