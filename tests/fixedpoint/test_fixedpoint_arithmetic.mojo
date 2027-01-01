"""
Tests the arithmetic of FixedPointDecimal:
1. the operators within one type, with integers and with literals
2. exact results, and the types they have
3. multiply_to() and true_divide_to(), against exact BigDecimal arithmetic
4. rounding, and the limits of every intermediate number.
"""

from std import testing
from std.random import random_ui64, seed

from decimo import (
    BaseError,
    BigDecimal,
    ErrorKind,
    FixedPointDecimal,
    RoundingMode,
)
from decimo.traits import Numeric

comptime Price = FixedPointDecimal[12, 2]
comptime Rate = FixedPointDecimal[5, 4]
comptime Whole = FixedPointDecimal[38, 0]
comptime Fraction = FixedPointDecimal[38, 38]


def assert_text[T: Writable](value: T, expected: String) raises:
    """Compares a number with its text."""
    testing.assert_equal(String(value), expected)


def test_operators() raises:
    """The operators for two values of one type."""
    var a = Price("10.00")
    var b = Price("3.00")
    assert_text(a + b, "13.00")
    assert_text(a - b, "7.00")
    assert_text(a * b, "30.00")
    assert_text(a / b, "3.33")
    assert_text(a // b, "3.00")
    assert_text(a % b, "1.00")
    assert_text(-a // b, "-3.00")
    assert_text(-a % b, "-1.00")
    assert_text(a % -b, "1.00")
    var parts = (-a).__divmod__(b)
    assert_text(parts[0], "-3.00")
    assert_text(parts[1], "-1.00")
    assert_text(-a, "-10.00")
    assert_text(+a, "10.00")
    assert_text(abs(-a), "10.00")
    assert_text(Price("0.05") * Price("0.05"), "0.00")
    assert_text(Price("0.05").multiply(Price("0.05"), .up), "0.01")
    assert_text(a.true_divide(b, .up), "3.34")
    assert_text(a.multiply(b), "30.00")
    assert_text(a.true_divide(b), "3.33")


def test_operators_with_numbers() raises:
    """An `Int` and literals, on both sides and in place."""
    var a = Price("10.00")
    var n = 3
    assert_text(a * n, "30.00")
    assert_text(n * a, "30.00")
    assert_text(a / n, "3.33")
    assert_text(a * 3, "30.00")
    assert_text(3 * a, "30.00")
    assert_text(a / 3, "3.33")
    assert_text(a * 1.5, "15.00")
    assert_text(1.5 * a, "15.00")
    assert_text(a / 1.5, "6.67")
    assert_text(a + 1, "11.00")
    assert_text(1 + a, "11.00")
    assert_text(a + 1.25, "11.25")
    assert_text(1 - a, "-9.00")
    assert_text(1 / a, "0.10")
    assert_text(25 // a, "2.00")
    assert_text(25 % a, "5.00")
    a += 1
    a -= 0.5
    assert_text(a, "10.50")
    a *= 2
    a *= n
    a *= 0.5
    assert_text(a, "31.50")
    a /= 2
    a /= n
    a /= 0.5
    assert_text(a, "10.50")
    a //= 3
    assert_text(a, "3.00")
    a %= 2
    assert_text(a, "1.00")
    # The factor does not have to fit in the type.
    var tiny = FixedPointDecimal[5, 5]("0.00300")
    tiny *= 2
    assert_text(tiny, "0.00600")
    tiny /= 4
    assert_text(tiny, "0.00150")


def test_integers_at_the_limits() raises:
    """An `Int` is never cut to the width of the value."""
    var four = FixedPointDecimal[9, 2].from_unscaled(4)
    with testing.assert_raises(contains="does not fit"):
        _ = four * (1 << 62)
    assert_text(Whole(1) * Int.min, "-9223372036854775808")
    assert_text(Whole(1) * -9223372036854775808, "-9223372036854775808")
    assert_text(Whole(Int.min) / Int.min, "1")
    assert_text(Price(1) / Int.min, "0.00")


def test_errors() raises:
    """The kinds of the errors."""

    def kind_of_sum(a: Price, b: Price) -> Optional[ErrorKind]:
        try:
            _ = a + b
        except e:
            return e.kind
        return None

    testing.assert_true(kind_of_sum(Price.MAX(), 0.01).value() == .overflow)
    testing.assert_true(kind_of_sum(Price.MIN(), -0.01).value() == .overflow)
    testing.assert_false(Bool(kind_of_sum(Price.MAX(), -0.01)))
    testing.assert_false(Bool(kind_of_sum(Price.MAX(), Price.MIN())))

    var zero = Price.zero()
    with testing.assert_raises(contains="ZeroDivisionError"):
        _ = Price(1) / zero
    with testing.assert_raises(contains="ZeroDivisionError"):
        _ = Price(1) / 0
    with testing.assert_raises(contains="ZeroDivisionError"):
        _ = Price(1) // zero
    with testing.assert_raises(contains="ZeroDivisionError"):
        _ = Price(1) % zero
    with testing.assert_raises(contains="ZeroDivisionError"):
        _ = zero.true_divide_to[38, 38](zero, .up)
    with testing.assert_raises(contains="Its largest value is 9999999999.99."):
        _ = Price.MAX() * 2
    # An error names the function that was called.
    with testing.assert_raises(contains="FixedPointDecimal.__mul__()"):
        _ = Price.MAX() * 2
    with testing.assert_raises(contains="FixedPointDecimal.__truediv__()"):
        _ = Price.MAX() / 0
    with testing.assert_raises(contains="FixedPointDecimal.multiply()"):
        _ = Price.MAX().multiply(Price.MAX())
    with testing.assert_raises(contains="FixedPointDecimal.multiply_to()"):
        _ = Price.MAX().multiply_to[5, 2](1, .down)
    # The quotient does not fit, the remainder does.
    var big = FixedPointDecimal[4, 2]("99.99")
    with testing.assert_raises(contains="does not fit"):
        _ = big // 0.01
    with testing.assert_raises(contains="does not fit"):
        _ = big.__divmod__(0.01)
    assert_text(big % 0.01, "0.00")


def test_sums_at_38_digits() raises:
    """A sum of two values with 38 digits can pass the largest Int128."""
    var largest = Whole.MAX()
    assert_text(largest - largest, "0")
    with testing.assert_raises(contains="does not fit"):
        _ = largest + largest
    # This sum would wrap to the smallest Int128.
    with testing.assert_raises(contains="does not fit"):
        _ = largest + Whole("70141183460469231731687303715884105729")
    with testing.assert_raises(contains="does not fit"):
        _ = Whole.MIN() - Whole("70141183460469231731687303715884105729")
    assert_text(largest - 1 + 1, "9" * 38)


def test_exact_results() raises:
    """The exact results can be assigned to a type that is written out."""
    var price = Price("123.45")
    var rate = Rate("1.0825")
    var total: FixedPointDecimal[15, 4] = price.add_exact(rate)
    assert_text(total, "124.5325")
    var other_order: FixedPointDecimal[15, 4] = rate.add_exact(price)
    testing.assert_true(total == other_order)
    var difference: FixedPointDecimal[15, 4] = price.subtract_exact(rate)
    assert_text(difference, "122.3675")
    var product: FixedPointDecimal[17, 6] = price.multiply_exact(rate)
    assert_text(product, "133.634625")
    # At the limits.
    var sum: FixedPointDecimal[13, 2] = Price.MAX().add_exact(Price.MAX())
    assert_text(sum, "19999999999.98")
    var nineteen = FixedPointDecimal[19, 19].MIN()
    assert_text(
        nineteen.multiply_exact(nineteen),
        "0.99999999999999999980000000000000000001",
    )


def add_in_any_type[
    p: Int, s: Int, q: Int, t: Int
](
    a: FixedPointDecimal[p, s], b: FixedPointDecimal[q, t]
) raises BaseError -> FixedPointDecimal[p, s]:
    """Adds two numbers in a function that does not know their types."""
    return a + b.rescale[p, s]()


def product_in_any_type[
    p: Int, s: Int, q: Int, t: Int
](a: FixedPointDecimal[p, s], b: FixedPointDecimal[q, t]) -> FixedPointDecimal[
    p + q, s + t
]:
    """Multiplies in a function that does not know the types."""
    return a.multiply_exact(b)


def total_of[T: Numeric](values: List[T]) raises T.Failure -> T:
    """Adds the values of any numeric type."""
    var result = T.zero()
    for value in values:
        result = result + value
    return result^


def squares_of[T: Numeric](values: List[T]) raises T.Failure -> T:
    """Adds the squares of the values of any numeric type."""
    var result = T.zero()
    for value in values:
        result = result + value * value
    return result^


def merge[
    s: Int, t: Int
](a: FixedPointDecimal[9, s], b: FixedPointDecimal[9, t]) raises -> Bool:
    """Compares two sums whose types are written in another order."""
    var x = a.add_exact(b)
    var y = b.add_exact(a)
    return x == type_of(x).from_fixed(y)


def test_generic_code() raises:
    """Functions over any precision, and over any numeric type."""
    assert_text(add_in_any_type(Price(5), Rate(1.5)), "6.50")
    assert_text(add_in_any_type(Price(5), Price(5)), "10.00")
    var product: FixedPointDecimal[17, 6] = product_in_any_type(
        Price(5), Rate(1.5)
    )
    assert_text(product, "7.500000")
    testing.assert_true(
        merge(FixedPointDecimal[9, 2](1.25), FixedPointDecimal[9, 3](0.125))
    )
    # Types that are not the same convert only if no digit is lost.
    var two_places = FixedPointDecimal[9, 2](1.25)
    with testing.assert_raises(contains="ValueError"):
        _ = two_places + type_of(two_places).from_fixed(
            FixedPointDecimal[9, 3](0.125)
        )

    # A type without digits before the point has no 1, but it is numeric.
    var parts = List[FixedPointDecimal[5, 5]](length=3, fill=0.25)
    assert_text(total_of(parts), "0.75000")
    testing.assert_true(Price.one() == 1)

    # Every product is rounded, so a wider type has to add them up.
    var column = List[FixedPointDecimal[5, 2]](length=100, fill=0.05)
    assert_text(squares_of(column), "0.00")
    var exact = FixedPointDecimal[38, 4].zero()
    var same = FixedPointDecimal[38, 4].zero()
    var total = FixedPointDecimal[38, 2].zero()
    for x in column:
        exact += x.multiply_exact(x).rescale[38, 4]()
        same += x.multiply_to[38, 4](x, .half_even)
        total += x.rescale[38, 2]()
    assert_text(exact, "0.2500")
    assert_text(same, "0.2500")
    assert_text(total, "5.00")


def test_one_rounding() raises:
    """Results that differ if they are rounded twice."""
    # The interest of a day.
    var balance = FixedPointDecimal[14, 2]("9989.03")
    var rate = FixedPointDecimal[6, 6]("0.043300")
    assert_text(
        balance.multiply_exact(rate).true_divide_to[14, 2](365, .half_up),
        "1.18",
    )
    # 1.01 / 2 is 0.505, above a half.
    assert_text(
        FixedPointDecimal[3, 2]("1.01").true_divide_to[3, 0](2, .half_even),
        "1",
    )
    # A tax of 19%.
    var net = Price("1.50")
    assert_text(net * 0.19, "0.28")
    assert_text(net.multiply_to[12, 2](Rate(0.19), .half_up), "0.29")
    assert_text(net.multiply_to[12, 2](3, .half_up), "4.50")
    assert_text(net.multiply_to[12, 0](1, .half_up), "2")


def test_wide_intermediates() raises:
    """Products and quotients whose exact numbers pass 128 or 256 bits."""
    # 39 digits are dropped from a product of two 64-bit numbers.
    var a = FixedPointDecimal[38, 20]("0.18446744073709551615")
    var b = FixedPointDecimal[38, 19]("1.8446744073709551615")
    assert_text(a.multiply_to[38, 0](b, .half_even), "0")
    assert_text(a.multiply_to[38, 0](b, .up), "1")
    # 76 digits are dropped.
    assert_text(Fraction.MAX().multiply_to[38, 0](Fraction.MAX(), .down), "0")
    assert_text(
        Fraction.MAX().multiply_to[38, 0](Fraction.MAX(), .half_even), "1"
    )
    # The dividend would have 379 bits.
    with testing.assert_raises(contains="does not fit"):
        _ = Whole.MAX().true_divide_to[38, 38](Fraction.MAX(), .down)
    with testing.assert_raises(contains="does not fit"):
        _ = Whole("7E+29").true_divide_to[38, 10](Fraction(0.7), .down)
    assert_text(
        Whole("7E+26").true_divide_to[38, 10](Fraction(0.7), .down),
        "1" + "0" * 27 + "." + "0" * 10,
    )
    # The divisor passes 128 bits, so the quotient is below one.
    assert_text(Fraction(0.5).true_divide_to[38, 0](Whole.MAX(), .down), "0")
    assert_text(Fraction(0.5).true_divide_to[38, 0](Whole.MAX(), .up), "1")
    assert_text(Fraction(0.5).true_divide_to[38, 0](4, .half_even), "0")
    assert_text(Fraction(0.5).true_divide_to[38, 0](4, .ceiling), "1")
    # Half of 10^38 is compared without doubling the remainder.
    assert_text(Fraction(0.5).rescale[38, 0](.half_even), "0")
    assert_text(Fraction(0.5).rescale[38, 0](.half_up), "1")
    assert_text(Fraction.MAX().rescale[38, 0](.half_down), "1")
    # Scaling 2^90 up by 38 digits does not wrap.
    with testing.assert_raises(contains="does not fit"):
        _ = Whole("1237940039285380274899124224").rescale[38, 38]()


def test_quotients_at_the_limit() raises:
    """Quotients next to the first number that does not fit, and to a half."""
    comptime Small = FixedPointDecimal[3, 1]
    comptime Wide = FixedPointDecimal[6, 3]
    # 99.949, 99.950 and 99.951 to one place.
    assert_text(Wide("99.949").true_divide_to[3, 1](1, .half_up), "99.9")
    for text in ["99.950", "99.951"]:
        with testing.assert_raises(contains="does not fit"):
            _ = Wide(text).true_divide_to[3, 1](1, .half_up)
    assert_text(Wide("99.950").true_divide_to[3, 1](1, .half_down), "99.9")
    assert_text(Wide("99.850").true_divide_to[3, 1](1, .half_even), "99.8")
    testing.assert_true(Small.MAX() == 99.9)
    # A shift above 38, where the dividend is checked first.
    comptime Tiny = FixedPointDecimal[38, 38]
    assert_text(
        Tiny("1E-38").true_divide_to[38, 38](Tiny(0.1), .down),
        "0." + "0" * 36 + "10",
    )
    assert_text(
        Whole(1).true_divide_to[38, 1](Tiny("1E-36"), .down),
        "1" + "0" * 36 + ".0",
    )
    with testing.assert_raises(contains="does not fit"):
        _ = Whole(1).true_divide_to[38, 1](Tiny("1E-37"), .down)


def test_round() raises:
    """The `round()` method keeps the type."""
    var x = Price("123.45")
    assert_text(x.round(1), "123.40")
    assert_text(x.round(1, .half_up), "123.50")
    assert_text(x.round(0, .floor), "123.00")
    assert_text((-x).round(0, .floor), "-124.00")
    assert_text((-x).round(0, .ceiling), "-123.00")
    assert_text(x.round(-2), "100.00")
    assert_text(x.round(-3), "0.00")
    assert_text(x.round(2), "123.45")
    assert_text(x.round(Int.max), "123.45")
    assert_text(x.round(Int.min), "0.00")
    with testing.assert_raises(contains="does not fit"):
        _ = x.round(Int.min, .up)
    with testing.assert_raises(contains="does not fit"):
        _ = FixedPointDecimal[3, 2]("9.99").round(1)
    with testing.assert_raises(contains="does not fit"):
        _ = FixedPointDecimal[4, 2]("99.99").round(0, .ceiling)
    with testing.assert_raises(contains="does not fit"):
        _ = Whole.MAX().round(-38)
    assert_text(Price.zero().round(-20, .up), "0.00")


def random_value[p: Int, s: Int]() raises -> FixedPointDecimal[p, s]:
    """A value of any length, often next to a limit or a half."""
    var limit = Int128(10) ** p
    var length = Int(random_ui64(1, UInt64(p)))
    var value: Int128
    var choice = random_ui64(0, 5)
    if choice == 0:
        value = limit - 1 - Int128(random_ui64(0, 2))
    elif choice == 1:
        value = 5 * Int128(10) ** (length - 1)
    elif choice == 2:
        value = (Int128(1) << 64) + Int128(random_ui64(0, 2)) - 1
    else:
        value = (Int128(random_ui64(0, UInt64.max)) << 62) + Int128(
            random_ui64(0, UInt64.max >> 2)
        )
        value %= Int128(10) ** length
    value %= limit
    if random_ui64(0, 1) == 1:
        value = -value
    return FixedPointDecimal[p, s].from_unscaled(value)


def check_against_bigdecimal[
    p: Int, s: Int, q: Int, t: Int, u: Int, w: Int
]() raises:
    """Compares products, quotients and conversions with BigDecimal."""
    var limit = BigDecimal(1).scaleb(u - w)
    for _ in range(60):
        var a = random_value[p, s]()
        var b = random_value[q, t]()
        var big_a = a.to_bigdecimal()
        var big_b = b.to_bigdecimal()
        for mode in [
            RoundingMode.down,
            RoundingMode.up,
            RoundingMode.half_up,
            RoundingMode.half_down,
            RoundingMode.half_even,
            RoundingMode.ceiling,
            RoundingMode.floor,
        ]:
            var expected = (big_a.multiply(big_b)).round(w, mode)
            if abs(expected) >= limit:
                with testing.assert_raises(contains="does not fit"):
                    _ = a.multiply_to[u, w](b, mode)
            else:
                testing.assert_true(
                    a.multiply_to[u, w](b, mode).to_bigdecimal() == expected
                )
            expected = big_a.round(w, mode)
            if abs(expected) >= limit:
                with testing.assert_raises(contains="does not fit"):
                    _ = a.rescale[u, w](mode)
            else:
                testing.assert_true(
                    a.rescale[u, w](mode).to_bigdecimal() == expected
                )
            if b.is_zero():
                continue
            # Away from zero at 160 digits keeps a trace of any remainder, and
            # cannot reach a tie, so the second rounding gives the same.
            expected = big_a.true_divide(big_b, 160, .up).round(w, mode)
            if abs(expected) >= limit:
                with testing.assert_raises(contains="does not fit"):
                    _ = a.true_divide_to[u, w](b, mode)
            else:
                testing.assert_true(
                    a.true_divide_to[u, w](b, mode).to_bigdecimal() == expected
                )


def test_against_bigdecimal() raises:
    """Random values at the edges of the widths, in every rounding mode."""
    seed(450)
    check_against_bigdecimal[12, 2, 5, 4, 12, 2]()
    check_against_bigdecimal[1, 1, 1, 0, 2, 1]()
    check_against_bigdecimal[19, 19, 18, 18, 19, 5]()
    check_against_bigdecimal[28, 10, 28, 28, 28, 2]()
    check_against_bigdecimal[38, 38, 38, 38, 38, 0]()
    check_against_bigdecimal[38, 0, 38, 38, 38, 38]()
    check_against_bigdecimal[38, 38, 38, 0, 38, 0]()
    check_against_bigdecimal[38, 20, 38, 19, 12, 1]()
    check_against_bigdecimal[38, 2, 12, 6, 38, 38]()


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
