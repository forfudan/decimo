"""
Test `BigComplex` text: `from_string()`, the `BigComplex(text)` constructor
and `str()`.

The reader is checked against CPython's `complex(text)`, on valid input and
invalid, part by part and with the sign of each zero. The values are short,
so the shortest `repr` of the float Python holds is the decimal decimo
holds. The writer is checked against `repr(complex)` and by reading its own
output back.
"""

from std import testing
from std.python import Python, PythonObject

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.errors import ConversionError


def _python_reads(text: String) raises -> Optional[List[String]]:
    """The parts `complex(text)` gives, each as its float's shortest `repr`
    with the sign of a zero kept, or None if it raises."""
    var reader = Python.evaluate(
        "lambda s: (lambda D, z: [str(D(repr(z.real))), str(D(repr(z.imag)))])"
        "(__import__('decimal').Decimal, complex(s))"
    )
    try:
        var parts = reader(text)
        var out: List[String] = [String(parts[0]), String(parts[1])]
        return out^
    except:
        return None


def _decimo_reads(text: String) -> Optional[BigComplex]:
    """What `BigComplex.from_string(text)` gives, or None if it raises."""
    try:
        return BigComplex.from_string(text)
    except:
        return None


def _assert_part(got: BigDecimal, expected: String, label: String) raises:
    """Asserts a part has the value and, for a zero, the sign expected."""
    var want = BigDecimal(expected)
    testing.assert_true(
        got == want, label + ": got " + String(got) + ", expected " + expected
    )
    testing.assert_equal(got.sign, want.sign, label + ": the sign of zero")


def _check_against_python(text: String) raises:
    """Asserts decimo and CPython agree on `text`, including on refusing it,
    and that `i` reads as `j` does."""
    var expected = _python_reads(text)
    var got = _decimo_reads(text)
    var label = 'complex("' + text + '")'
    if not expected:
        testing.assert_false(Bool(got), label + " read; Python raises")
        return
    testing.assert_true(Bool(got), label + " raised; Python reads it")
    _assert_part(got.value().real, expected.value()[0], label + ".real")
    _assert_part(got.value().imag, expected.value()[1], label + ".imag")

    var with_i = text.replace("j", "i").replace("J", "I")
    if with_i != text:
        var same = _decimo_reads(with_i)
        testing.assert_true(Bool(same), with_i + " raised")
        _assert_part(same.value().real, expected.value()[0], with_i + ".real")
        _assert_part(same.value().imag, expected.value()[1], with_i + ".imag")


# ===----------------------------------------------------------------------=== #
# Reading
# ===----------------------------------------------------------------------=== #


def test_reading_matches_python() raises:
    """Valid and invalid text, each against `complex()`."""
    var cases: List[String] = [
        # One part.
        "1.5",
        "-2",
        "+0.25",
        "2j",
        "-2j",
        "+2J",
        "j",
        "-j",
        "+j",
        "0j",
        "-0j",
        "0",
        "-0",
        # Both parts.
        "1.5-2j",
        "1.5+2j",
        "-1.5-2j",
        "1+j",
        "1-j",
        "-0-0j",
        "-0+0j",
        "0-0j",
        "1e5+1e-5j",
        "1E+5-1E-5J",
        "1e-5+1e5j",
        "-1e-5-1e-5j",
        "1.j",
        ".5j",
        "1.+.5j",
        "1_0.2_5+3_0j",
        "1e1_0j",
        # Brackets and whitespace.
        "(1.5-2j)",
        "( 1.5-2j )",
        "  (1.5-2j)\t",
        "\n2j\n",
        "(3)",
        "(-j)",
        # Refused by both.
        "",
        "   ",
        "()",
        "( )",
        "(1+2j",
        "1+2j)",
        "((1+2j))",
        "1 + 2j",
        "1 +2j",
        "1+ 2j",
        "1+-2j",
        "+-1j",
        "--1",
        "1j+2",
        "1+2jj",
        "jj",
        ".j",
        ".",
        "e5j",
        "1e",
        "1e+j",
        "1e5.5",
        "1..5",
        "1__0j",
        "1_j",
        "_1j",
        "1_.5j",
        "1._5j",
        "1e_5",
        "0x10",
        "1,000",
        "1+2k",
        "abc",
    ]
    for text in cases:
        _check_against_python(text)


