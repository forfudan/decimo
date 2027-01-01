# ===----------------------------------------------------------------------=== #
# decimo-python: the docstrings of `Decimal` and `Decimal128`
#
# A method written in Mojo gets its docstring when it is registered, and Python
# cannot change it afterwards. The first line is the signature, in the form
# CPython reads for `inspect.signature()`. The test suite runs every example.
# ===----------------------------------------------------------------------=== #

comptime DECIMAL_SQRT: StaticString = """sqrt($self, /, context=None, rounding=None)
--

Return the square root.

The result is correctly rounded to the context precision. A negative number
raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(2).sqrt()
Decimal('1.414213562373095048801688724')
"""

comptime DECIMAL_EXP: StaticString = """exp($self, /, context=None, rounding=None)
--

Return `e` to the power of the number.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).exp()
Decimal('2.718281828459045235360287471')
"""

comptime DECIMAL_LN: StaticString = """ln($self, /, context=None, rounding=None)
--

Return the natural logarithm.

The result is correctly rounded to the context precision. A number that is
not above zero raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(10).ln()
Decimal('2.302585092994045684017991455')
"""

comptime DECIMAL_LOG10: StaticString = """log10($self, /, context=None, rounding=None)
--

Return the logarithm to base 10.

The result is correctly rounded to the context precision. A number that is
not above zero raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(2).log10()
Decimal('0.3010299956639811952137388947')
"""

comptime DECIMAL_SIN: StaticString = """sin($self, /, context=None, rounding=None)
--

Return the sine.

The result is correctly rounded to the context precision. The number is an
angle in radians.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).sin()
Decimal('0.8414709848078965066525023216')
"""

comptime DECIMAL_COS: StaticString = """cos($self, /, context=None, rounding=None)
--

Return the cosine.

The result is correctly rounded to the context precision. The number is an
angle in radians.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).cos()
Decimal('0.5403023058681397174009366074')
"""

comptime DECIMAL_TAN: StaticString = """tan($self, /, context=None, rounding=None)
--

Return the tangent.

The result is correctly rounded to the context precision. The number is an
angle in radians.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).tan()
Decimal('1.557407724654902230506974807')
"""

comptime DECIMAL_ARCSIN: StaticString = """arcsin($self, /, context=None, rounding=None)
--

Return the inverse sine, an angle in radians.

The result is correctly rounded to the context precision. A number outside
of -1 to 1 raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).arcsin()
Decimal('1.570796326794896619231321692')
"""

comptime DECIMAL_ARCCOS: StaticString = """arccos($self, /, context=None, rounding=None)
--

Return the inverse cosine, an angle in radians.

The result is correctly rounded to the context precision. A number outside
of -1 to 1 raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(0).arccos()
Decimal('1.570796326794896619231321692')
"""

comptime DECIMAL_ARCTAN: StaticString = """arctan($self, /, context=None, rounding=None)
--

Return the inverse tangent, an angle in radians.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).arctan()
Decimal('0.7853981633974483096156608458')
"""

comptime DECIMAL_SINH: StaticString = """sinh($self, /, context=None, rounding=None)
--

Return the hyperbolic sine.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).sinh()
Decimal('1.175201193643801456882381851')
"""

comptime DECIMAL_COSH: StaticString = """cosh($self, /, context=None, rounding=None)
--

Return the hyperbolic cosine.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).cosh()
Decimal('1.543080634815243778477905621')
"""

comptime DECIMAL_TANH: StaticString = """tanh($self, /, context=None, rounding=None)
--

Return the hyperbolic tangent.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).tanh()
Decimal('0.7615941559557648881194582826')
"""

comptime DECIMAL_ARCSINH: StaticString = """arcsinh($self, /, context=None, rounding=None)
--

Return the inverse hyperbolic sine.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).arcsinh()
Decimal('0.8813735870195430252326093250')
"""

comptime DECIMAL_ARCCOSH: StaticString = """arccosh($self, /, context=None, rounding=None)
--

Return the inverse hyperbolic cosine.

The result is correctly rounded to the context precision. A number below 1
raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(2).arccosh()
Decimal('1.316957896924816708625046347')
"""

comptime DECIMAL_ARCTANH: StaticString = """arctanh($self, /, context=None, rounding=None)
--

Return the inverse hyperbolic tangent.

The result is correctly rounded to the context precision. A number that is
not between -1 and 1, these two included, raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal('0.5').arctanh()
Decimal('0.5493061443340548456976226185')
"""

