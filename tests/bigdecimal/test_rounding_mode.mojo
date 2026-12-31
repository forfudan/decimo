"""Test `RoundingMode`: its names, comparisons and spellings."""

from std import testing

from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.rounding_mode import (
    ROUND_CEILING,
    ROUND_DOWN,
    ROUND_FLOOR,
    ROUND_HALF_DOWN,
    ROUND_HALF_EVEN,
    ROUND_HALF_UP,
    ROUND_UP,
    RoundingMode,
)


def test_all_spellings_are_the_same_value() raises:
    """The case, the alias in the type and the constant are equal, and the text
    is the name in Python's `decimal`."""
    var cases: List[RoundingMode] = [
        .down,
        .half_up,
        .half_down,
        .half_even,
        .up,
        .ceiling,
        .floor,
    ]
    var aliases: List[RoundingMode] = [
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_HALF_UP,
        RoundingMode.ROUND_HALF_DOWN,
        RoundingMode.ROUND_HALF_EVEN,
        RoundingMode.ROUND_UP,
        RoundingMode.ROUND_CEILING,
        RoundingMode.ROUND_FLOOR,
    ]
    var constants: List[RoundingMode] = [
        ROUND_DOWN,
        ROUND_HALF_UP,
        ROUND_HALF_DOWN,
        ROUND_HALF_EVEN,
        ROUND_UP,
        ROUND_CEILING,
        ROUND_FLOOR,
    ]
    var names: List[String] = [
        "ROUND_DOWN",
        "ROUND_HALF_UP",
        "ROUND_HALF_DOWN",
        "ROUND_HALF_EVEN",
        "ROUND_UP",
        "ROUND_CEILING",
        "ROUND_FLOOR",
    ]
    for i in range(len(cases)):
        testing.assert_equal(String(cases[i]), names[i])
        for j in range(len(cases)):
            testing.assert_equal(cases[i] == aliases[j], i == j, names[i])
            testing.assert_equal(cases[i] == constants[j], i == j, names[i])
            testing.assert_equal(cases[i] != cases[j], i != j, names[i])


def test_short_form_in_an_argument() raises:
    """`.up` is enough where a `RoundingMode` is expected."""
    var x = BigDecimal("2.5")
    testing.assert_equal(String(x.round(0, .up)), "3")
    testing.assert_equal(String(x.round(0, .half_even)), "2")
    testing.assert_equal(
        String(BigDecimal(2).sqrt(precision=5, rounding_mode=.up)), "1.4143"
    )


def test_old_form_with_parentheses() raises:
    """`RoundingMode.up()` still works, with a warning from the compiler."""
    testing.assert_true(RoundingMode.down() == RoundingMode.down)
    testing.assert_true(RoundingMode.half_up() == RoundingMode.half_up)
    testing.assert_true(RoundingMode.half_down() == RoundingMode.half_down)
    testing.assert_true(RoundingMode.half_even() == RoundingMode.half_even)
    testing.assert_true(RoundingMode.up() == RoundingMode.up)
    testing.assert_true(RoundingMode.ceiling() == RoundingMode.ceiling)
    testing.assert_true(RoundingMode.floor() == RoundingMode.floor)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
