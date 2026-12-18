"""
Test BigInt text in bases 2 to 36: `from_string(text, base=base)`, the
`BigInt(text, base)` constructor, `to_string_in_base()` and
`to_octal_string()`.

Every expected value comes from CPython: the parser is checked against
`int(text, base)`, valid input and invalid, and the writer by reading its
output back with `int()`. The sizes cross each threshold the conversions
switch at: a chunk, a word, and the divide-and-conquer entry points.
"""

from std import testing
from std.python import Python, PythonObject

from decimo.bigint.bigint import BigInt


def _set_max_str_digits(limit: Int) raises:
    """Lifts Python's limit on the digits `int()` reads in a base that is not
    a power of two. No-op on a Python without it."""
    try:
        Python.import_module("sys").set_int_max_str_digits(limit)
    except:
        pass


def _python_reads(text: String, base: Int) raises -> Optional[String]:
    """What `int(text, base)` gives, in decimal, or None if it raises."""
    var builtins = Python.import_module("builtins")
    try:
        return String(builtins.str(builtins.int(text, base)))
    except:
        return None


def _decimo_reads(text: String, base: Int) -> Optional[String]:
    """What `BigInt.from_string(text, base=base)` gives, or None if it raises.
    """
    try:
        return String(BigInt.from_string(text, base=base))
    except:
        return None


def _check_against_python(text: String, base: Int) raises:
    """Asserts decimo and CPython agree on `text`, including on refusing it."""
    var expected = _python_reads(text, base)
    var got = _decimo_reads(text, base)
    var label = 'int("' + text + '", ' + String(base) + ")"
    if expected:
        testing.assert_true(Bool(got), label + " raised; Python reads it")
        testing.assert_equal(got.value(), expected.value(), label)
    else:
        testing.assert_false(Bool(got), label + " read; Python raises")


struct _Rng(Movable):
    """Xorshift64, so that a failure can be replayed."""

    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state ^= self.state << 13
        self.state ^= self.state >> 7
        self.state ^= self.state << 17
        return self.state

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))


# ===----------------------------------------------------------------------=== #
# Parsing: the syntax
# ===----------------------------------------------------------------------=== #


def test_syntax_matches_python() raises:
    """Signs, whitespace, prefixes, underscores and case, valid or not."""
    var cases: List[Tuple[String, Int]] = [
        ("0", 10),
        ("-0", 10),
        ("+0", 16),
        ("  42  ", 10),
        ("\t-42\n", 10),
        ("\x0b\x0c\r 7", 8),
        ("+17", 8),
        ("ff", 16),
        ("FF", 16),
        ("fF", 16),
        ("0xff", 16),
        ("0XFF", 16),
        ("-0x_ff", 16),
        ("0x__ff", 16),
        ("0x", 16),
        ("0x_", 16),
        ("0xg", 16),
        ("_1", 10),
        ("1_", 10),
        ("1__0", 10),
        ("1_0", 10),
        ("1_000_000", 10),
        ("- 1", 10),
        ("+-1", 10),
        ("--1", 10),
        ("", 10),
        ("   ", 10),
        ("-", 10),
        ("1 2", 10),
        ("1e3", 10),
        ("1.0", 10),
        ("1,000", 10),
        ("0b1", 16),
        ("0b1", 2),
        ("0b1", 12),
        ("0b2", 2),
        ("0o17", 8),
        ("0o17", 16),
        ("0o8", 8),
        ("0x1f", 15),
        ("777", 7),
        ("zz", 36),
        ("ZZ", 36),
        ("z", 35),
        ("y", 35),
        ("101", 2),
        ("102", 2),
        ("0b101", 0),
        ("0B101", 0),
        ("0o17", 0),
        ("0O17", 0),
        ("0x1F", 0),
        ("-0x1", 0),
        ("0x", 0),
        ("010", 0),
        ("00", 0),
        ("0_0", 0),
        ("-00", 0),
        ("0_1", 0),
        ("09", 0),
        ("1_000", 0),
        ("0", 0),
        ("09", 10),
        ("ff", 0),
        ("0_7", 8),
        ("0o_7", 8),
        ("0o_7", 0),
        ("0_o7", 0),
    ]
    for row in cases:
        _check_against_python(row[0], row[1])


