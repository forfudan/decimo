"""
Test BigDecimal arithmetic operations including:
1. addition.
2. subtraction.
3. multiplication.
4. division.
"""

from std import testing
from std.python import Python

from decimo import BDec
from decimo.bigdecimal.arithmetics import (
    add,
    multiply,
    subtract,
    true_divide,
)
from decimo.bigdecimal.rounding import round_to_precision_inplace
from decimo.rounding_mode import RoundingMode
from decimo.tests import TestCase, load_test_cases, parse_file

comptime file_path = "tests/bigdecimal/test_data/bigdecimal_arithmetics.toml"


def test_bigdecimal_arithmetics() raises:
    # Load test cases from TOML file
    var pydecimal = Python.import_module("decimal")
    var toml = parse_file(file_path)
    var test_cases: List[TestCase]

    # BigDecimal `.add` / `.subtract` / `.multiply` methods are exact
    # (precision=0 by default). The operators `+ - *` round to PRECISION
    # (28) like Python `decimal.Decimal`. We exercise the exact paths
    # here, so set Python context precision high enough that Python
    # also returns the exact result.
    pydecimal.getcontext().prec = 500

    # -------------------------------------------------------
    # Testing BigDecimal addition
    # -------------------------------------------------------

    test_cases = load_test_cases(toml, "addition_tests")
    var count_wrong = 0
    for test_case in test_cases:
        var result = BDec(test_case.a).add(BDec(test_case.b))
        var mojo_str = String(result)
        var py_str = String(
            pydecimal.Decimal(test_case.a) + pydecimal.Decimal(test_case.b)
        )
        if mojo_str != py_str:
            print(
                test_case.description,
                "\n  Mojo:   ",
                mojo_str,
                "\n  Python: ",
                py_str,
                "\n",
            )
            count_wrong += 1
    testing.assert_equal(
        count_wrong,
        0,
        "Addition: Mojo and Python results differ. See above.",
    )

    # -------------------------------------------------------
    # Testing BigDecimal subtraction
    # -------------------------------------------------------

    test_cases = load_test_cases(toml, "subtraction_tests")
    count_wrong = 0
    for test_case in test_cases:
        var result = BDec(test_case.a).subtract(BDec(test_case.b))
        var mojo_str = String(result)
        var py_str = String(
            pydecimal.Decimal(test_case.a) - pydecimal.Decimal(test_case.b)
        )
        if mojo_str != py_str:
            print(
                test_case.description,
                "\n  Mojo:   ",
                mojo_str,
                "\n  Python: ",
                py_str,
                "\n",
            )
            count_wrong += 1
    testing.assert_equal(
        count_wrong,
        0,
        "Subtraction: Mojo and Python results differ. See above.",
    )

    # -------------------------------------------------------
    # Testing BigDecimal multiplication
    # -------------------------------------------------------

    test_cases = load_test_cases(toml, "multiplication_tests")
    count_wrong = 0
    for test_case in test_cases:
        var result = BDec(test_case.a).multiply(BDec(test_case.b))
        var mojo_str = String(result)
        var py_str = String(
            pydecimal.Decimal(test_case.a) * pydecimal.Decimal(test_case.b)
        )
        if mojo_str != py_str:
            print(
                test_case.description,
                "\n  Mojo:   ",
                mojo_str,
                "\n  Python: ",
                py_str,
                "\n",
            )
            count_wrong += 1
    testing.assert_equal(
        count_wrong,
        0,
        "Multiplication: Mojo and Python results differ. See above.",
    )

    # -------------------------------------------------------
    # Testing BigDecimal division
    # -------------------------------------------------------

    # Division uses precision=28, so match Python's context.
    pydecimal.getcontext().prec = 28
    test_cases = load_test_cases(toml, "division_tests")
    count_wrong = 0
    for test_case in test_cases:
        var result = BDec(test_case.a).true_divide(
            BDec(test_case.b), precision=28
        )
        var mojo_str = String(result)
        var py_str = String(
            pydecimal.Decimal(test_case.a) / pydecimal.Decimal(test_case.b)
        )
        if mojo_str != py_str:
            print(
                test_case.description,
                "\n  Mojo:   ",
                mojo_str,
                "\n  Python: ",
                py_str,
                "\n",
            )
            count_wrong += 1
    testing.assert_equal(
        count_wrong,
        0,
        "Division: Mojo and Python results differ. See above.",
    )


