"""The `BigInt` type: an integer that works as Python's `int` does.

The Mojo module has the type and its operators. This file adds the methods,
and the functions the operators call when an operand is not an integer or when
`int` answers with an exception. Those ask `int` itself, so the answer and the
error are the same.
"""

from __future__ import annotations

import numbers as _numbers
import operator as _operator
import re as _re

from . import _decimo
from ._decimo import BigInt, Decimal, Decimal128

_COMPARISONS = (
    _operator.lt,
    _operator.le,
    _operator.eq,
    _operator.ne,
    _operator.gt,
    _operator.ge,
)

# How many digits `int` always writes and reads as decimal text. The limit is
# 4300 by default, and `sys.set_int_max_str_digits()` can set it down to this.
_MOST_INT_DIGITS = 640


# --- What the operators call -----------------------------------------------


def _as_int(value):
    """An `int` for a `BigInt`, and anything else as it is."""
    return int(value) if type(value) is BigInt else value


def _is_foreign(value):
    """Whether an operand has to answer for itself: the two decimal types, and
    everything that is not a number."""
    return isinstance(value, (Decimal, Decimal128)) or not isinstance(
        value, _numbers.Number
    )


def _operate(name, *operands):
    """An operator with the rules of `int`. An `int` result becomes a `BigInt`."""
    if any(map(_is_foreign, operands)):
        return NotImplemented
    function = pow if name == "pow" else divmod if name == "divmod" else None
    if function is None:
        function = getattr(_operator, name)
    result = function(*map(_as_int, operands))
    if type(result) is int:
        return BigInt(result)
    if type(result) is tuple:
        return tuple(BigInt(x) if type(x) is int else x for x in result)
    return result


def _compare(operation, left, right):
    """A comparison with something that is not an integer."""
    if _is_foreign(left) or _is_foreign(right):
        return NotImplemented
    try:
        return _COMPARISONS[operation](_as_int(left), _as_int(right))
    except TypeError:
        # A `complex` has no order. Python then raises with the operator as it
        # was written.
        return NotImplemented


def _construct(*args, **kwargs):
    """The `int` for `BigInt(*args, **kwargs)`, when it is not simply a number
    or decimal digits."""
    separator = kwargs.pop("separator", "")
    if separator != "":
        if len(args) != 1 or kwargs or not isinstance(args[0], str):
            raise TypeError("`separator` is only for text without a base")
        try:
            args = (_decimo._plain_integer_text(args[0], separator),)
        except Exception as error:
            raise ValueError(str(error)) from None
    args = tuple(map(_as_int, args))
    if "base" in kwargs:
        kwargs["base"] = _as_int(kwargs["base"])
    try:
        return int(*args, **kwargs)
    except ValueError:
        # `int` has a limit on the number of digits; this has none.
        text = args[0] if args else None
        if isinstance(text, (bytes, bytearray)):
            text = text.decode("latin-1")
        if not isinstance(text, str) or len(text) <= _MOST_INT_DIGITS:
            raise
        base = _operator.index(args[1] if len(args) == 2 else kwargs.get("base", 10))
        value = _decimo._bigint_from_text(text, base)
        if value is None:
            raise
        return value


_decimo._set_bigint_hooks(_operate, _compare, _construct, "%x".__mod__)


# --- Methods ---------------------------------------------------------------


def _bit_length(self):
    """Return the number of bits of the number, without its sign.

    >>> BigInt(255).bit_length()
    8
    >>> BigInt(-256).bit_length()
    9
    >>> BigInt(0).bit_length()
    0
    """
    return self._bit_length()


def _bit_count(self):
    """Return how many bits of the number are 1, without its sign.

    >>> BigInt(13).bit_count()  # 13 is 0b1101
    3
    """
    return self._bit_count()


def _to_bytes(self, length=1, byteorder="big", *, signed=False):
    """Return the number as bytes.

    Args:
        length: How many bytes. `OverflowError` is raised if the number does
            not fit.
        byteorder: `"big"` puts the most significant byte first, `"little"`
            the least significant one.
        signed: Whether to use two's complement. Without it, a negative number
            raises `OverflowError`.

    >>> BigInt(1000).to_bytes(2)
    b'\\x03\\xe8'
    >>> BigInt(1000).to_bytes(4, "little")
    b'\\xe8\\x03\\x00\\x00'
    """
    return int(self).to_bytes(length, byteorder, signed=signed)


