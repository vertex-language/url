package url

import { Display, Formatter, Result as FmtResult } from "fmt"
import { Error as CoreError } from "error"

/// Why a URL didn't parse, or why a builder refused a change. It never
/// holds the input, so it's safe to log.
@derive(Clone, Copy, PartialEq, Eq, Hash, Debug)
public enum ParseError {
    /// A relative reference such as `/path` or `?q`, with no base URL.
    RelativeUrlWithoutBase
    /// A special URL (`http:`, `https:`, …) with no host, or an `@` or
    /// `:` with nothing after it.
    EmptyHost
    /// A host with a character no host may contain: a space, `<`, `^`, …
    InvalidDomainCharacter
    /// A host that ends in a number but isn't an IPv4 address in any form.
    InvalidIpv4Address
    /// A host in `[…]` that isn't an IPv6 address.
    InvalidIpv6Address
    /// A port over 65535, or with a character that isn't a digit.
    InvalidPort
    /// An international domain name. Until the UTS 46 tables land, a
    /// domain must be ASCII, and an `xn--` label must be valid Punycode.
    Idna
    /// A scheme that isn't a letter followed by letters, digits, `+`, `-`
    /// and `.`, or a change between a special and a non-special scheme.
    InvalidScheme
    /// A host on a URL with an opaque path (`mailto:`, `data:`).
    CannotHaveHost
    /// A port on a URL with no host, an empty host, or the `file:` scheme.
    CannotHavePort
    /// A username or password on a URL with no host, an empty host, or
    /// the `file:` scheme.
    CannotHaveCredentials
    /// `joinPath` on a URL with an opaque path.
    OpaquePath
    /// `joinPath(".")` or `joinPath("..")`.
    DotSegment
    /// A URL over 4 GiB, past what its offsets can hold.
    TooLong
}

implement Display for ParseError {
    func fmt(&self, f: &mut Formatter) -> FmtResult {
        let message = match *self {
            ParseError.RelativeUrlWithoutBase => "relative URL without a base"
            ParseError.EmptyHost => "empty host"
            ParseError.InvalidDomainCharacter => "invalid domain character"
            ParseError.InvalidIpv4Address => "invalid IPv4 address"
            ParseError.InvalidIpv6Address => "invalid IPv6 address"
            ParseError.InvalidPort => "invalid port number"
            ParseError.Idna => "invalid international domain name"
            ParseError.InvalidScheme => "invalid scheme"
            ParseError.CannotHaveHost => "a URL with an opaque path can't have a host"
            ParseError.CannotHavePort => "this URL can't have a port"
            ParseError.CannotHaveCredentials => "this URL can't have a username or password"
            ParseError.OpaquePath => "a URL with an opaque path has no segments to join"
            ParseError.DotSegment => "a joined path segment can't be . or .."
            ParseError.TooLong => "URL longer than 4 GiB"
        }
        f.writeStr(message)
    }
}

implement CoreError for ParseError {}
