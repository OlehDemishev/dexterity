import Foundation

/// One abbreviation the matcher looks for, with what it stands for (the caller's own number).
public struct AbbreviationPattern: Hashable, Sendable {
    public var text: String
    /// Only at the start of a word: the character before it was no letter or digit.
    public var wordStart: Bool
    public var exactCase: Bool

    public init(text: String, wordStart: Bool = true, exactCase: Bool = false) {
        self.text = text
        self.wordStart = wordStart
        self.exactCase = exactCase
    }
}

/// An abbreviation was typed: which one, and how many characters before the key that completed it belong to it.
public struct AbbreviationMatch: Hashable, Sendable {
    public var pattern: Int
    public var delete: Int
}

/// The automaton of ADR-0054 point 1 (Aho-Corasick over all abbreviations). **Its whole state is a position** (two, one for
/// abbreviations that ignore case and one for those that do not, plus the one bit "the character before was a letter or
/// digit") **and at most `historyLimit` earlier positions for Delete.** A position says only how far the last characters
/// are the beginning of an abbreviation; text that begins none leaves the start, and nothing of it is remembered. No
/// character and no key is ever stored: every method takes them as arguments and forgets them.
///
/// A position carries the bit because the symbols of the automaton are (character, bit): an abbreviation that must start a
/// word begins only with (first character, false), any other with either.
public struct AbbreviationMatcher: Sendable {
    public static let historyLimit = 32

    private struct Symbol: Hashable, Sendable {
        var character: Character
        var afterWord: Bool
    }

    /// The abbreviations as a trie with failure links. Built once from the patterns, never changed by typing.
    private struct Automaton: Sendable {
        var next: [[Symbol: Int32]] = [[:]]
        var fail: [Int32] = [0]
        /// The patterns that end at a node itself.
        var output: [[Int32]] = [[]]
        /// The nearest node on the failure chain where a pattern ends; 0: none.
        var nextOutput: [Int32] = [0]

        var isEmpty: Bool { next.count == 1 }

        mutating func add(_ symbols: [Symbol], pattern: Int32) {
            var node = 0
            for symbol in symbols {
                if let child = next[node][symbol] {
                    node = Int(child)
                } else {
                    let child = next.count
                    next.append([:])
                    fail.append(0)
                    output.append([])
                    nextOutput.append(0)
                    next[node][symbol] = Int32(child)
                    node = child
                }
            }
            output[node].append(pattern)
        }

        mutating func link() {
            var queue: [Int] = next[0].values.map(Int.init)
            var head = 0
            while head < queue.count {
                let node = queue[head]
                head += 1
                for (symbol, child32) in next[node] {
                    let child = Int(child32)
                    var back = Int(fail[node])
                    while back != 0, next[back][symbol] == nil { back = Int(fail[back]) }
                    let target = next[back][symbol].map(Int.init) ?? 0
                    fail[child] = Int32(target == child ? 0 : target)
                    let f = Int(fail[child])
                    nextOutput[child] = output[f].isEmpty ? nextOutput[f] : Int32(f)
                    queue.append(child)
                }
            }
        }

        func step(_ node: Int32, _ symbol: Symbol) -> Int32 {
            var node = Int(node)
            while true {
                if let child = next[node][symbol] { return child }
                if node == 0 { return 0 }
                node = Int(fail[node])
            }
        }

        /// The first node at or after `node` on its failure chain where a pattern ends; 0: none.
        func firstOutput(_ node: Int32) -> Int32 { output[Int(node)].isEmpty ? nextOutput[Int(node)] : node }
    }

    /// Everything that typing changes: numbers and one bit.
    private struct Position: Sendable {
        var folded: Int32 = 0
        var exact: Int32 = 0
        var afterWord = false
    }

    private var folded = Automaton()
    private var exact = Automaton()
    /// Length in characters of each pattern (0: not usable).
    private var lengths: [Int] = []
    private var position = Position()
    private var history: [Position] = []