comptime DECIMAL_EXPM1: StaticString = """expm1($self, /, context=None, rounding=None)
--

Return `exp(x) - 1`, with all its digits also for a small `x`.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal('1E-30').expm1()
Decimal('1.000000000000000000000000000E-30')
"""

comptime DECIMAL_LOG1P: StaticString = """log1p($self, /, context=None, rounding=None)
--

Return `ln(1 + x)`, with all its digits also for a small `x`.

The result is correctly rounded to the context precision. A number that is
not above -1 raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal('1E-30').log1p()
Decimal('1.000000000000000000000000000E-30')
"""

comptime DECIMAL_GAMMA: StaticString = """gamma($self, /, context=None, rounding=None)
--

Return the gamma function, which is `(n - 1)!` for a whole number `n`.

The result is correctly rounded to the context precision. Zero and the
negative whole numbers raise `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(5).gamma(), Decimal('0.5').gamma()
(Decimal('24'), Decimal('1.772453850905516027298167483'))
"""

comptime DECIMAL_LGAMMA: StaticString = """lgamma($self, /, context=None, rounding=None)
--

Return the natural logarithm of `abs(gamma(x))`.

The result is correctly rounded to the context precision. Zero and the
negative whole numbers raise `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(100).lgamma()
Decimal('359.1342053695753987760440105')
"""

comptime DECIMAL_DIGAMMA: StaticString = """digamma($self, /, context=None, rounding=None)
--

Return the digamma function, the derivative of `ln(gamma(x))`.

The result is correctly rounded to the context precision. Zero and the
negative whole numbers raise `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).digamma()
Decimal('-0.5772156649015328606065120901')
"""

comptime DECIMAL_ERF: StaticString = """erf($self, /, context=None, rounding=None)
--

Return the error function.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).erf()
Decimal('0.8427007929497148693412206351')
"""

comptime DECIMAL_ERFC: StaticString = """erfc($self, /, context=None, rounding=None)
--

Return `1 - erf(x)`, with all its digits also for a large `x`.

The result is correctly rounded to the context precision.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(10).erfc()
Decimal('2.088487583762544757000786295E-45')
"""

comptime DECIMAL_ZETA: StaticString = """zeta($self, /, context=None, rounding=None)
--

Return the Riemann zeta function.

The result is correctly rounded to the context precision. The number 1
raises `InvalidOperation`.

Args:
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(2).zeta()
Decimal('1.644934066848226436472415167')
"""

comptime DECIMAL_ARCTAN2: StaticString = """arctan2($self, /, other, context=None, rounding=None)
--

Return the angle of the point `(other, self)`, from -pi to pi.

`y.arctan2(x)` is `math.atan2(y, x)`.

The result is correctly rounded to the context precision.

Args:
    other: A `Decimal`, an `int` or a `BigInt`.
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(1).arctan2(-1)
Decimal('2.356194490192344928846982537')
"""

comptime DECIMAL_HYPOT: StaticString = """hypot($self, /, other, context=None, rounding=None)
--

Return `sqrt(self**2 + other**2)`.

The result is correctly rounded to the context precision.

Args:
    other: A `Decimal`, an `int` or a `BigInt`.
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(3).hypot(4)
Decimal('5')
"""

comptime DECIMAL_BETA: StaticString = """beta($self, /, other, context=None, rounding=None)
--

Return the beta function, `gamma(a) * gamma(b) / gamma(a + b)`.

The result is correctly rounded to the context precision. It raises
`InvalidOperation` where the function has no value, such as for zero.

Args:
    other: A `Decimal`, an `int` or a `BigInt`.
    context: The `Context` to use in place of the current one.
    rounding: A rounding mode, such as `ROUND_FLOOR`. Without one, the
        result is rounded half to even.

>>> Decimal(2).beta(3)
Decimal('0.08333333333333333333333333333')
"""