def _from_bytes(cls, bytes, byteorder="big", *, signed=False):
    """Return the number that the bytes hold.

    Args:
        bytes: A `bytes`, or anything `bytes()` accepts.
        byteorder: `"big"` or `"little"`, as in `to_bytes()`.
        signed: Whether the bytes are two's complement.

    >>> BigInt.from_bytes(b"\\x03\\xe8")
    BigInt(1000)
    >>> BigInt.from_bytes(b"\\xff", signed=True)
    BigInt(-1)
    """
    return cls(int.from_bytes(bytes, byteorder, signed=signed))


def _as_integer_ratio(self):
    """Return the number as a fraction: a pair of itself and 1.

    >>> BigInt(10).as_integer_ratio()
    (BigInt(10), BigInt(1))
    """
    return (self, BigInt(1))


def _is_integer(self):
    """Return `True`, so that code for `float` and `int` works here too.

    >>> BigInt(10).is_integer()
    True
    """
    return True


def _conjugate(self):
    """Return the number itself, the conjugate of a real number.

    >>> BigInt(10).conjugate()
    BigInt(10)
    """
    return self


def _round(self, ndigits=None):
    """Return the number, rounded to a multiple of `10**-ndigits` if `ndigits`
    is negative. A tie goes to the even digit.

    >>> round(BigInt(1250), -2)
    BigInt(1200)
    """
    if ndigits is None or (ndigits := _operator.index(ndigits)) >= 0:
        return self
    return BigInt(round(int(self), ndigits))


def _itself(self):
    """Return the number itself, which is already whole."""
    return self


def _copy(self, memo=None):
    """Return the number itself. It never changes, so a copy is not needed."""
    return self


def _reduce(self):
    """Return what `pickle` needs: the type and hexadecimal text."""
    return (BigInt, (hex(self), 16))


# The format codes for decimal digits. The others do not write them.
_DECIMAL_FORMAT = _re.compile(
    r"(?:(?P<fill>.)?(?P<align>[<>=^]))?(?P<sign>[-+ ])?#?(?P<zero>0)?"
    r"(?P<width>\d+)?(?P<comma>[,_])?(?P<code>[dn])?",
    _re.DOTALL | _re.ASCII,
)


def _format_long(text, fill, align, sign, zero, width, comma, code):
    """Format digits that `int` refuses to write, because there are too many.

    `decimal` has no limit and nearly the same codes. It does not have the
    underscore everywhere, so a comma stands in for it.
    """
    import decimal

    stand_in = "\ue000"
    fill = fill or ("0" if zero else " ")
    align = align or ("=" if zero else ">")
    # Zeros between the sign and the digits are grouped as the digits are.
    is_padded = fill == "0" and align == "="
    specification = (
        ("" if is_padded else ("0" if fill == "0" else stand_in) + align)
        + (sign or "")
        + ("0" if is_padded else "")
        + (width or "").lstrip("0")
        + ("," if comma else "")
        + ("n" if code == "n" else "f")
    )
    result = format(decimal.Decimal(text), specification)
    if comma == "_":
        result = result.replace(",", "_")
    return result.replace(stand_in, fill)


def _format(self, specification=""):
    """Format the number, with the format codes of `int`.

    >>> format(BigInt(1234567), ",")
    '1,234,567'
    >>> f"{BigInt(255):#x}"
    '0xff'
    """
    if specification == "":
        return str(self)
    if self.bit_length() > 3 * _MOST_INT_DIGITS:
        parts = _DECIMAL_FORMAT.fullmatch(specification)
        if parts:
            format(1, specification)  # Raises if the codes do not go together.
            return _format_long(str(self), **parts.groupdict())
    return format(int(self), specification)


BigInt.__doc__ = """An integer of any size, which works as Python's `int` does.

    BigInt(x=0)
    BigInt(text, base=10)
    BigInt(text, separator="")

It takes what `int()` takes, and has the operators and methods of `int`. Text
with another separator than `_` is read with `separator`, as in
`BigInt("1,234", separator=",")`. An
expression with an `int` gives a `BigInt`, one with a `float` gives a `float`,
and one with a `Decimal` gives a `Decimal`.

Multiplication and division are faster than those of `int` from a few hundred
digits on, addition from a few thousand. For small numbers `int` is faster.
There is no limit on the number of digits in `str()` or `BigInt(text)`, where
`int` stops at 4300.

It is not a subclass of `int`: `isinstance(x, int)` is `False`, while
`isinstance(x, numbers.Integral)` is `True`. `int(x)` gives the `int`.

>>> BigInt(2) ** 100
BigInt(1267650600228229401496703205376)
>>> BigInt("ff", 16) + 1
BigInt(256)
>>> BigInt(7) / 2, BigInt(7) // 2, BigInt(-7) % 3
(3.5, BigInt(3), BigInt(2))
"""


