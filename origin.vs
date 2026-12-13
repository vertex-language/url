package url

import { Display, Formatter, Result as FmtResult } from "fmt"
import { AtomicUint, Ordering } from "sync/atomic"

static nextOpaqueId: AtomicUint = AtomicUint.new(1)

/// An opaque origin's identity. Each call to `Url.origin()` that finds an
/// opaque origin makes a new one, equal only to its own copies.
@derive(Clone, PartialEq, Eq, Hash, Debug)
public struct OpaqueOrigin {
    id: uint
}

implement OpaqueOrigin {
    func new() -> OpaqueOrigin {
        OpaqueOrigin { id: nextOpaqueId.fetchAdd(1, Ordering.Relaxed) }
    }
}

/// A URL's origin, for same-origin checks: two URLs may share cookies,
/// storage and redirect trust when their origins are equal.
///
///     let a = Url.parse("https://example.com/a")?.origin()
///     let b = Url.parse("https://example.com:443/b")?.origin()
///     assert(a == b)
@derive(Clone, PartialEq, Eq, Hash, Debug)
public enum Origin {
    /// Scheme, host as serialized, and port with the default filled in.
    Tuple(string, string, uint16)
    /// Every scheme but http, https, ws, wss and ftp (and `blob:` URLs
    /// of those): `file:`, `data:`, `mailto:`, …
    Opaque(OpaqueOrigin)
}

implement Origin {
    public func isTuple(&self) -> bool {
        match self {
            Origin.Tuple(_, _, _) => true
            Origin.Opaque(_) => false
        }
    }

    public func isOpaque(&self) -> bool { !self.isTuple() }
}

/// `https://example.com:8443`, without the port when it's the default,
/// or `null` for an opaque origin, as in the `Origin` header.
implement Display for Origin {
    func fmt(&self, f: &mut Formatter) -> FmtResult {
        match self {
            Origin.Tuple(scheme, host, port) => {
                if defaultPort(scheme) == Some(*port) {
                    write(f, "{}://{}", scheme, host)
                } else {
                    write(f, "{}://{}:{}", scheme, host, port)
                }
            }
            Origin.Opaque(_) => f.writeStr("null")
        }
    }
}
