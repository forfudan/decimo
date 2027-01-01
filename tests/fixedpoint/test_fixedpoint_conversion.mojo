"""
Tests how a FixedPointDecimal is made, read and written:
1. literals, integers and unscaled values
2. text, with and without a rounding mode
3. Decimal128, BigDecimal, Int and Float64
4. comparison, hash and the small properties.
"""

from std import testing

from decimo import BigDecimal, Dec128, FixedDec, FixedPointDecimal

comptime Price = FixedPointDecimal[12, 2]
comptime Rate = FixedPointDecimal[5, 4]
comptime Whole = FixedPointDecimal[38, 0]
comptime Fraction = FixedPointDecimal[38, 38]


def assert_text[T: Writable](value: T, expected: String) raises:
    """Compares a number with its text."""
    testing.assert_equal(String(value), expected)


def test_literals() raises:
    """Literals are exact, up to the limits of the type."""
    var a: Price = 5
    var b: Price = 1.25
    var c: Price = -9999999999.99
    var d: Whole = 99999999999999999999999999999999999999
    var e: Whole = -99999999999999999999999999999999999999
    var f: Fraction = 0.00000000000000000000000000000000000001
    var g: FixedPointDecimal[5, 5] = 0.1
    assert_text(a, "5.00")
    assert_text(b, "1.25")
    testing.assert_true(c == Price.MIN())
    testing.assert_true(d == Whole.MAX())
    testing.assert_true(e == Whole.MIN())
    testing.assert_equal(f.unscaled(), 1)
    testing.assert_equal(g.unscaled(), 10000)


def test_integers() raises:
    """Integers of any type are checked before they are narrowed."""
    var n = 7
    assert_text(Price(n), "7.00")
    assert_text(Price(Int8(-7)), "-7.00")
    assert_text(Price(UInt64(7)), "7.00")
    assert_text(Whole(UInt64.max), "18446744073709551615")
    with testing.assert_raises(contains="9223372036854775807 does not fit"):
        _ = Price(Int.max)
    with testing.assert_raises(contains="does not fit"):
        _ = Price(Int128.min)
    with testing.assert_raises(contains="does not fit"):
        _ = Whole(UInt256.max)
    with testing.assert_raises(contains="does not fit"):
        _ = Whole(Int256.min)
    with testing.assert_raises(contains="does not fit"):
        _ = FixedPointDecimal[5, 5](Int(1))
    assert_text(FixedPointDecimal[5, 5](Int(0)), "0.00000")


def test_unscaled() raises:
    """The stored integer, as Arrow and databases have it."""
    assert_text(Price.from_unscaled(12345), "123.45")
    assert_text(Price.from_unscaled(Int32(-5)), "-0.05")
    testing.assert_equal(Price("123.45").unscaled(), 12345)
    testing.assert_equal(Price("-0.01").unscaled(), -1)
    with testing.assert_raises(contains="The largest one is 999999999999."):
        _ = Price.from_unscaled(Int64(1000000000000))
    # 2^64 + 12345 would be 12345 in 64 bits.
    with testing.assert_raises(contains="does not fit"):
        _ = Price.from_unscaled((Int128(1) << 64) + 12345)
    with testing.assert_raises(contains="does not fit"):
        _ = Whole.from_unscaled(UInt256.max)
    with testing.assert_raises(contains="does not fit"):
        _ = Whole.from_unscaled(Int128.min)
    testing.assert_true(Price.MAX().is_valid())
    testing.assert_true(Price.MIN().is_valid())


