"""Tests for the separators and the decimal point of numbers in text, which
every type reads by the same rules."""

from std import testing
from std.testing import assert_equal, assert_true

from decimo import BFlt, BigUInt, BInt, Decimal, Decimal128, Rational
from decimo.errors import BaseError


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()


def _all_read(text: String, expected: String) raises:
    """Every type reads the text, which is a whole number, as `expected`."""
    assert_equal(String(Decimal(text)), expected, text)
    assert_equal(String(BInt(text)), expected, text)
    assert_equal(String(BigUInt(text)), expected, text)
    assert_equal(String(Decimal128(text)), expected, text)
    assert_equal(String(Rational(text)), expected, text)
    assert_true(BFlt(text) == BFlt(expected), text)


def _message(text: String, which: Int) -> String:
    """What a type says about a text that it refuses."""
    try:
        if which == 0:
            _ = Decimal(text)
        elif which == 1:
            _ = BInt(text)
        elif which == 2:
            _ = BigUInt(text)
        elif which == 3:
            _ = Decimal128(text)
        elif which == 4:
            _ = Rational(text)
        else:
            _ = BFlt(text)
    except e:
        return e.message if e.kind == .value else "another kind of error"
    return "no error"


def _all_refuse(text: String, reason: String) raises:
    """No type reads the text, and each says why."""
    for which in range(6):
        var message = _message(text, which)
        assert_true(
            reason in message, String(repr(text), " ", which, ": ", message)
        )


def _refused(
    text: String, separator: String, decimal_point: String, reason: String
) raises:
    try:
        _ = Decimal(text, separator=separator, decimal_point=decimal_point)
    except e:
        assert_true(e.kind == .value, e.message)
        assert_true(reason in e.message, e.message)
        return
    assert_true(False, text + " was read")


def test_a_comma_has_to_be_declared() raises:
    for text in ["1,5", "1,234,567", "1,", ",1", "1e1,0", "-1,000"]:
        _all_refuse(text, "A comma needs")


def test_a_space_has_to_be_declared() raises:
    for text in ["1 000", "1  0", "- 5", "1 e5", "1e 5", "1\t2", "1\n2"]:
        for which in range(6):
            assert_true("is not a number" in _message(text, which), repr(text))
    _all_refuse("12 34", "Spaces between the digits")


def test_whitespace_around_a_number() raises:
    for text in [" 12 ", "12\n", "\t12\r\n", "  12"]:
        _all_read(text, "12")
    assert_true(BFlt(" inf\n").is_infinite(), "inf")
    _all_refuse("", "Empty")
    _all_refuse("   ", "Empty")


def test_an_underscore_stands_between_two_digits() raises:
    _all_read("1_000", "1000")
    _all_read("1_2_3", "123")
    assert_true(Decimal("1_0e1_0") == Decimal("1E+11"), "exponent")
    assert_true(Decimal128("1_0e1_0") == Decimal128("1E+11"), "exponent")
    for text in ["_1", "1_", "1__0", "1_e5", "1e_5", "-_1", "1_.0", "1._0"]:
        _all_refuse(text, "underscore can only stand")


def test_a_declared_separator() raises:
    assert_equal(String(Decimal("1,234.56", separator=",")), "1234.56")
    assert_equal(String(Decimal("-12,34,567.5", separator=",")), "-1234567.5")
    assert_equal(String(Decimal("1 234.567 8", separator=" ")), "1234.5678")
    assert_equal(String(Decimal(" 1'234.5 ", separator="'")), "1234.5")
    assert_equal(String(Decimal("1_2,345", separator=",")), "12345")
    assert_equal(String(Decimal("1,5", separator=",")), "15")
    # Two characters that UTF-8 writes with three bytes.
    assert_equal(
        String(Decimal("1\u202f234,5", separator="\u202f", decimal_point=",")),
        "1234.5",
    )
    assert_equal(
        String(
            Decimal(
                "1\u066c234\u066b5", separator="\u066c", decimal_point="\u066b"
            )
        ),
        "1234.5",
    )


def test_a_declared_decimal_point() raises:
    assert_equal(String(Decimal("1,5", decimal_point=",")), "1.5")
    assert_equal(
        String(Decimal("-1.234,56e-2", separator=".", decimal_point=",")),
        "-12.3456",
    )
    assert_equal(String(Decimal(",5", decimal_point=",")), "0.5")
    assert_equal(String(Decimal("5,", decimal_point=",")), "5")