def test_non_ascii_is_refused() raises:
    """Only ASCII digits and whitespace are read.

    Python also reads other scripts' decimal digits and Unicode spaces;
    decimo refuses them, as its decimal parser does.
    """
    var cases: List[String] = ["١٢", "１２", " 12", "12 ", "1é"]
    for text in cases:
        testing.assert_false(Bool(_decimo_reads(text, 10)), text)
        testing.assert_false(Bool(_decimo_reads(text, 0)), text)


def test_base_out_of_range() raises:
    """A base outside 0 and 2 to 36 raises, before the text is looked at."""
    var bad: List[Int] = [1, -1, 37, 100, -16]
    for base in bad:
        with testing.assert_raises(contains="base"):
            _ = BigInt.from_string("1", base=base)
        with testing.assert_raises(contains="base"):
            _ = BigInt(1).to_string_in_base(base)
    # Base 0 means "from the prefix", which writing has no use for.
    with testing.assert_raises(contains="base"):
        _ = BigInt(1).to_string_in_base(0)


def test_constructor_and_zero() raises:
    """`BigInt(text, base)` is `from_string(text, base=base)`; zero has no sign.
    """
    testing.assert_equal(BigInt("ff", base=16), BigInt(255))
    testing.assert_equal(BigInt("-0o777", base=0), BigInt(-511))
    testing.assert_equal(BigInt("zz", base=36), BigInt(1295))
    var zeros: List[Tuple[String, Int]] = [
        ("-0", 10),
        ("-0x0", 16),
        ("-0b0000", 0),
        ("-0_0", 0),
        ("-000", 7),
    ]
    for row in zeros:
        var value = BigInt.from_string(row[0], base=row[1])
        testing.assert_true(value.is_zero(), row[0])
        testing.assert_false(value.sign, row[0] + " is unsigned")
    with testing.assert_raises():
        _ = BigInt("12", base=2)


# ===----------------------------------------------------------------------=== #
# Parsing: the values
# ===----------------------------------------------------------------------=== #


def _random_digits(mut rng: _Rng, base: Int, count: Int) -> String:
    """`count` random digits in `base`, in mixed case, the first not zero."""
    comptime UPPER = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    comptime LOWER = "0123456789abcdefghijklmnopqrstuvwxyz"
    var bytes = List[UInt8](capacity=count)
    for i in range(count):
        var d = rng.below(base)
        if i == 0 and d == 0:
            d = 1
        var table = UPPER if rng.below(2) == 0 else LOWER
        bytes.append(table.as_bytes()[d])
    return String(unsafe_from_utf8=bytes)


def test_values_match_python_in_every_base() raises:
    """Random digit strings of many lengths, in each base from 2 to 36.

    The lengths straddle a chunk and a word, and the longest pass the
    divide-and-conquer entry for every base (4192 digits in base 3).
    """
    _set_max_str_digits(1000000)
    var builtins = Python.import_module("builtins")
    var rng = _Rng(0x9E37_79B9_7F4A_7C15)
    var lengths: List[Int] = [1, 2, 11, 12, 13, 16, 17, 22, 39, 40, 41, 64, 65]
    lengths += [127, 128, 129, 300, 1000, 1500, 2600, 4500, 9000]
    for base in range(2, 37):
        for length in lengths:
            var text = _random_digits(rng, base, length)
            if rng.below(2) == 0:
                text = String("-", text)
            var expected = String(builtins.str(builtins.int(text, base)))
            var got = String(BigInt.from_string(text, base=base))
            if got != expected:
                testing.assert_equal(
                    got,
                    expected,
                    "base " + String(base) + ", " + String(length) + " digits",
                )


def test_leading_zeros_and_underscores_at_scale() raises:
    """Leading zeros are skipped and underscores ignored, at any length."""
    _set_max_str_digits(1000000)
    var builtins = Python.import_module("builtins")
    var rng = _Rng(0x2545_F491_4F6C_DD1D)
    var bases: List[Int] = [2, 3, 8, 10, 16, 32, 36]
    for base in bases:
        var digits = _random_digits(rng, base, 5000)
        var text = String("0000_000")
        var bytes = digits.as_bytes()
        for i in range(len(bytes)):
            if i > 0 and rng.below(7) == 0:
                text += "_"
            text += chr(Int(bytes[i]))
        var expected = String(builtins.str(builtins.int(text, base)))
        testing.assert_equal(
            String(BigInt.from_string(text, base=base)),
            expected,
            "base " + String(base),
        )