def _attach():
    """Put the methods on the type, under the names `int` gives them."""
    for name, function in {
        "bit_length": _bit_length,
        "bit_count": _bit_count,
        "to_bytes": _to_bytes,
        "as_integer_ratio": _as_integer_ratio,
        "is_integer": _is_integer,
        "conjugate": _conjugate,
        "__round__": _round,
        "__trunc__": _itself,
        "__floor__": _itself,
        "__ceil__": _itself,
        "__copy__": _copy,
        "__deepcopy__": _copy,
        "__reduce__": _reduce,
        "__format__": _format,
    }.items():
        function.__name__ = name
        function.__qualname__ = "BigInt." + name
        setattr(BigInt, name, function)
    _from_bytes.__name__ = "from_bytes"
    _from_bytes.__qualname__ = "BigInt.from_bytes"
    BigInt.from_bytes = classmethod(_from_bytes)
    BigInt.__repr__ = BigInt._repr
    BigInt.real = property(_itself, doc="The number itself.")
    BigInt.imag = property(lambda self: BigInt(0), doc="Zero.")
    # These two are plain `int`s. The C code of the standard library's
    # `decimal` reads them, and expects that.
    BigInt.numerator = property(
        lambda self: int(self), doc="The numerator, as an `int`."
    )
    BigInt.denominator = property(lambda self: 1, doc="1.")
    BigInt.__module__ = "decimo"


_attach()
_numbers.Integral.register(BigInt)


# --- Functions -------------------------------------------------------------


def _integer(value):
    """The argument of a function as a `BigInt`. A `float` is a `TypeError`."""
    return value if type(value) is BigInt else BigInt(_operator.index(value))


def _positive(value, name):
    """An argument that has to be above zero, as a `BigInt`."""
    value = _integer(value)
    if value <= 0:
        raise ValueError(f"{name} must be above zero")
    return value


def isqrt(n: int | BigInt) -> BigInt:
    """Return the integer square root: the largest `r` with `r * r <= n`.

    Raises `ValueError` if `n` is negative.

    >>> isqrt(10**40)
    BigInt(100000000000000000000)
    """
    n = _integer(n)
    if n < 0:
        raise ValueError("isqrt() needs a number that is not negative")
    return _decimo._bigint_isqrt(n)


def factorial(n: int | BigInt) -> BigInt:
    """Return `n!`, the product of the integers from 1 to `n`.

    Raises `ValueError` if `n` is negative, and `OverflowError` if it is above
    1,000,000.

    >>> factorial(20)
    BigInt(2432902008176640000)
    """
    n = _integer(n)
    if n < 0:
        raise ValueError("factorial() needs a number that is not negative")
    if n > 10**6:
        raise OverflowError("factorial() goes up to 1000000")
    return _decimo._bigint_factorial(n)


def gcd(*integers: int | BigInt) -> BigInt:
    """Return the greatest common divisor, zero if there are no arguments.

    >>> gcd(12, 18)
    BigInt(6)
    """
    result = BigInt(0)
    for value in integers:
        result = _decimo._bigint_gcd(result, _integer(value))
    return result


def lcm(*integers: int | BigInt) -> BigInt:
    """Return the least common multiple, 1 if there are no arguments.

    >>> lcm(4, 6)
    BigInt(12)
    """
    result = BigInt(1)
    for value in integers:
        result = _decimo._bigint_lcm(result, _integer(value))
    return result


def is_prime(n: int | BigInt) -> bool:
    """Return whether `n` is prime.

    Below `2**64` the answer is certain. Above it, the test is Baillie-PSW: no
    composite number is known that it takes for a prime, but there may be one.

    >>> is_prime(2**127 - 1)
    True
    """
    return _decimo._bigint_is_prime(_integer(n))


def next_prime(n: int | BigInt) -> BigInt:
    """Return the smallest prime above `n`.

    >>> next_prime(100)
    BigInt(101)
    """
    return _decimo._bigint_next_prime(_integer(n))


