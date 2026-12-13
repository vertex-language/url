// Builds URLs for an API from parts that came from users, then checks a
// redirect against the original origin.
//
//     vertex run ./examples/build
package main

import { Url, ParseError, QueryParams } from "url"

func main() -> Result<(), ParseError> {
    let api = Url.parse("https://api.example.com/v1/")?

    // Values are encoded for the part they go in: a user name with a slash
    // stays one segment, and `&` stays inside its parameter.
    let userName = "ada/lovelace"
    let profile = api.clone().joinPath("users")?.joinPath(userName)?
    println("{}", profile)

    let search = api.clone()
        .joinPath("search")?
        .withQueryParam("q", "café & co")
        .withQueryParam("page", "2")
    println("{}", search)
    println("q decodes back to {:?}", search.queryParam("q").unwrap())

    // A form body is the same encoding.
    var form = QueryParams.new()
    form.append("grant_type", "client_credentials")
    form.append("scope", "read write")
    println("form body: {}", form)

    // Resolve a redirect's Location against the request URL, and follow it
    // with credentials only if it stays on the same origin.
    for location in vec["/v1/search?page=3", "https://evil.test/v1/", "//api.example.com:443/x"].iter() {
        let target = search.resolve(location)?
        let same = target.origin() == search.origin()
        println("{} -> {} (same origin: {})", location, target, same)
    }

    // Safe to log: no password, no query.
    let secret = Url.parse("https://deploy:hunter2@ci.example.com/hooks/run?token=abc")?
    println("{:?}", secret)
    println("{}", secret.withoutCredentials().withoutQuery())
    Ok(())
}
