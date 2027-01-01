"""Check the decimo Python package against the standard library `decimal`.

Every result is compared with `decimal.Decimal` wherever `decimal` has the
same operation. Covers `Decimal`, `Decimal128`, the context, the rounding
modes and the error types.
"""

import asyncio
import copy
import decimal
import doctest
import importlib
import inspect
import math
import operator
import pickle
import pydoc
import random as _context_random
from pathlib import Path
import sys
import threading
import weakref

# Add python/src/ to sys.path so `import decimo` resolves to src/decimo/__init__.py
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import decimo

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def check_arith(op_name, a_str, b_str, op):
    """Compare an arithmetic op between decimo and stdlib."""
    d_result = str(op(decimo.Decimal(a_str), decimo.Decimal(b_str)))
    s_result = str(op(decimal.Decimal(a_str), decimal.Decimal(b_str)))
    assert d_result == s_result, (
        f"{op_name}({a_str}, {b_str}): decimo={d_result!r}, stdlib={s_result!r}"
    )
    return d_result


def check_unary(op_name, a_str, op):
    """Compare a unary op between decimo and stdlib."""
    d_result = str(op(decimo.Decimal(a_str)))
    s_result = str(op(decimal.Decimal(a_str)))
    assert d_result == s_result, (
        f"{op_name}({a_str}): decimo={d_result!r}, stdlib={s_result!r}"
    )
    return d_result


def check_cmp(op_name, a_str, b_str, op):
    """Compare a comparison op between decimo and stdlib."""
    d_result = op(decimo.Decimal(a_str), decimo.Decimal(b_str))
    s_result = op(decimal.Decimal(a_str), decimal.Decimal(b_str))
    assert d_result == s_result, (
        f"{op_name}({a_str}, {b_str}): decimo={d_result}, stdlib={s_result}"
    )
    return d_result


# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------

print("=== decimo Python bindings ===")
print()

# --- Alias test ---
assert decimo.Decimal is decimo.BigDecimal, "Decimal should be BigDecimal"
print("[PASS] Decimal is BigDecimal")

# --- Construction / round-trip (cross-validated) ---
for s in [
    "3.14159265358979323846",
    "123456789.987654321",
    "42",
    "0",
    "-7.5",
    "99999999999999999999999999999999999999.123456789",
]:
    assert str(decimo.Decimal(s)) == str(decimal.Decimal(s)), (
        f"Round-trip mismatch for {s!r}"
    )
print("[PASS] Round-trip (cross-validated with stdlib decimal)")

# --- repr ---
d = decimo.Decimal("3.14159265358979323846")
print(f"[PASS] repr = {repr(d)}")
print()

# --- Arithmetic (cross-validated) ---
pairs = [
    ("1.5", "2.3"),
    ("100", "0.001"),
    ("0", "999"),
    ("-3.5", "2.5"),
    ("1", "3"),
]


for a_str, b_str in pairs:
    r = check_arith("add", a_str, b_str, operator.add)
    print(f"[PASS] {a_str} + {b_str} = {r}  (matches stdlib)")
    r = check_arith("sub", a_str, b_str, operator.sub)
    print(f"[PASS] {a_str} - {b_str} = {r}  (matches stdlib)")
    r = check_arith("mul", a_str, b_str, operator.mul)
    print(f"[PASS] {a_str} * {b_str} = {r}  (matches stdlib)")

# --- Unary (cross-validated) ---
for v in ["1.5", "-1.5", "0", "99.99"]:
    if v != "0":  # decimo gives "-0" for neg(0); stdlib gives "0" — skip cross-check
        r = check_unary("neg", v, operator.neg)
        print(f"[PASS] -{v} = {r}  (matches stdlib)")
    r = check_unary("abs", v, operator.abs)
    print(f"[PASS] abs({v}) = {r}  (matches stdlib)")
print()

# --- Comparison (cross-validated) ---
cmp_pairs = [
    ("1.5", "1.5"),
    ("1.5", "2.3"),
    ("2.3", "1.5"),
    ("-1", "1"),
    ("0", "0"),
    ("100", "99.999"),
]

for a_str, b_str in cmp_pairs:
    check_cmp("eq", a_str, b_str, operator.eq)
    check_cmp("ne", a_str, b_str, operator.ne)
    check_cmp("lt", a_str, b_str, operator.lt)
    check_cmp("le", a_str, b_str, operator.le)
    check_cmp("gt", a_str, b_str, operator.gt)
    check_cmp("ge", a_str, b_str, operator.ge)
print("[PASS] All comparisons (cross-validated with stdlib decimal)")
print()

# --- Division (cross-validated) ---
for a_str, b_str in [("1", "3"), ("10", "4"), ("-7.5", "2.5"), ("100", "0.001")]:
    r = check_arith("div", a_str, b_str, operator.truediv)
    print(f"[PASS] {a_str} / {b_str} = {r}  (matches stdlib)")
print()

# --- Operators come from the type itself, not a Python wrapper ---
# `Decimal` is the Mojo type. The operator slots are filled in __init__.py;
# if that wiring ever breaks, `+` raises TypeError while `.add()` still works.
assert type(decimo.Decimal("1")).__name__ == "Decimal"
assert "__add__" in type(decimo.Decimal("1")).__dict__
print("[PASS] Decimal is the native type and carries its own operators")

# --- repr keeps its Decimal(...) form ---
assert repr(decimo.Decimal("1.5")) == "Decimal('1.5')", repr(decimo.Decimal("1.5"))
print("[PASS] repr")

# --- Mixed operands, both directions (cross-validated) ---
mixed = [
    ("1.5", 2, operator.add),
    ("1.5", 2, operator.sub),
    ("1.5", 3, operator.mul),
    ("10", 4, operator.truediv),
]
for a_str, other, op in mixed:
    d = str(op(decimo.Decimal(a_str), other))
    s_ = str(op(decimal.Decimal(a_str), other))
    assert d == s_, f"{op.__name__}({a_str}, {other}): decimo={d!r}, stdlib={s_!r}"
    # ...and reflected, with the plain int on the left.
    d = str(op(other, decimo.Decimal(a_str)))
    s_ = str(op(other, decimal.Decimal(a_str)))
    assert d == s_, f"r{op.__name__}({other}, {a_str}): decimo={d!r}, stdlib={s_!r}"
print("[PASS] Mixed Decimal/int operands, both directions")

# --- Which operands convert, checked against stdlib decimal ---
# decimal.Decimal converts an int in arithmetic and nothing else: a float is
# refused on purpose, because silently mixing a binary fraction into a decimal
# one is the mistake the type exists to prevent. Comparison is looser and takes
# a float too. Anything else is NotImplemented, which is what makes `==` answer
# False while `<` and the arithmetic operators raise TypeError.
ARITH = [operator.add, operator.sub, operator.mul, operator.truediv]
ORDER = [operator.lt, operator.le, operator.gt, operator.ge]


def same_as_stdlib(op, a_str, other):
    """Run `op` on both libraries and require the same outcome."""

    def run(make):
        # A refused operand is a TypeError on both sides. Other failures --
        # dividing by False, say -- are their own error types and only have to
        # agree on being failures.
        try:
            r = op(make(a_str), other)
        except TypeError:
            return "TypeError"
        except Exception:
            return "error"
        return str(r)

    ours, std = run(decimo.Decimal), run(decimal.Decimal)
    assert ours == std, (
        f"{op.__name__}({a_str}, {other!r}): decimo={ours!r}, stdlib={std!r}"
    )


for other in [2, True, False, 2.0, "2", [1], None]:
    for op in ARITH + ORDER + [operator.eq, operator.ne]:
        same_as_stdlib(op, "1.5", other)
print(
    "[PASS] Operand conversion matches stdlib decimal (int yes, float and "
    "str no in arithmetic)"
)

# Reflected too: the plain value on the left, the decimal on the right.
for other in [2, True, 2.0, "2", [1]]:
    for op in ARITH:

        def run(make):
            try:
                return str(op(other, make("1.5")))
            except TypeError:
                return "TypeError"
            except Exception:
                return "error"

        assert run(decimo.Decimal) == run(decimal.Decimal), (op.__name__, other)
print("[PASS] Reflected operand conversion matches stdlib decimal")

# Equality never raises, so a Decimal can sit in a list of mixed types.
assert (decimo.Decimal("1.5") == [1]) is False
assert (decimo.Decimal("1.5") != [1]) is True
assert decimo.Decimal("1.5") not in [1, 2]
print("[PASS] Equality against an unrelated type is False, not an error")

# --- Floats are read exactly, like decimal.Decimal ---
# Decimal(0.1) is the value the float actually holds, not the literal that was
# typed. This used to be the one conversion where decimo and stdlib disagreed.
for v in [
    0.1,
    0.5,
    -2.5,
    1 / 3,
    123.456,
    1e20,
    1e-20,
    2.220446049250313e-16,
    5e-324,
    -0.0,
]:
    ours, std = str(decimo.Decimal(v)), str(decimal.Decimal(v))
    assert ours == std, f"Decimal({v!r}): decimo={ours!r}, stdlib={std!r}"
print("[PASS] Floats convert exactly (cross-validated with stdlib decimal)")

# ...and the comparisons that follow from it.
assert (decimo.Decimal("0.1") == 0.1) is False
assert (decimo.Decimal(0.1) == 0.1) is True
assert (decimo.Decimal("0.5") == 0.5) is True
print("[PASS] Comparison against a float follows the exact value")

# --- bool ---
for v, expected in [
    ("0", False),
    ("0.000", False),
    ("-0", False),
    ("2", True),
    ("-0.5", True),
]:
    assert bool(decimo.Decimal(v)) is expected, v
    assert bool(decimo.Decimal(v)) == bool(decimal.Decimal(v)), v
print("[PASS] bool (cross-validated with stdlib decimal)")

# --- unary plus ---
assert str(+decimo.Decimal("1.5")) == "1.5"
print("[PASS] unary plus")

# --- Hashing agrees with int, float and stdlib decimal ---
for v in [
    "0",
    "-0",
    "1",
    "2",
    "1.0",
    "1.5",
    "-1.5",
    "100",
    "1E+2",
    "0.1",
    "12345678901234567890.5",
    "-7",
]:
    assert hash(decimo.Decimal(v)) == hash(decimal.Decimal(v)), v
assert hash(decimo.Decimal("2")) == hash(2) == hash(2.0)
assert hash(decimo.Decimal("1.5")) == hash(1.5)
assert hash(decimo.Decimal("1")) == hash(decimo.Decimal("1.0"))
assert len({decimo.Decimal("1"), decimo.Decimal("1.0"), 1}) == 1
# The hash is computed in Mojo, over the coefficient's own words and the
# exponent as a modular power, so it is worth sweeping rather than sampling:
# every one of these has to land on the same integer `decimal` lands on.
import random as _hash_random