def test_every_type_takes_the_declaration() raises:
    assert_equal(
        String(BInt("1.234", separator=".", decimal_point=",")), "1234"
    )
    assert_equal(String(BigUInt("1,234", separator=",")), "1234")
    assert_equal(
        String(BigUInt("-1,234", separator=",", ignore_sign=True)), "1234"
    )
    assert_equal(
        String(Decimal128("1.234,5", separator=".", decimal_point=",")),
        "1234.5",
    )
    assert_equal(
        String(Rational("1.234,5/0,5", separator=".", decimal_point=",")),
        "2469",
    )
    assert_equal(String(Rational(" 1 234 / 5 ", separator=" ")), "1234/5")
    assert_true(BFlt("1,234.5", separator=",") == BFlt("1234.5"))
    assert_true(
        BFlt("1,5", 100, decimal_point=",") == BFlt("1.5", 100), "precision"
    )
    assert_true(BFlt("-inf", separator=",").is_infinite(), "inf")


def test_the_two_marks_mixed_up() raises:
    """A number of one country declared as that of another is refused, not read
    as something else."""
    _refused("1,234.56", ".", ",", "cannot stand after the decimal point")
    _refused("1.234,56", ",", ".", "cannot stand after the decimal point")
    _refused("1.5", "", ",", "neither the separator nor the decimal point")
    _refused("1,5", " ", ".", "neither the separator nor the decimal point")


def test_a_point_in_the_exponent() raises:
    for text in ["1e2.5", "1e-1.5", "9e.", "1e.5"]:
        for which in range(6):
            assert_true("is not a number" in _message(text, which), text)
    with testing.assert_raises(contains="exponent"):
        _ = Decimal128("1e2,5", decimal_point=",")


def test_a_separator_in_a_wrong_place() raises:
    for text in [",1", "1,", "1,,0", "-,1", "1,.5", "1,_0", "1e1,0", "1,e5"]:
        _refused(text, ",", ".", "can only stand between two digits")


def test_messages_show_the_text_as_it_was_written() raises:
    _refused("1,234,567", "", ",", '"1,234,567" is not a number. The decimal')
    _refused("1.234,5 EUR", ".", ",", '"1.234,5 EUR" is not a number. There is')
    _refused("1.234,5x", ".", ",", '"1.234,5x" is not a number. Invalid')
    _refused("x", ".", ",", '"x" is not a number')
    _all_refuse("12 USD", "There is whitespace inside")
    _all_refuse("- 5", "There is whitespace inside")
    _all_refuse("1\u202f234", "U+202F")


def test_marks_that_cannot_be_declared() raises:
    _refused("1", ",", ",", "are both")
    _refused("1", ".", ".", "are both")
    _refused("1", "", "", "is empty")
    for mark in ["5", "e", "+", "-", "/", ",,", "x"]:
        _refused("1", mark, ".", "has to be one character")
        _refused("1", "", mark, "has to be one character")


def test_written_and_read_again() raises:
    var texts = ["1234567.891011", "-0.00012345", "1234", "1.5E+30", "0", "12"]
    var separators = [",", ".", " ", "'", "_", "\u202f", ""]
    for text in texts:
        for separator in separators:
            var point = "," if separator == "." else "."
            var value = Decimal(text)
            var written = value.to_string(
                separator=separator, decimal_point=point
            )
            assert_equal(
                String(
                    Decimal(written, separator=separator, decimal_point=point)
                ),
                String(value),
                written,
            )
            if text == "1.5E+30":
                continue
            var small = Decimal128(text)
            written = small.to_string(separator=separator, decimal_point=point)
            assert_true(
                Decimal128(written, separator=separator, decimal_point=point)
                == small,
                written,
            )


def test_the_form_that_is_written() raises:
    var value = Decimal("1234567.891011")
    assert_equal(value.to_string(separator=","), "1,234,567.891011")
    assert_equal(
        value.to_string(separator=".", decimal_point=","), "1.234.567,891011"
    )
    assert_equal(value.to_string(separator=" "), "1 234 567.891 011")
    assert_equal(value.to_string(decimal_point=","), "1234567,891011")
    assert_equal(
        value.to_string(scientific=True, decimal_point=","), "1,234567891011E+6"
    )
    assert_equal(
        value.to_string_with_separators("'", decimal_point=","),
        "1'234'567,891'011",
    )
    assert_equal(
        Decimal("1234567").to_string(separator="\u202f", line_width=4),
        "1\u202f23\n4\u202f56\n7",
    )
    var small = Decimal128("1234567.891011")
    assert_equal(
        small.to_string(separator=".", decimal_point=","), "1.234.567,891011"
    )
    assert_equal(small.to_string(decimal_point=","), "1234567,891011")
    assert_equal(
        small.to_string(scientific=True, decimal_point=","), "1,234567891011E+6"
    )