comptime DECIMAL_QUANTIZE: StaticString = """quantize($self, /, exp, rounding=None, context=None)
--

Return the number with the exponent of `exp`, that is, rounded to as many
decimal places.

Args:
    exp: The number whose exponent to take, such as `Decimal("0.01")`.
    rounding: The rounding mode. Without one, that of the context.
    context: The `Context` to use in place of the current one.

A result with more digits than the context precision raises
`InvalidOperation`.

>>> Decimal("3.14159").quantize(Decimal("0.01"))
Decimal('3.14')
>>> Decimal("2.5").quantize(Decimal(1), rounding=ROUND_HALF_UP)
Decimal('3')
"""

comptime DECIMAL_TO_INTEGRAL_VALUE: StaticString = """to_integral_value($self, /, rounding=None, context=None)
--

Return the number rounded to a whole number.

Args:
    rounding: The rounding mode. Without one, that of the context.
    context: The `Context` to use in place of the current one.

>>> Decimal("2.5").to_integral_value(), Decimal("2.5").to_integral_value(ROUND_UP)
(Decimal('2'), Decimal('3'))
"""

comptime DECIMAL_TO_INTEGRAL: StaticString = """to_integral($self, /, rounding=None, context=None)
--

Return the same as `to_integral_value()`.

Args:
    rounding: The rounding mode. Without one, that of the context.
    context: The `Context` to use in place of the current one.

>>> Decimal("2.5").to_integral(), Decimal("2.5").to_integral(ROUND_UP)
(Decimal('2'), Decimal('3'))
"""

comptime DECIMAL_TO_INTEGRAL_EXACT: StaticString = """to_integral_exact($self, /, rounding=None, context=None)
--

Return the same as `to_integral_value()`.

Args:
    rounding: The rounding mode. Without one, that of the context.
    context: The `Context` to use in place of the current one.

>>> Decimal("2.5").to_integral_exact(), Decimal("2.5").to_integral_exact(ROUND_UP)
(Decimal('2'), Decimal('3'))
"""

comptime DECIMAL_TO_STRING: StaticString = """to_string($self, /)
--

Return the number as text, the same as `str()`.

>>> Decimal("1.50").to_string()
'1.50'
"""

comptime DECIMAL_TO_REPR: StaticString = """to_repr($self, /)
--

Return the same as `repr()`.

>>> Decimal("1.50").to_repr()
"Decimal('1.50')"
"""

comptime DECIMAL_TO_ENG_STRING: StaticString = """to_eng_string($self, /)
--

Return the number as text, with an exponent that is a multiple of 3 if
there is one.

>>> Decimal("1.23E+5").to_eng_string()
'123E+3'
"""

comptime DECIMAL_ADJUSTED: StaticString = """adjusted($self, /)
--

Return the exponent of the first digit, when the number is written with one
digit before the point.

>>> Decimal("123.45").adjusted(), Decimal("0.001").adjusted()
(2, -3)
"""

comptime DECIMAL_COMPARE: StaticString = """compare($self, other, /)
--

Return -1, 0 or 1 as the number is below, equal to or above `other`, as a
`Decimal`.

>>> Decimal("1.5").compare(2)
Decimal('-1')
"""

comptime DECIMAL_COMPARE_SIGNAL: StaticString = """compare_signal($self, other, /)
--

Return the same as `compare()`. In `decimal` the two differ only for NaN,
which this type does not have.

>>> Decimal("1.5").compare_signal(2)
Decimal('-1')
"""

comptime DECIMAL_COMPARE_TOTAL: StaticString = """compare_total($self, other, /)
--

Return -1, 0 or 1 in an order where equal numbers with different digits are
also apart: `1.0` comes after `1.00`, and `0` after `-0`.

>>> Decimal("1.0").compare_total(Decimal("1.00"))
Decimal('1')
"""

comptime DECIMAL_COMPARE_TOTAL_MAG: StaticString = """compare_total_mag($self, other, /)
--

Return the same as `compare_total()`, without the signs.

>>> Decimal("-2").compare_total_mag(Decimal(1))
Decimal('1')
"""

comptime DECIMAL_MAX: StaticString = """max($self, other, /)
--

Return the larger of the two, rounded to the context precision.

>>> Decimal("1.5").max(2)
Decimal('2')
"""

comptime DECIMAL_MIN: StaticString = """min($self, other, /)
--

Return the smaller of the two, rounded to the context precision.

>>> Decimal("1.5").min(2)
Decimal('1.5')
"""

comptime DECIMAL_MAX_MAG: StaticString = """max_mag($self, other, /)
--

Return the one with the larger magnitude, rounded to the context precision.

>>> Decimal("-3").max_mag(2)
Decimal('-3')
"""