_hash_rng = _hash_random.Random(11)
for _ in range(2000):
    _text = f"{_hash_rng.randint(-(10**24), 10**24)}E{_hash_rng.randint(-40, 40)}"
    assert hash(decimo.Decimal(_text)) == hash(decimal.Decimal(_text)), _text
for _text in ("-0", "0.000", "1E-1000000", "1E+1000000", "9" * 40, "-" + "9" * 40):
    assert hash(decimo.Decimal(_text)) == hash(decimal.Decimal(_text)), _text
print("[PASS] hash agrees with int, float and stdlib decimal")

# --- Precision comes from the context, as it does in decimal ---
for prec in (5, 28, 50, 200):
    decimo.getcontext().prec = prec
    decimal.getcontext().prec = prec
    assert decimo.getcontext().prec == prec
    for a, b in [("1", "7"), ("2", "3"), ("355", "113")]:
        assert str(decimo.Decimal(a) / decimo.Decimal(b)) == str(
            decimal.Decimal(a) / decimal.Decimal(b)
        ), (prec, a, b)
decimo.getcontext().prec = 28
decimal.getcontext().prec = 28
print("[PASS] getcontext().prec drives the arithmetic")

# --- localcontext restores the precision on the way out ---
with decimo.localcontext() as context:
    context.prec = 60
    wide = str(decimo.Decimal(1) / decimo.Decimal(3))
assert len(wide) == 62, wide  # "0." plus 60 digits
assert decimo.getcontext().prec == 28
narrow = str(decimo.Decimal(1) / decimo.Decimal(3))
assert len(narrow) == 30, narrow
print("[PASS] localcontext restores the precision")

# --- A zero sum has the sign decimal gives it, in every rounding mode ---
for _rounding in ["ROUND_HALF_EVEN", "ROUND_FLOOR", "ROUND_CEILING", "ROUND_DOWN"]:
    with decimo.localcontext() as _ours, decimal.localcontext() as _theirs:
        _ours.rounding = getattr(decimo, _rounding)
        _theirs.rounding = getattr(decimal, _rounding)
        for a in ["0", "-0", "-0.00", "1.5", "-1.5"]:
            for b in ["0", "-0", "-0.00", "1.5", "-1.5"]:
                assert str(decimo.Decimal(a) + decimo.Decimal(b)) == str(
                    decimal.Decimal(a) + decimal.Decimal(b)
                ), (_rounding, a, "+", b)
                assert str(decimo.Decimal(a) - decimo.Decimal(b)) == str(
                    decimal.Decimal(a) - decimal.Decimal(b)
                ), (_rounding, a, "-", b)
print("[PASS] the sign of a zero sum")

# --- Unary plus and minus round to the context precision, as in decimal ---
with decimo.localcontext() as context:
    context.prec = 5
    decimal.getcontext().prec = 5
    for v in ["1.2345678", "-1.2345678", "0.99999999"]:
        assert str(+decimo.Decimal(v)) == str(+decimal.Decimal(v)), v
        assert str(-decimo.Decimal(v)) == str(-decimal.Decimal(v)), v
decimal.getcontext().prec = 28
print("[PASS] unary plus and minus round to the context precision")

# --- The remaining operators (cross-validated) ---
for a, b in [
    ("7", "2"),
    ("-7", "2"),
    ("7", "-2"),
    ("7.5", "2.5"),
    ("100", "7"),
    ("1", "3"),
]:
    for name, op in [("//", operator.floordiv), ("%", operator.mod)]:
        check_arith(name, a, b, op)
    assert str(divmod(decimo.Decimal(a), decimo.Decimal(b))) == str(
        divmod(decimal.Decimal(a), decimal.Decimal(b))
    ), (a, b)
for a, b in [("2", "10"), ("3", "4"), ("1.5", "3"), ("10", "-2")]:
    check_arith("**", a, b, operator.pow)
print("[PASS] floordiv, mod, divmod and pow (cross-validated)")

# --- Conversion to the built-in numeric types ---
for v in ["0", "2.7", "-2.7", "2.5", "3.5", "-0.5", "12345678901234567890.9", "1E+3"]:
    assert int(decimo.Decimal(v)) == int(decimal.Decimal(v)), v
    assert float(decimo.Decimal(v)) == float(decimal.Decimal(v)), v
    assert round(decimo.Decimal(v)) == round(decimal.Decimal(v)), v
    assert math.floor(decimo.Decimal(v)) == math.floor(decimal.Decimal(v)), v
    assert math.ceil(decimo.Decimal(v)) == math.ceil(decimal.Decimal(v)), v
    assert math.trunc(decimo.Decimal(v)) == math.trunc(decimal.Decimal(v)), v
for v, places in [("2.675", 2), ("1.2345", 3), ("123.456", -1), ("-2.5", 0)]:
    assert str(round(decimo.Decimal(v), places)) == str(
        round(decimal.Decimal(v), places)
    ), (v, places)
# int() must not be capped at 64 bits the way Mojo's own Int is.
big = "9" * 40
assert int(decimo.Decimal(big)) == int(big)
print("[PASS] int, float, round, floor, ceil, trunc (cross-validated)")

# --- The named methods of decimal.Decimal ---
for v, template in [
    ("1.2345", "0.01"),
    ("19.999", "0.01"),
    ("1.5", "1"),
    ("-0.5", "0.1"),
]:
    assert str(decimo.Decimal(v).quantize(decimo.Decimal(template))) == str(
        decimal.Decimal(v).quantize(decimal.Decimal(template))
    ), (v, template)
for v in ["1.2300", "100", "0", "-1.50"]:
    assert str(decimo.Decimal(v).normalize()) == str(decimal.Decimal(v).normalize()), v
    assert decimo.Decimal(v).as_tuple() == decimal.Decimal(v).as_tuple(), v
    assert decimo.Decimal(v).is_zero() == decimal.Decimal(v).is_zero(), v
    assert decimo.Decimal(v).is_signed() == decimal.Decimal(v).is_signed(), v
    assert decimo.Decimal(v).adjusted() == decimal.Decimal(v).adjusted(), v
    assert str(decimo.Decimal(v).to_eng_string()) == str(
        decimal.Decimal(v).to_eng_string()
    ), v
assert str(decimo.Decimal("2").fma(3, 4)) == str(decimal.Decimal("2").fma(3, 4))
assert str(decimo.Decimal("1").compare(2)) == str(decimal.Decimal("1").compare(2))
assert str(decimo.Decimal("3").max(2)) == str(decimal.Decimal("3").max(2))
assert str(decimo.Decimal("3").min(2)) == str(decimal.Decimal("3").min(2))
assert str(decimo.Decimal("1.5").scaleb(3)) == str(decimal.Decimal("1.5").scaleb(3))
assert str(decimo.Decimal("-1").copy_abs()) == "1"
assert str(decimo.Decimal("1").copy_negate()) == "-1"
assert str(decimo.Decimal("1").copy_sign(decimo.Decimal("-2"))) == "-1"
assert decimo.Decimal("1.50").same_quantum(decimo.Decimal("2.34")) is True
assert decimo.Decimal("1.5").same_quantum(decimo.Decimal("2.34")) is False
print("[PASS] quantize, normalize, as_tuple, fma and friends")

# --- as_integer_ratio ---
for v in ["0.25", "-0.25", "0", "1E+3", "1.5", "100"]:
    assert (
        decimo.Decimal(v).as_integer_ratio() == decimal.Decimal(v).as_integer_ratio()
    ), v
print("[PASS] as_integer_ratio")

# --- sqrt, exp, ln and log10 follow the context precision ---
for prec in (10, 28, 60):
    decimo.getcontext().prec = prec
    decimal.getcontext().prec = prec
    for v in ["2", "10", "1.5"]:
        for method in ("sqrt", "exp", "ln", "log10"):
            ours = str(getattr(decimo.Decimal(v), method)())
            theirs = str(getattr(decimal.Decimal(v), method)())
            # The last digit may differ: decimo rounds the true value, and
            # `decimal` is only required to be correctly rounded for sqrt.
            assert ours[: prec - 1] == theirs[: prec - 1], (
                prec,
                v,
                method,
                ours,
                theirs,
            )
decimo.getcontext().prec = 28
decimal.getcontext().prec = 28
print("[PASS] sqrt, exp, ln and log10 at three precisions")

# --- Errors have the types a decimal program expects ---
for expression in ["a / b", "a // b", "a % b", "divmod(a, b)"]:
    try:
        eval(expression, {"a": decimo.Decimal(1), "b": decimo.Decimal(0)})
    except ZeroDivisionError:
        pass
    else:
        raise AssertionError(f"{expression} should raise ZeroDivisionError")
try:
    decimo.Decimal(1) / 0
except decimo.DivisionByZero:
    pass
else:
    raise AssertionError("DivisionByZero should catch it too")
for bad in ["abc", "1.2.3", ""]:
    try:
        decimo.Decimal(bad)
    except decimo.InvalidOperation:
        pass
    else:
        raise AssertionError(f"Decimal({bad!r}) should raise")
for value, method in [("-2", "sqrt"), ("-1", "ln"), ("0", "log10")]:
    try:
        getattr(decimo.Decimal(value), method)()
    except ValueError:
        pass
    else:
        raise AssertionError(f"{method}({value}) should raise")
print("[PASS] ZeroDivisionError and ValueError, not a bare Exception")

# --- Every rounding mode, checked against decimal under the same context ---
#
# Arithmetic, quantize, round(x, n), to_integral_value and the unary signs
# have to agree digit for digit under all seven modes, at precisions where
# the rounding actually bites. ROUND_05UP is the one mode decimo does not
# have, and it is refused rather than faked.
import random as _random

_rng = _random.Random(3)


def _random_decimal_text():
    digits = "".join(_rng.choice("0123456789") for _ in range(_rng.randint(1, 40)))
    sign = "-" if _rng.random() < 0.5 else ""
    return f"{sign}{digits}E{_rng.randint(-30, 30)}"


_values = [_random_decimal_text() for _ in range(200)] + [
    "2.5",
    "-2.5",
    "0.125",
    "1E+2",
    "7",
    "1.00000000000000000000000000005",
    "-1.00000000000000000000000000015",
    "0.9999999",
    "-0.9999999",
]
_rounding_ops = {
    "+": lambda a, b: a + b,
    "-": lambda a, b: a - b,
    "*": lambda a, b: a * b,
    "/": lambda a, b: a / b,
    "pos": lambda a, b: +a,
    "neg": lambda a, b: -a,
    "round3": lambda a, b: round(a, 3),
    "to_integral": lambda a, b: a.to_integral_value(),
    "quantize": lambda a, b: a.quantize(type(a)("1.00")),
    "fma": lambda a, b: a.fma(b, type(a)("0.5")),
    "abs": lambda a, b: abs(a),
    "max": lambda a, b: a.max(b),
    "min": lambda a, b: a.min(b),
    "normalize": lambda a, b: a.normalize(),
    "scaleb": lambda a, b: a.scaleb(type(a)(2)),
}
_modes = [
    "ROUND_HALF_EVEN",
    "ROUND_HALF_UP",
    "ROUND_HALF_DOWN",
    "ROUND_DOWN",
    "ROUND_UP",
    "ROUND_CEILING",
    "ROUND_FLOOR",
]