def test_bigdecimal_arithmetics_with_precision() raises:
    """Tests `add`/`subtract`/`multiply` with `precision > 0`.

    Each precision-arg call must equal `op(x1, x2, precision=0)`
    followed by an explicit `round_to_precision_inplace(..., HALF_EVEN)` on
    every input below.

    Coverage:
    - Long, same-sign operands.
    - Wide-exponent operands, mixed and same sign.
    - Close-exponent operands where leading digits can cancel
      (mixed-sign add, same-sign sub).
    - Short operands inside the precision window.
    - Equally-long operands at high digit count.
    - Asymmetric (long * short, wide-exponent) operands.
    - Zero on either side (must still be rounded to `precision`).
    """
    comptime PRECISION = 50

    var inputs = List[Tuple[String, String, String]]()
    inputs.append(
        Tuple[String, String, String](
            "0", "1234567890123456789.123456789", "zero_left"
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "1234567890123456789.123456789", "0", "zero_right"
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "0", "1234567890123456789.123456789", "zero_left"
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "1234567890123456789.123456789", "0", "zero_right"
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "1234567890" * 30, "9876543210" * 30, "long_same_sign"
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "1.234e200", "-9.876e-50", "wide_exp_mixed_sign"
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "1.234e200", "9.876e-50", "wide_exp_same_sign"
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "1." + "1" * 200 + "e10",
            "-1." + "1" * 199 + "0e10",
            "cancellation_add",
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "1." + "1" * 200 + "e10",
            "1." + "1" * 199 + "0e10",
            "cancellation_sub",
        )
    )
    inputs.append(
        Tuple[String, String, String]("1.5", "2.5", "short_inside_window")
    )
    inputs.append(
        Tuple[String, String, String](
            "1234567890" * 30, "7", "asymmetric_long_short"
        )
    )
    inputs.append(
        Tuple[String, String, String](
            "9.876e200", "1.234e-50", "asymmetric_wide_exp"
        )
    )

    var count_wrong = 0
    for ref item in inputs:
        var a_str = item[0]
        var b_str = item[1]
        var desc = item[2]
        var ma = BDec(a_str)
        var mb = BDec(b_str)

        # add: precision-arg fast path must equal exact-then-round.
        var add_ref = add(ma, mb, precision=0)
        round_to_precision_inplace(
            add_ref,
            PRECISION,
            RoundingMode.ROUND_HALF_EVEN,
            remove_extra_digit_due_to_rounding=False,
            fill_zeros_to_precision=False,
        )
        var add_fast = add(ma, mb, precision=PRECISION)
        if String(add_ref) != String(add_fast):
            print(
                "add (",
                desc,
                "):\n  fast: ",
                String(add_fast),
                "\n  ref:  ",
                String(add_ref),
            )
            count_wrong += 1

        var sub_ref = subtract(ma, mb, precision=0)
        round_to_precision_inplace(
            sub_ref,
            PRECISION,
            RoundingMode.ROUND_HALF_EVEN,
            remove_extra_digit_due_to_rounding=False,
            fill_zeros_to_precision=False,
        )
        var sub_fast = subtract(ma, mb, precision=PRECISION)
        if String(sub_ref) != String(sub_fast):
            print(
                "sub (",
                desc,
                "):\n  fast: ",
                String(sub_fast),
                "\n  ref:  ",
                String(sub_ref),
            )
            count_wrong += 1

        var mul_ref = multiply(ma, mb, precision=0)
        round_to_precision_inplace(
            mul_ref,
            PRECISION,
            RoundingMode.ROUND_HALF_EVEN,
            remove_extra_digit_due_to_rounding=False,
            fill_zeros_to_precision=False,
        )
        var mul_fast = multiply(ma, mb, precision=PRECISION)
        if String(mul_ref) != String(mul_fast):
            print(
                "mul (",
                desc,
                "):\n  fast: ",
                String(mul_fast),
                "\n  ref:  ",
                String(mul_ref),
            )
            count_wrong += 1

    testing.assert_equal(
        count_wrong,
        0,
        "precision-arg add/sub/mul disagreed with exact-then-round.",
    )


