# ===----------------------------------------------------------------------=== #
# Test Rational basic functionality
# ===----------------------------------------------------------------------=== #

from std import testing
from std.testing import assert_equal, assert_true

import decimo
from decimo.bigint.bigint import BigInt
from decimo.bigint.number_theory import gcd
from decimo.rational.rational import Frac, Rational


# ===----------------------------------------------------------------------=== #
# Construction
# ===----------------------------------------------------------------------=== #


def test_from_int() raises:
    """Test construction from Int."""
    var r = Rational(0)
    assert_true(r.is_zero(), "Rational(0) should be zero")
    assert_true(
        String(r) == "0", "Rational(0) should be '0', got: " + String(r)
    )

    var one = Rational(1)
    assert_true(
        String(one) == "1", "Rational(1) should be '1', got: " + String(one)
    )

    var neg = Rational(-5)
    assert_true(
        String(neg) == "-5", "Rational(-5) should be '-5', got: " + String(neg)
    )
    assert_true(neg.is_negative(), "-5 should be negative")


def test_from_bigint() raises:
    """Test construction from BigInt (denominator = 1)."""
    var r = Rational(BigInt(42))
    assert_true(r.is_integer(), "Should be an integer")
    assert_true(String(r) == "42", "Rational(BigInt(42)) should be '42'")

    var neg = Rational(BigInt(-100))
    assert_true(
        String(neg) == "-100", "Rational(BigInt(-100)) should be '-100'"
    )


def test_from_two_ints() raises:
    """Test construction from numerator and denominator."""
    var r = Rational(BigInt(3), BigInt(7))
    assert_true(String(r) == "3/7", "3/7 should be '3/7', got: " + String(r))

    # Auto-normalization
    var r2 = Rational(BigInt(6), BigInt(14))
    assert_true(
        String(r2) == "3/7",
        "6/14 should normalize to '3/7', got: " + String(r2),
    )

    # Negative denominator => sign moves to numerator
    var r3 = Rational(BigInt(3), BigInt(-7))
    assert_true(
        String(r3) == "-3/7",
        "3/(-7) should normalize to '-3/7', got: " + String(r3),
    )

    # Both negative => positive
    var r4 = Rational(BigInt(-6), BigInt(-14))
    assert_true(
        String(r4) == "3/7",
        "(-6)/(-14) should normalize to '3/7', got: " + String(r4),
    )

    # Zero numerator
    var r5 = Rational(BigInt(0), BigInt(999))
    assert_true(r5.is_zero(), "0/999 should be zero")
    assert_true(String(r5) == "0", "0/999 should be '0'")


def test_zero_denominator_raises() raises:
    """Test that zero denominator raises an error."""
    var raised = False
    try:
        var _r = Rational(BigInt(1), BigInt(0))
    except:
        raised = True
    assert_true(raised, "Zero denominator should raise")


# ===----------------------------------------------------------------------=== #
# String / repr
# ===----------------------------------------------------------------------=== #


def test_str_and_repr() raises:
    """Test __str__ and __repr__."""
    var r = Rational(BigInt(3), BigInt(7))
    assert_true(String(r) == "3/7", "__str__ should be '3/7'")
    assert_true(
        r.__repr__() == "Rational(3, 7)",
        "__repr__ should be 'Rational(3, 7)', got: " + r.__repr__(),
    )

    var integer = Rational(5)
    assert_true(String(integer) == "5", "integer __str__ should be '5'")
    assert_true(
        integer.__repr__() == "Rational(5, 1)",
        "integer __repr__ should be 'Rational(5, 1)', got: "
        + integer.__repr__(),
    )


# ===----------------------------------------------------------------------=== #
# Comparison
# ===----------------------------------------------------------------------=== #


def test_equality() raises:
    """Test == and !=."""
    var a = Rational(BigInt(1), BigInt(2))
    var b = Rational(BigInt(2), BigInt(4))
    assert_true(a == b, "1/2 should equal 2/4")

    var c = Rational(BigInt(1), BigInt(3))
    assert_true(a != c, "1/2 should not equal 1/3")

    var d = Rational(0)
    var e = Rational(BigInt(0), BigInt(100))
    assert_true(d == e, "0 should equal 0/100")