def prev_prime(n: int | BigInt) -> BigInt:
    """Return the largest prime below `n`.

    Raises `ValueError` if there is none, for `n` up to 2.

    >>> prev_prime(100)
    BigInt(97)
    """
    n = _integer(n)
    if n <= 2:
        raise ValueError("there is no prime below 2")
    return _decimo._bigint_prev_prime(n)


def factor(n: int | BigInt, budget: int = 2**20) -> dict[BigInt, int]:
    """Return the prime factors of `n`, as a `dict` from prime to power.

    Args:
        n: The number, above zero.
        budget: How many steps to spend. `ValueError` is raised if that is
            not enough. The default is enough when at most one prime factor
            is above `10**10`. Four times the budget reaches factors about 16
            times as large.

    A large number can take seconds. Ctrl-C and other threads have to wait for
    the end of the call.

    >>> factor(360)
    {BigInt(2): 3, BigInt(3): 2, BigInt(5): 1}
    """
    n = _positive(n, "n")
    budget = _operator.index(budget)
    if budget < 0:
        raise ValueError("the budget cannot be negative")
    primes, powers, left = _decimo._bigint_factor(n, min(budget, 2**62))
    if left != 1:
        raise ValueError("the budget was spent before the number was factored")
    return dict(zip(primes, powers))


def divisors(n: int | BigInt, budget: int = 2**20) -> list[BigInt]:
    """Return all divisors of `n`, as a list in increasing order.

    `budget` is that of `factor()`.

    >>> divisors(12)
    [BigInt(1), BigInt(2), BigInt(3), BigInt(4), BigInt(6), BigInt(12)]
    """
    result = [BigInt(1)]
    for prime, power in factor(n, budget).items():
        result = [d * prime**k for d in result for k in range(power + 1)]
    return sorted(result)


def euler_phi(n: int | BigInt, budget: int = 2**20) -> BigInt:
    """Return how many of the numbers from 1 to `n` have no factor in common
    with `n`.

    `budget` is that of `factor()`.

    >>> euler_phi(36)
    BigInt(12)
    """
    result = BigInt(1)
    for prime, power in factor(n, budget).items():
        result *= prime ** (power - 1) * (prime - 1)
    return result


def jacobi(a: int | BigInt, n: int | BigInt) -> int:
    """Return the Jacobi symbol of `a` over `n`: 1, 0 or -1.

    Raises `ValueError` unless `n` is odd and above zero.

    >>> jacobi(2, 7)
    1
    """
    n = _positive(n, "n")
    if not n & 1:
        raise ValueError("n must be odd")
    return _decimo._bigint_jacobi(_integer(a), n)


def mod_inverse(a: int | BigInt, m: int | BigInt) -> BigInt:
    """Return the `x` from 0 to `m - 1` with `a * x % m == 1 % m`.

    Raises `ValueError` if there is none, because `a` and `m` have a factor in
    common.

    >>> mod_inverse(3, 11)
    BigInt(4)
    """
    a, m = _integer(a), _positive(m, "m")
    if gcd(a, m) != 1:
        raise ValueError("a has no inverse modulo m")
    return _decimo._bigint_mod_inverse(a, m)


def sqrt_mod(a: int | BigInt, p: int | BigInt) -> BigInt | None:
    """Return an `x` with `x * x % p == a % p`, or `None` if there is none.

    Raises `ValueError` if `p` is not a prime.

    >>> sqrt_mod(2, 7)
    BigInt(3)
    """
    p = _integer(p)
    if not is_prime(p):
        raise ValueError("p must be a prime")
    return _decimo._bigint_sqrt_mod(_integer(a), p)


def random_bits(k: int) -> BigInt:
    """Return a random number from 0 to `2**k - 1`, for `k` up to `2**38`.

    It starts from the random source of the system. Do not use it for keys or
    passwords; use the `secrets` module.

    >>> random_bits(100) < 2**100
    True
    """
    k = _operator.index(k)
    if k < 0:
        raise ValueError("the number of bits cannot be negative")
    if k > 2**38:
        raise OverflowError("the number of bits is too large")
    return _decimo._bigint_random_bits(k)


def random_below(n: int | BigInt) -> BigInt:
    """Return a random number from 0 to `n - 1`.

    See `random_bits()` for where it comes from.

    >>> random_below(10**30) < 10**30
    True
    """
    return _decimo._bigint_random_below(_positive(n, "n"))