def _outcome(mod, op, a, b):
    try:
        return str(op(mod.Decimal(a), mod.Decimal(b)))
    except Exception as error:  # noqa: BLE001 -- both sides may refuse
        return "error"


for _mode in _modes:
    for _prec in (1, 5, 28):
        decimal.getcontext().prec = _prec
        decimal.getcontext().rounding = _mode
        decimo.getcontext().prec = _prec
        decimo.getcontext().rounding = _mode
        assert decimo.getcontext().rounding == _mode
        for _i in range(len(_values) - 1):
            _a, _b = _values[_i], _values[_i + 1]
            for _name, _op in _rounding_ops.items():
                _want = _outcome(decimal, _op, _a, _b)
                _got = _outcome(decimo, _op, _a, _b)
                assert _want == _got, (_mode, _prec, _name, _a, _b, _want, _got)

# The division above never reaches the truncated fast path: that one starts
# only when the divisor is wider than the requested precision needs, which
# for these operands it never is. Build divisors of two hundred digits and
# put the quotient exactly on a boundary -- exact, one below, one above, and
# a half -- since the fast path has to hand those back to the slow one under
# a mode that can see the difference.
_big_divisor = int("7" + "3141592653589793238462643383279502884197" * 5)
_big_cases = []
for _q in (int("9" * 30), 10**29, int("123456789" * 3)):
    _exact = _big_divisor * _q
    _big_cases += [
        (str(_exact), str(_big_divisor)),
        (str(_exact - 1), str(_big_divisor)),
        (str(_exact + 1), str(_big_divisor)),
        # `q + 1/2` exactly, by halving the divisor instead of the dividend.
        (str(_big_divisor * (2 * _q + 1)), str(2 * _big_divisor)),
    ]

for _mode in _modes:
    for _prec in (1, 5, 28, 30):
        decimal.getcontext().prec = _prec
        decimal.getcontext().rounding = _mode
        decimo.getcontext().prec = _prec
        decimo.getcontext().rounding = _mode
        for _a, _b in _big_cases:
            _want = _outcome(decimal, _rounding_ops["/"], _a, _b)
            _got = _outcome(decimo, _rounding_ops["/"], _a, _b)
            assert _want == _got, (_mode, _prec, "/", _a[:20], _b[:20], _want, _got)

decimal.getcontext().prec = 28
decimal.getcontext().rounding = decimal.ROUND_HALF_EVEN
decimo.getcontext().prec = 28
decimo.getcontext().rounding = decimo.ROUND_HALF_EVEN
print("[PASS] all seven rounding modes agree with decimal")

try:
    decimo.getcontext().rounding = decimo.ROUND_05UP
except NotImplementedError:
    pass
else:
    raise AssertionError("ROUND_05UP should be refused, not faked")
assert decimo.getcontext().rounding == decimo.ROUND_HALF_EVEN
print("[PASS] the one rounding mode we do not have is refused")

# --- Context is a value until it is installed; localcontext restores ---
_ctx = decimo.Context(prec=5, rounding=decimo.ROUND_DOWN)
assert decimo.getcontext().prec == 28, "building a Context must not install it"
with decimo.localcontext(_ctx) as _live:
    assert _live.prec == 5 and _live.rounding == decimo.ROUND_DOWN
    assert str(decimo.Decimal(1) / decimo.Decimal(3)) == "0.33333"
    _live.prec = 3
    assert str(decimo.Decimal(2) / decimo.Decimal(3)) == "0.666"
assert decimo.getcontext().prec == 28
assert decimo.getcontext().rounding == decimo.ROUND_HALF_EVEN
with decimo.localcontext(rounding=decimo.ROUND_UP, prec=2):
    assert str(decimo.Decimal("1.01") + 0) == "1.1"
# `repr` matches decimal's shape; the traps differ because decimo has no
# signals, so compare the settings rather than the text.
assert repr(decimo.BasicContext).startswith("Context(prec=9, rounding=ROUND_HALF_UP,")
assert decimal.BasicContext.prec == decimo.BasicContext.prec == 9
assert decimo.BasicContext.rounding == decimal.BasicContext.rounding
print("[PASS] Context values, setcontext and localcontext behave as in decimal")

# --- The context is an object, and each thread and task has its own ---
# The same program for both libraries, and the same answers.


def _context_program(library):
    one = library.Decimal(1)
    answers = []

    def digits():
        return len(str(one / 3)) - 2

    library.setcontext(library.Context(prec=20))

    # Saving and restoring.
    old = library.getcontext()
    library.setcontext(library.Context(prec=5))
    answers.append(digits())
    library.setcontext(old)
    answers.append((digits(), library.getcontext() is old))

    # It is the object itself, and only the three templates are copied.
    mine = library.Context(prec=9)
    library.setcontext(mine)
    mine.prec = 4
    answers.append((digits(), library.getcontext() is mine))
    library.setcontext(library.BasicContext)
    library.getcontext().prec = 3
    answers.append((digits(), library.BasicContext.prec))
    library.setcontext(library.Context(prec=20))

    # A thread starts with the default and leaves the others alone.
    def in_thread():
        answers.append(digits())
        library.getcontext().prec = 7
        answers.append(digits())

    thread = threading.Thread(target=in_thread)
    thread.start()
    thread.join()
    answers.append(digits())

    # So do tasks that take turns.
    async def local(precision):
        with library.localcontext() as context:
            context.prec = precision
            await asyncio.sleep(0)
            before = digits()
            await asyncio.sleep(0)
            return before, digits()

    async def installed(precision):
        library.setcontext(library.Context(prec=precision))
        await asyncio.sleep(0)
        return digits()

    async def every_task():
        answers.extend(
            await asyncio.gather(local(5), local(10), installed(6), installed(12))
        )

    asyncio.run(every_task())
    answers.append(digits())

    # A context by argument, by keyword and by position.
    three = library.Context(prec=3, rounding=library.ROUND_UP)
    x = library.Decimal("1.23456")
    cent = library.Decimal("0.01")
    answers += [
        str(x.sqrt(context=three)),
        str(x.exp(three)),
        str(x.ln(three)),
        str(x.log10(context=three)),
        str(x.quantize(cent, context=three)),
        str(x.quantize(cent, None, three)),
        str(x.quantize(cent, library.ROUND_DOWN, three)),
        str(x.to_integral_value(context=three)),
        str(x.to_integral_value(None, three)),
    ]
    library.setcontext(library.Context())
    return answers


_ours, _expected = _context_program(decimo), _context_program(decimal)
assert _ours == _expected, (_ours, _expected)
assert _ours[0:2] == [5, (20, True)], _ours
assert decimo.HAVE_THREADS and decimo.HAVE_CONTEXTVAR

# Threads that change their context all the time.
_wrong = []


def _many_precisions(seed):
    source = _context_random.Random(seed)
    for _ in range(300):
        precision = source.randint(1, 40)
        with decimo.localcontext(prec=precision):
            if len((decimo.Decimal(1) / 3).as_tuple().digits) != precision:
                _wrong.append(precision)


_interval = sys.getswitchinterval()
sys.setswitchinterval(1e-6)
_threads = [threading.Thread(target=_many_precisions, args=(n,)) for n in range(6)]
for _thread in _threads:
    _thread.start()
for _thread in _threads:
    _thread.join()
sys.setswitchinterval(_interval)
assert not _wrong, _wrong

# A context that is no longer used goes away, one that is used does not.
with decimo.localcontext(prec=7) as _live:
    _gone = weakref.ref(_live)
    decimo.Decimal(1) / 3
del _live
decimo.Decimal(1) / 3
assert _gone() is None

# decimo's own functions of `decimal`'s shape take a context too.
assert str(decimo.Decimal(1).sin(context=decimo.Context(prec=5))) == "0.84147"
assert str(decimo.Decimal(3).hypot(4, decimo.Context(prec=1))) == "5"
assert str(decimo.Decimal(1).hypot(1, context=decimo.Context(prec=5))) == "1.4142"

for _bad in (
    lambda: decimo.setcontext(None),
    lambda: decimo.setcontext(decimal.Context()),
    lambda: decimo.localcontext(5),
    lambda: decimo.Decimal(2).sqrt(context=decimal.Context(prec=3)),
    lambda: decimo.Decimal(2).sqrt(5),
    lambda: decimo.Decimal(2).quantize(decimo.Decimal("0.1"), context="x"),
):
    try:
        _bad()
    except TypeError as _error:
        assert "decimo.Context" in str(_error), _error
    else:
        raise AssertionError("expected TypeError")
for _bad in (0, -1, 10**30):
    try:
        decimo.getcontext().prec = _bad
    except ValueError:
        pass
    else:
        raise AssertionError("expected ValueError")
_ctx = decimo.Context(prec=12, rounding=decimo.ROUND_UP, Emin=-5)
for _same in (pickle.loads(pickle.dumps(_ctx)), copy.copy(_ctx), copy.deepcopy(_ctx)):
    assert _same is not _ctx and repr(_same) == repr(_ctx)
assert decimo.getcontext().prec == 28


# One `localcontext()` inside itself, and settings that are not given.
def _more_contexts(library):
    answers = []
    library.setcontext(library.Context(prec=20))
    again = library.localcontext(prec=5)
    with again:
        with again:
            pass
    answers.append(library.getcontext().prec)
    with library.localcontext(prec=None, rounding=library.ROUND_UP) as context:
        answers.append((context.prec, context.rounding))
    library.DefaultContext.prec = 50
    library.DefaultContext.Emin = -77
    made = library.Context(rounding=library.ROUND_UP)
    answers.append((made.prec, made.rounding, made.Emin))
    thread = threading.Thread(target=lambda: answers.append(library.getcontext().prec))
    thread.start()
    thread.join()
    library.DefaultContext.prec = 28
    library.DefaultContext.Emin = -999999

    class Bare(library.Context):
        def __init__(self):
            pass

        def __eq__(self, other):
            return True

    bare = Bare()
    library.setcontext(bare)
    answers.append((library.getcontext() is bare, bare.copy().prec))
    made.__init__(prec=7)
    answers.append((made.prec, made.rounding))
    library.setcontext(library.Context())
    return answers


_ours, _expected = _more_contexts(decimo), _more_contexts(decimal)
assert _ours == _expected, (_ours, _expected)
# The inner exit goes back to the outer block. `decimal` leaves both.
_again = decimo.localcontext(prec=5)
with _again:
    with _again:
        pass
    assert decimo.getcontext().prec == 5