def test_ordering() raises:
    """Test <, <=, >, >=."""
    var half = Rational(BigInt(1), BigInt(2))
    var third = Rational(BigInt(1), BigInt(3))
    var one = Rational(1)

    assert_true(third < half, "1/3 < 1/2")
    assert_true(half > third, "1/2 > 1/3")
    assert_true(third <= half, "1/3 <= 1/2")
    assert_true(half >= third, "1/2 >= 1/3")
    assert_true(half <= half, "1/2 <= 1/2")
    assert_true(half >= half, "1/2 >= 1/2")
    assert_true(half < one, "1/2 < 1")
    assert_true(one > half, "1 > 1/2")

    # Negative numbers
    var neg_half = Rational(BigInt(-1), BigInt(2))
    assert_true(neg_half < half, "-1/2 < 1/2")
    assert_true(neg_half < Rational(0), "-1/2 < 0")


# ===----------------------------------------------------------------------=== #
# Unary operators
# ===----------------------------------------------------------------------=== #


def test_neg() raises:
    """Test negation."""
    var half = Rational(BigInt(1), BigInt(2))
    var neg_half = -half
    assert_true(
        String(neg_half) == "-1/2",
        "-1/2 should be '-1/2', got: " + String(neg_half),
    )

    var neg_neg = -neg_half
    assert_true(neg_neg == half, "--1/2 should equal 1/2")

    var zero = Rational(0)
    var neg_zero = -zero
    assert_true(neg_zero.is_zero(), "-0 should be zero")
    assert_true(String(neg_zero) == "0", "-0 should be '0'")


def test_abs() raises:
    """Test absolute value."""
    var neg = Rational(BigInt(-3), BigInt(7))
    var pos = abs(neg)
    assert_true(
        String(pos) == "3/7",
        "abs(-3/7) should be '3/7', got: " + String(pos),
    )

    var already_pos = Rational(BigInt(3), BigInt(7))
    assert_true(
        abs(already_pos) == already_pos, "abs of positive should be same"
    )


# ===----------------------------------------------------------------------=== #
# Arithmetic
# ===----------------------------------------------------------------------=== #


def test_add() raises:
    """Test addition."""
    var a = Rational(BigInt(1), BigInt(2))
    var b = Rational(BigInt(1), BigInt(3))
    var result = a + b
    assert_true(
        String(result) == "5/6",
        "1/2 + 1/3 should be '5/6', got: " + String(result),
    )

    # Adding to zero
    var zero = Rational(0)
    assert_true(a + zero == a, "x + 0 should be x")

    # Adding negatives
    var c = Rational(BigInt(-1), BigInt(6))
    var result2 = a + c
    assert_true(
        String(result2) == "1/3",
        "1/2 + (-1/6) should be '1/3', got: " + String(result2),
    )

    # Same denominator
    var d = Rational(BigInt(2), BigInt(5))
    var e = Rational(BigInt(1), BigInt(5))
    var result3 = d + e
    assert_true(
        String(result3) == "3/5",
        "2/5 + 1/5 should be '3/5', got: " + String(result3),
    )


def test_sub() raises:
    """Test subtraction."""
    var a = Rational(BigInt(1), BigInt(2))
    var b = Rational(BigInt(1), BigInt(3))
    var result = a - b
    assert_true(
        String(result) == "1/6",
        "1/2 - 1/3 should be '1/6', got: " + String(result),
    )

    # Self subtraction = zero
    var result2 = a - a
    assert_true(result2.is_zero(), "x - x should be zero")