def test_refusals_python_does_not_make() raises:
    """No infinity or NaN, which `BigDecimal` cannot hold, and nothing past
    ASCII, which `complex()` reads but decimo leaves alone."""
    var cases: List[String] = [
        "inf",
        "-inf",
        "infj",
        "1+infj",
        "nan",
        "nanj",
        "infinity",
        "١٢",  # Arabic-Indic digits, which Python reads as 12.
        " 1.5",  # A no-break space, which Python strips.
    ]
    for text in cases:
        testing.assert_false(
            Bool(_decimo_reads(text)), "read " + text + "; it is refused"
        )


def test_the_error_names_the_text() raises:
    """The error says what was read and how to write it."""
    try:
        _ = BigComplex("1 + 2j")
        testing.assert_true(False, "1 + 2j was read")
    except e:
        var message = String(e)
        testing.assert_true(
            '"1 + 2j" is not a complex number.' in message, message
        )
        testing.assert_true("BigComplex.from_string()" in message, message)

    # A long input is cut short in the message, as Python cuts it.
    var long = String("1") * 1000 + "x"
    try:
        _ = BigComplex.from_string(long)
        testing.assert_true(False, "the long text was read")
    except e:
        testing.assert_true(String(e).byte_length() < 500, "message length")


def test_the_digits_are_held_as_written() raises:
    """No binary rounding: `0.1` is one tenth, and long parts keep every
    digit."""
    var z = BigComplex("0.1+0.2j")
    testing.assert_equal(String(z.real), "0.1")
    testing.assert_equal(String(z.imag), "0.2")

    var digits = String("1234567890") * 10
    var w = BigComplex("-" + digits + "." + digits + "+" + digits + "e-50j")
    testing.assert_equal(String(w.real), "-" + digits + "." + digits)
    testing.assert_true(w.imag == BigDecimal(digits + "e-50"))


# ===----------------------------------------------------------------------=== #
# Writing
# ===----------------------------------------------------------------------=== #


def test_writing_matches_python_repr() raises:
    """Where a part prints alike as a float and as a decimal, the whole text
    is Python's."""
    var python_repr = Python.evaluate("lambda s: repr(complex(s))")
    var cases: List[String] = [
        "1.5-2j",
        "1.5+2j",
        "-1.5-2.25j",
        "2j",
        "-2j",
        "0j",
        "-0j",
        "-0+0j",
        "-0-0j",
        "0-0j",
        "1+0j",
        "1-0j",
        "-1",
        "3",
        "0.5j",
        "(0.125-1024j)",
    ]
    for text in cases:
        testing.assert_equal(
            String(BigComplex(text)),
            String(python_repr(text)),
            "str of " + text,
        )


def test_writing_reads_back() raises:
    """`str()` reads back to the same parts, zeros' signs included."""
    var parts: List[String] = [
        "0",
        "-0",
        "1",
        "-1",
        "0.000001",
        "-1E-7",
        "1.50",
        "123456789012345678901234567890.123456789",
        "1E+30",
        "-2.5E-100",
    ]
    for real in parts:
        for imag in parts:
            var z = BigComplex(BigDecimal(real), BigDecimal(imag))
            var text = String(z)
            var back = BigComplex(text)
            var label = real + ", " + imag + " -> " + text
            testing.assert_true(back == z, label)
            testing.assert_equal(back.real.sign, z.real.sign, label)
            testing.assert_equal(back.imag.sign, z.imag.sign, label)
            # Python reads it too, when the parts fit a float.
            if real.byte_length() < 12 and imag.byte_length() < 12:
                testing.assert_true(Bool(_python_reads(text)), label)


def test_constructors() raises:
    """The constructors and the implicit conversions."""
    testing.assert_equal(String(BigComplex()), "0j")
    testing.assert_equal(String(BigComplex(7)), "(7+0j)")
    testing.assert_equal(String(BigComplex(BigDecimal("-0.5"))), "(-0.5+0j)")
    testing.assert_equal(
        String(BigComplex(BigDecimal("1"), BigDecimal("-1"))), "(1-1j)"
    )
    testing.assert_equal(String(BigComplex(String("(1-1j)"))), "(1-1j)")
    var wide: BigComplex = 123456789012345678901234567890
    testing.assert_equal(String(wide), "(123456789012345678901234567890+0j)")
    testing.assert_equal(
        String(BigComplex(-100000000000000000000000000000)),
        "(-100000000000000000000000000000+0j)",
    )
    testing.assert_equal(String(BigComplex.zero()), "0j")
    testing.assert_equal(String(BigComplex.one()), "(1+0j)")
    testing.assert_equal(
        repr(BigComplex("1-2j")),
        'BigComplex(real=BigDecimal("1"), imag=BigDecimal("-2"))',
    )


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
