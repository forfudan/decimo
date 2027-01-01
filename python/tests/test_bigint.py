"""Check `decimo.BigInt` against Python's own `int`.

Each operation is done twice, on `int`s and on `BigInt`s, and has to give the
same value or raise the same exception.
"""

import copy
import decimal
import doctest
import enum
import fractions
import inspect
import math
import numbers
import operator
import pickle
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import decimo
from decimo import BigInt, Decimal, Decimal128


def outcome(function, *arguments):
    """The value of a call, or the exception it raises."""
    try:
        return ("value", function(*arguments))
    except Exception as error:
        return (type(error), str(error).replace("BigInt", "int"))


GIVE_INT = (int, hash, operator.index)


def check(function, *arguments):
    """The same call on `int`s and on `BigInt`s, in every mixture."""
    expected = outcome(function, *arguments)
    integers = [i for i, x in enumerate(arguments) if type(x) is int]
    for mask in range(1, 2 ** len(integers)):
        mixed = list(arguments)
        for bit, i in enumerate(integers):
            if mask >> bit & 1:
                mixed[i] = BigInt(mixed[i])
        got = outcome(function, *mixed)
        assert got == expected, (function, arguments, mixed, got, expected)
        if expected[0] == "value" and type(expected[1]) is int:
            # `int()`, `hash()` and `operator.index()` give an `int`.
            made = int if function in GIVE_INT else BigInt
            assert type(got[1]) is made, (function, mixed)
        if function is divmod and expected[0] == "value":
            made = float if type(expected[1][0]) is float else BigInt
            assert all(type(x) is made for x in got[1]), mixed


def samples(count):
    """Integers of many sizes, dense around the ends of machine words."""
    values = [0, 1, -1, 2, -2, 7, -7, 10**18, -(10**18)]
    for bits in (31, 32, 61, 62, 63, 64, 65, 127, 128, 192, 448, 449, 1000):
        for offset in (-1, 0, 1):
            values += [2**bits + offset, -(2**bits) + offset]
    for _ in range(count):
        value = random.getrandbits(random.choice([5, 30, 64, 130, 500, 3000]))
        values.append(random.choice([value, -value]))
    return values


BINARY = [
    operator.add,
    operator.sub,
    operator.mul,
    operator.floordiv,
    operator.mod,
    divmod,
    operator.truediv,
    operator.and_,
    operator.or_,
    operator.xor,
    operator.lt,
    operator.le,
    operator.eq,
    operator.ne,
    operator.gt,
    operator.ge,
]


def test_operators_with_two_operands():
    values = samples(200)
    for _ in range(6000):
        x, y = random.choice(values), random.choice(values)
        check(random.choice(BINARY), x, y)
    for function in BINARY:
        for x in (0, 1, -1, 2**64, -(2**64)):
            for y in (0, 1, -1, 2**64):
                check(function, x, y)


def test_operators_with_one_operand():
    functions = [
        operator.neg,
        operator.pos,
        abs,
        operator.invert,
        bool,
        int,
        float,
        str,
        hash,
        hex,
        oct,
        bin,
        math.trunc,
        math.floor,
        math.ceil,
        round,
        operator.index,
        lambda x: "%d" % x,
    ]
    for x in samples(200) + [10**400]:
        for function in functions:
            check(function, x)


def test_shifts_and_powers():
    for x in samples(30):
        for count in (0, 1, 63, 64, 65, 200, -1):
            check(operator.lshift, x, count)
            check(operator.rshift, x, count)
        check(operator.rshift, x, 10**30)
        for exponent in (0, 1, 2, 5, -1, -2):
            check(pow, x, exponent)
    check(operator.lshift, 0, 10**30)
    for base in (0, 1, -1):
        for exponent in (10**6, 10**6 + 1, 10**9, 10**9 + 1, 2**64, 2**64 + 1):
            expected = base**2 if exponent % 2 == 0 else base
            assert BigInt(base) ** exponent == expected
    assert BigInt(1) ** 10**30 == 1 and BigInt(0) ** 10**30 == 0