def test_layout() raises:
    """A list has the layout of an Arrow decimal128 column."""
    var column: List[Price] = [1, -2, 1.25]
    var words = column.unsafe_ptr().unsafe_bitcast[UInt64]()
    testing.assert_equal(words[unsafe_offset=0], 100)
    testing.assert_equal(words[unsafe_offset=1], 0)
    testing.assert_equal(words[unsafe_offset=2], UInt64.max - 199)
    testing.assert_equal(words[unsafe_offset=3], UInt64.max)
    testing.assert_equal(words[unsafe_offset=4], 125)
    # A value from elsewhere may not fit the precision.
    var foreign = List[Int128](length=1, fill=Int128.min)
    var value = foreign.unsafe_ptr().unsafe_bitcast[Price]()[unsafe_offset=0]
    testing.assert_false(value.is_valid())
    for unscaled in [Int128(10) ** 12, -(Int128(10) ** 12)]:
        foreign[0] = unscaled
        value = foreign.unsafe_ptr().unsafe_bitcast[Price]()[unsafe_offset=0]
        testing.assert_false(value.is_valid())


def test_text() raises:
    """Text is read exactly, or not at all."""
    assert_text(Price("123.45"), "123.45")
    assert_text(Price("1.2300"), "1.23")
    assert_text(Price("-.5"), "-0.50")
    assert_text(Price("1.2345E+2"), "123.45")
    assert_text(Price("1_000"), "1000.00")
    assert_text(Price("-0.00"), "0.00")
    assert_text(Price("0E+999999999"), "0.00")
    assert_text(Price("000000000000000000001"), "1.00")
    assert_text(Price.from_string("7"), "7.00")
    assert_text(Whole("1E+37"), "1" + "0" * 37)
    assert_text(Fraction("1E-38"), "0." + "0" * 37 + "1")
    with testing.assert_raises(contains='"1.239" has more decimal places'):
        _ = Price("1.239")
    with testing.assert_raises(contains="Name a rounding mode"):
        _ = Price("1E-999999999")
    with testing.assert_raises(contains='"12345678901" does not fit'):
        _ = Price("12345678901")
    with testing.assert_raises(contains="does not fit"):
        _ = Price("1E+999999999")
    with testing.assert_raises(contains="is not a number"):
        _ = Price("abc")
    with testing.assert_raises():
        _ = Price("")


def test_rounded_text() raises:
    """Text is rounded once, whatever its length."""
    assert_text(Price("1.239", rounding_mode=.half_even), "1.24")
    assert_text(Price("1.235", rounding_mode=.half_even), "1.24")
    assert_text(Price("1.245", rounding_mode=.half_even), "1.24")
    assert_text(Price("1.2450000001", rounding_mode=.half_even), "1.25")
    assert_text(Price("1.245", rounding_mode=.half_down), "1.24")
    assert_text(Price("1.245", rounding_mode=.half_up), "1.25")
    assert_text(Price("-1.241", rounding_mode=.floor), "-1.25")
    assert_text(Price("-1.249", rounding_mode=.ceiling), "-1.24")
    assert_text(Price("0.005", rounding_mode=.half_even), "0.00")
    assert_text(Price("0.0051", rounding_mode=.half_even), "0.01")
    assert_text(Price("1E-999999999", rounding_mode=.up), "0.01")
    assert_text(Price("1E-999999999", rounding_mode=.half_up), "0.00")
    assert_text(Price.from_string("0.999", rounding_mode=.half_up), "1.00")
    with testing.assert_raises(contains="does not fit"):
        _ = Price("9999999999.995", rounding_mode=.half_up)


def test_separators() raises:
    """Separators have to be declared, as for the other types."""
    assert_text(
        Price("1.234.567,89", separator=".", decimal_point=","), "1234567.89"
    )
    assert_text(Price("1,234.5", separator=","), "1234.50")
    assert_text(Price("1,5", decimal_point=","), "1.50")
    assert_text(
        Price("1,239", decimal_point=",", rounding_mode=.half_even), "1.24"
    )
    with testing.assert_raises(contains="separator"):
        _ = Price("1,234.5")
    var x = Price("1234567.8")
    testing.assert_equal(x.to_string(separator=","), "1,234,567.80")
    testing.assert_equal(
        x.to_string(separator=".", decimal_point=","), "1.234.567,80"
    )
    testing.assert_equal(x.to_string(), "1234567.80")
    testing.assert_equal(repr(x), 'FixedPointDecimal[12, 2]("1234567.80")')
    assert_text(Whole(5), "5")
    assert_text(Fraction(-0.5), "-0.5" + "0" * 37)