def test_bigdecimal_operators_round_to_precision() raises:
    """Tests that `+`, `-`, `*` (and reflected and augmented variants)
    round HALF_EVEN to `PRECISION` (28) significant digits, matching
    Python `decimal.Decimal` default-context behavior.
    """
    var pydecimal = Python.import_module("decimal")
    pydecimal.getcontext().prec = 28

    # Pairs chosen so the exact result has > 28 digits, forcing the
    # operator to actually round (rather than returning an exact answer
    # that already fits in 28 digits).
    var pairs = List[Tuple[String, String, String]]()
    pairs.append(
        Tuple[String, String, String](
            "1.234567890123456789012345678",
            "9.876543210987654321098765432",
            "mul_long_long",
        )
    )
    pairs.append(
        Tuple[String, String, String](
            "1.234567890123456789012345678",
            "0.876543210987654321098765432",
            "add_long_long",
        )
    )
    pairs.append(
        Tuple[String, String, String](
            "1.000000000000000000000000001",
            "1.000000000000000000000000002",
            "sub_close_carry",
        )
    )
    pairs.append(
        Tuple[String, String, String](
            "9.999999999999999999999999995",
            "0.000000000000000000000000005",
            "add_carry_to_extra_digit",
        )
    )
    pairs.append(
        Tuple[String, String, String](
            "12345678901234567890123456785",
            "1",
            "add_half_even_round_down",
        )
    )
    pairs.append(
        Tuple[String, String, String](
            "12345678901234567890123456795",
            "1",
            "add_half_even_round_up",
        )
    )

    var count_wrong = 0
    for p in pairs:
        var ma = BDec(p[0])
        var mb = BDec(p[1])
        var pa = pydecimal.Decimal(p[0])
        var pb = pydecimal.Decimal(p[1])

        # __add__
        var add_op = ma + mb
        var add_py = String(pa + pb)
        if String(add_op) != add_py:
            print(
                "op + (",
                p[2],
                "):\n  Mojo: ",
                String(add_op),
                "\n  Py:   ",
                add_py,
            )
            count_wrong += 1

        # __radd__
        var radd_op = ma.__radd__(mb)
        var radd_py = String(pb + pa)
        if String(radd_op) != radd_py:
            print(
                "op + reflected (",
                p[2],
                "):\n  Mojo: ",
                String(radd_op),
                "\n  Py:   ",
                radd_py,
            )
            count_wrong += 1

        # __sub__
        var sub_op = ma - mb
        var sub_py = String(pa - pb)
        if String(sub_op) != sub_py:
            print(
                "op - (",
                p[2],
                "):\n  Mojo: ",
                String(sub_op),
                "\n  Py:   ",
                sub_py,
            )
            count_wrong += 1

        # __mul__
        var mul_op = ma * mb
        var mul_py = String(pa * pb)
        if String(mul_op) != mul_py:
            print(
                "op * (",
                p[2],
                "):\n  Mojo: ",
                String(mul_op),
                "\n  Py:   ",
                mul_py,
            )
            count_wrong += 1

        # __iadd__
        var iadd_val = ma.copy()
        iadd_val += mb
        if String(iadd_val) != add_py:
            print(
                "op += (",
                p[2],
                "):\n  Mojo: ",
                String(iadd_val),
                "\n  Py:   ",
                add_py,
            )
            count_wrong += 1

        # __isub__
        var isub_val = ma.copy()
        isub_val -= mb
        if String(isub_val) != sub_py:
            print(
                "op -= (",
                p[2],
                "):\n  Mojo: ",
                String(isub_val),
                "\n  Py:   ",
                sub_py,
            )
            count_wrong += 1

        # __imul__
        var imul_val = ma.copy()
        imul_val *= mb
        if String(imul_val) != mul_py:
            print(
                "op *= (",
                p[2],
                "):\n  Mojo: ",
                String(imul_val),
                "\n  Py:   ",
                mul_py,
            )
            count_wrong += 1

    testing.assert_equal(
        count_wrong,
        0,
        "Operators must round HALF_EVEN to PRECISION matching Python decimal.",
    )