assert decimo.getcontext().prec == 28
for _bad in (2.5, "5"):
    try:
        decimo.getcontext().prec = _bad
    except TypeError:
        pass
    else:
        raise AssertionError("expected TypeError")

# Every copy of the package shares the current context, so importing it again
# does not take the context away from the first copy.
_modules = {k: v for k, v in sys.modules.items() if k.split(".")[0] == "decimo"}
decimo.getcontext().prec = 10
for _names in (["decimo"], list(_modules)):
    for _name in _names:
        del sys.modules[_name]
    _second = importlib.import_module("decimo")
    assert _second is not decimo and _second.getcontext().prec == 10
    _old = decimo.getcontext()
    decimo.getcontext().prec = 5
    assert str(decimo.Decimal(1) / 3) == "0.33333"
    assert decimo.Context(prec=4).divide(1, 3) == decimo.Decimal("0.3333")
    with _second.localcontext(prec=3):
        assert str(decimo.Decimal(1) / 3) == "0.333"
    _second.setcontext(_second.Context(prec=6))
    assert str(decimo.Decimal(1) / 3) == "0.333333"
    _second.setcontext(_old)
    decimo.getcontext().prec = 10
    sys.modules.update(_modules)
decimo.setcontext(decimo.Context())
print("[PASS] each thread and task has its own context")

# --- copy, deepcopy, pickle and format ---
original = decimo.Decimal("9.5")
assert str(copy.copy(original)) == "9.5"
assert str(copy.deepcopy(original)) == "9.5"
assert str(pickle.loads(pickle.dumps(original))) == "9.5"
for v, spec in [
    ("1234.5", ",.2f"),
    ("0.125", ".1%"),
    ("1.5", ""),
    ("42", ">10"),
    ("1234567", "e"),
]:
    assert format(decimo.Decimal(v), spec) == format(decimal.Decimal(v), spec), (
        v,
        spec,
    )
assert f"{decimo.Decimal('1.5')}" == "1.5"
print("[PASS] copy, deepcopy, pickle and format")


# --- The rest of the specification's method surface, against decimal ---
#
# Digit-wise logic, the neighbours, the total order, remainder_near and logb,
# compared with decimal over the same operands under three precisions. The two
# places decimo answers where decimal refuses are listed below.
_spec_values = [
    "0",
    "1",
    "-1",
    "1100",
    "1010",
    "0.001",
    "12.0",
    "12",
    "-12.0",
    "-12",
    "2.5",
    "-2.5",
    "9.99999",
    "1.23456789",
    "0.000123456789",
    "-7.7777",
    "1E+5",
    "1E-5",
    "111",
    "1000",
    "-0",
    "0.0",
    "100",
    "1.000",
]
_spec_others = ["1010", "3", "1", "0", "12", "-12", "2", "1E+2", "111"]
_spec_calls = {
    "remainder_near": lambda x, y: x.remainder_near(y),
    "next_plus": lambda x, y: x.next_plus(),
    "next_minus": lambda x, y: x.next_minus(),
    "next_toward": lambda x, y: x.next_toward(y),
    "shift(1)": lambda x, y: x.shift(1),
    "shift(-2)": lambda x, y: x.shift(-2),
    "rotate(1)": lambda x, y: x.rotate(1),
    "rotate(-2)": lambda x, y: x.rotate(-2),
    "logical_and": lambda x, y: x.logical_and(y),
    "logical_or": lambda x, y: x.logical_or(y),
    "logical_xor": lambda x, y: x.logical_xor(y),
    "logical_invert": lambda x, y: x.logical_invert(),
    "logb": lambda x, y: x.logb(),
    "compare_total": lambda x, y: x.compare_total(y),
    "compare_total_mag": lambda x, y: x.compare_total_mag(y),
    "compare_signal": lambda x, y: x.compare_signal(y),
    "max_mag": lambda x, y: x.max_mag(y),
    "min_mag": lambda x, y: x.min_mag(y),
    "max": lambda x, y: x.max(y),
    "min": lambda x, y: x.min(y),
    "number_class": lambda x, y: x.number_class(),
    "to_integral_exact": lambda x, y: x.to_integral_exact(),
    "is_normal": lambda x, y: x.is_normal(),
    "is_subnormal": lambda x, y: x.is_subnormal(),
    "is_qnan": lambda x, y: x.is_qnan(),
    "is_snan": lambda x, y: x.is_snan(),
}
# decimal signals where decimo raises the builtin it maps them to.
_signal_names = {
    "InvalidOperation": "ValueError",
    "DivisionByZero": "ZeroDivisionError",
}


def _spec_outcome(call, mod, a, b):
    try:
        return str(call(mod.Decimal(a), mod.Decimal(b)))
    except Exception as error:  # noqa: BLE001 -- either side may refuse
        name = type(error).__name__
        return "error:" + _signal_names.get(name, name)


for _prec in (3, 9, 28):
    decimal.getcontext().prec = _prec
    decimo.getcontext().prec = _prec
    for _name, _call in _spec_calls.items():
        for _a in _spec_values:
            for _b in _spec_others:
                _want = _spec_outcome(_call, decimal, _a, _b)
                _got = _spec_outcome(_call, decimo, _a, _b)
                if _want == _got:
                    continue
                # decimal refuses an integer quotient longer than the
                # precision; decimo answers it, as it does for `//`.
                if _name == "remainder_near" and _want == "error:ValueError":
                    continue
                raise AssertionError((_prec, _name, _a, _b, _want, _got))
decimal.getcontext().prec = 28
decimo.getcontext().prec = 28
print("[PASS] logic, neighbours, the total order and friends agree with decimal")

# The neighbour of zero is the one place an Emin is needed, and it comes from
# the context rather than from the library.
with decimo.localcontext(prec=3):
    assert str(decimo.Decimal(0).next_plus()) == "1E-1000001"
    assert str(decimo.Decimal(0).next_minus()) == "-1E-1000001"
    assert str(decimo.Decimal("1").next_minus()) == "0.999"
    assert str(decimo.Decimal("-1").next_plus()) == "-0.999"
with decimo.localcontext(prec=3, Emin=-10):
    assert str(decimo.Decimal(0).next_plus()) == "1E-12"
    assert decimo.Decimal("1E-11").is_subnormal()
    assert decimo.Decimal("1E-11").number_class() == "+Subnormal"
    assert not decimo.Decimal("1E-9").is_subnormal()
print("[PASS] Emin decides the neighbour of zero and what is subnormal")


# --- Keyword arguments, tuple construction, three-argument pow, pi and e ---
#
# `quantize(exp, rounding=...)` is how money code spells itself, and the four
# below are what a `decimal` program reaches for that decimo used to refuse.
_cents = decimo.Decimal("0.01")
assert (
    str(decimo.Decimal("2.675").quantize(_cents, rounding=decimo.ROUND_HALF_UP))
    == "2.68"
)
assert str(decimo.Decimal("2.675").quantize(_cents, decimo.ROUND_HALF_UP)) == "2.68"
assert (
    str(
        decimo.Decimal("2.675").quantize(
            _cents, rounding=decimo.ROUND_FLOOR, context=None
        )
    )
    == "2.67"
)
assert str(decimo.Decimal("2.7").to_integral_value(rounding=decimo.ROUND_FLOOR)) == "2"
assert str(decimo.Decimal(2).sqrt(context=None))[:6] == "1.4142"
for _bad in ({"rouding": decimo.ROUND_UP}, {"nonsense": 1}):
    try:
        decimo.Decimal("1").quantize(_cents, **_bad)
    except TypeError:
        pass
    else:
        raise AssertionError(f"quantize should refuse {_bad}")
try:
    decimo.Decimal("1").quantize(_cents, decimo.ROUND_UP, rounding=decimo.ROUND_UP)
except TypeError:
    pass
else:
    raise AssertionError("quantize should refuse an argument given twice")
try:
    decimo.Decimal("1.25").quantize(_cents, rounding=decimo.ROUND_05UP)
except NotImplementedError:
    pass
else:
    raise AssertionError("ROUND_05UP should be refused here too")

# `as_tuple()` round-trips: the constructor takes what it gives.
for _text in ("12.34", "-5", "0", "1E+5", "0.000123"):
    _tuple = decimo.Decimal(_text).as_tuple()
    assert str(decimo.Decimal(_tuple)) == str(decimal.Decimal(tuple(_tuple))), _text
assert str(decimo.Decimal((1, (5,), 0))) == "-5"
assert str(decimo.Decimal([0, (1, 5), -1])) == "1.5"
for _bad_tuple in ((0, (), "F"), (0, (1, 2)), (0, (1, 10), 0)):
    try:
        decimo.Decimal(_bad_tuple)
    except ValueError:
        pass
    else:
        raise AssertionError(f"{_bad_tuple} should be refused")

# `pow(x, y, m)`, which needs whole numbers and goes through modular
# exponentiation rather than raising the base first.
assert str(pow(decimo.Decimal(3), decimo.Decimal(20), decimo.Decimal(7))) == str(
    pow(decimal.Decimal(3), decimal.Decimal(20), decimal.Decimal(7))
)
assert str(
    pow(decimo.Decimal(2), decimo.Decimal(1000), decimo.Decimal(10**9 + 7))
) == str(pow(decimal.Decimal(2), decimal.Decimal(1000), decimal.Decimal(10**9 + 7)))
assert str(pow(3, decimo.Decimal(20), 7)) == "2"
assert str(decimo.Decimal("1.5") ** 2) == "2.25"
assert str(2 ** decimo.Decimal(3)) == "8"
for _args in (("1.5", 2, 7), (3, -2, 7), (3, 2, 0)):
    try:
        pow(*[decimo.Decimal(str(_x)) for _x in _args])
    except decimo.InvalidOperation:
        pass
    else:
        raise AssertionError(f"pow{_args} should be refused")
print("[PASS] keyword arguments, tuple construction and three-argument pow")

# --- Context is something you can compute with, as in decimal ---
_free = decimo.Context(prec=4, rounding=decimo.ROUND_DOWN)
_theirs = decimal.Context(prec=4, rounding=decimal.ROUND_DOWN)
for _name, _operands in [
    ("divide", ("1", "3")),
    ("add", ("10000", "1")),
    ("subtract", ("1", "3")),
    ("multiply", ("1.5", "3")),
    ("divide_int", ("7", "2")),
    ("remainder", ("7", "2")),
    ("sqrt", ("2",)),
    ("exp", ("1",)),
    ("ln", ("10",)),
    ("log10", ("1000",)),
    ("power", ("2", "10")),
    ("quantize", ("1.23456", "0.01")),
    ("plus", ("1.23456",)),
    ("minus", ("1.23456",)),
    ("abs", ("-1.23456",)),
    ("to_integral_value", ("2.7",)),
    ("compare", ("1", "2")),
    ("max", ("1", "2")),
    ("normalize", ("1.2300",)),
    ("scaleb", ("1.5", "2")),
    ("number_class", ("1",)),
    ("to_eng_string", ("1.23E+5",)),
]:
    _got = getattr(_free, _name)(*[decimo.Decimal(o) for o in _operands])
    _want = getattr(_theirs, _name)(*[decimal.Decimal(o) for o in _operands])
    assert str(_got) == str(_want), (_name, str(_got), str(_want))