def test_add_sub_reduction_paths() raises:
    """Test every branch of the gcd-aware add/subtract.

    `_add_or_subtract()` splits on `gcd(a.d, b.d)` and then on
    `gcd(t, that gcd)`, and returns each result unnormalized, so a wrong
    branch shows up as a fraction that is correct in value but not in lowest
    terms - which `__eq__` compares field-by-field and would report as
    unequal. Each case below names the branch it exercises.
    """
    # gcd(denominators) == 1: the result is already reduced.
    var r = Rational(BigInt(3), BigInt(7)) + Rational(BigInt(2), BigInt(5))
    assert_true(
        String(r) == "29/35", "3/7 + 2/5 should be '29/35', got: " + String(r)
    )

    # Shared factor in the denominators, nothing left to cancel afterwards.
    var r2 = Rational(BigInt(3), BigInt(10)) + Rational(BigInt(1), BigInt(15))
    assert_true(
        String(r2) == "11/30",
        "3/10 + 1/15 should be '11/30', got: " + String(r2),
    )

    # Shared factor, and the sum cancels against it a second time.
    var r3 = Rational(BigInt(5), BigInt(12)) + Rational(BigInt(1), BigInt(12))
    assert_true(
        String(r3) == "1/2", "5/12 + 1/12 should be '1/2', got: " + String(r3)
    )

    var r4 = Rational(BigInt(1), BigInt(4)) + Rational(BigInt(1), BigInt(4))
    assert_true(
        String(r4) == "1/2", "1/4 + 1/4 should be '1/2', got: " + String(r4)
    )

    # Cancelling to zero must produce the canonical 0/1, not 0/n.
    var z = Rational(BigInt(7), BigInt(12)) - Rational(BigInt(7), BigInt(12))
    assert_true(z.is_zero(), "7/12 - 7/12 should be zero")
    assert_true(String(z) == "0", "zero should print as '0', got: " + String(z))
    assert_true(z == Rational(0), "7/12 - 7/12 should equal Rational(0)")

    # Negative operands, on both branches.
    var n1 = Rational(BigInt(-3), BigInt(7)) + Rational(BigInt(2), BigInt(5))
    assert_true(
        String(n1) == "-1/35",
        "-3/7 + 2/5 should be '-1/35', got: " + String(n1),
    )
    var n2 = Rational(BigInt(-5), BigInt(12)) - Rational(BigInt(1), BigInt(12))
    assert_true(
        String(n2) == "-1/2",
        "-5/12 - 1/12 should be '-1/2', got: " + String(n2),
    )

    # An accumulation with heavily shared denominators: sum of 1/k for
    # k = 1..10 is 7381/2520, which is in lowest terms.
    var acc = Rational(0)
    for k in range(1, 11):
        acc = acc + Rational(BigInt(1), BigInt(k))
    assert_true(
        String(acc) == "7381/2520",
        "sum of 1/k for k=1..10 should be '7381/2520', got: " + String(acc),
    )

    # The same sum, undone term by term, must return exactly to zero.
    for k in range(1, 11):
        acc = acc - Rational(BigInt(1), BigInt(k))
    assert_true(acc.is_zero(), "the sum minus its own terms should be zero")


def test_mul() raises:
    """Test multiplication."""
    var a = Rational(BigInt(2), BigInt(3))
    var b = Rational(BigInt(3), BigInt(5))
    var result = a * b
    assert_true(
        String(result) == "2/5",
        "2/3 * 3/5 should be '2/5', got: " + String(result),
    )

    # Multiply by zero
    var zero = Rational(0)
    var result2 = a * zero
    assert_true(result2.is_zero(), "x * 0 should be zero")

    # Multiply by one
    var one = Rational(1)
    assert_true(a * one == a, "x * 1 should be x")

    # Multiply negatives
    var neg = Rational(BigInt(-1), BigInt(2))
    var result3 = neg * neg
    assert_true(
        String(result3) == "1/4",
        "(-1/2) * (-1/2) should be '1/4', got: " + String(result3),
    )


def test_truediv() raises:
    """Test true division."""
    var a = Rational(BigInt(2), BigInt(3))
    var b = Rational(BigInt(4), BigInt(5))
    var result = a / b
    assert_true(
        String(result) == "5/6",
        "2/3 / 4/5 should be '5/6', got: " + String(result),
    )

    # Division by one
    var one = Rational(1)
    assert_true(a / one == a, "x / 1 should be x")

    # Division by self
    var result2 = a / a
    assert_true(
        String(result2) == "1",
        "x / x should be '1', got: " + String(result2),
    )


def test_truediv_by_zero_raises() raises:
    """Test that division by zero raises."""
    var a = Rational(BigInt(1), BigInt(2))
    var zero = Rational(0)
    var raised = False
    try:
        var _r = a / zero
    except:
        raised = True
    assert_true(raised, "Division by zero should raise")


# ===----------------------------------------------------------------------=== #
# Query methods
# ===----------------------------------------------------------------------=== #