# ===----------------------------------------------------------------------=== #
# Writing
# ===----------------------------------------------------------------------=== #


def _random_bigint(mut rng: _Rng, words: Int) -> BigInt:
    """A random value of `words` words, top bits thinned, either sign."""
    var value = BigInt(0)
    for _ in range(words):
        value = (value << 64) + BigInt(rng.next())
    value >>= rng.below(64)
    if rng.below(2) == 0:
        value = -value
    return value^


def test_writing_reads_back_in_python() raises:
    """`int(to_string_in_base(b), b)` is the number, in every base.

    The widths pass the 64-word entry to the divide-and-conquer writer and
    its 48-word base case. The text is canonical too: lower case, and no
    leading zero.
    """
    _set_max_str_digits(1000000)
    var builtins = Python.import_module("builtins")
    var rng = _Rng(0x0123_4567_89AB_CDEF)
    var widths: List[Int] = [1, 2, 3, 47, 48, 49, 64, 65, 97, 200, 700]
    for words in widths:
        var value = _random_bigint(rng, words)
        var decimal = String(value)
        for base in range(2, 37):
            var text = value.to_string_in_base(base)
            var label = String(words) + " words, base " + String(base)
            testing.assert_equal(
                String(builtins.str(builtins.int(text, base))), decimal, label
            )
            testing.assert_equal(text, text.lower(), label + ": lower case")
            var start = 1 if value.sign else 0
            testing.assert_true(
                text.as_bytes()[start] != UInt8(ord("0")),
                label + ": no leading zero",
            )
            testing.assert_equal(
                BigInt.from_string(text, base=base),
                value,
                label + ": round trip",
            )


def test_powers_of_two_match_python_format() raises:
    """Bases 2, 8 and 16 match `format()` exactly, at each word edge."""
    var builtins = Python.import_module("builtins")
    var cases: List[BigInt] = [BigInt(0), BigInt(1), BigInt(7), BigInt(8)]
    for k in [63, 64, 65, 127, 128, 129, 191, 192, 193, 1000]:
        var power = BigInt(1) << k
        cases.append(power.copy())
        cases.append(power - 1)
        cases.append(power + 1)
    var rng = _Rng(0xDEAD_BEEF_CAFE_F00D)
    for words in range(1, 12):
        cases.append(_random_bigint(rng, words))
    for value in cases:
        var py = builtins.int(String(value))
        testing.assert_equal(
            value.to_string_in_base(2), String(builtins.format(py, "b"))
        )
        testing.assert_equal(
            value.to_string_in_base(8), String(builtins.format(py, "o"))
        )
        testing.assert_equal(
            value.to_string_in_base(16), String(builtins.format(py, "x"))
        )
        testing.assert_equal(value.to_octal_string(), String(builtins.oct(py)))


def test_base_ten_and_small_values() raises:
    """Base 10 is `to_string()`; small values in a few bases by hand."""
    var value = BigInt("-123456789012345678901234567890")
    testing.assert_equal(value.to_string_in_base(10), value.to_string())
    testing.assert_equal(BigInt(0).to_string_in_base(36), "0")
    testing.assert_equal(BigInt(0).to_string_in_base(2), "0")
    testing.assert_equal(BigInt(0).to_octal_string(), "0o0")
    testing.assert_equal(BigInt(255).to_string_in_base(16), "ff")
    testing.assert_equal(BigInt(-255).to_string_in_base(2), "-11111111")
    testing.assert_equal(BigInt(1295).to_string_in_base(36), "zz")
    testing.assert_equal(BigInt(35).to_string_in_base(36), "z")
    testing.assert_equal(BigInt(36).to_string_in_base(36), "10")
    testing.assert_equal(BigInt(-8).to_octal_string(), "-0o10")


# ===----------------------------------------------------------------------=== #
# Structured values, where random ones almost never land
# ===----------------------------------------------------------------------=== #


def _chunk_digits(base: Int) -> Int:
    """The digits in a chunk: the most whose value stays below `2^63`."""
    var power = 1
    var digits = 0
    while power <= ((1 << 63) - 1) // base:
        power *= base
        digits += 1
    return digits


def _repeat(byte: String, count: Int) -> String:
    var text = String()
    for _ in range(count):
        text += byte
    return text^


