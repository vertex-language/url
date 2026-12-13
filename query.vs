package url

import { Cow } from "borrow"
import { Str } from "str"
import { Iterator, FromIterator, IntoIterator } from "iter"
import { Display, Formatter, Result as FmtResult } from "fmt"

/// Name and value pairs in order, decoded. Names are case-sensitive, and a
/// name may appear more than once. `Display` writes them as
/// `application/x-www-form-urlencoded`, ready for a URL's query or a POST body.
///
///     var params = QueryParams.parse("q=caf%C3%A9&page=2")
///     assertEq(params.get("q"), Some("café"))
///     params.insert("page", "3")
///     assertEq(params.toString(), "q=caf%C3%A9&page=3")
@derive(Clone, PartialEq, Eq, Hash, Debug, Default)
public struct QueryParams {
    pairs: Vec<(string, string)>
}

implement QueryParams {
    public func new() -> QueryParams {
        QueryParams { pairs: Vec.new() }
    }

    /// Parses a query or a form body. It never fails: `+` is a space, a
    /// `%` that doesn't start an escape stays, and bytes that aren't UTF-8
    /// become U+FFFD. One leading `?` is skipped.
    public func parse(query: &string) -> QueryParams {
        let q = match query.stripPrefix("?") {
            Some(rest) => rest
            None => query
        }
        var pairs: Vec<(string, string)> = Vec.new()
        for pair in QueryScanner.new(q) {
            pairs.push((pair.0.intoOwned(), pair.1.intoOwned()))
        }
        QueryParams { pairs: pairs }
    }

    public func len(&self) -> uint { self.pairs.len() }

    public func isEmpty(&self) -> bool { self.pairs.isEmpty() }

    /// The first value for `name`.
    public func get(&self, name: &string) -> Option<&string> {
        for pair in self.pairs.iter() {
            if pair.0.asStr() == name {
                return Some(pair.1.asStr())
            }
        }
        None
    }

    /// Every value for `name`, in order.
    public func getAll(&self, name: &string) -> Vec<&string> {
        var values: Vec<&string> = Vec.new()
        for pair in self.pairs.iter() {
            if pair.0.asStr() == name {
                values.push(pair.1.asStr())
            }
        }
        values
    }

    public func containsKey(&self, name: &string) -> bool {
        self.get(name).isSome()
    }

    /// Sets `name` to `value`: the first pair with that name keeps its
    /// place and takes the value, and the others go. With none, the pair
    /// goes on the end. (`URLSearchParams.set`.)
    public func insert(&mut self, name: &string, value: &string) {
        var found = false
        var kept: Vec<(string, string)> = Vec.withCapacity(self.pairs.len() + 1)
        for pair in self.pairs.drain(..) {
            if pair.0.asStr() == name {
                if !found {
                    kept.push((pair.0, value.toString()))
                    found = true
                }
            } else {
                kept.push(pair)
            }
        }
        if !found {
            kept.push((name.toString(), value.toString()))
        }
        self.pairs = kept
    }

    /// Adds a pair on the end, whatever is already there.
    public func append(&mut self, name: &string, value: &string) {
        self.pairs.push((name.toString(), value.toString()))
    }

    /// Removes every pair named `name`.
    public func remove(&mut self, name: &string) {
        self.pairs.retain(func(pair) { pair.0.asStr() != name })
    }

    /// Sorts the pairs by name, keeping pairs with the same name in order.
    public func sort(&mut self) {
        self.pairs.sortBy(func(a, b) { a.0.cmp(&b.0) })
    }

    /// The pairs, in order.
    public func iter<a>(&a self) -> Iter<a> {
        Iter { pairs: self.pairs.asSlice(), index: 0 }
    }
}

implement Display for QueryParams {
    func fmt(&self, f: &mut Formatter) -> FmtResult {
        var out = string.new()
        for pair in self.pairs.iter() {
            appendFormPair(&mut out, &pair.0, &pair.1)
        }
        f.writeStr(&out)
    }
}

/// `pairs.iter().collect()` from borrowed names and values.
implement<a, b> FromIterator<(&a string, &b string)> for QueryParams {
    func fromIter<I: IntoIterator<Item = (&a string, &b string)>>(iter: I) -> QueryParams
    where
        <I as IntoIterator>.IntoIter: Iterator<Item = (&a string, &b string)>
    {
        var params = QueryParams.new()
        var it = iter.intoIter()
        while let Some(pair) = it.next() {
            params.append(pair.0, pair.1)
        }
        params
    }
}

/// `collect()` from owned names and values.
implement FromIterator<(string, string)> for QueryParams {
    func fromIter<I: IntoIterator<Item = (string, string)>>(iter: I) -> QueryParams
    where
        <I as IntoIterator>.IntoIter: Iterator<Item = (string, string)>
    {
        var params = QueryParams.new()
        var it = iter.intoIter()
        while let Some(pair) = it.next() {
            params.pairs.push(pair)
        }
        params
    }
}

/// `QueryParams.iter()`: each name and value, borrowed.
public struct Iter<a> {
    pairs: &a [(string, string)]
    index: uint
}

implement<a> Iterator for Iter<a> {
    type Item = (&a string, &a string)
    func next(&mut self) -> Option<(&a string, &a string)> {
        let pairs = self.pairs
        if self.index >= pairs.len() {
            return None
        }
        let pair = &pairs[self.index]
        self.index += 1
        Some((pair.0.asStr(), pair.1.asStr()))
    }
}

/// Appends `name=value` to a form-encoded string, with `&` before it if
/// the string isn't empty.
func appendFormPair(out: &mut string, name: &string, value: &string) {
    if !out.isEmpty() {
        out.push('&')
    }
    encodeInto(out, name.asBytes(), Set.Form)
    out.push('=')
    encodeInto(out, value.asBytes(), Set.Form)
}

/// The pairs of a raw query, decoded one at a time and borrowed when
/// there's nothing to decode. `QueryParams.parse` collects them; `http`
/// scans a request target with it without building a `QueryParams`.
///
///     for (name, value) in QueryScanner.new("a=1&b=x+y") { … }   // ("a", "1"), ("b", "x y")
public struct QueryScanner<a> {
    rest: &a string
}

implement<a> QueryScanner<a> {
    /// Scans `query`, which has no leading `?`.
    public func new(query: &a string) -> QueryScanner<a> {
        QueryScanner { rest: query }
    }
}

implement<a> Iterator for QueryScanner<a> {
    type Item = (Cow<a, Str>, Cow<a, Str>)
    func next(&mut self) -> Option<(Cow<a, Str>, Cow<a, Str>)> {
        loop {
            let rest: &a string = self.rest
            if rest.isEmpty() {
                return None
            }
            let (piece, after) = splitOnce(rest, '&')
            self.rest = after
            if piece.isEmpty() {
                continue
            }
            let (name, value) = splitOnce(piece, '=')
            return Some((formDecode(name), formDecode(value)))
        }
    }
}

/// `s` split at the first `sep`, or all of `s` and `""`.
func splitOnce<a>(s: &a string, sep: char) -> (&a string, &a string) {
    match s.find(sep) {
        Some(i) => (&s[..i], &s[i + 1..])
        None => (s, "")
    }
}