def test_modular_powers():
    values = samples(60)
    for _ in range(1500):
        x, m = random.choice(values), random.choice(values)
        check(pow, x, random.randrange(-3, 300), m)


def test_what_is_not_an_integer():
    others = [
        0.5,
        -2.0,
        float("inf"),
        float("nan"),
        1 + 2j,
        fractions.Fraction(1, 3),
        decimal.Decimal("1.5"),
        True,
        "1",
        None,
        [1],
    ]
    for x in (0, 3, -(2**70)):
        for other in others:
            # A large exponent takes `int` itself forever with some of these.
            for function in BINARY + [pow] * (abs(x) < 10):
                left = outcome(function, x, other)
                if "nan" in str(left):
                    assert "nan" in str(outcome(function, BigInt(x), other))
                    continue
                assert outcome(function, BigInt(x), other) == left
                right = outcome(function, other, x)
                if "nan" not in str(right):
                    assert outcome(function, other, BigInt(x)) == right, (
                        function,
                        other,
                        x,
                    )


def test_construction():
    arguments = [
        (),
        (5,),
        (-(10**50),),
        (True,),
        (2.9,),
        (-2.9,),
        (float("inf"),),
        (float("nan"),),
        ("12",),
        ("  -1_000\n",),
        ("+5",),
        ("",),
        ("1.0",),
        ("1,000",),
        ("1e3",),
        ("\u0663",),
        ("\u00a07",),
        (b"12",),
        (bytearray(b"12"),),
        ("ff", 16),
        ("0x_ff", 16),
        ("0b11", 0),
        ("010", 0),
        ("zz", 36),
        ("9", 8),
        ("1", 1),
        ("1", "2"),
        (5, 10),
        (None,),
        ([],),
        (1, 2, 3),
        (decimal.Decimal("7.9"),),
        (fractions.Fraction(-7, 2),),
    ]
    for case in arguments:
        assert outcome(BigInt, *case) == outcome(int, *case), case
    assert BigInt("ff", base=16) == 255
    assert outcome(lambda: BigInt(base=10)) == outcome(lambda: int(base=10))
    assert outcome(lambda: BigInt(x=1)) == outcome(lambda: int(x=1))
    assert BigInt(BigInt(5)) == 5
    for x in samples(100):
        assert int(BigInt(x)) == x and BigInt(str(x)) == x
        assert type(int(BigInt(x))) is int


def test_methods():
    for x in samples(100):
        y = BigInt(x)
        assert y.bit_length() == x.bit_length()
        assert y.bit_count() == x.bit_count()
        assert y.as_integer_ratio() == x.as_integer_ratio()
        assert y.is_integer() is True
        assert y.conjugate() == y.real == x and y.imag == 0
        assert type(y.real) is type(y.imag) is BigInt
        assert (y.numerator, y.denominator) == (x, 1)
        assert type(y.numerator) is int
        for places in (3, 0, -1, -2, -30):
            assert round(y, places) == round(x, places)
            assert type(round(y, places)) is BigInt
        for order in ("big", "little"):
            for signed in (False, True):
                for length in (1, 8, 9, 60, 400):
                    kind, value = outcome(
                        lambda n: n.to_bytes(length, order, signed=signed), x
                    )
                    assert (kind, value) == outcome(
                        lambda n: n.to_bytes(length, order, signed=signed), y
                    )
                    if kind == "value":
                        back = BigInt.from_bytes(value, order, signed=signed)
                        assert type(back) is BigInt and back == x
        for spec in ("", "d", ",", "_", "+", "010", ">40", "x", "#X", "b", ".2f", "e"):
            assert outcome(format, y, spec) == outcome(format, x, spec)
        assert eval(repr(y)) == y and type(eval(repr(y))) is BigInt
        for protocol in range(pickle.HIGHEST_PROTOCOL + 1):
            again = pickle.loads(pickle.dumps(y, protocol))
            assert again == y and type(again) is BigInt
        assert copy.copy(y) == copy.deepcopy(y) == y