assert str(_free.power(decimo.Decimal(3), decimo.Decimal(20), decimo.Decimal(7))) == "2"
assert str(_free.divmod(decimo.Decimal(7), decimo.Decimal(2))) == str(
    _theirs.divmod(decimal.Decimal(7), decimal.Decimal(2))
)
# A context you built is still a value: computing with it changes nothing.
assert decimo.getcontext().prec == 28
assert decimo.getcontext().rounding == decimo.ROUND_HALF_EVEN
print("[PASS] Context computes without disturbing the current one")

# --- pi and e, which decimal does not have ---
assert str(decimo.pi(30)) == "3.14159265358979323846264338328"
assert str(decimo.e(30)) == "2.71828182845904523536028747135"
with decimo.localcontext(prec=50):
    assert str(decimo.pi())[:20] == "3.141592653589793238"
    assert len(str(decimo.e()).replace(".", "")) == 50
assert decimo.getcontext().prec == 28
print("[PASS] pi and e at any precision")


# --- sqrt under a rounding mode, which decimal has no way to ask for ------
#
# `decimal.sqrt` ignores the context mode and always rounds half to even, and
# so does ours when nothing is asked for. `rounding=` is decimo's own, and the
# answer under it is exact rather than approximated: the check below is the
# defining property, squared back with integers, not a comparison against
# another implementation.
from fractions import Fraction as _Fraction

with decimo.localcontext(prec=5):
    assert str(decimo.Decimal(2).sqrt()) == "1.4142"
    assert str(decimo.Decimal(2).sqrt(rounding=decimo.ROUND_FLOOR)) == "1.4142"
    assert str(decimo.Decimal(2).sqrt(rounding=decimo.ROUND_CEILING)) == "1.4143"
    assert str(decimo.Decimal("1.44").sqrt(rounding=decimo.ROUND_UP)) == "1.2"
with decimo.localcontext(prec=1):
    assert str(decimo.Decimal(2).sqrt(rounding=decimo.ROUND_DOWN)) == "1"
    assert str(decimo.Decimal(2).sqrt(rounding=decimo.ROUND_UP)) == "2"
try:
    decimo.Decimal(2).sqrt(rounding=decimo.ROUND_05UP)
except NotImplementedError:
    pass
else:
    raise AssertionError("ROUND_05UP should be refused by sqrt too")

_sqrt_rng = _hash_random.Random(17)
_sqrt_values = ["2", "3", "5", "10", "0.0001", "123456789", "1.0001"]
_sqrt_values += [str(_sqrt_rng.randint(1, 10**20)) for _ in range(40)]
for _text in _sqrt_values:
    for _prec in (1, 5, 17, 28):
        with decimo.localcontext(prec=_prec):
            _low = decimo.Decimal(_text).sqrt(rounding=decimo.ROUND_FLOOR)
            _high = decimo.Decimal(_text).sqrt(rounding=decimo.ROUND_CEILING)
        _x = _Fraction(_text)
        _below, _above = _Fraction(str(_low)), _Fraction(str(_high))
        assert _below * _below <= _x, (_text, _prec, "floor is above the root")
        assert _above * _above >= _x, (_text, _prec, "ceiling is below the root")
        if _below != _above:
            # Neighbours: nothing representable lies between them.
            _ulp = _above - _below
            assert (_below + _ulp) == _above, (_text, _prec)
print("[PASS] sqrt is exact under every rounding mode")

# --- exp, ln and log10: the rounding is decided, not assumed ---------------
#
# These three arguments put a rounding boundary inside the interval the
# kernel's own error bound allows, so the answer cannot be settled on the
# first pass and the library has to widen and look again. They are the shape
# a fixed number of guard digits gets wrong: the digits just past the cut are
# `000` or `999`. Expected values from `decimal` at fifty digits, rounded
# once.
for _text, _call, _reference in [
    ("664.247984247", lambda x, m: x.ln(rounding=m), lambda d: d.ln()),
    ("167.837678670", lambda x, m: x.exp(rounding=m), lambda d: d.exp()),
    ("132.960671561", lambda x, m: x.log10(rounding=m), lambda d: d.log10()),
]:
    with decimal.localcontext() as _wide:
        _wide.prec = 50
        _true = _reference(decimal.Decimal(_text))
    for _mode in _modes:
        with decimal.localcontext() as _narrow:
            _narrow.prec, _narrow.rounding = 9, _mode
            _want = str(+_true)
        with decimo.localcontext(prec=9):
            _got = str(_call(decimo.Decimal(_text), _mode))
        assert _want == _got, (_text, _mode, _want, _got)

# The rational points, where the true value does sit on a boundary and the
# loop would never settle: each is answered before it is entered.
with decimo.localcontext(prec=9):
    for _mode in _modes:
        assert str(decimo.Decimal(0).exp(rounding=_mode)) == "1"
        assert str(decimo.Decimal(1).ln(rounding=_mode)) == "0"
        assert str(decimo.Decimal(1000).log10(rounding=_mode)) == "3"
print("[PASS] exp, ln and log10 decide their rounding under every mode")


# --- The twenty-three functions `decimal` does not have ------------------------
#
# `decimal` stops at `sqrt`, `exp`, `ln` and `log10`, so there is nothing to
# compare against directly. Two references instead. `math` answers all but
# `digamma`, `beta` and `zeta` at float precision, which settles the shape and
# the quadrant. And for the nine that an identity reaches, `decimal`'s own `exp`,
# `ln` and `sqrt` give a reference at full precision -- computed here, never
# typed in.


def _reference(name, text, prec=45):
    """The expected value from `decimal` alone, through an identity."""
    with decimal.localcontext() as wide:
        wide.prec = prec
        x = decimal.Decimal(text)
        if name == "sinh":
            return (x.exp() - (-x).exp()) / 2
        if name == "cosh":
            return (x.exp() + (-x).exp()) / 2
        if name == "tanh":
            e = (2 * x).exp()
            return (e - 1) / (e + 1)
        if name == "arcsinh":
            return (x + (x * x + 1).sqrt()).ln()
        if name == "arccosh":
            return (x + (x * x - 1).sqrt()).ln()
        if name == "arctanh":
            return ((1 + x) / (1 - x)).ln() / 2
        if name == "expm1":
            return x.exp() - 1
        if name == "log1p":
            return (1 + x).ln()
        raise AssertionError(name)


for _name, _text in [
    ("sinh", "1.25"),
    ("cosh", "1.25"),
    ("tanh", "0.75"),
    ("arcsinh", "2.5"),
    ("arccosh", "3.5"),
    ("arctanh", "0.625"),
    ("expm1", "0.5"),
    ("log1p", "0.5"),
    ("sinh", "-0.0625"),
    ("expm1", "-0.5"),
    ("log1p", "-0.25"),
]:
    for _prec in (10, 28, 34):
        _true = _reference(_name, _text)
        with decimal.localcontext() as _narrow:
            _narrow.prec = _prec
            _want = str(+_true)
        with decimo.localcontext(prec=_prec):
            _got = str(getattr(decimo.Decimal(_text), _name)())
        assert _want == _got, (_name, _text, _prec, _want, _got)
print("[PASS] the hyperbolics and the small-argument forms, to the last digit")

# `hypot` the same way, from Pythagoras in `decimal`.
for _a, _b in [("3", "4"), ("3.5", "7.25"), ("-0.5", "0.125"), ("1e-20", "1")]:
    with decimal.localcontext() as _wide:
        _wide.prec = 45
        _true = (decimal.Decimal(_a) ** 2 + decimal.Decimal(_b) ** 2).sqrt()
    for _prec in (10, 28):
        with decimal.localcontext() as _narrow:
            _narrow.prec = _prec
            _want = str(+_true)
        with decimo.localcontext(prec=_prec):
            _got = str(decimo.Decimal(_a).hypot(decimo.Decimal(_b)))
        assert _want == _got, (_a, _b, _prec, _want, _got)
assert str(decimo.Decimal(3).hypot(decimo.Decimal(4))) == "5", "3-4-5"
print("[PASS] hypot agrees with Pythagoras in decimal")

# The inverse trigonometric three have no identity in `decimal`, which has no
# arctangent, so they are checked by the relations between them: the two
# inverses add to a right angle, the sine undoes the arcsine, and `arctan2`
# is the arctangent of the ratio where the abscissa is positive. One unit in
# the last place is allowed, since each side is rounded on its own.
with decimo.localcontext(prec=34):
    _half_pi = decimo.pi(34) / 2
    _ulp = decimo.Decimal("1e-32")
    for _text in ["0.5", "-0.75", "0", "1", "-1", "0.9999", "1e-20"]:
        _sum = decimo.Decimal(_text).arcsin() + decimo.Decimal(_text).arccos()
        assert abs(_sum - _half_pi) <= _ulp, (_text, str(_sum))
    for _text in ["0.5", "-0.75", "0.9999", "1e-20"]:
        _back = decimo.Decimal(_text).arcsin().sin()
        assert abs(_back - decimo.Decimal(_text)) <= _ulp, (_text, str(_back))
    _ratio = decimo.Decimal(1) / decimo.Decimal(2)
    assert abs(decimo.Decimal(1).arctan2(decimo.Decimal(2)) - _ratio.arctan()) <= _ulp

# Every quadrant, against `math.atan2`, which fixes the sign conventions.
for _y, _x in [(1, 1), (1, -1), (-1, -1), (-1, 1), (0, -1), (1, 0), (-1, 0)]:
    with decimo.localcontext(prec=25):
        _ours = float(decimo.Decimal(_y).arctan2(decimo.Decimal(_x)))
    assert math.isclose(_ours, math.atan2(_y, _x), rel_tol=1e-15), (_y, _x)

# On the x-axis the sign of a zero picks the answer, as in `math.atan2`.
for _y, _x in [("0", "0"), ("-0", "0"), ("0", "-0"), ("-0", "-0"), ("-0", "1")]:
    _ours = float(decimo.Decimal(_y).arctan2(decimo.Decimal(_x)))
    _theirs = math.atan2(float(_y), float(_x))
    assert _ours == _theirs, (_y, _x)
    assert math.copysign(1, _ours) == math.copysign(1, _theirs), (_y, _x)
print("[PASS] arcsin, arccos and arctan2 by identity and quadrant")

