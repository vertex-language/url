// Parses a URL, optionally against a base, and prints its parts: a quick
// way to see what a browser would make of an address.
//
//     vertex run ./examples/parse -- 'HTTP://user:pw@Example.COM:80/a/./b/../c?q=caf%C3%A9#top'
//     vertex run ./examples/parse -- '../img/a.png' 'https://example.com/docs/intro'
package main

import "env"
import { Url, ParseError } from "url"

func main() -> Result<(), ParseError> {
    let args = env.args()
    if args.len() < 2 {
        println("usage: parse URL [BASE]")
        return Ok(())
    }
    let url = if args.len() > 2 {
        Url.parse(&args[2])?.resolve(&args[1])?
    } else {
        Url.parse(&args[1])?
    }

    println("href      {:?}", url)
    println("scheme    {}", url.scheme())
    println("username  {}", url.username())
    println("password  {}", if url.password().isSome() { "***" } else { "" })
    println("host      {}", url.hostStr().unwrapOr(""))
    println("host kind {:?}", url.host())
    println("port      {}", match url.portOrDefault() { Some(p) => format("{p}"); None => "".toString() })
    println("path      {}", url.path())
    println("query     {}", url.query().unwrapOr(""))
    for pair in url.queryParams().iter() {
        println("  param   {} = {}", pair.0, pair.1)
    }
    println("fragment  {}", url.fragment().unwrapOr(""))
    println("origin    {}", url.origin())
    Ok(())
}