def test_writing_powers_of_the_chunk_base() raises:
    """`P - 1`, `P + 1` and `2P + 1` for `P` a chunk base to `2^j`.

    The writer splits on exactly these powers, so each value puts a quotient
    of 1 or 2 at a split. Random values never do, and that is how a division
    that came out one too small, for divisors ending in zero words (bases 12
    and 24 here), passed every random test. The expected text is known
    without Python: `P` is `1` and then zeros.
    """
    comptime DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
    for base in range(3, 37):
        if base & (base - 1) == 0:
            continue
        var top = String(DIGITS[byte = base - 1 : base])
        for j in [7, 8, 9, 10]:
            if j == 10 and base != 12 and base != 24 and base != 3:
                continue
            var m = _chunk_digits(base) << j
            var power = BigInt(base) ** m
            var label = "base " + String(base) + ", 2^" + String(j) + " chunks"
            testing.assert_equal(
                (power + 1).to_string_in_base(base),
                "1" + _repeat("0", m - 1) + "1",
                label + ", P + 1",
            )
            testing.assert_equal(
                (power - 1).to_string_in_base(base),
                _repeat(top, m),
                label + ", P - 1",
            )
            testing.assert_equal(
                (power * 2 + 1).to_string_in_base(base),
                "2" + _repeat("0", m - 1) + "1",
                label + ", 2P + 1",
            )


def test_reading_structured_digits() raises:
    """All-top digits, long zero runs, and lengths a whole number of chunks.

    `zz...z` is the largest each chunk can be; a zero run makes the high part
    of a split zero; a whole number of chunks leaves no short first chunk.
    """
    comptime DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
    for base in range(2, 37):
        var top = String(DIGITS[byte = base - 1 : base])
        var chunk = _chunk_digits(base)
        for m in [chunk, chunk * 3, chunk * 50, chunk * 200, 5003]:
            var power = BigInt(base) ** m
            var label = "base " + String(base) + ", " + String(m) + " digits"
            testing.assert_equal(
                BigInt.from_string(_repeat(top, m), base=base),
                power - 1,
                label + ", all top digits",
            )
            testing.assert_equal(
                BigInt.from_string("1" + _repeat("0", m), base=base),
                power.copy(),
                label + ", a power of the base",
            )
            testing.assert_equal(
                BigInt.from_string("1" + _repeat("0", m - 1) + "1", base=base),
                power + 1,
                label + ", a zero run",
            )


def test_writing_wide_values() raises:
    """Past 2000 words, where the writer's recursion goes deepest here."""
    _set_max_str_digits(1000000)
    var builtins = Python.import_module("builtins")
    var rng = _Rng(0x5DEE_CE66_D1CE_4E5B)
    var value = _random_bigint(rng, 2100)
    var decimal = String(value)
    var bases: List[Int] = [3, 12, 36]
    for base in bases:
        var text = value.to_string_in_base(base)
        testing.assert_equal(
            String(builtins.str(builtins.int(text, base))),
            decimal,
            "base " + String(base),
        )


def test_error_types_and_messages() raises:
    """A bad base is a `ValueError`, bad text a `ConversionError`.

    The text in the message is cut short, as Python cuts it.
    """
    with testing.assert_raises(contains="ValueError"):
        _ = BigInt.from_string("1", base=37)
    with testing.assert_raises(contains="ValueError"):
        _ = BigInt(1).to_string_in_base(1)
    with testing.assert_raises(contains="ConversionError"):
        _ = BigInt.from_string("12", base=2)
    try:
        _ = BigInt.from_string(_repeat("9", 100000) + "!", base=10)
        testing.assert_true(False, "a bad digit was read")
    except e:
        var message = String(e)
        testing.assert_true(message.byte_length() < 1000, "message cut short")
        testing.assert_true("..." in message, "the cut is shown")
        testing.assert_true("'!'" in message, "the bad digit is named")


def test_a_negative_zero_prints_without_a_sign() raises:
    """A zero built with the sign set prints as `0`, as `to_hex_string()` does.
    """
    var zero = BigInt(raw_words=[UInt64(0)], sign=True)
    zero.sign = True
    for base in [2, 7, 10, 16, 36]:
        testing.assert_equal(zero.to_string_in_base(base), "0")
    testing.assert_equal(zero.to_octal_string(), "0o0")


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