def test_divide_tie_with_a_truncated_dividend() raises:
    """A dropped digit still has to break a tie.

    When the dividend is far longer than the precision needs, its low words
    are dropped before the division runs. That can leave a dividend which
    divides *exactly*, so the remainder is zero for a division that was never
    exact -- and a tie in the kept digits then rounds to even when it should
    round up.

    `19058000000000000000000009 / 762320` is a hair above the tie at 2.5E+19.
    Reading only the remainder gave `2E+19`; CPython gives `3E+19`.
    """
    var dividend = BDec("19058000000000000000000009")
    var divisor = BDec("762320")
    testing.assert_equal(String(true_divide(dividend, divisor, 1)), "3E+19")

    # The same shape at a few more precisions, and the exact-division case
    # beside it, which must still round to even.
    testing.assert_equal(String(true_divide(dividend, divisor, 2)), "2.5E+19")
    testing.assert_equal(
        String(true_divide(BDec("19058000000000000000000000"), divisor, 1)),
        "2E+19",
    )


def test_the_sign_of_a_zero_sum_matches_python() raises:
    """A zero sum or difference has the sign Python's `decimal` gives it, in
    every rounding mode: `-0 + -0` is `-0`, `x - x` is `+0`, and `-0` under
    `ROUND_FLOOR`. Checked exact, rounded and in place."""
    var decimal = Python.import_module("decimal")
    var values: List[String] = [
        "0",
        "-0",
        "0.00",
        "-0.0",
        "0E+3",
        "-0E-2",
        "1.5",
        "-1.5",
        "1.50",
        "-1.50",
    ]
    var modes: List[RoundingMode] = [
        RoundingMode.ROUND_HALF_EVEN,
        RoundingMode.ROUND_FLOOR,
        RoundingMode.ROUND_CEILING,
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_UP,
    ]
    var python_modes: List[String] = [
        "ROUND_HALF_EVEN",
        "ROUND_FLOOR",
        "ROUND_CEILING",
        "ROUND_DOWN",
        "ROUND_UP",
    ]
    for m in range(len(modes)):
        var context = decimal.Context(
            prec=28, rounding=decimal.__getattribute__(python_modes[m])
        )
        for a in values:
            for b in values:
                var x = BDec(a)
                var y = BDec(b)
                var want_sum = String(
                    context.add(decimal.Decimal(a), decimal.Decimal(b))
                )
                var want_difference = String(
                    context.subtract(decimal.Decimal(a), decimal.Decimal(b))
                )
                var label = python_modes[m] + ": " + a + ", " + b
                testing.assert_equal(
                    String(add(x, y, 0, modes[m])), want_sum, label + " +"
                )
                testing.assert_equal(
                    String(add(x, y, 28, modes[m])), want_sum, label + " +"
                )
                testing.assert_equal(
                    String(subtract(x, y, 0, modes[m])),
                    want_difference,
                    label + " -",
                )
                testing.assert_equal(
                    String(subtract(x, y, 28, modes[m])),
                    want_difference,
                    label + " -",
                )
                var in_place = x.copy()
                in_place.add_inplace(y, 28, modes[m])
                testing.assert_equal(String(in_place), want_sum, label + " +=")
                in_place = x.copy()
                in_place.subtract_inplace(y, 28, modes[m])
                testing.assert_equal(
                    String(in_place), want_difference, label + " -="
                )

    testing.assert_equal(String(BDec("-0") + BDec("-0")), "-0")
    testing.assert_equal(String(BDec("-0") - BDec("0")), "-0")
    testing.assert_equal(String(BDec("1.5") - BDec("1.5")), "0.0")


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