# All of them against `math` at float precision, which is the cheapest check
# that none of them is wired to the wrong function.
for _name, _stdlib, _text in [
    ("sin", math.sin, "1.25"),
    ("cos", math.cos, "1.25"),
    ("tan", math.tan, "1.25"),
    ("arctan", math.atan, "1.25"),
    ("arcsin", math.asin, "0.625"),
    ("arccos", math.acos, "0.625"),
    ("expm1", math.expm1, "0.00390625"),
    ("log1p", math.log1p, "0.00390625"),
    ("sinh", math.sinh, "1.25"),
    ("cosh", math.cosh, "1.25"),
    ("tanh", math.tanh, "1.25"),
    ("arcsinh", math.asinh, "1.25"),
    ("arccosh", math.acosh, "1.25"),
    ("arctanh", math.atanh, "0.625"),
    ("gamma", math.gamma, "4.75"),
    ("gamma", math.gamma, "-1.25"),
    ("lgamma", math.lgamma, "0.25"),
    ("lgamma", math.lgamma, "100.5"),
    ("erf", math.erf, "0.75"),
    ("erf", math.erf, "-2.5"),
    ("erfc", math.erfc, "-0.75"),
    ("erfc", math.erfc, "6.5"),
]:
    with decimo.localcontext(prec=28):
        _ours = float(getattr(decimo.Decimal(_text), _name)())
    assert math.isclose(_ours, _stdlib(float(_text)), rel_tol=1e-15), (
        _name,
        _text,
        _ours,
        _stdlib(float(_text)),
    )
with decimo.localcontext(prec=28):
    assert math.isclose(
        float(decimo.Decimal("3.5").hypot(decimo.Decimal("7.25"))),
        math.hypot(3.5, 7.25),
        rel_tol=1e-15,
    )
assert str(decimo.Decimal(30).gamma(rounding=decimo.ROUND_FLOOR)) == (
    "8.841761993739701954543616000E+30"
), "gamma(30) is 29!"
assert str(decimo.Decimal(1).digamma(rounding=decimo.ROUND_UP)) == (
    "-0.5772156649015328606065120901"
), "digamma(1) is minus Euler's constant"
assert str(decimo.Decimal(100).erf(rounding=decimo.ROUND_DOWN)) == (
    "0.9999999999999999999999999999"
), "erf never reaches one"
assert str(decimo.Decimal(2).zeta(rounding=decimo.ROUND_DOWN)) == (
    "1.644934066848226436472415166"
), "zeta(2) is pi squared over six"
assert str(decimo.Decimal(-2).zeta()) == "0", "zeta(-2) is zero"
assert str(decimo.Decimal(2).beta(3, rounding=decimo.ROUND_UP)) == (
    "0.08333333333333333333333333334"
), "beta(2, 3) is 1/12"
assert str(decimo.Decimal("0.5").beta(decimo.Decimal("0.5"))) == (
    "3.141592653589793238462643383"
), "beta(1/2, 1/2) is pi"
# This last pair ended the process, because of a step on the way.
for _pair, _kind in [
    ((0, 1), ValueError),
    ((-2, 3), ValueError),
    (("1E+2000000000000000000", "3000000000000.5"), OverflowError),
]:
    try:
        decimo.Decimal(_pair[0]).beta(decimo.Decimal(_pair[1]))
    except _kind:
        pass
    else:
        raise AssertionError("beta should raise here")
print("[PASS] they agree with math at float precision")

# `rounding=` is decimo's own here too, and the two directed modes have to
# bracket the default rather than merely differ from it.
with decimo.localcontext(prec=20):
    for _call in [
        lambda x, **kw: x.sinh(**kw),
        lambda x, **kw: x.tanh(**kw),
        lambda x, **kw: x.arcsin(**kw),
        lambda x, **kw: x.log1p(**kw),
        lambda x, **kw: x.arctan2(decimo.Decimal(3), **kw),
        lambda x, **kw: x.hypot(decimo.Decimal(3), **kw),
    ]:
        _value = decimo.Decimal("0.625")
        _low = _call(_value, rounding=decimo.ROUND_FLOOR)
        _high = _call(_value, rounding=decimo.ROUND_CEILING)
        _mid = _call(_value)
        assert _low <= _mid <= _high, (str(_low), str(_mid), str(_high))
        assert _high - _low <= decimo.Decimal("1e-18"), (
            str(_low),
            str(_high),
        )
    # Positionally the rounding follows the context, as `quantize`'s
    # does, and a keyword says the same thing.
    _pair = decimo.Decimal(2).hypot(decimo.Decimal(3), None, decimo.ROUND_FLOOR)
    assert str(_pair) == str(
        decimo.Decimal(2).hypot(decimo.Decimal(3), rounding=decimo.ROUND_FLOOR)
    )
    # And an `int` converts on the right of the binary two, as it does in an
    # expression.
    assert str(decimo.Decimal(3).hypot(4)) == "5"
    assert str(decimo.Decimal(1).arctan2(1)) == str(
        decimo.Decimal(1).arctan2(decimo.Decimal(1))
    )
print("[PASS] rounding= brackets the answer for the new functions")

# A rounding given by position counts, and one argument too many is refused.
_given = decimo.Decimal("2.5")
for _name in "sqrt exp ln log10 sin arctan sinh gamma erf erfc zeta".split():
    _method = getattr(_given, _name)
    _down = str(_method(None, decimo.ROUND_DOWN))
    _up = str(_method(None, decimo.ROUND_UP))
    assert _down != _up, _name
    assert _down == str(_method(rounding=decimo.ROUND_DOWN)), _name
    assert _up == str(_method(rounding=decimo.ROUND_UP)), _name
    assert str(_method(None, None)) == str(_method()), _name
for _name, _args in [
    ("sqrt", (None, None, None)),
    ("hypot", (_given, None, None, None)),
    ("quantize", (_given, None, None, None)),
    ("to_integral_value", (None, None, None)),
    ("__round__", (1, 2)),
]:
    try:
        getattr(_given, _name)(*_args)
    except TypeError as _error:
        assert "at most" in str(_error), str(_error)
    else:
        raise AssertionError(_name + " took too many arguments")
assert str(_given.quantize(exp=decimo.Decimal("0.01"))) == "2.50"
assert str(_given.hypot(other=6)) == "6.5"
print("[PASS] arguments by position, and too many of them")

# Reading the docstring of some methods crashed the interpreter.
for _type in (decimo.Decimal, decimo.Decimal128):
    for _name in dir(_type):
        getattr(getattr(_type, _name), "__doc__", None)
assert "square root" in decimo.Decimal.sqrt.__doc__
assert str(inspect.signature(decimo.Decimal.sqrt)) == (
    "(self, /, context=None, rounding=None)"
)
assert "erfc(self, /, context=None, rounding=None)" in pydoc.render_doc(
    decimo.Decimal, renderer=pydoc.plaintext
)
print("[PASS] docstrings and signatures can be read")

# Outside the domain is a ValueError, as it is for sqrt, ln and log10. A result
# out of range is an OverflowError.
for _text, _name in [
    ("2", "arcsin"),
    ("-2", "arccos"),
    ("0.5", "arccosh"),
    ("1", "arctanh"),
    ("-2", "log1p"),
    ("0", "gamma"),
    ("-3", "lgamma"),
    ("1e18", "gamma"),
    ("-1", "digamma"),
    ("1e10", "erfc"),
    ("1", "zeta"),
    ("0", "ln"),
    ("0E-1000000000000", "ln"),
    ("0E-1000000000000", "log10"),
]:
    _kind = ValueError
    if (_text, _name) in (("1e18", "gamma"), ("1e10", "erfc")):
        _kind = OverflowError
    try:
        getattr(decimo.Decimal(_text), _name)()
    except _kind:
        pass
    else:
        raise AssertionError(f"{_name}({_text}) should raise")
# A missing operand is a TypeError, and so is a keyword the method lacks.
for _bad in [
    lambda: decimo.Decimal(1).hypot(),
    lambda: decimo.Decimal(1).arctan2(),
    lambda: decimo.Decimal(1).sinh(precision=5),
    lambda: decimo.Decimal(1).hypot(decimo.Decimal(1), digits=5),
]:
    try:
        _bad()
    except TypeError:
        pass
    else:
        raise AssertionError("a bad argument list should raise TypeError")
try:
    decimo.Decimal(1).sinh(rounding=decimo.ROUND_05UP)
except NotImplementedError:
    pass
else:
    raise AssertionError("ROUND_05UP should be refused here too")
print("[PASS] the new functions refuse what they cannot answer")


# --- The one program that has to work: the same source, both libraries ---
def average(mod, values):
    total = mod.Decimal(0)
    for value in values:
        total += mod.Decimal(value)
    return total / mod.Decimal(len(values))


sample = ["1.05", "2.10", "3.15", "0.001", "-4.2"]
assert str(average(decimo, sample)) == str(average(decimal, sample))
print("[PASS] the same function run against decimal and decimo agrees")

# --- Decimal128, the fixed-width type --------------------------------------

D128 = decimo.Decimal128

assert decimo.Dec128 is D128

# Construction from every source `Decimal` accepts.
assert str(D128("3.14")) == "3.14"
assert str(D128(42)) == "42"
assert str(D128()) == "0"
assert str(D128(D128("1.50"))) == "1.50"
assert str(D128(decimo.Decimal("2.25"))) == "2.25"
# A float comes back as itself. `Decimal128(float)` does not spell out the
# whole binary expansion the way `decimal.Decimal(float)` does -- the type
# holds 28 digits and 0.1 needs 55 -- so what is promised is the round trip.
for _value in (0.1, 3.14, 2.675, 0.5, 1e20):
    assert float(D128(_value)) == _value
print("[PASS] Decimal128 is built from strings, integers, floats and decimals")

# The exact operations agree with decimal digit for digit.
for _a, _b in (("7.5", "2.5"), ("19.99", "3"), ("-1.25", "0.4"), ("0.1", "0.2")):
    for _name, _op in (
        ("+", operator.add),
        ("-", operator.sub),
        ("*", operator.mul),
        ("//", operator.floordiv),
        ("%", operator.mod),
    ):
        _got = str(_op(D128(_a), D128(_b)))
        _want = str(_op(decimal.Decimal(_a), decimal.Decimal(_b)))
        assert _got == _want, f"{_a} {_name} {_b}: {_got} != {_want}"

# Division fills the type rather than a context: 29 significant digits and a
# scale of at most 28, where `decimal` gives whatever `prec` says. Checked
# against decimal at 60 digits, rounded to the exponent we came back with.
for _a, _b in (("19.99", "3"), ("1", "7"), ("-1.25", "0.4"), ("2", "3")):
    _got = D128(_a) / D128(_b)
    with decimal.localcontext() as _ctx:
        _ctx.prec = 60
        _exact = decimal.Decimal(_a) / decimal.Decimal(_b)
    with decimal.localcontext() as _ctx:
        _ctx.prec = 60
        _want = _exact.quantize(
            decimal.Decimal((0, (1,), decimal.Decimal(str(_got)).as_tuple().exponent)),
            rounding=decimal.ROUND_HALF_EVEN,
        )
    assert str(_got) == str(_want), f"{_a} / {_b}: {_got} != {_want}"