def test_it_takes_the_place_of_an_int():
    five = BigInt(5)
    assert list(range(BigInt(3))) == [0, 1, 2]
    assert "abcdef"[five] == "f" and "abcdef"[: BigInt(2)] == "ab"
    assert [0] * BigInt(3) == [0, 0, 0]
    assert {5: "a"}[five] == "a" and {five: "a"}[5.0] == "a"
    assert math.gcd(BigInt(12), 18) == 6 and math.sqrt(BigInt(16)) == 4.0
    assert isinstance(five, numbers.Integral) and not isinstance(five, int)
    assert fractions.Fraction(BigInt(3), BigInt(6)) == fractions.Fraction(1, 2)
    assert sum([five, 2]) == 7 and sorted([five, 2, 7.5]) == [2, 5, 7.5]


def test_with_the_decimal_types():
    x = BigInt(10**40 + 1)
    assert Decimal(x) == 10**40 + 1 == x
    assert Decimal("0.5") + BigInt(1) == Decimal("1.5")
    assert type(BigInt(1) / Decimal(4)) is Decimal
    assert BigInt(1) / Decimal(4) == Decimal("0.25")
    assert BigInt(2) ** Decimal(3) == 8 and Decimal(7) // BigInt(2) == 3
    assert BigInt(1) < Decimal("1.5") < BigInt(2)
    assert type(BigInt(1) + Decimal128("0.5")) is Decimal128
    assert Decimal128(BigInt(7)) == 7 == Decimal128(5) + BigInt(2)
    assert BigInt(Decimal("-7.9")) == -7


def test_more_than_4300_digits():
    """`int` does not write or read this many decimal digits; these do."""
    x = 10**6000 + 7
    text = "1" + "0" * 5999 + "7"
    assert str(BigInt(x)) == text and BigInt(text) == x
    assert BigInt(x) == x and int(BigInt(x)) == x
    assert format(BigInt(x), ",").replace(",", "") == text
    assert Decimal(x) == Decimal(text) == x
    assert int(Decimal(text)) == x == math.floor(Decimal(text))
    assert round(Decimal(text)) == x == math.trunc(Decimal(text))
    assert Decimal(BigInt(x)) == x
    # An object whose `str()` raises used to end the process.
    kind, _ = outcome(Decimal, fractions.Fraction(10**6000))
    assert kind is ValueError


def test_formats_of_more_than_4300_digits():
    limit = sys.get_int_max_str_digits()
    codes = ["", "d", "n", ",", "_", ",d", "_d", "+", " ", "#", "x", "_x"]
    codes += ["_>6100", "*^+6100,", "06100", "09000_", "0=9000,d", "006100_", "x<6100_"]
    codes += [".2d", ".3", ",n", "s", "z", "%", ".2f", "e", "é^7000_"]
    for x in (10**6000 + 7, -(10**6000)):
        for code in codes:
            sys.set_int_max_str_digits(0)
            expected = outcome(format, x, code)
            sys.set_int_max_str_digits(limit)
            assert outcome(format, BigInt(x), code) == expected, code


def test_subclasses_of_int():
    class Flag(enum.IntFlag):
        A = 1
        B = 2

    class Own(int):
        def __radd__(self, other):
            return "radd"

        def __rpow__(self, other, modulus=None):
            return "rpow"

        def __eq__(self, other):
            return "eq"

        def __gt__(self, other):
            return "gt"

        def __int__(self):
            return 99

    for x in (1, BigInt(1)):
        for result in (x | Flag.B, Flag.B | x):
            assert result == 3 and type(result) is Flag
        assert x + Own(5) == "radd" and x ** Own(5) == "rpow"
        assert (x == Own(5)) == "eq" and (x < Own(5)) == "gt"
        assert type(x + True) is type(x)
        assert [type(part) for part in divmod(x, True)] == [type(x)] * 2
    assert BigInt(Own(5)) == 99