    public init(patterns: [AbbreviationPattern] = []) {
        lengths.reserveCapacity(patterns.count)
        for (index, pattern) in patterns.enumerated() {
            guard Abbreviation.isValid(pattern.text) else {
                lengths.append(0)
                continue
            }
            let text = Abbreviation.canonical(pattern.text)
            lengths.append(text.count)
            var symbols: [Symbol] = []
            var afterWord = false
            for character in text {
                symbols.append(Symbol(character: pattern.exactCase ? character : Self.fold(character), afterWord: afterWord))
                afterWord = Self.isWord(character)
            }
            var variants = [symbols]
            if !pattern.wordStart {
                var inside = symbols
                inside[0].afterWord = true
                variants.append(inside)
            }
            for variant in variants {
                if pattern.exactCase { exact.add(variant, pattern: Int32(index)) } else { folded.add(variant, pattern: Int32(index)) }
            }
        }
        folded.link()
        exact.link()
        history.reserveCapacity(Self.historyLimit)
    }

    public var isEmpty: Bool { folded.isEmpty && exact.isEmpty }

    /// Nothing typed so far counts any more. What comes next is at the start of a word.
    public mutating func forget() {
        position = Position()
        history.removeAll(keepingCapacity: true)
    }

    /// Forgets, but what comes next is inside a word: the character before it is unknown in a way that must not fire an
    /// abbreviation that starts a word (the key after a dead key).
    public mutating func forgetInsideWord() {
        forget()
        position.afterWord = true
    }

    /// One press of Delete: back to the position before the last character. With nothing remembered it is as after `forget`.
    public mutating func deleteBackward() {
        position = history.popLast() ?? Position()
    }

    /// One typed character. `final`: it is the last character of its key (only then can a match fire), `fromKey`: how many
    /// characters this key has typed up to and with this one. `canRun`: whether the abbreviation can run now; one that
    /// cannot does not take part. The longest one that ends here and can run wins; of two as long, the one that keeps case,
    /// then the earlier pattern.
    public mutating func type(_ character: Character, final: Bool = true, fromKey: Int = 1,
                              canRun: (Int) -> Bool = { _ in true }) -> AbbreviationMatch? {
        if history.count == Self.historyLimit { history.removeFirst() }
        history.append(position)
        let afterWord = position.afterWord
        position.folded = folded.step(position.folded, Symbol(character: Self.fold(character), afterWord: afterWord))
        position.exact = exact.step(position.exact, Symbol(character: character, afterWord: afterWord))
        position.afterWord = Self.isWord(character)
        guard final else { return nil }
        // Both chains go from the longest to the shortest: merged without allocating.
        var a = exact.firstOutput(position.exact)
        var b = folded.firstOutput(position.folded)
        while a != 0 || b != 0 {
            let useExact: Bool
            if a == 0 { useExact = false } else if b == 0 { useExact = true } else {
                useExact = lengths[Int(exact.output[Int(a)][0])] >= lengths[Int(folded.output[Int(b)][0])]
            }
            let patterns = useExact ? exact.output[Int(a)] : folded.output[Int(b)]
            for pattern in patterns {
                let length = lengths[Int(pattern)]
                // A key that typed more characters than the abbreviation has cannot be taken back as a whole.
                if length >= fromKey, canRun(Int(pattern)) {
                    return AbbreviationMatch(pattern: Int(pattern), delete: length - fromKey)
                }
            }
            if useExact { a = exact.nextOutput[Int(a)] } else { b = folded.nextOutput[Int(b)] }
        }
        return nil
    }

    static func fold(_ character: Character) -> Character {
        if let ascii = character.asciiValue {
            return ascii >= 65 && ascii <= 90 ? Character(UnicodeScalar(ascii + 32)) : character
        }
        let lower = character.lowercased()
        return lower.count == 1 ? lower.first! : character
    }

    static func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
}