def test_between_fixed_point_types() raises:
    """A conversion does not round unless a mode is named."""
    var rate = Rate("1.0825")
    with testing.assert_raises(contains="1.0825 has more decimal places"):
        _ = rate.rescale[12, 2]()
    assert_text(rate.rescale[12, 2](.half_even), "1.08")
    assert_text(Price.from_fixed(rate, rounding_mode=.up), "1.09")
    assert_text(Price.from_fixed(Rate("1.0800")), "1.08")
    assert_text(Price("1.5").rescale[38, 20](), "1.50000000000000000000")
    with testing.assert_raises(contains="10.00 does not fit"):
        _ = Price("10.00").rescale[5, 4]()
    with testing.assert_raises(contains="FixedPointDecimal.from_fixed()"):
        _ = Rate.from_fixed(Price("10.00"))
    with testing.assert_raises(contains="does not fit"):
        _ = Price("9.99").rescale[2, 1](.half_even)


def test_decimal128() raises:
    """Conversion from and to Decimal128."""
    assert_text(Price.from_decimal128(Dec128("-7.5")), "-7.50")
    with testing.assert_raises(contains="7.125 has more decimal places"):
        _ = Price.from_decimal128(Dec128("7.125"))
    assert_text(
        Price.from_decimal128(Dec128("7.125"), rounding_mode=.half_even), "7.12"
    )
    assert_text(Price("-7.5").to_decimal128(), "-7.50")
    # Zeros are left out only if they are in the way.
    assert_text(Fraction(0.5).to_decimal128(), "0.5" + "0" * 27)
    assert_text(
        Whole("79228162514264337593543950335").to_decimal128(),
        "79228162514264337593543950335",
    )
    with testing.assert_raises(contains="is too large for a Decimal128"):
        _ = Whole("79228162514264337593543950336").to_decimal128()
    with testing.assert_raises(contains="is too large for a Decimal128"):
        _ = FixedPointDecimal[38, 2]("9" * 36).to_decimal128()
    with testing.assert_raises(contains="has more digits than a Decimal128"):
        _ = Fraction("1E-38").to_decimal128()
    assert_text(Fraction.zero().to_decimal128(), "0." + "0" * 28)


def test_bigdecimal() raises:
    """Conversion from and to BigDecimal."""
    assert_text(Price("-7.5").to_bigdecimal(), "-7.50")
    assert_text(Price.from_bigdecimal(BigDecimal("7.50000")), "7.50")
    with testing.assert_raises(contains="has more decimal places"):
        _ = Price.from_bigdecimal(BigDecimal("7.505"))
    assert_text(
        Price.from_bigdecimal(BigDecimal("7.505"), rounding_mode=.half_up),
        "7.51",
    )
    with testing.assert_raises(contains="does not fit"):
        _ = Price.from_bigdecimal(BigDecimal("1E+1000000"))


def test_one_kind_of_error() raises:
    """A number that is too large is an overflow on every way in, also if it
    has too many decimal places."""
    var text = "99999999999.999"
    with testing.assert_raises(contains="OverflowError"):
        _ = Price(text)
    with testing.assert_raises(contains="OverflowError"):
        _ = Price.from_decimal128(Dec128(text))
    with testing.assert_raises(contains="OverflowError"):
        _ = Price.from_fixed(FixedPointDecimal[20, 3](text))
    with testing.assert_raises(contains="FixedPointDecimal.from_bigdecimal()"):
        _ = Price.from_bigdecimal(BigDecimal(text))