def test_text_that_is_not_plain():
    for text in ("\ud800", "1\ud800"):
        assert outcome(BigInt, text) == outcome(int, text)
        assert outcome(BigInt, text, 16) == outcome(int, text, 16)
        assert issubclass(outcome(Decimal, text)[0], ValueError)
    for name in ("x", "bAse"):
        got = outcome(lambda: BigInt("7", **{name: 1}))
        assert got == outcome(lambda: int("7", **{name: 1}))
    digits = "7" * 5000
    value = BigInt(digits)
    assert BigInt(digits.encode()) == BigInt(bytearray(digits.encode())) == value
    assert BigInt(digits, BigInt(10)) == BigInt(digits, base=BigInt(10)) == value
    assert BigInt(digits, 0) == value
    assert BigInt("8" * 5000, base=9) == BigInt(9) ** 5000 - 1
    limit = sys.get_int_max_str_digits()
    sys.set_int_max_str_digits(640)
    try:
        value = BigInt("7" * 1000)
        assert BigInt("7" * 1000, 10) == value == BigInt(b"7" * 1000)
        assert f"{value:d}" == "7" * 1000
    finally:
        sys.set_int_max_str_digits(limit)
    assert outcome(BigInt, digits + "x")[0] is ValueError


def test_number_theory():
    def is_prime(n):
        return n > 1 and all(n % d for d in range(2, math.isqrt(n) + 1))

    primes = [n for n in range(1000) if is_prime(n)]
    for n in range(-3, 900):
        assert decimo.is_prime(n) is (n in primes)
        assert decimo.next_prime(n) == next(p for p in primes if p > n)
        if n > 2:
            assert decimo.prev_prime(n) == [p for p in primes if p < n][-1]
        if n > 0:
            divisors = [d for d in range(1, n + 1) if n % d == 0]
            assert decimo.divisors(n) == divisors
            assert decimo.euler_phi(n) == sum(
                math.gcd(k, n) == 1 for k in range(1, n + 1)
            )
            factors = decimo.factor(n)
            assert math.prod(p**k for p, k in factors.items()) == n
            assert all(int(p) in primes for p in factors)
    for p in primes[:60]:
        squares = {x * x % p for x in range(p)}
        for a in range(-p, p):
            root = decimo.sqrt_mod(a, p)
            assert (root is None) == (a % p not in squares)
            assert root is None or root * root % p == a % p
            if p == 2:
                continue
            symbol = 0 if a % p == 0 else 1 if a % p in squares else -1
            assert decimo.jacobi(a, p) == symbol
            if a % p:
                assert decimo.mod_inverse(a, p) == pow(a, -1, p)
    for x in samples(100):
        y = random.choice(samples(5))
        assert decimo.gcd(x, y, 6) == math.gcd(x, y, 6)
        assert decimo.lcm(x, y) == math.lcm(x, y)
        assert decimo.isqrt(abs(x)) == math.isqrt(abs(x))
    assert decimo.gcd() == 0 and decimo.lcm() == 1
    for n in range(50):
        assert decimo.factorial(n) == math.factorial(n)