def test_query_methods() raises:
    """Test is_zero, is_integer, is_positive, is_negative, sign."""
    var zero = Rational(0)
    assert_true(zero.is_zero(), "0 should be zero")
    assert_true(zero.is_integer(), "0 should be integer")
    assert_true(not zero.is_positive(), "0 should not be positive")
    assert_true(not zero.is_negative(), "0 should not be negative")
    assert_true(zero.sign() == 0, "sign(0) should be 0")

    var pos = Rational(BigInt(3), BigInt(7))
    assert_true(not pos.is_zero(), "3/7 should not be zero")
    assert_true(not pos.is_integer(), "3/7 should not be integer")
    assert_true(pos.is_positive(), "3/7 should be positive")
    assert_true(pos.sign() == 1, "sign(3/7) should be 1")

    var neg = Rational(BigInt(-5), BigInt(3))
    assert_true(neg.is_negative(), "-5/3 should be negative")
    assert_true(neg.sign() == -1, "sign(-5/3) should be -1")

    var integer = Rational(42)
    assert_true(integer.is_integer(), "42 should be integer")


# ===----------------------------------------------------------------------=== #
# Reciprocal
# ===----------------------------------------------------------------------=== #


def test_reciprocal() raises:
    """Test reciprocal."""
    var r = Rational(BigInt(3), BigInt(7))
    var recip = r.reciprocal()
    assert_true(
        String(recip) == "7/3",
        "reciprocal of 3/7 should be '7/3', got: " + String(recip),
    )

    # Reciprocal of negative
    var neg = Rational(BigInt(-2), BigInt(5))
    var neg_recip = neg.reciprocal()
    assert_true(
        String(neg_recip) == "-5/2",
        "reciprocal of -2/5 should be '-5/2', got: " + String(neg_recip),
    )

    # Reciprocal of 1
    var one = Rational(1)
    var one_recip = one.reciprocal()
    assert_true(
        String(one_recip) == "1",
        "reciprocal of 1 should be '1', got: " + String(one_recip),
    )

    # Reciprocal of zero raises
    var zero = Rational(0)
    var raised = False
    try:
        var _r = zero.reciprocal()
    except:
        raised = True
    assert_true(raised, "reciprocal of zero should raise")


# ===----------------------------------------------------------------------=== #
# Normalization edge cases
# ===----------------------------------------------------------------------=== #


def test_normalization() raises:
    """Test that normalization always produces lowest terms."""
    # Large common factor
    var r = Rational(BigInt(100), BigInt(200))
    assert_true(
        String(r) == "1/2",
        "100/200 should normalize to '1/2', got: " + String(r),
    )

    # Prime numerator and denominator
    var r2 = Rational(BigInt(7), BigInt(13))
    assert_true(
        String(r2) == "7/13",
        "7/13 should stay '7/13', got: " + String(r2),
    )

    # Large GCD
    var r3 = Rational(BigInt(12345), BigInt(67890))
    # gcd(12345, 67890) = 3*5 = 15
    # 12345/15 = 823, 67890/15 = 4526
    assert_true(
        String(r3) == "823/4526",
        "12345/67890 should normalize to '823/4526', got: " + String(r3),
    )


# ===----------------------------------------------------------------------=== #
# Constants
# ===----------------------------------------------------------------------=== #


def test_constants() raises:
    """Test predefined constants."""
    var zero = Rational.zero()
    assert_true(zero.is_zero(), "ZERO should be zero")

    var one = Rational.one()
    assert_true(String(one) == "1", "ONE should be '1'")

    var two = Rational.two()
    assert_true(String(two) == "2", "TWO should be '2'")

    var minus_one = Rational.minus_one()
    assert_true(String(minus_one) == "-1", "MINUS_ONE should be '-1'")
    assert_true(minus_one.is_negative(), "MINUS_ONE should be negative")

    var half = Rational.one_half()
    assert_true(String(half) == "1/2", "ONE_HALF should be '1/2'")

    var third = Rational.one_third()
    assert_true(String(third) == "1/3", "ONE_THIRD should be '1/3'")


# ===----------------------------------------------------------------------=== #
# Main
# ===----------------------------------------------------------------------=== #