comptime DECIMAL_MIN_MAG: StaticString = """min_mag($self, other, /)
--

Return the one with the smaller magnitude, rounded to the context
precision.

>>> Decimal("-3").min_mag(2)
Decimal('2')
"""

comptime DECIMAL_FMA: StaticString = """fma($self, other, third, /)
--

Return `self * other + third`, rounded once, at the end.

>>> Decimal(2).fma(3, 5)
Decimal('11')
"""

comptime DECIMAL_NORMALIZE: StaticString = """normalize($self, /)
--

Return the number rounded to the context precision, without trailing zeros.

>>> Decimal("1.500").normalize(), Decimal(300).normalize()
(Decimal('1.5'), Decimal('3E+2'))
"""

comptime DECIMAL_SCALEB: StaticString = """scaleb($self, other, /)
--

Return the number times `10**other`, rounded to the context precision.

>>> Decimal("1.5").scaleb(3)
Decimal('1.5E+3')
"""

comptime DECIMAL_COPY_ABS: StaticString = """copy_abs($self, /)
--

Return the number without its sign, not rounded.

>>> Decimal("-1.5").copy_abs()
Decimal('1.5')
"""

comptime DECIMAL_COPY_NEGATE: StaticString = """copy_negate($self, /)
--

Return the number with the opposite sign, not rounded.

>>> Decimal("1.5").copy_negate()
Decimal('-1.5')
"""

comptime DECIMAL_COPY_SIGN: StaticString = """copy_sign($self, other, /)
--

Return the number with the sign of `other`.

>>> Decimal("1.5").copy_sign(Decimal(-2))
Decimal('-1.5')
"""

comptime DECIMAL_SAME_QUANTUM: StaticString = """same_quantum($self, other, /)
--

Return whether the two have the same exponent, that is, as many decimal
places.

>>> Decimal("1.50").same_quantum(Decimal("0.01"))
True
"""

comptime DECIMAL_IS_ZERO: StaticString = """is_zero($self, /)
--

Return whether the number is zero, of either sign.

>>> Decimal("0.00").is_zero()
True
"""

comptime DECIMAL_IS_SIGNED: StaticString = """is_signed($self, /)
--

Return whether the number has a minus sign, which `-0` does.

>>> Decimal("-0").is_signed()
True
"""

comptime DECIMAL_IS_FINITE: StaticString = """is_finite($self, /)
--

Return `True`. This type has no infinities and no NaN.
"""

comptime DECIMAL_IS_NAN: StaticString = """is_nan($self, /)
--

Return `False`. This type has no NaN.
"""

comptime DECIMAL_IS_QNAN: StaticString = """is_qnan($self, /)
--

Return `False`. This type has no NaN.
"""

comptime DECIMAL_IS_SNAN: StaticString = """is_snan($self, /)
--

Return `False`. This type has no NaN.
"""

comptime DECIMAL_IS_INFINITE: StaticString = """is_infinite($self, /)
--

Return `False`. This type has no infinities.
"""

comptime DECIMAL_IS_CANONICAL: StaticString = """is_canonical($self, /)
--

Return `True`. Every number has one form here.
"""

comptime DECIMAL_CANONICAL: StaticString = """canonical($self, /)
--

Return the number itself.
"""

comptime DECIMAL_CONJUGATE: StaticString = """conjugate($self, /)
--

Return the number itself, the conjugate of a real number.
"""

comptime DECIMAL_COPY: StaticString = """copy($self, /)
--

Return the number itself, or an equal one.
"""

comptime DECIMAL_RADIX: StaticString = """radix($self, /)
--

Return 10, the base of this type, as a `Decimal`.
"""

comptime DECIMAL_REMAINDER_NEAR: StaticString = """remainder_near($self, other, /)
--

Return what is left of the number after taking away the multiple of `other`
nearest to it. It can be negative.

>>> Decimal(18).remainder_near(Decimal(10))
Decimal('-2')
"""

comptime DECIMAL_NEXT_PLUS: StaticString = """next_plus($self, /)
--

Return the smallest number above this one that fits in the context
precision.

>>> Decimal(1).next_plus()
Decimal('1.000000000000000000000000001')
"""