def test_number_theory_with_large_numbers():
    for bits in (89, 107, 127, 521):  # The exponents of Mersenne primes.
        p = 2**bits - 1
        assert decimo.is_prime(p) and not decimo.is_prime(p + 2)
        assert decimo.prev_prime(p + 1) == p == decimo.next_prime(p - 1)
        for _ in range(5):
            a = random.randrange(2, p)
            assert decimo.mod_inverse(a, p) == pow(a, -1, p)
            symbol = pow(a, (p - 1) // 2, p)
            assert decimo.jacobi(a, p) == (1 if symbol == 1 else -1)
            root = decimo.sqrt_mod(a * a, p)
            assert root in (a, p - a)
            assert (decimo.sqrt_mod(a, p) is None) == (symbol != 1)
    # A product of three primes that passes Fermat's test for most bases.
    k = 10**7 + 86
    while not all(decimo.is_prime(i * k + 1) for i in (6, 12, 18)):
        k += 1
    assert not decimo.is_prime((6 * k + 1) * (12 * k + 1) * (18 * k + 1))
    assert decimo.factorial(300) == math.factorial(300)
    p, q = 10007, 1000003
    n = p**2 * q * (2**89 - 1)
    assert decimo.factor(n) == {p: 2, q: 1, 2**89 - 1: 1}
    p, q = 4294967291, 4294967279
    assert decimo.divisors(p * q) == [1, q, p, p * q]
    assert decimo.euler_phi(p * q) == (p - 1) * (q - 1)
    for function in (decimo.factor, decimo.divisors, decimo.euler_phi):
        assert outcome(function, p * q, 100)[0] is ValueError


def test_random_numbers():
    assert max(decimo.random_bits(500) for _ in range(50)).bit_length() > 480
    bound = 10**100
    values = [decimo.random_below(bound) for _ in range(100)]
    assert all(0 <= x < bound for x in values) and max(values) > bound // 2
    for bits in (0, 1, 64, 200):
        assert all(0 <= decimo.random_bits(bits) < 2**bits for _ in range(50))
    assert {int(decimo.random_below(3)) for _ in range(200)} == {0, 1, 2}


def test_a_declared_separator():
    assert BigInt("1,234,567", separator=",") == 1234567
    assert BigInt(" -1.234\n", separator=".") == -1234
    assert BigInt("1," + "234," * 3000 + "567", separator=",") % 1000 == 567
    for call, expected in (
        (lambda: BigInt("1,,2", separator=","), ValueError),
        (lambda: BigInt("1.5", separator=","), ValueError),
        (lambda: BigInt("1", separator="12"), ValueError),
        (lambda: BigInt(1, separator=","), TypeError),
        (lambda: BigInt("ff", 16, separator=","), TypeError),
    ):
        try:
            call()
        except expected:
            pass
        else:
            raise AssertionError(expected)


def test_what_the_functions_refuse():
    for function, arguments in [
        (decimo.isqrt, (-1,)),
        (decimo.factorial, (-1,)),
        (decimo.prev_prime, (2,)),
        (decimo.factor, (0,)),
        (decimo.factor, (6, -1)),
        (decimo.factor, ((10**20 + 39) * (10**21 + 117), 10)),
        (decimo.divisors, (-6,)),
        (decimo.euler_phi, (0,)),
        (decimo.jacobi, (1, 4)),
        (decimo.jacobi, (1, -3)),
        (decimo.mod_inverse, (2, 4)),
        (decimo.mod_inverse, (2, 0)),
        (decimo.sqrt_mod, (2, 0)),
        (decimo.sqrt_mod, (2, 9)),
        (decimo.sqrt_mod, (3, 8)),
        (decimo.sqrt_mod, (2, 561)),
        (decimo.random_bits, (-1,)),
        (decimo.random_below, (0,)),
    ]:
        kind, message = outcome(function, *arguments)
        assert kind is ValueError and "Traceback" not in message, function
    for function in (decimo.is_prime, decimo.isqrt, decimo.factor):
        assert outcome(function, 2.0)[0] is TypeError
        assert outcome(function, "2")[0] is TypeError
    assert outcome(decimo.factorial, 10**6 + 1)[0] is OverflowError
    assert outcome(decimo.random_bits, 2**64)[0] is OverflowError
    assert decimo.factor(12, 2**64) == {2: 2, 3: 1}


def test_every_public_name_has_a_docstring():
    names = [n for n in vars(BigInt) if not n.startswith("_")]
    assert set(n for n in dir(int) if not n.startswith("_")) <= set(names)
    for name in names:
        assert inspect.getdoc(getattr(BigInt, name)), name
    result = doctest.testmod(decimo._bigint)
    assert result.attempted > 25 and result.failed == 0


if __name__ == "__main__":
    random.seed(20261231)
    for name, function in list(globals().items()):
        if name.startswith("test_"):
            function()
            print(f"[PASS] {name[5:].replace('_', ' ')}")
    print("\n=== All tests passed ===")