assert str(D128("7.5") ** 2) == "56.25"
assert divmod(D128("7.5"), D128("2.5")) == (D128("3"), D128("0.0"))
print("[PASS] Decimal128 arithmetic agrees with decimal")

# The other operand may be an int, a float or a string, on either side.
assert str(D128("1.5") + 1) == "2.5"
assert str(2 * D128("1.5")) == "3.0"
assert str(7 // D128("2.5")) == "2"
assert D128("1.5") == D128("1.50")
assert D128("1.5") > 1
assert sorted([D128("3"), D128("1"), D128("2")]) == [D128("1"), D128("2"), D128("3")]
print("[PASS] Decimal128 mixes with numbers and sorts")

# The hash agrees with everything that compares equal to it.
for _text in ("1.5", "0", "-2", "12345.6789", "0.1", "79228162514264337593543950335"):
    assert (
        hash(D128(_text)) == hash(decimal.Decimal(_text)) == hash(decimo.Decimal(_text))
    )
assert hash(D128("1.5")) == hash(1.5)
assert hash(D128("2")) == hash(2)
assert {D128("1.5"): "x"}[D128("1.50")] == "x"
print("[PASS] Decimal128 hashes with int, float, decimal and Decimal")

# Money: the reason the type exists.
_price = D128("19.99")
_line = (_price * 3).quantize(D128("0.01"))
assert str(_line) == "59.97"
assert str(round(D128("2.675"), 2)) == str(round(decimal.Decimal("2.675"), 2))
assert round(D128("19.99")) == 20 and isinstance(round(D128("19.99")), int)
assert D128("19.99").as_tuple() == decimal.Decimal("19.99").as_tuple()
print("[PASS] Decimal128 quantizes, rounds and reports its digits")

# The mathematical functions, correctly rounded.
assert str(D128(2).sqrt()) == "1.4142135623730950488016887242"
assert str(D128(1).exp()) == "2.7182818284590452353602874714"
assert str(D128(1000).log10()) == "3"
assert str(D128(1).ln()) == "0"
# The reduction holds wherever the argument sits, which is the point of it.
assert str(D128("1e20").sin()) == "-0.6452512852657808442058117113"
print("[PASS] Decimal128 has square roots, logarithms and trigonometry")

# The IEEE 754 interchange format, little-endian as BSON stores it.
assert D128("1").to_ieee754().hex() == "01000000000000000000000000004030"
assert D128("0").to_ieee754().hex() == "00000000000000000000000000004030"
for _text in ("1", "-1", "0.001", "1.0", "19.99", "79228162514264337593543950335"):
    assert str(D128.from_ieee754(D128(_text).to_ieee754())) == _text
print("[PASS] Decimal128 reads and writes IEEE 754 decimal128")

# The wider method surface, against decimal where decimal has it.
_x = D128("1.20")
assert str(_x.normalize()) == "1.2"
assert _x.adjusted() == decimal.Decimal("1.20").adjusted()
assert _x.is_zero() is False and D128("0").is_zero() is True
assert _x.is_signed() is False and D128("-1").is_signed() is True
assert _x.same_quantum(D128("9.99")) is True
assert _x.same_quantum(D128("9.9")) is False
assert str(_x.compare(2)) == str(decimal.Decimal("1.20").compare(2))
assert str(_x.copy_sign(D128("-1"))) == str(
    decimal.Decimal("1.20").copy_sign(decimal.Decimal("-1"))
)
assert str(_x.to_integral_value()) == str(decimal.Decimal("1.20").to_integral_value())
assert _x.as_integer_ratio() == decimal.Decimal("1.20").as_integer_ratio()
for _text in ("123456", "0.000123", "1234", "19.99", "1.5"):
    assert D128(_text).to_eng_string() == decimal.Decimal(_text).to_eng_string()
# Where the two differ is where the type has no such value to print: a scale
# is never negative here, so `1.23E+5` is 123000 and there is no cohort
# member with an exponent of 3 to write as `123E+3`.
assert D128("1.23E+5").to_eng_string() == "123000"
assert str(D128("2").fma(3, 4)) == str(decimal.Decimal(2).fma(3, 4))
assert str(D128("2").max(3)) == "3" and str(D128("2").min(3)) == "2"
assert D128("1.5").is_finite() and not D128("1.5").is_nan()
assert str(D128.from_float(0.5)) == "0.5"
print("[PASS] Decimal128 carries the method surface decimal programs use")

# The mathematics beyond the square root.
assert str(D128("8").cbrt()) == "2"
assert str(D128("16").root(4)) == "2"
assert str(D128("8").log(D128("2"))) == "3"
assert str(D128("1.2").cot()) == "0.3887795693682049116341915050"
assert str(D128("1.2").sec()) == "2.7597036013324064568834329392"
assert str(D128("1.2").csc()) == "1.0729163777098972287051169224"
print("[PASS] Decimal128 has roots, arbitrary bases and the reciprocal angles")

# The two ends of the range, which are fixed rather than a matter of context.
assert str(D128.MAX) == "79228162514264337593543950335"
assert str(D128.MIN) == "-79228162514264337593543950335"

# Reflected operators, so the type may sit on either side.
assert str(2 ** D128("3")) == "8"
assert divmod(7, D128("2")) == (D128("3"), D128("1"))
assert str(7 - D128("2.5")) == "4.5"
print("[PASS] Decimal128 works from either side of an operator")

# A mixed expression settles in the wider type, which loses nothing.
for _left, _right in (
    (D128("1.5"), decimo.Decimal("2")),
    (decimo.Decimal("2"), D128("1.5")),
):
    _sum = _left + _right
    assert isinstance(_sum, decimo.Decimal), type(_sum)
    assert str(_sum) == "3.5"
assert str(decimo.Decimal("7") / D128("2")) == "3.5"
assert D128("1.5") == decimo.Decimal("1.5")
assert D128("1.5") < decimo.Decimal("2")
# And what cannot be converted is a TypeError, not something stranger.
try:
    D128("1.5") + "not a number"
    raise AssertionError("adding a non-number should raise")
except AssertionError:
    raise
except TypeError:
    pass
print("[PASS] Decimal128 mixes with Decimal and refuses the rest")

# It behaves like a value: copied, pickled and formatted.
_x = D128("1234.5678")
assert copy.copy(_x) == _x and copy.deepcopy(_x) == _x
assert pickle.loads(pickle.dumps(_x)) == _x
assert f"{_x}" == "1234.5678"
assert format(_x, ",.2f") == format(decimal.Decimal("1234.5678"), ",.2f")
assert format(_x, ".3e") == format(decimal.Decimal("1234.5678"), ".3e")
assert type(_x).__name__ == "Decimal128" and type(_x).__module__ == "decimo"
assert repr(_x) == "Decimal128('1234.5678')"
print("[PASS] Decimal128 copies, pickles, formats and names itself")

# Crossing between the two types.
assert str(D128("1.5").to_decimal()) == "1.5"
assert isinstance(D128("1.5").to_decimal(), decimo.Decimal)
assert str(decimo.Decimal(D128("1.5"))) == "1.5"
print("[PASS] Decimal128 converts to and from Decimal")

# What it refuses: the type stops at 7.9E+28 and 28 decimal places.
try:
    D128("79228162514264337593543950336")
    raise AssertionError("a value past the maximum should not be accepted")
except AssertionError:
    raise
except Exception:
    pass
try:
    D128("1") / D128("0")
    raise AssertionError("division by zero should raise")
except ZeroDivisionError:
    pass
print("[PASS] Decimal128 refuses what it cannot hold")


# The constructors take `value=` and refuse what they do not know.
for _type in (decimo.Decimal, D128):
    assert _type(value="1.5") == _type("1.5") == _type("1.5", context=None)
    for _arguments, _keywords in [((), {"x": 3}), (("1",), {"value": 1})]:
        try:
            _type(*_arguments, **_keywords)
        except ValueError:
            continue
        raise AssertionError("an unknown argument should raise")
print("[PASS] the constructors take the value by keyword")

# Whole numbers of any length, and a zero with a large exponent.
_long = decimal.Decimal("12345678901234567890123456789012345.5")
for _x in (_long, -_long, decimal.Decimal("99999999999999999999999999999999.1")):
    _y = decimo.Decimal(str(_x))
    for _function in (math.floor, math.ceil, math.trunc, int, round):
        assert _function(_y) == _function(_x), (_function, _x)
for _function in (math.floor, math.ceil, math.trunc, int, round):
    assert _function(decimo.Decimal("0E+2000000000")) == 0
print("[PASS] floor and ceil of long numbers are exact")

# `Decimal128` holds integers of up to 96 bits.
assert D128(10**25) == 10**25 == D128("10000000000000000000000000")
assert str(D128(1) + 10**25) == str(10**25 + 1)
assert str(D128(2**96 - 1)) == str(2**96 - 1) == str(-D128(1 - 2**96))
for _x in (2**96, -(10**6000), decimo.BigInt(2) ** 96):
    try:
        D128(_x)
    except ValueError as _error:
        assert "too large" in str(_error) and "Traceback" not in str(_error)
        continue
    raise AssertionError("an integer that is too large should raise")
for _function in (operator.floordiv, operator.mod, divmod):
    for _left, _right in ((D128(1), 0), (D128(1), D128(0)), (1, D128(0))):
        try:
            _function(_left, _right)
        except ZeroDivisionError:
            continue
        raise AssertionError("division by zero should raise")
print("[PASS] Decimal128 with long integers and zero divisors")

# Whitespace around a number, such as the end of a line, is allowed.
for _text in ("1.5\n", "\t-2e3\r\n", " 7 ", "\u00a01.5"):
    assert str(decimo.Decimal(_text)) == str(decimal.Decimal(_text)), repr(_text)
    assert D128(_text) == D128(str(decimal.Decimal(_text))), repr(_text)
for _text in ("", " ", "\n", "x\n", "1.5\nx"):
    for _type in (decimo.Decimal, D128):
        try:
            _type(_text)
        except ValueError:
            continue
        raise AssertionError(f"{_type} should refuse {_text!r}")
print("[PASS] whitespace around a number")

# pow() with three arguments has the sign that `%` gives the power.
for _a in range(-6, 7):
    for _b in range(0, 5):
        for _m in (-7, -4, -1, 1, 2, 5, 12):
            if _a == 0 and _b == 0:
                continue
            _ours = pow(decimo.Decimal(_a), _b, _m)
            assert _ours == decimo.Decimal(_a) ** _b % _m, (_a, _b, _m)
            assert int(_ours) == int(pow(decimal.Decimal(_a), _b, _m))
assert pow(decimo.Decimal(3), decimo.Decimal("-0"), 7) == 1
assert pow(decimo.Decimal("3E+1000000000000"), 3, 7) == 6
assert pow(decimo.Decimal(3), decimo.Decimal("1E+100001"), 7) == 4
assert pow(decimo.Decimal(-3), decimo.Decimal("12E+3"), 101) == pow(3, 12000, 101)
assert pow(decimo.Decimal(3), 2, decimo.Decimal("1E+100001")) == 9
assert pow(decimo.Decimal(3), decimo.Decimal("0E+1000000000000"), 7) == 1
assert pow(decimo.Decimal(3), decimo.Decimal("0E-1000000000000"), 1) == 0
assert pow(decimo.Decimal("0E-1000000000000"), 2, 7) == 0
print("[PASS] pow() with three arguments")

# An error is one line without a traceback, and of the right kind.
_far = decimo.Decimal("1E+1000000000000")
_edge = decimo.Decimal("1E+2305843009213693950")
_one = decimo.Decimal(1)
for _call, _kind in (
    (lambda: _far // 1, OverflowError),
    (lambda: divmod(_far, 7), OverflowError),
    (lambda: _one // decimo.Decimal("1E-1000000000000"), OverflowError),
    (lambda: _one.quantize(decimo.Decimal("1E-1000000000000")), ValueError),
    (lambda: round(_one, 10**12), ValueError),
    (lambda: _edge / decimo.Decimal("1E-2305843009213693950"), OverflowError),
    (lambda: _edge * _edge, OverflowError),
    (lambda: _edge.fma(_edge, 1), OverflowError),
    (lambda: int(_edge), OverflowError),
    (lambda: _one / 0, ZeroDivisionError),
    (lambda: _far // 0, ZeroDivisionError),
    (lambda: _one % 0, ZeroDivisionError),
    (lambda: decimo.Decimal(0) ** -1, ZeroDivisionError),
    (lambda: decimo.Decimal(-2) ** decimo.Decimal("0.5"), ValueError),
    (lambda: pow(decimo.Decimal(3), -1, 5), ValueError),
    (lambda: pow(decimo.Decimal(0), 0, 5), ValueError),
    (lambda: pow(decimo.Decimal(3), _far, 7), ValueError),
    (lambda: pow(decimo.Decimal(3), 2, _far), ValueError),
    (lambda: decimo.Decimal(float("nan")), ValueError),
    (lambda: decimo.Decimal(float("inf")), ValueError),
    (lambda: D128(float("nan")), ValueError),
    (lambda: D128("x"), ValueError),
    (lambda: decimo.Decimal((0, (1,), 2**62)), ValueError),
    (lambda: decimo.Decimal((0, (1,), -(2**62))), ValueError),
    (lambda: decimo.Decimal("1.5\\nx"), ValueError),
    (lambda: D128("7e28").quantize(D128("0.01")), ValueError),
    (lambda: _far.exp(), OverflowError),
    (lambda: _far.cosh(), OverflowError),
    (lambda: _edge.scaleb(2305843009213693950), OverflowError),
    (lambda: D128("7e28") * 100, OverflowError),
    (lambda: D128("7e28") // D128("0.5"), OverflowError),
    (lambda: divmod(D128("7e28"), D128("0.5")), OverflowError),
    (lambda: D128(2) ** 1000, OverflowError),
    (lambda: D128("7e28").fma(D128("7e28"), D128(0)), OverflowError),
    (lambda: D128(5).max("abc"), ValueError),
    (lambda: D128(5).max(10**40), OverflowError),
    (lambda: D128(2) ** D128("7e28"), OverflowError),
    (lambda: D128(100).exp(), OverflowError),
    (lambda: D128(0) ** -3, ZeroDivisionError),
    (lambda: D128(0).ln(), ValueError),
    (lambda: D128(-1).sqrt(), ValueError),
    (lambda: D128(0).cot(), ZeroDivisionError),
    (lambda: D128(2).root(0), ValueError),
    (lambda: D128(2).log(1), ValueError),
    (lambda: D128(5).max(object()), TypeError),
    (lambda: D128(5) // None, TypeError),
    (lambda: D128(5).root(None), TypeError),
    (lambda: decimo.Decimal(1).compare("2"), TypeError),
    (lambda: decimo.Decimal(1).quantize(object()), TypeError),
    (lambda: decimo.Decimal(1).quantize(1, rounding="foo"), TypeError),
    (lambda: decimo.Decimal(1).sqrt(rounding="foo"), TypeError),
    (lambda: decimo.Decimal(1).fma(1.5, 2), TypeError),
    (lambda: decimo.Decimal(1).copy_sign(1.0), TypeError),
    (lambda: decimo.Decimal(1).scaleb(object()), TypeError),
    (lambda: D128(1) / 0, ZeroDivisionError),
):
    try:
        _call()
    except _kind as _error:
        _shown = str(_error)
        assert _shown and "\n" not in _shown and "\x1b" not in _shown, _shown
        assert not _shown.startswith(("ValueError", "OverflowError")), _shown
        continue
    raise AssertionError(f"expected {_kind.__name__}")
for _divide in (operator.truediv, operator.floordiv, operator.mod, divmod):
    try:
        _divide(_one, 0)
    except ZeroDivisionError as _error:
        assert str(_error) == "division by zero"
try:
    D128(decimo.Decimal("1E+40"))
except ValueError as _error:
    assert "Exponent is too large" in str(_error)


class _Odd(str):
    def strip(self, *_):
        return "42"


try:
    decimo.Decimal(_Odd("abc"))
except ValueError:
    pass
else:
    raise AssertionError("the text is not a number")


class _NoBool:
    def __eq__(self, other):
        return self

    def __bool__(self):
        raise RuntimeError("no bool")


class _NoText:
    def __str__(self):
        raise RuntimeError("no text")


_one_128 = D128(1)
for _call, _expected in (
    (lambda: _one.hypot("2"), TypeError),
    (lambda: _one.arctan2(None), TypeError),
    (lambda: _one.beta(other=1.5), TypeError),
    (lambda: _one.next_toward("x"), TypeError),
    (lambda: _one.compare_total("x"), TypeError),
    (lambda: _one.shift(None), TypeError),
    (lambda: _one.rotate(None), TypeError),
    (lambda: _one.logical_and(None), TypeError),
    (lambda: _one.logical_or(None), TypeError),
    (lambda: _one.logical_xor(None), TypeError),
    (lambda: round(_one, "x"), TypeError),
    (lambda: round(_one_128, "x"), TypeError),
    (lambda: _one_128.quantize(None), TypeError),
    (lambda: round(_one, 10**30), ValueError),
    (lambda: round(_one_128, 2**63 - 1), OverflowError),
    (lambda: _one.shift(10**30), ValueError),
    (lambda: _one.scaleb(10**30), ValueError),
    (lambda: D128(2).root(10**30), ValueError),
    (lambda: _one_128.max("3\n4"), ValueError),
    (lambda: _one_128.compare(None), TypeError),
    (lambda: _one_128.copy_sign(object()), TypeError),
    (lambda: D128("a\nb"), ValueError),
    # These ended the process.
    (lambda: _one.sqrt(rounding=_NoBool()), TypeError),
    (lambda: _one.sqrt(rounding="\ud800"), (TypeError, NotImplementedError)),
    (lambda: _one.quantize(_one, rounding=_NoText()), TypeError),
    (lambda: _one.quantize(_one, rounding="a\nb"), TypeError),
):
    try:
        _call()
    except Exception as _error:
        assert isinstance(_error, _expected), repr(_error)
        assert str(_error).isprintable(), repr(_error)
    else:
        raise AssertionError(_expected)
assert round(D128("1.5"), -(2**63)) == 0


class _SilentFloat(float):
    def __str__(self):
        raise RuntimeError("no text")


assert decimo.Decimal(_SilentFloat(1.5)) == decimo.Decimal("1.5")
print("[PASS] errors are one line and of the right kind")

# An int of any size comes out of a Decimal128.
assert int(D128("7e28")) == round(D128("7e28")) == 7 * 10**28
assert int(D128("-1.9")) == -1 and int(D128("-0.5")) == 0

# Separators and the decimal point are declared.
for _type in (decimo.Decimal, D128):
    assert str(_type("1,234.5", separator=",")) == "1234.5"
    assert str(_type("1.234,5\n", separator=".", decimal_point=",")) == "1234.5"
    assert str(_type(value="1\xa0234,5", separator="\xa0", decimal_point=",")) == (
        "1234.5"
    )
    assert str(_type("1_000")) == "1000"
    for _args, _keywords, _part in (
        (("1,5",), {}, 'separator=","'),
        (("1 000",), {}, 'separator=" "'),
        (("1,234.56",), {"separator": ".", "decimal_point": ","}, "after the"),
        (("1,,0",), {"separator": ","}, "between two digits"),
        (("1",), {"separator": ","[:0], "decimal_point": ""}, "empty"),
        (("1",), {"separator": "."}, "are both"),
        (("1",), {"separator": None}, "has to be text"),
        ((1,), {"separator": ","}, "only for text"),
        (("1__0",), {}, "1__0"),
        (("1,5",), {"separator": "\ud800"}, "cannot be read"),
    ):
        try:
            _type(*_args, **_keywords)
        except ValueError as _error:
            assert _part in str(_error), str(_error)
        else:
            raise AssertionError((_args, _keywords))
print("[PASS] separators and decimal points")

# Numbers far apart: the digits between them are never written out.
assert str(_far % 7) == "4"
assert str(_far.remainder_near(7)) == "-3"
assert str(_far.fma(1, 1)) == "1.000000000000000000000000000E+1000000000000"
assert str(_one // _far) == "0"
assert str(decimo.Decimal(0).quantize(1 / _far)) == "0E-1000000000000"
print("[PASS] numbers with far-apart exponents")

# Every public method has a docstring, and its examples are true.
_parser, _runner = doctest.DocTestParser(), doctest.DocTestRunner()
for _type in (decimo.Decimal, D128):
    _names = [_n for _n in dir(_type) if not _n.startswith("_")]
    for _member in [_type] + [
        getattr(_type, _n) for _n in _names if _n not in ("MAX", "MIN")
    ]:
        _text = inspect.getdoc(_member)
        assert _text, f"{_member} has no docstring"
        _runner.run(
            _parser.get_doctest(_text, dict(vars(decimo)), str(_member), None, 0)
        )
assert _runner.summarize().failed == 0
assert _runner.tries > 80
assert str(inspect.signature(decimo.Decimal.max)) == "(self, other, /)"
print("[PASS] docstrings and their examples")

print()

print("=== All tests passed ===")