def test_the_short_name_is_the_same_type() raises:
    """`Frac` is `Rational`, and both reach a user through the package.

    The README tells a reader `Frac` is the short name, and it has to be
    reachable the way the README imports it: from `decimo` itself, as well as
    from the module it is defined in.
    """
    var written_long = Rational("3/7")
    var written_short = Frac("3/7")
    assert_true(
        written_long == written_short, "Frac and Rational build the same value"
    )
    assert_true(
        decimo.Frac("1/2") == decimo.Rational("2/4"),
        "the alias is exported from the package root",
    )


# ===----------------------------------------------------------------------=== #
# Integers on either side
# ===----------------------------------------------------------------------=== #


def test_int_and_bigint_on_either_side() raises:
    """An `Int` or a `BigInt` works on both sides of every operator."""
    var x = Rational(BigInt(7), BigInt(2))
    var n = BigInt(3)
    assert_equal(String(1 + x), "9/2")
    assert_equal(String(x + 1), "9/2")
    assert_equal(String(n + x), "13/2")
    assert_equal(String(x + n), "13/2")
    assert_equal(String(1 - x), "-5/2")
    assert_equal(String(n - x), "-1/2")
    assert_equal(String(x - n), "1/2")
    assert_equal(String(2 * x), "7")
    assert_equal(String(n * x), "21/2")
    assert_equal(String(1 / x), "2/7")
    assert_equal(String(n / x), "6/7")
    assert_equal(String(x / n), "7/6")
    assert_equal(String(7 // x), "2")
    assert_equal(String(n // x), "0")
    assert_equal(String(7 % x), "0")
    assert_equal(String(n % x), "3")
    var division = x.__rdivmod__(8)
    assert_equal(String(division[0]), "2")
    assert_equal(String(division[1]), "1")
    assert_true(x > 1 and x < n + 1, "comparisons take an integer on the right")


def test_bigint_converts_implicitly() raises:
    """A `BigInt` is accepted wherever a `Rational` is expected."""
    var r: Rational = BigInt(-12)
    assert_equal(String(r), "-12")
    assert_true(r.denominator.is_one(), "an integer has denominator one")


# ===----------------------------------------------------------------------=== #
# Floor division and remainder
# ===----------------------------------------------------------------------=== #


def _frac(numerator: Int, denominator: Int) raises -> Rational:
    return Rational(BigInt(numerator), BigInt(denominator))


def test_floor_division_and_remainder_match_fraction() raises:
    """`//` and `%` give what Python's `Fraction` gives, for every sign."""
    # (a, b, c, d, a/b // c/d, a/b % c/d), from Python's `fractions`.
    var cases: List[Tuple[Int, Int, Int, Int, String, String]] = [
        (7, 2, 1, 1, "3", "1/2"),
        (-7, 2, 1, 1, "-4", "1/2"),
        (7, 2, -1, 1, "-4", "-1/2"),
        (-7, 2, -1, 1, "3", "-1/2"),
        (7, 2, 2, 3, "5", "1/6"),
        (-7, 2, 2, 3, "-6", "1/2"),
        (7, 2, -2, 3, "-6", "-1/2"),
        (-7, 2, -2, 3, "5", "-1/6"),
        (0, 1, 5, 7, "0", "0"),
        (6, 1, 3, 1, "2", "0"),
        (-6, 1, 3, 1, "-2", "0"),
        (1, 3, 1, 2, "0", "1/3"),
        (-1, 3, 1, 2, "-1", "1/6"),
        (22, 7, 1, 7, "22", "0"),
    ]
    for row in cases:
        var x = _frac(row[0], row[1])
        var y = _frac(row[2], row[3])
        var label = String(x) + " and " + String(y)
        assert_equal(String(x // y), row[4], label + ": //")
        assert_equal(String(x % y), row[5], label + ": %")
        var division = x.__divmod__(y)
        assert_equal(String(division[0]), row[4], label + ": divmod")
        assert_equal(String(division[1]), row[5], label + ": divmod")

    # Long parts, from Python's `fractions` too.
    var x = Rational(BigInt("100000000000000000001"), BigInt(3))
    var y = Rational(BigInt(7), BigInt("10000000000"))
    assert_equal(String(x // y), "47619047619047619048095238095")
    assert_equal(String(x % y), "1/6000000000")


def test_floor_division_and_remainder_by_zero_raise() raises:
    """Floor division and remainder by zero raise, as `/` does."""
    var x = _frac(1, 2)
    var zero = Rational(0)
    var raised = 0
    try:
        _ = x // zero
    except:
        raised += 1
    try:
        _ = x % zero
    except:
        raised += 1
    try:
        _ = x.__divmod__(zero)
    except:
        raised += 1
    try:
        _ = 1 // zero
    except:
        raised += 1
    assert_equal(raised, 4)


def test_floor_division_and_remainder_in_place() raises:
    """`//=` and `%=` keep the type."""
    var x = _frac(-7, 2)
    x //= _frac(2, 3)
    assert_equal(String(x), "-6")
    var y = _frac(-7, 2)
    y %= _frac(2, 3)
    assert_equal(String(y), "1/2")


# ===----------------------------------------------------------------------=== #
# Random operands
# ===----------------------------------------------------------------------=== #


struct _Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        """Xorshift64."""
        self.state ^= self.state << 13
        self.state ^= self.state >> 7
        self.state ^= self.state << 17
        return self.state


def _random_integer(mut rng: _Rng) raises -> BigInt:
    """An integer of zero to three words, or a small one, of either sign."""
    var kind = Int(rng.next() % 8)
    var value = BigInt(0)
    if kind == 0:
        return value^
    if kind <= 2:
        value = BigInt(Int(rng.next() % 30))
    else:
        for _ in range(kind // 2):
            value = (value << 64) + BigInt(rng.next())
    if rng.next() % 2 == 0:
        value = -value
    return value^


def _random_rational(mut rng: _Rng) raises -> Rational:
    var denominator = _random_integer(rng)
    if denominator.is_zero():
        denominator = BigInt(1)
    return Rational(_random_integer(rng), denominator)


def _assert_reduced(value: Rational, label: String) raises:
    assert_true(value.denominator.is_positive(), label + ": denominator > 0")
    if value.numerator.is_zero():
        assert_true(value.denominator.is_one(), label + ": zero is 0/1")
    else:
        assert_true(
            gcd(value.numerator, value.denominator).is_one(),
            label + ": lowest terms, got " + repr(value),
        )


def test_random_products_quotients_and_remainders() raises:
    """Products and quotients come out in lowest terms, and `divmod` fits.

    Every other pair shares a factor across the two fractions, which is what
    the cancellations in `*` and `/` act on.
    """
    var rng = _Rng(0x9E37_79B9_7F4A_7C15)
    for trial in range(400):
        var x = _random_rational(rng)
        var y = _random_rational(rng)
        if trial % 2 == 1:
            # y's numerator shares x's denominator; y's denominator shares
            # x's numerator, unless that is zero.
            var k = _random_integer(rng)
            if k.is_zero():
                k = BigInt(-5)
            var shared = x.numerator.copy()
            if shared.is_zero():
                shared = BigInt(7)
            y = Rational(x.denominator * k, shared * BigInt(3))
        var label = repr(x) + " and " + repr(y)

        var product = x * y
        _assert_reduced(product, label + ": *")
        assert_true(
            product
            == Rational(
                x.numerator * y.numerator, x.denominator * y.denominator
            ),
            label + ": * value",
        )

        if y.is_zero():
            continue
        var quotient = x / y
        _assert_reduced(quotient, label + ": /")
        assert_true(
            quotient
            == Rational(
                x.numerator * y.denominator, x.denominator * y.numerator
            ),
            label + ": / value",
        )

        var division = x.__divmod__(y)
        var whole = division[0].copy()
        var rest = division[1].copy()
        _assert_reduced(rest, label + ": %")
        assert_true(whole.is_integer(), label + ": // is whole")
        assert_true(whole == quotient.__floor__(), label + ": // is floor")
        assert_true(whole * y + rest == x, label + ": q * y + r == x")
        assert_true(
            rest.is_zero() or rest.is_negative() == y.is_negative(),
            label + ": r has the sign of y",
        )
        assert_true(abs(rest) < abs(y), label + ": |r| < |y|")
        assert_true(whole == x // y and rest == x % y, label + ": // and %")


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