comptime DECIMAL_NEXT_MINUS: StaticString = """next_minus($self, /)
--

Return the largest number below this one that fits in the context
precision.

>>> Decimal(1).next_minus()
Decimal('0.9999999999999999999999999999')
"""

comptime DECIMAL_NEXT_TOWARD: StaticString = """next_toward($self, other, /)
--

Return the next number in the direction of `other` that fits in the context
precision.

>>> Decimal(1).next_toward(Decimal(0))
Decimal('0.9999999999999999999999999999')
"""

comptime DECIMAL_SHIFT: StaticString = """shift($self, other, /)
--

Return the number with its digits moved to the left by `other` places, or
to the right if `other` is negative. Zeros fill the gap, and
digits beyond the context precision are lost. `other` can be no larger than
the precision.

>>> Decimal(1234).shift(2), Decimal(1234).shift(-2)
(Decimal('123400'), Decimal('12'))
"""

comptime DECIMAL_ROTATE: StaticString = """rotate($self, other, /)
--

Return the number with its digits moved to the left by `other` places, or
to the right if `other` is negative. The digits that fall off one end
of the context precision come back at the other.

>>> Decimal(1234).rotate(-2)
Decimal('3400000000000000000000000012')
"""

comptime DECIMAL_LOGICAL_AND: StaticString = """logical_and($self, other, /)
--

Return the digit-wise `and`. Both numbers may have only the digits 0 and 1.

>>> Decimal(1100).logical_and(Decimal(1010))
Decimal('1000')
"""

comptime DECIMAL_LOGICAL_OR: StaticString = """logical_or($self, other, /)
--

Return the digit-wise `or`. Both numbers may have only the digits 0 and 1.

>>> Decimal(1100).logical_or(Decimal(1010))
Decimal('1110')
"""

comptime DECIMAL_LOGICAL_XOR: StaticString = """logical_xor($self, other, /)
--

Return the digit-wise exclusive `or`. Both numbers may have only the digits
0 and 1.

>>> Decimal(1100).logical_xor(Decimal(1010))
Decimal('110')
"""

comptime DECIMAL_LOGICAL_INVERT: StaticString = """logical_invert($self, /)
--

Return the number with each digit 0 turned into 1 and each 1 into 0, over
the whole context precision.

>>> Decimal(101).logical_invert()
Decimal('1111111111111111111111111010')
"""

comptime DECIMAL_LOGB: StaticString = """logb($self, /)
--

Return the exponent of the first digit, as `adjusted()` does, as a
`Decimal`. Zero raises `DivisionByZero`.

>>> Decimal(250).logb()
Decimal('2')
"""

comptime DECIMAL_NUMBER_CLASS: StaticString = """number_class($self, /)
--

Return the kind of the number as text.

>>> Decimal(5).number_class(), Decimal("-0").number_class()
('+Normal', '-Zero')
"""

comptime DECIMAL128_SQRT: StaticString = """sqrt($self, /)
--

Return the square root. A negative number raises an exception.

The result is correctly rounded.

>>> Decimal128(2).sqrt()
Decimal128('1.4142135623730950488016887242')
"""

comptime DECIMAL128_EXP: StaticString = """exp($self, /)
--

Return `e` to the power of the number.

The result is correctly rounded.

>>> Decimal128(1).exp()
Decimal128('2.7182818284590452353602874714')
"""

comptime DECIMAL128_LN: StaticString = """ln($self, /)
--

Return the natural logarithm. The number has to be above zero.

The result is correctly rounded.

>>> Decimal128(10).ln()
Decimal128('2.3025850929940456840179914547')
"""

comptime DECIMAL128_LOG10: StaticString = """log10($self, /)
--

Return the logarithm to base 10. The number has to be above zero.

The result is correctly rounded.

>>> Decimal128(2).log10()
Decimal128('0.3010299956639811952137388947')
"""

comptime DECIMAL128_SIN: StaticString = """sin($self, /)
--

Return the sine of an angle in radians.

The result is correctly rounded.

>>> Decimal128(1).sin()
Decimal128('0.8414709848078965066525023216')
"""

comptime DECIMAL128_COS: StaticString = """cos($self, /)
--

Return the cosine of an angle in radians.

The result is correctly rounded.

>>> Decimal128(1).cos()
Decimal128('0.5403023058681397174009366074')
"""

