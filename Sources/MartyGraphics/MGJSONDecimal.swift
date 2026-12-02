// SPDX-License-Identifier: Apache-2.0
// Swift standard library only (portability step 2, seam 1).

/// The Foundation `Decimal` that the system JSON parser makes of a long number token on macOS 27.2.1, and its
/// `doubleValue`.
///
/// The rules follow `Decimal._decimal(from:)`, `compact()` and `doubleValue` of swift-foundation at `swift-6.1-RELEASE`
/// (Apache-2.0, `Sources/FoundationEssentials/Decimal`). Mac mini probes showed that macOS 27.2.1 truncates as that
/// version does; later swift-foundation rounds instead.
///
/// - Digits go into a 128-bit significand. From the first digit that does not fit, the rest are dropped, not rounded:
///   each dropped integer digit adds one to the exponent, a dropped fraction digit changes nothing.
/// - Each kept fraction digit subtracts one from the exponent. The exponent must stay in −128…127 at every step, the
///   written exponent must be at most 254 in magnitude, and their sum must be in −128…127; else there is no value.
/// - `compact()` removes trailing zeros and multiplies back while the exponent is above 127. A zero is +0.
/// - `doubleValue` adds the 16-bit words in a `Double`, then multiplies or divides by 10 once per exponent step, so it
///   is not correctly rounded.
struct MGJSONDecimal {
    let negative: Bool
    let significand: MGUInt128
    let exponent: Int

    /// nil when `Decimal(string:)` gives nil. `text` is a JSON number token.
    init?(_ text: UnsafeBufferPointer<UInt8>) {
        var scan = MGDecimalScan()
        var i = 0
        let negative = text.first == UInt8(ascii: "-")
        if negative { i = 1 }
        while i < text.count, let d = Self.digit(text[i]) {
            guard scan.integerDigit(d) else { return nil }
            i += 1
        }
        if i < text.count, text[i] == UInt8(ascii: ".") {
            i += 1
            while i < text.count, let d = Self.digit(text[i]) {
                guard scan.fractionDigit(d) else { return nil }
                i += 1
            }
        }
        if i < text.count {
            guard let e = Self.exponent(text, after: i, base: scan.exponent) else { return nil }
            scan.exponent = e
        }
        var s = scan.significand
        var e = scan.exponent
        if !s.isZero {
            Self.compact(&s, &e)
        }
        self.negative = negative && !s.isZero
        self.significand = s
        self.exponent = e
    }

    private static func digit(_ b: UInt8) -> Int? {
        b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9") ? Int(b - UInt8(ascii: "0")) : nil
    }

    /// `e`, an optional sign and digits at `start`: `base` plus the written exponent, or nil when the written exponent
    /// passes 254 or the sum leaves −128…127.
    private static func exponent(_ text: UnsafeBufferPointer<UInt8>, after start: Int, base: Int) -> Int? {
        var i = start + 1
        var negative = false
        if i < text.count, text[i] == UInt8(ascii: "-") || text[i] == UInt8(ascii: "+") {
            negative = text[i] == UInt8(ascii: "-")
            i += 1
        }
        var e = 0
        while i < text.count, let d = digit(text[i]) {
            e = 10 * e + d
            if e > 254 { return nil }
            i += 1
        }
        let sum = base + (negative ? -e : e)
        return (-128...127).contains(sum) ? sum : nil
    }

    /// `compact()`: remove trailing decimal zeros, then multiply back while the exponent is above 127.
    private static func compact(_ s: inout MGUInt128, _ e: inout Int) {
        while true {
            let (q, r) = s.dividedByTen()
            guard r == 0 else { break }
            s = q
            e += 1
        }
        while e > 127 {
            s = s.timesTen(plus: 0) ?? MGUInt128.max   // cannot overflow: it only undoes the loop above
            e -= 1
        }
    }

    /// Foundation's `Decimal.doubleValue`.
    var doubleValue: Double {
        var d = 0.0
        for word in significand.words16.reversed() { d = d * 65536 + Double(word) }
        if exponent < 0 {
            for _ in exponent..<0 { d /= 10.0 }
        } else {
            for _ in 0..<exponent { d *= 10.0 }
        }
        return negative ? -d : d
    }
}

/// The digit loops of `Decimal._decimal(from:)` at swift-foundation 6.1.
struct MGDecimalScan {
    var significand = MGUInt128(0)
    var exponent = 0
    var full = false

    /// One integer digit; false when the exponent would pass 127.
    mutating func integerDigit(_ d: Int) -> Bool {
        if !full, let next = significand.timesTen(plus: d) {
            significand = next
            return true
        }
        full = true
        guard exponent < 127 else { return false }
        exponent += 1
        return true
    }

    /// One fraction digit; false when the exponent would pass −128.
    mutating func fractionDigit(_ d: Int) -> Bool {
        guard !full else { return true }
        guard let next = significand.timesTen(plus: d) else {
            full = true
            return true
        }
        significand = next
        guard exponent > -128 else { return false }
        exponent -= 1
        return true
    }
}

/// An unsigned 128-bit integer with the few operations `MGJSONDecimal` needs. (The standard library's `UInt128` needs
/// macOS 15 and iOS 18; the package supports macOS 14 and iOS 17.)
struct MGUInt128: Equatable {
    var hi: UInt64
    var lo: UInt64

    init(hi: UInt64, lo: UInt64) { self.hi = hi; self.lo = lo }
    init(_ v: UInt64) { self.init(hi: 0, lo: v) }

    static let max = MGUInt128(hi: .max, lo: .max)

    var isZero: Bool { hi == 0 && lo == 0 }
    var leadingZeroBitCount: Int { hi == 0 ? 64 + lo.leadingZeroBitCount : hi.leadingZeroBitCount }

    /// `self * 10 + digit`, or nil past 2^128 − 1 (where Foundation's eight 16-bit words overflow).
    func timesTen(plus digit: Int) -> MGUInt128? {
        let low = lo.multipliedFullWidth(by: 10)
        let (high, o1) = hi.multipliedReportingOverflow(by: 10)
        let (h2, o2) = high.addingReportingOverflow(low.high)
        guard !o1, !o2 else { return nil }
        let (l, carry) = low.low.addingReportingOverflow(UInt64(digit))
        let (h3, o3) = h2.addingReportingOverflow(carry ? 1 : 0)
        return o3 ? nil : MGUInt128(hi: h3, lo: l)
    }

    /// Quotient and remainder by 10.
    func dividedByTen() -> (MGUInt128, UInt64) {
        let (h, rh) = hi.quotientAndRemainder(dividingBy: 10)
        let (l, rl) = UInt64(10).dividingFullWidth((rh, lo))
        return (MGUInt128(hi: h, lo: l), rl)
    }

    /// The 16-bit words in use, least significant first (`Decimal._mantissa` up to `_length`).
    var words16: [UInt16] {
        let used = (128 - leadingZeroBitCount + 15) / 16
        return (0..<used).map { k in UInt16(truncatingIfNeeded: k < 4 ? lo >> (16 * k) : hi >> (16 * (k - 4))) }
    }
}
