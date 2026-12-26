# BigComplex

Phase 2 of `math_functions.md`: a complex type, before the special functions.

## Decided

- **Parts are `BigDecimal`.** `0.1+0.2j` is held as written, and `+ - *` are exact or rounded once, as `Decimal` users expect. The functions convert to a pair of `BigFloat`s inside and round back, as `BigDecimal.exp()` already does. That pair stays private; it can become a public binary type later without changing `BigComplex`.
- **Each part is decided.** A function rounds the real and the imaginary part each to `precision` digits, as MPC does, not to a precision relative to `|z|` as mpmath does. A part near zero costs working precision. A part that is exactly zero, or exactly on a rounding boundary, needs a direct branch, since a deciding loop never settles it.
- **Operators follow `BigDecimal`.** `+ - * /` round each part to `PRECISION`; `add()`, `subtract()` and `multiply()` are exact by default, and `true_divide()` takes a precision. A product or quotient is computed exactly and rounded once per part.
- **Text follows Python.** `str()` writes what `repr(complex)` writes, with each part as `BigDecimal` writes it: `(1.5-2j)`, or `2j` when the real part is `+0`. Reading takes Python's `complex()` syntax, and `i` as well as `j`. No infinity or NaN.
- **Branch cuts follow `cmath`.** `BigDecimal` keeps `-0`, and `arctan2` respects it, so the side of a cut comes from the sign of a zero part, as in C99.
- **Name `BigComplex`, alias `BComplex`.** Fields `real` and `imag`, as in Python.

## Pull requests

1. The type: construction, parsing and writing, `+ - * /`, `conjugate()`, `abs()`, `arg()`, equality and hashing.
2. `sqrt`, `exp` and `ln`.
3. `power`, with a `BigComplex`, `BigDecimal` or `Int` exponent.
4. The circular and hyperbolic functions.
5. Their inverses.

Every function is checked against mpmath at a higher precision, each part separately. mpmath is not in the default environment, so the tests in the repository use a reference written with Python's `decimal`.