comptime DECIMAL128_TAN: StaticString = """tan($self, /)
--

Return the tangent of an angle in radians.

The result is correctly rounded.

>>> Decimal128(1).tan()
Decimal128('1.5574077246549022305069748075')
"""

comptime DECIMAL128_COT: StaticString = """cot($self, /)
--

Return the cotangent of an angle in radians.

The result is correctly rounded.

>>> Decimal128(1).cot()
Decimal128('0.6420926159343307030064199866')
"""

comptime DECIMAL128_SEC: StaticString = """sec($self, /)
--

Return the secant of an angle in radians.

The result is correctly rounded.

>>> Decimal128(1).sec()
Decimal128('1.8508157176809256179117532414')
"""

comptime DECIMAL128_CSC: StaticString = """csc($self, /)
--

Return the cosecant of an angle in radians.

The result is correctly rounded.

>>> Decimal128(1).csc()
Decimal128('1.1883951057781212162615994524')
"""

comptime DECIMAL128_CBRT: StaticString = """cbrt($self, /)
--

Return the cube root. A negative number has one too.

The result is correctly rounded.

>>> Decimal128(-27).cbrt()
Decimal128('-3')
"""

comptime DECIMAL128_NORMALIZE: StaticString = """normalize($self, /)
--

Return the number without trailing zeros.

>>> Decimal128("1.500").normalize()
Decimal128('1.5')
"""

comptime DECIMAL128_QUANTIZE: StaticString = """quantize($self, exp, /)
--

Return the number with as many decimal places as `exp`, rounded with the
mode of the context.

>>> Decimal128("3.14159").quantize(Decimal128("0.01"))
Decimal128('3.14')
"""

comptime DECIMAL128_TO_DECIMAL: StaticString = """to_decimal($self, /)
--

Return the same number as a `Decimal`.

>>> Decimal128("1.50").to_decimal()
Decimal('1.50')
"""

comptime DECIMAL128_ROOT: StaticString = """root($self, n, /)
--

Return the `n`-th root.

The result is correctly rounded.

>>> Decimal128(32).root(5)
Decimal128('2')
"""

comptime DECIMAL128_LOG: StaticString = """log($self, base, /)
--

Return the logarithm to a base.

The result is correctly rounded.

>>> Decimal128(8).log(2)
Decimal128('3')
"""

comptime DECIMAL128_FMA: StaticString = """fma($self, other, third, /)
--

Return `self * other + third`, rounded once, at the end.

>>> Decimal128(2).fma(3, 5)
Decimal128('11')
"""

comptime DECIMAL128_MAX: StaticString = """max($self, other, /)
--

Return the larger of the two.

>>> Decimal128("1.5").max(2)
Decimal128('2')
"""

comptime DECIMAL128_MIN: StaticString = """min($self, other, /)
--

Return the smaller of the two.

>>> Decimal128("1.5").min(2)
Decimal128('1.5')
"""

comptime DECIMAL128_IS_INTEGER: StaticString = """is_integer($self, /)
--

Return whether there is nothing after the point, zeros aside.

>>> Decimal128("2.00").is_integer()
True
"""

comptime DECIMAL128_ADJUSTED: StaticString = """adjusted($self, /)
--

Return the exponent of the first digit, when the number is written with one
digit before the point.

>>> Decimal128("123.45").adjusted(), Decimal128("0.001").adjusted()
(2, -3)
"""

comptime DECIMAL128_IS_ZERO: StaticString = """is_zero($self, /)
--

Return whether the number is zero, of either sign.

>>> Decimal128("0.00").is_zero()
True
"""

comptime DECIMAL128_IS_SIGNED: StaticString = """is_signed($self, /)
--

Return whether the number has a minus sign, which `-0` does.

>>> Decimal128("-0").is_signed()
True
"""

comptime DECIMAL128_SAME_QUANTUM: StaticString = """same_quantum($self, other, /)
--

Return whether the two have the same exponent, that is, as many decimal
places.

>>> Decimal128("1.50").same_quantum(Decimal128("0.01"))
True
"""

comptime DECIMAL128_TO_STRING: StaticString = """to_string($self, /)
--

Return the number as text, the same as `str()`.

>>> Decimal128("1.50").to_string()
'1.50'
"""

comptime DECIMAL128_TO_REPR: StaticString = """to_repr($self, /)
--

Return the same as `repr()`.

>>> Decimal128("1.50").to_repr()
"Decimal128('1.50')"
"""