def test_int_and_float() raises:
    """`Int()` cuts off, `Float64()` takes the nearest."""
    testing.assert_equal(Int(Price("5.99")), 5)
    testing.assert_equal(Int(Price("-5.99")), -5)
    testing.assert_equal(Int(Whole("-9223372036854775808")), Int.min)
    with testing.assert_raises(contains="does not fit in an Int"):
        _ = Int(Whole("9223372036854775808"))
    testing.assert_true(Float64(Price("0.1")) == 0.1)
    testing.assert_true(Float64(Price("-123.45")) == -123.45)
    # 10^19 does not fit in an `Int`.
    testing.assert_true(Float64(FixedPointDecimal[19, 19](0.1)) == 0.1)
    testing.assert_true(Float64(Fraction(0.1)) == 0.1)
    testing.assert_true(
        Float64(FixedPointDecimal[20, 2]("123456789012345678.91"))
        == 123456789012345678.91
    )


def test_comparison() raises:
    """Comparison, hash and the small properties."""
    var a = Price("1.10")
    var b = Price("1.20")
    testing.assert_true(a < b and a <= b and b > a and b >= a and a != b)
    testing.assert_true(a == 1.1 and a < 2 and a <= 1.10 and a >= 1.10)
    testing.assert_true(min(a, b) == a and max(a, b) == b)
    testing.assert_equal(hash(a), hash(Price("1.1")))
    testing.assert_equal(a.sign(), 1)
    testing.assert_equal((-a).sign(), -1)
    testing.assert_equal(Price.zero().sign(), 0)
    testing.assert_true(a.is_positive() and not a.is_negative())
    testing.assert_true((-a).is_negative() and not (-a).is_positive())
    testing.assert_true(Price.zero().is_zero() and not Price.zero())
    testing.assert_true(Bool(a) and not a.is_zero())


def test_text_with_as_many_digits_as_fit() raises:
    """Digits are read and written in parts of 19, so lengths around that."""
    for count in [1, 18, 19, 20, 21, 37, 38]:
        var nines = "9" * count
        testing.assert_equal(
            String(FixedPointDecimal[38, 0].from_string(nines)), nines
        )
        testing.assert_equal(
            String(FixedPointDecimal[38, 38].from_string("-0." + nines)),
            "-0." + nines + "0" * (38 - count),
        )
        # A part of zeros keeps all its zeros.
        var power = "1" + "0" * (count - 1)
        testing.assert_equal(
            String(FixedPointDecimal[38, 0].from_string(power)), power
        )
    # Zeros in front do not count as digits of the value.
    testing.assert_equal(
        String(FixedPointDecimal[12, 2].from_string("0" * 40 + "7.5")), "7.50"
    )
    with testing.assert_raises(contains="does not fit"):
        _ = FixedPointDecimal[38, 0].from_string("9" * 39)


def tenfold[p: Int, s: Int](x: FixedDec[p, s]) raises -> FixedDec[p, s]:
    """Takes any of the types by the short name."""
    return x * 10


def test_short_name() raises:
    """`FixedDec` is the same type as `FixedPointDecimal`."""
    var short: FixedDec[12, 2] = 1.25
    var full: FixedPointDecimal[12, 2] = short
    testing.assert_equal(String(short + full), "2.50")
    testing.assert_equal(String(tenfold(full)), "12.50")


def read_or_error(text: String) -> String:
    """What the text gives, without the text that an error repeats."""
    try:
        return String(Price.from_string(text))
    except e:
        return "ValueError" if "ValueError" in String(e) else "OverflowError"


def test_plain_text_reads_like_all_other_text() raises:
    """Plain text has a reader of its own; an exponent of 0 avoids it."""
    for text in [
        "0",
        "-0",
        "5",
        "+5",
        "5.",
        ".5",
        "-.5",
        "007.50",
        "1.005",
        "0.000",
        "9999999999.99",
        "10000000000",
        "-10000000000.00",
        "1234567890123.4",
    ]:
        testing.assert_equal(
            read_or_error(String(text)),
            read_or_error(String(text) + "e0"),
            text,
        )
    # These are not numbers, with an exponent or without.
    for text in ["", ".", "-", "+.", "1.2.3", "--1", "1-"]:
        testing.assert_equal(read_or_error(String(text)), "ValueError", text)
        testing.assert_equal(read_or_error(String(text) + "e0"), "ValueError")


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
