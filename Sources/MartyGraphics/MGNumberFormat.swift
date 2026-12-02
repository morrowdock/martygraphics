// SPDX-License-Identifier: Apache-2.0

/// Foundation number text without Foundation (portability step 2, docs/PORTABILITY-STEP2-NUMBERS.md).
///
/// Apple `String(format:)` has two number paths, and this file copies both:
///
/// - **No locale** (`fixed`, `scientific`, `general`): C `printf`. The exact binary value is rounded once, half to
///   even. A negative value keeps its sign even when it rounds to zero (`-0.00`). NaN is `nan`; infinity is `inf`.
/// - **With a locale** (`posixGeneral`, for `en_US_POSIX`): CoreFoundation formats through ICU. It rounds the shortest
///   round-trip decimal of the value, not the binary value, half to even; `%g` switches to `E±XX` on the unrounded
///   magnitude; NaN is `NaN` and infinity is `INF`.
///
/// The decimal point is always `.` and there is no digit grouping. `NumberFormatTests` compares this file with
/// Foundation on the shared fixtures and a seeded sweep. The file uses the standard library only.
enum MGNumberFormat {
    /// The largest precision; a larger one is clamped, and a negative one is 0. The switched callers pass 4 or less.
    static let maxPrecision = 100

    /// `String(format: "%.<decimals>f", value)`.
    static func fixed(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return nonFinite(value) }
        let d: Int = clamp(decimals)
        let digits: Digits = exact(value.magnitude, unlessBelow: d)
        let r: Digits = digits.rounded(keeping: digits.point + d)
        return sign(value) + r.fixedText(decimals: d)
    }

    /// `String(format: "%.<decimals>e", value)`.
    static func scientific(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return nonFinite(value) }
        let d: Int = clamp(decimals)
        let r: Digits = exact(value.magnitude).rounded(keeping: d + 1)
        return sign(value) + r.scientificText(decimals: d, marker: 101)
    }

    /// `String(format: "%.<significant>g", value)`: `%e` style when the rounded exponent is below -4 or at least the
    /// precision, else `%f` style; then trailing fraction zeros and a bare decimal point are removed.
    static func general(_ value: Double, significant: Int) -> String {
        guard value.isFinite else { return nonFinite(value) }
        let p: Int = max(1, clamp(significant))
        let r: Digits = exact(value.magnitude).rounded(keeping: p)
        let x: Int = r.isZero ? 0 : r.point - 1
        let text: String = (-4..<p).contains(x) ? r.fixedText(decimals: p - 1 - x) : r.scientificText(decimals: p - 1, marker: 101)
        return sign(value) + trimmedFraction(text)
    }

    /// The number text of `MGPhysics.format(_:unit:)`: `%.0f` from 100, `%.1f` from 10, else `%.2f`; trailing fraction
    /// zeros and a bare point removed; `-0` shown as `0`; `—` when the value is not finite.
    static func label(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let a: Double = value.magnitude
        let decimals: Int = a >= 100 ? 0 : a >= 10 ? 1 : 2
        let text: String = trimmedFraction(fixed(value, decimals: decimals))
        return text == "-0" ? "0" : text
    }

    /// `String(format: "%.<significant>g", locale: Locale(identifier: "en_US_POSIX"), value)`. The digits are the
    /// shortest round-trip decimal (`description`), rounded half to even to `significant` digits. The `E±XX` form is
    /// used when the magnitude, before rounding, is below 10^-4 or above 10^significant; trailing fraction zeros and a
    /// bare point are removed.
    static func posixGeneral(_ value: Double, significant: Int) -> String {
        if value.isNaN { return value.sign == .minus ? "-NaN" : "NaN" }
        guard value.isFinite else { return value < 0 ? "-INF" : "INF" }
        let p: Int = max(1, clamp(significant))
        let a: Double = value.magnitude
        let r: Digits = shortest(a).rounded(keeping: p)
        let large: Double = Double("1e\(p)") ?? .infinity
        let text: String = a != 0 && (a < 0.0001 || a > large)
            ? r.scientificText(decimals: p - 1, marker: 69)
            : r.fixedText(decimals: max(0, r.digits.count - r.point))
        return sign(value) + trimmedFraction(text)
    }

    /// The axis tick text of `MGVideoDrawing.tick(_:)`: `posixGeneral` with 4 digits, and negative zero shown as `0`.
    static func tick(_ value: Double) -> String {
        posixGeneral(value == 0 ? 0.0 : value, significant: 4)
    }

    private static func clamp(_ precision: Int) -> Int { min(max(precision, 0), maxPrecision) }

    private static func sign(_ value: Double) -> String { value.sign == .minus ? "-" : "" }

    private static func nonFinite(_ value: Double) -> String { value.isNaN ? "nan" : value < 0 ? "-inf" : "inf" }

    /// Removes trailing zeros after a decimal point, then the point itself, and keeps any `e±XX` or `E±XX` suffix.
    private static func trimmedFraction(_ text: String) -> String {
        let e: String.Index = text.firstIndex(where: { $0 == "e" || $0 == "E" }) ?? text.endIndex
        var body: Substring = text[..<e]
        if body.contains(".") {
            while body.hasSuffix("0") { body.removeLast() }
            if body.hasSuffix(".") { body.removeLast() }
        }
        return String(body) + String(text[e...])
    }

    /// A non-negative decimal number 0.d₁d₂… × 10^point. `digits` are 0...9; an empty list is zero.
    struct Digits: Equatable {
        var digits: [UInt8]
        var point: Int

        var isZero: Bool { digits.isEmpty }

        private func digit(_ index: Int) -> UInt8 { index >= 0 && index < digits.count ? digits[index] : 0 }

        /// Keeps the leading `n` digits and rounds the rest away, half to even. The digits have no trailing zeros, so
        /// any digit after the first dropped one is nonzero. `n` may be negative or past the end.
        func rounded(keeping n: Int) -> Digits {
            guard n < digits.count else { return self }
            guard n >= 0 else { return Digits(digits: [], point: 0) }
            let first: UInt8 = digits[n]
            let exactHalf: Bool = first == 5 && n + 1 == digits.count
            let odd: Bool = n > 0 && digits[n - 1] % 2 == 1
            var kept: [UInt8] = Array(digits[0..<n])
            guard first > 5 || (first == 5 && !exactHalf) || (exactHalf && odd) else {
                while kept.last == 0 { kept.removeLast() }
                return Digits(digits: kept, point: kept.isEmpty ? 0 : point)
            }
            var i: Int = n - 1
            while i >= 0 && kept[i] == 9 { kept[i] = 0; i -= 1 }
            if i >= 0 { kept[i] += 1 } else { kept.insert(1, at: 0) }
            let up: Int = i >= 0 ? point : point + 1
            while kept.last == 0 { kept.removeLast() }
            return Digits(digits: kept, point: up)
        }

        /// `ddd.fff` with exactly `decimals` fraction digits and at least one integer digit.
        func fixedText(decimals: Int) -> String {
            var out: [UInt8] = []
            out.reserveCapacity(max(point, 1) + decimals + 1)
            if point <= 0 { out.append(48) } else { for i in 0..<point { out.append(48 + digit(i)) } }
            if decimals > 0 {
                out.append(46)
                for i in point..<(point + decimals) { out.append(48 + digit(i)) }
            }
            return String(decoding: out, as: UTF8.self)
        }

        /// `d.ddde±XX` with exactly `decimals` fraction digits and at least two exponent digits; `marker` is the
        /// ASCII code of `e` or `E`.
        func scientificText(decimals: Int, marker: UInt8) -> String {
            var out: [UInt8] = [48 + digit(0)]
            if decimals > 0 {
                out.append(46)
                for i in 1...decimals { out.append(48 + digit(i)) }
            }
            let e: Int = isZero ? 0 : point - 1
            out.append(contentsOf: [marker, e < 0 ? 45 : 43])
            let magnitude: String = String(e.magnitude)
            if magnitude.count < 2 { out.append(48) }
            out.append(contentsOf: magnitude.utf8)
            return String(decoding: out, as: UTF8.self)
        }
    }

    /// The exact decimal value of a finite, non-negative double, without trailing zeros. When `decimals` is given and
    /// the value is below 2^-(4·decimals+5), which is less than half of 10^-decimals, it returns zero at once: `%f`
    /// with that many decimals rounds the value to zero either way.
    static func exact(_ magnitude: Double, unlessBelow decimals: Int? = nil) -> Digits {
        guard magnitude != 0 else { return Digits(digits: [], point: 0) }
        if let d = decimals, magnitude.exponent < -(4 * d + 5) { return Digits(digits: [], point: 0) }
        let bits: UInt64 = magnitude.bitPattern
        let biased: Int = Int(bits >> 52)
        let fraction: UInt64 = bits & 0x000F_FFFF_FFFF_FFFF
        var m: UInt64 = biased == 0 ? fraction : fraction | (1 << 52)
        var e: Int = biased == 0 ? -1074 : biased - 1075
        let zeros: Int = m.trailingZeroBitCount
        m >>= UInt64(zeros)
        e += zeros
        // m · 2^e as a base-10⁹ integer: m · 2^e when e ≥ 0, else m · 5^-e with the point moved -e places.
        var limbs: [UInt64] = [m % billion, (m / billion) % billion, m / (billion * billion)]
        var remaining: Int = abs(e)
        let step: Int = e >= 0 ? 30 : 13
        let unit: UInt64 = e >= 0 ? 2 : 5
        let chunk: UInt64 = e >= 0 ? 1 << 30 : 1_220_703_125
        while remaining >= step {
            multiply(&limbs, by: chunk)
            remaining -= step
        }
        if remaining > 0 { multiply(&limbs, by: power(unit, remaining)) }
        while limbs.count > 1 && limbs[limbs.count - 1] == 0 { limbs.removeLast() }
        var digits: [UInt8] = []
        digits.reserveCapacity(limbs.count * 9)
        var nine: [UInt8] = Array(repeating: 0, count: 9)
        for index in stride(from: limbs.count - 1, through: 0, by: -1) {
            var limb: UInt64 = limbs[index]
            for j in stride(from: 8, through: 0, by: -1) {
                nine[j] = UInt8(limb % 10)
                limb /= 10
            }
            let skip: Int = digits.isEmpty ? (nine.firstIndex(where: { $0 != 0 }) ?? 9) : 0
            digits.append(contentsOf: nine[skip...])
        }
        let point: Int = digits.count - (e < 0 ? -e : 0)
        while digits.last == 0 { digits.removeLast() }
        return Digits(digits: digits, point: point)
    }

    /// The shortest decimal that reads back as the same finite, non-negative double, from the standard library's
    /// `description` (for example `1e-05`, `0.0001`, `12345.0`, `1.2345678901234569e+23`), without trailing zeros.
    static func shortest(_ magnitude: Double) -> Digits {
        guard magnitude != 0 else { return Digits(digits: [], point: 0) }
        let text: String = magnitude.description
        let parts: [Substring] = text.split(separator: "e", maxSplits: 1)
        var digits: [UInt8] = []
        var point: Int = parts.count == 2 ? Int(parts[1]) ?? 0 : 0
        var afterPoint: Bool = false
        for c in parts[0].utf8 {
            if c == 46 { afterPoint = true; continue }
            digits.append(c - 48)
            if !afterPoint { point += 1 }
        }
        while digits.first == 0 { digits.removeFirst(); point -= 1 }
        while digits.last == 0 { digits.removeLast() }
        return Digits(digits: digits, point: point)
    }

    private static let billion: UInt64 = 1_000_000_000

    private static func power(_ base: UInt64, _ k: Int) -> UInt64 {
        var p: UInt64 = 1
        for _ in 0..<k { p *= base }
        return p
    }

    /// limbs · factor, base 10⁹, little-endian; factor ≤ 5^13 keeps every product below 2^64.
    private static func multiply(_ limbs: inout [UInt64], by factor: UInt64) {
        var carry: UInt64 = 0
        for i in limbs.indices {
            let x: UInt64 = limbs[i] * factor + carry
            limbs[i] = x % billion
            carry = x / billion
        }
        while carry > 0 {
            limbs.append(carry % billion)
            carry /= billion
        }
    }
}
