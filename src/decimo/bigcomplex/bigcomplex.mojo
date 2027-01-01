# ===----------------------------------------------------------------------=== #
# Copyright 2025-2026 Yuhao Zhu
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
# ===----------------------------------------------------------------------=== #
"""Implements `BigComplex`, a complex number with two `BigDecimal` parts."""

from std.hash.hasher import Hasher

import decimo.bigcomplex.beta as bigcomplex_beta
import decimo.bigcomplex.conversion as bigcomplex_conversion
import decimo.bigcomplex.digamma as bigcomplex_digamma
import decimo.bigcomplex.erf as bigcomplex_erf
import decimo.bigcomplex.exponential as bigcomplex_exponential
import decimo.bigcomplex.gamma as bigcomplex_gamma
import decimo.bigcomplex.inverse_trigonometric as bigcomplex_inverse_trigonometric
import decimo.bigcomplex.power as bigcomplex_power
import decimo.bigcomplex.trigonometric as bigcomplex_trigonometric
import decimo.bigcomplex.zeta as bigcomplex_zeta
from decimo.bigdecimal.arithmetics import checked_scale, true_divide_general
from decimo.bigdecimal.bigdecimal import PRECISION, BigDecimal
from decimo.biguint.biguint import BigUInt
from decimo.errors import BaseError, RuntimeError, ZeroDivisionError
from decimo.rounding_mode import RoundingMode
from decimo.traits import Numeric, Parsable


struct BigComplex(
    Copyable,
    Equatable,
    Hashable,
    Movable,
    Numeric,
    Parsable,
    Writable,
):
    """A complex number whose real and imaginary parts are `BigDecimal`s.

    The parts hold exactly what they are given, so `0.1+0.2j` is held as
    written. The operators round each part as `BigDecimal`'s do: `+`, `-`,
    `*` and `/` to `PRECISION` significant digits. `add()`, `subtract()` and
    `multiply()` are exact unless given a precision, and `true_divide()`
    takes one. A product or a quotient is worked out exactly and rounded
    once, so each part is correctly rounded.

    Text follows Python: `str()` gives `(1.5-2j)`, and the constructor reads
    what `complex()` reads, with `i` as well as `j`.

    Examples:

    ```mojo
    from decimo import BigComplex, BigDecimal
    var z = BigComplex("1.5-2j")
    var w = BigComplex(BigDecimal("0.5"), BigDecimal("1"))
    print(z * w)  # (2.75+0.5j)
    print(z.abs())  # 2.5
    print(BigComplex("3+4j").sqrt())  # (2+1j)
    ```
    """

    comptime Failure = BaseError
    """What an operation raises."""

    var real: BigDecimal
    """The real part."""
    var imag: BigDecimal
    """The imaginary part."""

    # ===------------------------------------------------------------------=== #
    # Constants
    # ===------------------------------------------------------------------=== #

    @staticmethod
    def zero() -> Self:
        """Returns zero, `0j`.

        Returns:
            Zero.
        """
        return Self(BigDecimal(), BigDecimal())

    @staticmethod
    def one() -> Self:
        """Returns one, `(1+0j)`.

        Returns:
            One.
        """
        return Self(BigDecimal(1), BigDecimal())

    # ===------------------------------------------------------------------=== #
    # Constructors
    # ===------------------------------------------------------------------=== #

    def __init__(out self):
        """Initializes to zero."""
        self.real = BigDecimal()
        self.imag = BigDecimal()

    def __init__(out self, real: BigDecimal, imag: BigDecimal):
        """Initializes from the two parts, exactly.

        Args:
            real: The real part.
            imag: The imaginary part.
        """
        self.real = real.copy()
        self.imag = imag.copy()

    @implicit
    def __init__(out self, real: BigDecimal):
        """Initializes a real number, with an imaginary part of `+0`.

        Implicit, since it loses nothing: `z + x` works for a `BigDecimal`
        `x`.

        Args:
            real: The real part.
        """
        self.real = real.copy()
        self.imag = BigDecimal()

    @implicit
    def __init__[
        v: __mlir_type.`!pop.int_literal`
    ](out self, value: IntLiteral[v]):
        """Initializes an integer literal of any size, with an imaginary part
        of `+0`.

        Without it a literal wider than `Int` would go through the `Int`
        constructor and lose its high bits.

        Parameters:
            v: The literal's compile-time value.

        Args:
            value: The integer literal.
        """
        self.real = BigDecimal(value)
        self.imag = BigDecimal()

    @implicit
    def __init__(out self, value: Int):
        """Initializes an integer, with an imaginary part of `+0`.

        Args:
            value: The real part.
        """
        self.real = BigDecimal(value)
        self.imag = BigDecimal()

    def __init__(out self, value: String) raises BaseError:
        """Initializes from text; see `from_string()`.

        Args:
            value: The text.

        Raises:
            ValueError: If the text is not a complex number.
            OverflowError: If an exponent is beyond what `BigDecimal` holds.
        """
        self = Self.from_string(value)

    @staticmethod
    def from_string(value: StringSpan) raises BaseError -> Self:
        """Reads a complex number with the syntax of Python's `complex()`.

        That is `1.5`, `2j`, `1.5-2j` or `(1.5-2j)`, with whitespace around
        the number or inside the brackets but not between its parts. `i` may
        stand for `j`, in either case. The syntax is limited to ASCII, and
        there is no infinity or NaN.

        Args:
            value: The text.

        Returns:
            The complex number, held exactly as written.

        Raises:
            ValueError: If the text is not a complex number.
            OverflowError: If an exponent is beyond what `BigDecimal` holds.
        """
        return bigcomplex_conversion.parse(value)

    # ===------------------------------------------------------------------=== #
    # Text
    # ===------------------------------------------------------------------=== #

    def write_to[W: Writer](self, mut writer: W):
        """Writes the number as Python's `repr(complex)` does.

        Parameters:
            W: A type conforming to the `Writer` interface.

        Args:
            writer: Where the text goes.
        """
        bigcomplex_conversion.write(self, writer)

    @no_inline
    def __str__(self) -> String:
        """Returns the number as Python writes it: `(1.5-2j)`, or `2j`.

        Returns:
            The text.
        """
        return String(self)

    # ===------------------------------------------------------------------=== #
    # Comparison and hashing
    # ===------------------------------------------------------------------=== #

    def __eq__(self, other: Self) -> Bool:
        """Returns whether both parts are equal in value.

        As in Python, `-0` equals `0`, and `1.0` equals `1.00`.

        Args:
            other: The value to compare with.

        Returns:
            Whether the two numbers are equal.
        """
        return self.real == other.real and self.imag == other.imag

    def __ne__(self, other: Self) -> Bool:
        """Returns whether either part differs in value.

        Args:
            other: The value to compare with.

        Returns:
            Whether the two numbers differ.
        """
        return not (self == other)

    def __hash__[H: Hasher](self, mut hasher: H):
        """Hashes the number, so that equal numbers hash alike.

        Parameters:
            H: The hasher to use.

        Args:
            hasher: The hasher to feed.
        """
        self.real.__hash__(hasher)
        self.imag.__hash__(hasher)

    # ===------------------------------------------------------------------=== #
    # Arithmetic
    # ===------------------------------------------------------------------=== #

    def __neg__(self) -> Self:
        """Returns the number with both parts negated, zeros included.

        Returns:
            `-self`.
        """
        return Self(self.real.copy_negate(), self.imag.copy_negate())

    def __pos__(self) -> Self:
        """Returns a copy.

        Returns:
            `self`.
        """
        return self.copy()

    def __add__(self, other: Self) raises BaseError -> Self:
        """Adds, rounding each part to `PRECISION` digits.

        Args:
            other: The value to add.

        Returns:
            The sum.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return self.add(other, precision=PRECISION)

    def __sub__(self, other: Self) raises BaseError -> Self:
        """Subtracts, rounding each part to `PRECISION` digits.

        Args:
            other: The value to subtract.

        Returns:
            The difference.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return self.subtract(other, precision=PRECISION)

    def __mul__(self, other: Self) raises BaseError -> Self:
        """Multiplies, rounding each part to `PRECISION` digits.

        Args:
            other: The value to multiply by.

        Returns:
            The product.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return self.multiply(other, precision=PRECISION)

    def __truediv__(self, other: Self) raises BaseError -> Self:
        """Divides, rounding each part to `PRECISION` digits.

        Args:
            other: The divisor.

        Returns:
            The quotient.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        return self.true_divide(other, precision=PRECISION)

    def __pow__(self, exponent: Self) raises BaseError -> Self:
        """Raises to a power, rounding each part to `PRECISION` digits.

        Args:
            exponent: The exponent.

        Returns:
            The principal value of `self^exponent`.

        Raises:
            ValueError: If the base is zero and the real part of the exponent
                is zero.
            ZeroDivisionError: If the base is zero and the real part of the
                exponent negative.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return self.power(exponent=exponent)

    def __radd__(self, other: Self) raises BaseError -> Self:
        """Adds with the number on the right, as in `1 + z`.

        Args:
            other: The left operand.

        Returns:
            The sum.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return other.add(self, precision=PRECISION)

    def __rsub__(self, other: Self) raises BaseError -> Self:
        """Subtracts with the number on the right, as in `1 - z`.

        Args:
            other: The left operand.

        Returns:
            The difference.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return other.subtract(self, precision=PRECISION)

    def __rmul__(self, other: Self) raises BaseError -> Self:
        """Multiplies with the number on the right, as in `2 * z`.

        Args:
            other: The left operand.

        Returns:
            The product.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return other.multiply(self, precision=PRECISION)

    def __rtruediv__(self, other: Self) raises BaseError -> Self:
        """Divides with the number on the right, as in `1 / z`.

        Args:
            other: The dividend.

        Returns:
            The quotient.

        Raises:
            ZeroDivisionError: If `self` is zero.
        """
        return other.true_divide(self, precision=PRECISION)

    def __rpow__(self, base: Self) raises BaseError -> Self:
        """Raises with the number on the right, as in `2 ** z`.

        Args:
            base: The base.

        Returns:
            The principal value of `base^self`.

        Raises:
            ValueError: If the base is zero and the real part of the exponent
                is zero.
            ZeroDivisionError: If the base is zero and the real part of the
                exponent negative.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return base.power(exponent=self)

    def __iadd__(mut self, other: Self) raises BaseError:
        """Adds in place, rounding each part to `PRECISION` digits.

        Args:
            other: The value to add.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        self = self + other

    def __isub__(mut self, other: Self) raises BaseError:
        """Subtracts in place, rounding each part to `PRECISION` digits.

        Args:
            other: The value to subtract.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        self = self - other

    def __imul__(mut self, other: Self) raises BaseError:
        """Multiplies in place, rounding each part to `PRECISION` digits.

        Args:
            other: The value to multiply by.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        self = self * other

    def __itruediv__(mut self, other: Self) raises BaseError:
        """Divides in place, rounding each part to `PRECISION` digits.

        Args:
            other: The divisor.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        self = self / other

    def __ipow__(mut self, exponent: Self) raises BaseError:
        """Raises to a power in place, rounding each part to `PRECISION`
        digits.

        Args:
            exponent: The exponent.

        Raises:
            ValueError: If the base is zero and the real part of the exponent
                is zero.
            ZeroDivisionError: If the base is zero and the real part of the
                exponent negative.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        self = self.power(exponent=exponent)

    def add(
        self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Adds, exactly unless a precision is given.

        Args:
            other: The value to add.
            precision: The significant digits of each part; `0`, the default,
                keeps the exact sum.
            rounding_mode: How to round when `precision` is positive.

        Returns:
            The sum.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return Self(
            self.real.add(other.real, precision, rounding_mode),
            self.imag.add(other.imag, precision, rounding_mode),
        )

    def subtract(
        self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Subtracts, exactly unless a precision is given.

        Args:
            other: The value to subtract.
            precision: The significant digits of each part; `0`, the default,
                keeps the exact difference.
            rounding_mode: How to round when `precision` is positive.

        Returns:
            The difference.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return Self(
            self.real.subtract(other.real, precision, rounding_mode),
            self.imag.subtract(other.imag, precision, rounding_mode),
        )

    def multiply(
        self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Multiplies, exactly unless a precision is given.

        `(a + bi)(c + di)` is `(ac - bd) + (ad + bc)i`. The four products
        are exact, and each part is rounded once, at the end.

        Args:
            other: The value to multiply by.
            precision: The significant digits of each part; `0`, the default,
                keeps the exact product.
            rounding_mode: How to round when `precision` is positive.

        Returns:
            The product.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        var ac = self.real.multiply(other.real)
        var bd = self.imag.multiply(other.imag)
        var ad = self.real.multiply(other.imag)
        var bc = self.imag.multiply(other.real)
        return Self(
            ac.subtract(bd, precision, rounding_mode),
            ad.add(bc, precision, rounding_mode),
        )

    def true_divide(
        self,
        other: Self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Divides, rounding each part to `precision` digits.

        `(a + bi) / (c + di)` is `((ac + bd) + (bc - ad)i) / (c^2 + d^2)`.
        Both numerators and the denominator are exact, so each part is one
        `BigDecimal` division, rounded once. A real divisor divides each
        part by it directly.

        When the terms of a sum are far apart, as in `1E+1000000 + 1`, the
        exact sum would be that many digits long. The sums are then rounded
        and each part decided; see `_decided_quotient()`.

        Args:
            other: The divisor.
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The quotient.

        Raises:
            ZeroDivisionError: If the divisor is zero.
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        if other.is_zero():
            raise ZeroDivisionError(
                function="BigComplex.true_divide()",
                message="The divisor is zero.",
            )
        if other.imag.is_zero():
            return Self(
                self.real.true_divide(other.real, precision, rounding_mode),
                self.imag.true_divide(other.real, precision, rounding_mode),
            )
        var ac = self.real.multiply(other.real)
        var bd = self.imag.multiply(other.imag)
        var bc = self.imag.multiply(other.real)
        var ad = self.real.multiply(other.imag)
        var cc = other.real.multiply(other.real)
        var dd = other.imag.multiply(other.imag)
        var spread = max(_spread(cc, dd), _spread(ac, bd), _spread(bc, ad))
        if spread <= precision + _EXACT_SPREAD:
            var denominator = cc.add(dd)
            return Self(
                ac.add(bd).true_divide(denominator, precision, rounding_mode),
                bc.subtract(ad).true_divide(
                    denominator, precision, rounding_mode
                ),
            )
        return Self(
            _decided_quotient(ac, bd, False, cc, dd, precision, rounding_mode),
            _decided_quotient(bc, ad, True, cc, dd, precision, rounding_mode),
        )

    # ===------------------------------------------------------------------=== #
    # Parts, size and angle
    # ===------------------------------------------------------------------=== #

    def conjugate(self) -> Self:
        """Returns the number with its imaginary part negated, exactly.

        Returns:
            `a - bi` for `a + bi`.
        """
        return Self(self.real.copy(), self.imag.copy_negate())

    def abs(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> BigDecimal:
        """Returns the modulus `sqrt(a^2 + b^2)`, correctly rounded.

        This is `BigDecimal.hypot()`, which takes one square root of the
        exact sum of squares, decided under every rounding mode, and leaves
        out a part too small to reach the last digit rather than square it.

        Args:
            precision: The significant digits of the result.
            rounding_mode: How to round.

        Returns:
            The distance from zero.

        Raises:
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return self.real.hypot(precision, rounding_mode, other=self.imag)

    def arg(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> BigDecimal:
        """Returns the angle from the positive real axis, in `[-π, π]`.

        This is `arctan2(imag, real)`, so the sign of a zero part picks the
        side, as in Python's `cmath.phase()`: `-1+0j` gives `π` and `-1-0j`
        gives `-π`.

        Args:
            precision: The significant digits of the result.
            rounding_mode: How to round.

        Returns:
            The angle in radians.

        Raises:
            BaseError: Propagated from `BigDecimal.arctan2()`.
        """
        return self.imag.arctan2(precision, rounding_mode, other=self.real)

    def is_zero(self) -> Bool:
        """Returns whether both parts are zero, of either sign.

        Returns:
            Whether the number is zero.
        """
        return self.real.is_zero() and self.imag.is_zero()

    # ===------------------------------------------------------------------=== #
    # Square root, exponential, logarithm and power
    # ===------------------------------------------------------------------=== #

    def sqrt(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the principal square root, each part correctly rounded.

        The real part is never negative. For a negative real number the sign
        of the zero imaginary part picks the side, as in Python's
        `cmath.sqrt()`: `-4+0j` gives `2j` and `-4-0j` gives `-2j`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The square root.

        Raises:
            ValueError: If the precision is below 1.
            BaseError: Propagated from the `BigDecimal` arithmetic.
        """
        return bigcomplex_exponential.sqrt(self, precision, rounding_mode)

    def exp(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns `e^self`, each part correctly rounded.

        `e^(a + bi)` is `e^a cos(b) + i e^a sin(b)`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The exponential.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_exponential.exp(self, precision, rounding_mode)

    def ln(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the principal natural logarithm, each part correctly
        rounded.

        The real part is `ln(abs())` and the imaginary part is `arg()`, so
        the sign of a zero imaginary part picks the side of the negative real
        axis, as in Python's `cmath.log()`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The logarithm.

        Raises:
            ValueError: If the number is zero, or the precision is below 1.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_exponential.ln(self, precision, rounding_mode)

    def power(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
        *,
        exponent: Self,
    ) raises BaseError -> Self:
        """Returns `self^exponent`, each part correctly rounded.

        It is the principal value, `e^(exponent ln(self))`. The exponent can
        also be an `Int` or a `BigDecimal`, which converts. For a negative
        real base the sign of the zero imaginary part picks the side, as in
        `sqrt()` and `ln()`: `(-4+0j)^0.5` is `2j` and `(-4-0j)^0.5` is `-2j`.

        Zero to a power with a positive real part is zero. As for
        `BigDecimal`, `0^0` is undefined.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.
            exponent: The exponent.

        Returns:
            The power.

        Raises:
            ValueError: If the precision is below 1, or the base is zero and
                the real part of the exponent is zero.
            ZeroDivisionError: If the base is zero and the real part of the
                exponent negative.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_power.power(self, exponent, precision, rounding_mode)

    # ===------------------------------------------------------------------=== #
    # Circular and hyperbolic functions
    # ===------------------------------------------------------------------=== #

    def sin(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the sine, each part correctly rounded.

        `sin(a + bi)` is `sin(a) cosh(b) + i cos(a) sinh(b)`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The sine.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_trigonometric.sin(self, precision, rounding_mode)

    def cos(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the cosine, each part correctly rounded.

        `cos(a + bi)` is `cos(a) cosh(b) - i sin(a) sinh(b)`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The cosine.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_trigonometric.cos(self, precision, rounding_mode)

    def tan(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the tangent, each part correctly rounded.

        `tan(z)` is `sin(z) / cos(z)`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The tangent.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_trigonometric.tan(self, precision, rounding_mode)

    def sinh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the hyperbolic sine, each part correctly rounded.

        `sinh(a + bi)` is `sinh(a) cos(b) + i cosh(a) sin(b)`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The hyperbolic sine.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_trigonometric.sinh(self, precision, rounding_mode)

    def cosh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the hyperbolic cosine, each part correctly rounded.

        `cosh(a + bi)` is `cosh(a) cos(b) + i sinh(a) sin(b)`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The hyperbolic cosine.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_trigonometric.cosh(self, precision, rounding_mode)

    def tanh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the hyperbolic tangent, each part correctly rounded.

        `tanh(z)` is `sinh(z) / cosh(z)`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The hyperbolic tangent.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_trigonometric.tanh(self, precision, rounding_mode)

    def arcsin(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse sine, each part correctly rounded.

        The branch cuts are on the real axis outside `[-1, 1]`. The sign of a
        zero imaginary part picks the side, as in Python's `cmath.asin()`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The inverse sine.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_inverse_trigonometric.arcsin(
            self, precision, rounding_mode
        )

    def arccos(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse cosine, each part correctly rounded.

        The branch cuts are on the real axis outside `[-1, 1]`. The sign of a
        zero imaginary part picks the side, as in Python's `cmath.acos()`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The inverse cosine.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_inverse_trigonometric.arccos(
            self, precision, rounding_mode
        )

    def arctan(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse tangent, each part correctly rounded.

        The branch cuts are on the imaginary axis outside `[-i, i]`. The sign
        of a zero real part picks the side, as in Python's `cmath.atan()`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The inverse tangent.

        Raises:
            ValueError: If the precision is below 1, or the value is `i` or
                `-i`.
            OverflowError: If a part is too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_inverse_trigonometric.arctan(
            self, precision, rounding_mode
        )

    def arcsinh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse hyperbolic sine, each part correctly rounded.

        The branch cuts are on the imaginary axis outside `[-i, i]`. The sign
        of a zero real part picks the side, as in Python's `cmath.asinh()`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The inverse hyperbolic sine.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_inverse_trigonometric.arcsinh(
            self, precision, rounding_mode
        )

    def arccosh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse hyperbolic cosine, each part correctly rounded.

        The branch cut is on the real axis below `1`. The sign of a zero
        imaginary part picks the side, as in Python's `cmath.acosh()`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The inverse hyperbolic cosine.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_inverse_trigonometric.arccosh(
            self, precision, rounding_mode
        )

    def arctanh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse hyperbolic tangent, each part correctly rounded.

        The branch cuts are on the real axis outside `[-1, 1]`. The sign of a
        zero imaginary part picks the side, as in Python's `cmath.atanh()`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The inverse hyperbolic tangent.

        Raises:
            ValueError: If the precision is below 1, or the value is `1` or
                `-1`.
            OverflowError: If a part is too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_inverse_trigonometric.arctanh(
            self, precision, rounding_mode
        )

    # ===------------------------------------------------------------------=== #
    # Special functions
    # ===------------------------------------------------------------------=== #

    def gamma(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the gamma function, each part correctly rounded.

        It has a pole at zero and at each negative integer.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The value.

        Raises:
            ValueError: If the precision is below 1, or the value is zero or a
                negative integer.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_gamma.gamma(self, precision, rounding_mode)

    def lgamma(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the logarithm of the gamma function, each part correctly
        rounded.

        The real part is `ln(gamma().abs())`. The imaginary part changes
        continuously, so it leaves the range from `-π` to `π` and is not
        always that of `gamma().ln()`. The branch cut is the negative real
        axis, where the sign of a zero imaginary part picks the side.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The logarithm.

        Raises:
            ValueError: If the precision is below 1, or the value is zero or a
                negative integer.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_gamma.lgamma(self, precision, rounding_mode)

    def digamma(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the digamma function, each part correctly rounded.

        It is the derivative of `lgamma()`, and has a pole at zero and at each
        negative integer.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The value.

        Raises:
            ValueError: If the precision is below 1, or the value is zero or a
                negative integer.
            OverflowError: If a part is too large or too small to hold.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_digamma.digamma(self, precision, rounding_mode)

    def beta(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
        *,
        other: Self,
    ) raises BaseError -> Self:
        """Returns the beta function of two values, each part correctly
        rounded.

        It is `gamma(self) * gamma(other) / gamma(self + other)`.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.
            other: The second value.

        Returns:
            The value.

        Raises:
            ValueError: If the precision is below 1, or a value is zero or a
                negative integer and the result is not finite.
            OverflowError: If a part is too large or too small to hold.
            BaseError: If a value has a part with an exponent past 1000, up or
                down, and the digits of the result could not be found, or if
                the rounding could not be decided.
        """
        return bigcomplex_beta.beta(self, other, precision, rounding_mode)

    def erf(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the error function, each part correctly rounded.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The value.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold, or both
                parts of the value are extremely large.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_erf.erf(self, precision, rounding_mode)

    def erfc(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns `1 - erf(self)`, each part correctly rounded.

        Every digit is right for a large real part too, where subtracting
        `erf()` from one would keep none.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The value.

        Raises:
            ValueError: If the precision is below 1.
            OverflowError: If a part is too large or too small to hold, or both
                parts of the value are extremely large.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_erf.erfc(self, precision, rounding_mode)

    def zeta(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the Riemann zeta function, each part correctly rounded.

        The time grows with the imaginary part. Beyond about `8E+6` the function
        raises, unless the real part is large.

        Args:
            precision: The significant digits of each part.
            rounding_mode: How to round.

        Returns:
            The value.

        Raises:
            ValueError: If the value is one, or the precision is below 1.
            OverflowError: If a part is too large or too small to hold, or the
                imaginary part of the value is too large.
            BaseError: Propagated from the `BigDecimal` functions.
        """
        return bigcomplex_zeta.zeta(self, precision, rounding_mode)


comptime BComplex = BigComplex
"""A short name for `BigComplex`."""


# ===----------------------------------------------------------------------=== #
# Division with far-apart terms
# ===----------------------------------------------------------------------=== #

comptime _EXACT_SPREAD = 1000
"""Digits two terms of a sum may lie apart, beyond the precision, and still
be added exactly.

Past this, `true_divide()` rounds its sums: `1E+1000000 + 1` exact is a
million digits long.
"""

comptime _QUOTIENT_SLACK = 16
"""Units in the last place a quotient of two rounded sums may be off.

Each sum and the division round once, by half a unit relative to the
value. Together that is under one and a half units of the leading digit,
which can be fifteen of the last place.
"""


def _spread(x: BigDecimal, y: BigDecimal) -> Int:
    """Returns how many digits apart the leading digits of two terms are.

    Args:
        x: One term.
        y: The other.

    Returns:
        The distance between their adjusted exponents, or `0` if either is
        zero, since adding zero costs nothing.
    """
    if x.is_zero() or y.is_zero():
        return 0
    return abs(x.adjusted() - y.adjusted())


def _power_of_ten(exponent: Int, scale_by: Int = 1) -> BigDecimal:
    """Returns `scale_by * 10^exponent`.

    Args:
        exponent: The power of ten.
        scale_by: A small positive multiplier.

    Returns:
        The value, exactly.
    """
    return BigDecimal(
        BigUInt.from_word_unsafe(BigUInt.Word(scale_by)), -exponent, False
    )


def _rounded(
    value: BigDecimal, precision: Int, mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `value` rounded to `precision` significant digits.

    Args:
        value: The value.
        precision: The significant digits.
        mode: How to round.

    Returns:
        The rounded value.

    Raises:
        OverflowError: If the scale of the rounded value is out of range.
        BaseError: Propagated from the rounding.
    """
    var out = value.copy()
    out.round_to_precision_inplace(
        precision=precision,
        rounding_mode=mode,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    _ = checked_scale(out.scale, "BigComplex")
    return out^


def _sign_of_sum(var terms: List[BigDecimal]) raises BaseError -> Int:
    """Returns the sign of the exact sum, without adding far-apart terms.

    The terms are added from the largest down. Once the next term starts two
    places below the last digit of what has been added, the rest, at most
    three terms, cannot reach that last digit, so a nonzero sum so far has
    the sign of the whole.

    Args:
        terms: Up to four terms.

    Returns:
        `1`, `-1` or `0`.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var live = List[BigDecimal]()
    for term in terms:
        if not term.is_zero():
            live.append(term.copy())
    # Largest first. Four terms at most, so a plain insertion sort.
    for i in range(1, len(live)):
        var j = i
        while j > 0 and live[j - 1].adjusted() < live[j].adjusted():
            live.swap_elements(j - 1, j)
            j -= 1

    var sum = BigDecimal()
    var last = 0
    for term in live:
        if sum.is_zero():
            sum = term.copy()
            last = -term.scale
        elif term.adjusted() < last - 1:
            break
        else:
            sum = sum.add(term)
            last = min(last, -term.scale)
    if sum.is_zero():
        return 0
    return -1 if sum.sign else 1


def _decided_quotient(
    p: BigDecimal,
    q: BigDecimal,
    minus: Bool,
    r: BigDecimal,
    s: BigDecimal,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigDecimal:
    """Returns `(p + q) / (r + s)`, or `(p - q) / (r + s)`, correctly
    rounded, without forming the exact sums.

    The sums and the quotient are rounded a few digits wider, and the answer
    is taken if every value within the error bound rounds to it. Otherwise a
    rounding boundary `B` lies within the bound, and the side the quotient
    is on is the sign of `p ± q - B r - B s`, which `_sign_of_sum()` finds
    exactly. `(1+1j) / (1E+1000000+1j)` rounded down needs this: its real
    part is a hair above `1E-1000000`.

    Args:
        p: The first term of the numerator.
        q: The second term.
        minus: Whether `q` is subtracted rather than added.
        r: The first term of the denominator; `r + s` is positive.
        s: The second term.
        precision: The significant digits of the result.
        rounding_mode: How to round.

    Returns:
        The quotient.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var second = q.copy_negate() if minus else q.copy()
    var width = precision + 3
    var top = p.add(second, width)
    if top.is_zero():
        # Only an exact zero rounds to zero, and then `|p| = |q|`, so the
        # exact sum is short.
        return p.add(second).true_divide(r.add(s), precision, rounding_mode)

    # Unchecked, since the digits to spare may not fit near the smallest
    # exponent when the answer does. `_rounded()` checks that.
    var wide = true_divide_general(top, r.add(s, width), width)
    var reach = _power_of_ten(wide.adjusted() - width + 1, _QUOTIENT_SLACK)
    var low = wide.subtract(reach)
    var high = wide.add(reach)
    var boundary = _boundary_within(low, high, precision, rounding_mode)
    if not boundary:
        return _rounded(low, precision, rounding_mode)

    var edge = boundary.take()
    var terms: List[BigDecimal] = [
        p.copy(),
        second.copy(),
        edge.multiply(r).copy_negate(),
        edge.multiply(s).copy_negate(),
    ]
    var side = _sign_of_sum(terms^)
    if side == 0:
        return _rounded(edge, precision, rounding_mode)
    var hair = _power_of_ten(edge.adjusted() - width - 5)
    if side > 0:
        return _rounded(edge.add(hair), precision, rounding_mode)
    return _rounded(edge.subtract(hair), precision, rounding_mode)


def _boundary_within(
    low: BigDecimal,
    high: BigDecimal,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> Optional[BigDecimal]:
    """Returns the rounding boundary between two close values, if any.

    Args:
        low: The lower value.
        high: The upper value, closer to `low` than two boundaries are to
            each other.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The value where the rounding changes, or `None` when `low` and `high`
        round to the same number.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic, or if no boundary
            separates the two answers, which would be a bug.
    """
    var low_rounded = _rounded(low, precision, rounding_mode)
    var high_rounded = _rounded(high, precision, rounding_mode)
    if low_rounded == high_rounded and low_rounded.scale == high_rounded.scale:
        return None

    # One of the two answers in a directed mode, the point halfway in a half
    # mode. `low` and `high` are far closer than those are to each other, so
    # only the boundary lies between them.
    var candidates: List[BigDecimal] = [
        low_rounded.copy(),
        high_rounded.copy(),
        low_rounded.add(high_rounded).multiply(BigDecimal("0.5")),
    ]
    for candidate in candidates:
        if candidate >= low and candidate <= high:
            return candidate.copy()
    raise RuntimeError(
        "no rounding boundary lies between two different answers"
    )
