<!--
The `mdbook:` comments in this file split it into the pages of the online
book (decimo.mojo-lang.com, built by the decimo-docs repository). A page runs
from its `page` comment to the next one; `skip` leaves a part out of the book.
GitHub does not show these comments. A new section that should be a page of
its own needs a `page` comment above its heading.

`[forthcoming]` comments mark text about changes after the latest release.
Reword or remove those notes when the release is made.
-->
<!-- mdbook: page file="introduction.md" title="Introduction" -->
# Decimo — User Manual <!-- omit from toc -->

Decimo is an arbitrary-precision arithmetic library for
[Mojo](https://www.modular.com/mojo), written in pure Mojo. Its numbers grow
as needed: an integer never overflows, and a decimal keeps as many digits as
you ask for.

```mojo
from decimo.prelude import *


def main() raises:
    print(BInt(2) ** 100)                    # 1267650600228229401496703205376
    print(Decimal("0.1") + Decimal("0.2"))   # 0.3, not 0.30000000000000004
    print(Decimal(2).sqrt(precision=50))     # sqrt(2) to 50 digits
```

## Which type to use <!-- omit from toc -->

| Type         | Short name           | Use it for                                                                | Covered in                           |
| ------------ | -------------------- | ------------------------------------------------------------------------- | ------------------------------------ |
| `BigInt`     | `BInt`               | Integers of any size, like Python's `int`                                 | [Part I](#part-i--bigint-bint)       |
| `Decimal`    | `BigDecimal`, `BDec` | Decimals of any precision, like Python's `decimal.Decimal`                | [Part II](#part-ii--decimal-bdec)    |
| `BigFloat`   | `BFlt`               | Binary floats of any precision, correctly rounded, like MPFR              | [Part III](#part-iii--bigfloat-bflt) |
| `Rational`   | `Frac`               | Exact fractions, like Python's `fractions.Fraction`                       | [Part IV](#part-iv--rational-frac)   |
| `BigComplex` | `BComplex`           | Complex numbers with `Decimal` parts, like Python's `complex`             | [Part V](#part-v--bigcomplex-bcomplex) |
| `Decimal128` | `Dec128`             | A fixed 128-bit decimal: up to 29 digits, 0 to 28 of them after the point | [Part VI](#part-vi--decimal128-dec128) |
| `FixedPointDecimal` | `FixedDec`    | Decimals with a fixed number of places, like SQL `DECIMAL(12, 2)`: money, tables | [Part VII](#part-vii--fixedpointdecimal) |
| `BigUInt`    | `BUInt`              | Non-negative integers in base 10^18; it holds the digits of a `Decimal`   | —                                    |

Every type except `Rational`, `BigComplex` and `BigUInt` comes with the prelude. All examples
in this manual assume it at the top of the file:

```mojo
from decimo.prelude import *
```

Start with [Installation](#installation) and the [Quick Start](#quick-start).
The source is on [GitHub](https://github.com/forfudan/decimo), and the
[changelog](changelog.md) lists what changed in each release.

<!-- mdbook: skip -->

- [Installation](#installation)
- [Quick Start](#quick-start)
- [Part I — BigInt (`BInt`)](#part-i--bigint-bint)
  - [Overview (BigInt)](#overview-bigint)
  - [Construction (BigInt)](#construction-bigint)
  - [Operators (BigInt)](#operators-bigint)
  - [Division (BigInt)](#division-bigint)
  - [Math and Number Theory (BigInt)](#math-and-number-theory-bigint)
  - [Conversion and Queries (BigInt)](#conversion-and-queries-bigint)
- [Part II — Decimal (`BDec`)](#part-ii--decimal-bdec)
  - [Overview (Decimal)](#overview-decimal)
  - [How Precision Works (Decimal)](#how-precision-works-decimal)
  - [Construction (Decimal)](#construction-decimal)
  - [Arithmetic (Decimal)](#arithmetic-decimal)
  - [Division (Decimal)](#division-decimal)
  - [Comparison (Decimal)](#comparison-decimal)
  - [Rounding and Formatting (Decimal)](#rounding-and-formatting-decimal)
  - [Roots and Powers (Decimal)](#roots-and-powers-decimal)
  - [Exponential and Logarithmic (Decimal)](#exponential-and-logarithmic-decimal)
  - [Trigonometric Functions (Decimal)](#trigonometric-functions-decimal)
  - [Functions Near Zero (Decimal)](#functions-near-zero-decimal)
  - [Constants (Decimal)](#constants-decimal)
  - [Conversion and Output (Decimal)](#conversion-and-output-decimal)
  - [Query Methods (Decimal)](#query-methods-decimal)
  - [Python Interoperability (Decimal)](#python-interoperability-decimal)
- [Part III — BigFloat (`BFlt`)](#part-iii--bigfloat-bflt)
  - [Overview (BigFloat)](#overview-bigfloat)
  - [Construction (BigFloat)](#construction-bigfloat)
  - [How Rounding Works (BigFloat)](#how-rounding-works-bigfloat)
  - [Mathematical Functions (BigFloat)](#mathematical-functions-bigfloat)
  - [Other Bases and Exact Results (BigFloat)](#other-bases-and-exact-results-bigfloat)
  - [`hypot` and `arctan2` (BigFloat)](#hypot-and-arctan2-bigfloat)
  - [Roots (BigFloat)](#roots-bigfloat)
  - [Power (BigFloat)](#power-bigfloat)
  - [Functions Near Zero (BigFloat)](#functions-near-zero-bigfloat)
  - [Special Values (BigFloat)](#special-values-bigfloat)
  - [IEEE 754 Functions (BigFloat)](#ieee-754-functions-bigfloat)
  - [Decimal Conversion (BigFloat)](#decimal-conversion-bigfloat)
  - [BigFloat, Decimal, or MPF](#bigfloat-decimal-or-mpf)
- [Part IV — Rational (`Frac`)](#part-iv--rational-frac)
  - [Construction (Rational)](#construction-rational)
  - [Arithmetic (Rational)](#arithmetic-rational)
  - [Rounding (Rational)](#rounding-rational)
  - [Closest Fraction (Rational)](#closest-fraction-rational)
  - [Conversions (Rational)](#conversions-rational)
- [Part V — BigComplex (`BComplex`)](#part-v--bigcomplex-bcomplex)
  - [Construction and Text (BigComplex)](#construction-and-text-bigcomplex)
  - [Arithmetic (BigComplex)](#arithmetic-bigcomplex)
  - [Modulus and Angle (BigComplex)](#modulus-and-angle-bigcomplex)
  - [Square Root, Exponential and Logarithm (BigComplex)](#square-root-exponential-and-logarithm-bigcomplex)
  - [Power (BigComplex)](#power-bigcomplex)
  - [Circular and Hyperbolic Functions (BigComplex)](#circular-and-hyperbolic-functions-bigcomplex)
  - [Inverse Circular and Hyperbolic Functions (BigComplex)](#inverse-circular-and-hyperbolic-functions-bigcomplex)
  - [Gamma Function (BigComplex)](#gamma-function-bigcomplex)
- [Part VI — Decimal128 (`Dec128`)](#part-vi--decimal128-dec128)
  - [Construction (Decimal128)](#construction-decimal128)
  - [Arithmetic and Rounding (Decimal128)](#arithmetic-and-rounding-decimal128)
  - [Mathematical Functions (Decimal128)](#mathematical-functions-decimal128)
  - [Conversion and Queries (Decimal128)](#conversion-and-queries-decimal128)
- [Part VII — FixedPointDecimal](#part-vii--fixedpointdecimal)
  - [Construction (FixedPointDecimal)](#construction-fixedpointdecimal)
  - [Arithmetic (FixedPointDecimal)](#arithmetic-fixedpointdecimal)
  - [Recipes (FixedPointDecimal)](#recipes-fixedpointdecimal)
  - [Conversion and Queries (FixedPointDecimal)](#conversion-and-queries-fixedpointdecimal)
- [Tools](#tools)
  - [Chinese Numerals](#chinese-numerals)
  - [Expression Engine](#expression-engine)
  - [Error Handling](#error-handling)
- [Appendices](#appendices)
  - [Appendix A — Import Paths](#appendix-a--import-paths)
  - [Appendix B — Traits Implemented](#appendix-b--traits-implemented)
  - [Appendix C — Complete API Tables](#appendix-c--complete-api-tables)
  - [Appendix D — Internals](#appendix-d--internals)
  - [Appendix E — Limits and Overflow](#appendix-e--limits-and-overflow)

<!-- mdbook: end skip -->

<!-- mdbook: page file="installation.md" -->
## Installation

Decimo is a [pixi](https://pixi.sh) package on
[Mojo Forge](https://forge.mojolang.org), a package channel for Mojo. It
needs Mojo 1.3.

To start a new project with Decimo:

```bash
pixi init my-project \
    -c https://conda.modular.com/max \
    -c conda-forge \
    -c https://forge.mojolang.org
cd my-project
pixi add mojo decimo
```

For an existing project, add the Mojo Forge channel at the end of the
`channels` list in `pixi.toml`:

```toml
channels = ["https://conda.modular.com/max", "conda-forge", "https://forge.mojolang.org"]
```

Then run `pixi add decimo`, or add the dependency by hand and run
`pixi install`:

```toml
decimo = ">=0.17.0, <0.18.0"
```

Mojo Forge comes last because some of its packages have the same name as an
unrelated one on conda-forge, and pixi takes a package only from the first
channel that has it.

Older versions are in the modular-community channel,
`https://repo.prefix.dev/modular-community`, up to v0.7.0 under the name
`decimojo`.

To check that it works, save this as `hello.mojo`:

```mojo
from decimo.prelude import *


def main() raises:
    print(BInt(2) ** 100)
```

and run it:

```bash
pixi run mojo run hello.mojo
# 1267650600228229401496703205376
```

<!-- mdbook: page file="quick-start.md" -->
## Quick Start

Each block below goes inside `def main() raises:`, after
`from decimo.prelude import *`.

**Integers** never overflow. `BInt` works like Python's `int`:

```mojo
var a = BInt("12345678901234567890")
print(a * 42)             # 518518513851851851380
print(BInt(2) ** 100)     # 1267650600228229401496703205376
```

**Decimals** are exact where a binary float is not. Operators round to 28
significant digits, as Python's `decimal` does. Methods take a precision:

```mojo
print(Decimal("0.1") + Decimal("0.2"))   # 0.3
print(Decimal(1) / Decimal(3))           # 0.3333333333333333333333333333
print(Decimal(2).sqrt(precision=50))     # 50 significant digits
print(Decimal.pi(precision=30))          # 3.14159265358979323846264338328
```

**Binary floats** have any precision you choose, in bits. A tenth is not exact
in binary, at any precision:

```mojo
print(BigFloat.from_string("0.1", 100))        # 0.10000000000000000000000000000002
print(BigFloat.from_string("2", 200).sqrt())   # 200 bits of the square root of 2
```

**Fractions** are exact. `Rational` is not in the prelude, so add
`from decimo import Rational` at the top of the file:

```mojo
print(Rational(1, 3) + Rational(1, 6))   # 1/2
```

Next, read the part for the type you need: [BigInt](#part-i--bigint-bint),
[Decimal](#part-ii--decimal-bdec), [BigFloat](#part-iii--bigfloat-bflt),
[Rational](#part-iv--rational-frac), [BigComplex](#part-v--bigcomplex-bcomplex)
or [Decimal128](#part-vi--decimal128-dec128).

<!-- mdbook: page file="bigint/index.md" -->
## Part I — BigInt (`BInt`)

### Overview (BigInt)

`BigInt` (alias `BInt`) is an arbitrary-precision signed integer
type — the Mojo-native equivalent of Python's `int`. It supports
unlimited-precision integer arithmetic, bitwise operations, and number-theoretic
functions.

| Property          | Value    |
| ----------------- | -------- |
| Full name         | `BigInt` |
| Alias             | `BInt`   |
| Python equivalent | `int`    |

<!-- mdbook: page file="bigint/construction.md" -->
### Construction (BigInt)

A `BInt` can be built from an `Int`, an integer literal of any size, a
`String`, or any integral SIMD value.

#### From zero <!-- omit from toc -->

```mojo
var x = BInt()          # 0
```

#### From `Int` <!-- omit from toc -->

```mojo
var x = BInt(42)
var y = BInt(-100)
var z: BInt = 42        # Implicit conversion from Int
```

The constructor is marked `@implicit`, so Mojo can automatically convert `Int`
to `BInt` where expected.

#### From an integer literal of any size <!-- omit from toc -->

```mojo
var a: BInt = 12345678901234567890123456789012345678901234567890
var b: BInt = -340282366920938463463374607431768211457
var c = BInt(2**200)
var d = a + 99999999999999999999999  # works wherever a BInt is expected
```

A literal wider than `Int` can be written directly, with no string. Its words
are worked out at compile time, so nothing is parsed at run time and nothing
can fail. `BUInt` accepts literals the same way; a negative literal is a
compile-time error there.

#### From `String` <!-- omit from toc -->

```mojo
var a = BInt("12345678901234567890")  # Basic decimal string
var b = BInt("-98765")                 # Negative number
var c = BInt("1_000_000")             # Underscores as separators
var d = BInt("1,234,567", separator=",")  # Other separators are declared
var e = BInt("1.23e5")                # Scientific notation (= 123000)
```

See [Separators and decimal points](#separators-and-decimal-points) for
`separator` and `decimal_point`.

> [!NOTE]
> The string must represent an integer. `BInt("1.5")` raises an error. Scientific notation like `"1.23e5"` is accepted only if the result is an integer.

#### From text in another base <!-- omit from toc -->

```mojo
var a = BInt("ff", base=16)                  # 255
var b = BInt.from_string("-0x_ff", base=16)  # -255
var c = BInt.from_string("0b1010", base=0)   # 10: base 0 reads the prefix
var d = BInt.from_string("zz", base=36)      # 1295
```

With a base from 2 to 36, the text is read as Python's `int(text, base)` reads it, limited to ASCII: whitespace around the number, a sign, digits `0` to `9` and then `a` to `z` in either case, and single underscores between digits. The prefix `0x`, `0o` or `0b` may lead when it matches the base. Base 0 takes the base from the prefix and reads decimal without one; there a leading `0` is refused, so `"010"` is not quietly read as ten when octal was meant.

With a base, even base 10, only that integer syntax is read. The separator, decimal point and exponent above need `BInt(text)` without a base. The base is a keyword, because a positional `Int` after the text is a precision for `BigFloat` and `BigDecimal`.

#### From `Scalar` (any integral SIMD type) <!-- omit from toc -->

```mojo
var x = BInt(UInt32(42))
var y = BInt(Int64(-5))
var z: BInt = UInt32(99)     # Implicit conversion
```

Accepts any integral scalar type (`Int8` through `Int256`, `UInt8` through
`UInt256`, etc.).

#### Summary of constructors <!-- omit from toc -->

| Constructor                        | Description                            |
| ---------------------------------- | -------------------------------------- |
| `BInt()`                           | Zero                                   |
| `BInt(value: IntLiteral)`          | From a literal of any size (implicit)  |
| `BInt(value: String)`              | From decimal string (raises)           |
| `BInt(value, base=b)`              | From text in base 2-36, or 0 (raises)  |
| `BInt(value: Scalar)`              | From any integral scalar (implicit)    |
| `BInt.from_integral_scalar(value)` | From any integral scalar type          |
| `BInt.from_string(value)`          | Explicit factory from string (raises)  |
| `BInt.from_string(value, base=b)`  | From text in base 2-36, or 0 (raises)  |
| `BInt.from_biguint(value, sign)`   | From a base-10^18 magnitude and a sign |

Constructors that skip validation are in
[Appendix D](#appendix-d--internals).

<!-- mdbook: page file="bigint/operators.md" -->
### Operators (BigInt)

The operators of `BInt`: arithmetic, comparison, bitwise and shift.
[Division](#division-bigint) has its own page.

#### Arithmetic

##### Binary operators <!-- omit from toc -->

| Expression        | Description                       | Raises?            |
| ----------------- | --------------------------------- | ------------------ |
| `a + b`           | Addition                          | No                 |
| `a - b`           | Subtraction                       | No                 |
| `a * b`           | Multiplication                    | No                 |
| `a / b`           | Truncating division (toward zero) | Yes (zero div)     |
| `a // b`          | Floor division (rounds toward −∞) | Yes (zero div)     |
| `a % b`           | Floor modulo (Python semantics)   | Yes (zero div)     |
| `a.__divmod__(b)` | Floor quotient and remainder      | Yes (zero div)     |
| `a ** b`          | Exponentiation                    | Yes (negative exp) |

##### Unary operators <!-- omit from toc -->

| Expression | Description                               |
| ---------- | ----------------------------------------- |
| `-a`       | Negation                                  |
| `+a`       | Unary plus (returns copy)                 |
| `abs(a)`   | Absolute value                            |
| `if a:`    | Nonzero test (`Bool(a)` is not supported) |
| `~a`       | Bitwise NOT (two's complement)            |

##### In-place operators <!-- omit from toc -->

`+=`, `-=`, `*=`, `//=`, `%=`, `<<=`, `>>=` are all supported and perform true
in-place mutation to reduce memory allocation.

```mojo
var a = BInt("12345678901234567890")
var b = BInt(12345)
print(a + b)   # 12345678901234580235
print(a - b)   # 12345678901234555545
print(a * b)   # 152407406035740740602050
print(a // b)  # 1000054994024671
print(a % b)   # 4395
print(BInt(2) ** 10)  # 1024
```

#### Comparison

All six comparison operators (`==`, `!=`, `>`, `>=`, `<`, `<=`) are supported.
Each accepts both `BInt` and `Int` as the right operand.

```mojo
var a = BInt("12345678901234567890")
print(a > 1000)        # True
print(a == BInt("12345678901234567890"))  # True
print(a != 0)          # True
```

Additional methods:

```mojo
a.compare(b)              # Returns Int8: 1, 0, or -1
a.compare_magnitudes(b)   # Compares |a| vs |b|
```

#### Bitwise

All bitwise operations follow **Python's two's complement semantics** for
negative numbers.

| Operator | Description                   |
| -------- | ----------------------------- |
| `a & b`  | Bitwise AND                   |
| `a \| b` | Bitwise OR                    |
| `a ^ b`  | Bitwise XOR                   |
| `~a`     | Bitwise NOT: `~x == -(x + 1)` |

Each accepts both `BInt` and `Int` as the right operand. In-place variants
(`&=`, `|=`, `^=`) are also available.

```mojo
var a = BInt(0b1100)
var b = BInt(0b1010)
print(a & b)   # 8   (0b1000)
print(a | b)   # 14  (0b1110)
print(a ^ b)   # 6   (0b0110)
print(~a)      # -13

# Negative numbers use two's complement:
print(BInt(-1) & BInt(255))  # 255
```

Single bits can be read and changed by index, counting from 0 at the lowest
bit. The changing methods return a new value:

```mojo
var x = BInt(10)            # 0b1010
print(x.test_bit(1))        # True
print(x.set_bit(0))         # 11  (0b1011)
print(x.clear_bit(1))       # 8   (0b1000)
print(x.flip_bit(3))        # 2   (0b0010)
print(BInt(40).trailing_zeros())  # 3: 40 = 0b101000
```

#### Shift

Shifting a `BInt` moves its bits. The result never overflows, because a
`BInt` grows as needed.

| Operator | Description                          |
| -------- | ------------------------------------ |
| `a << n` | Left shift (multiply by `2**n`)      |
| `a >> n` | Right shift (floor divide by `2**n`) |

```mojo
var x = BInt(1)
print(x << 100)         # 1267650600228229401496703205376 (= 2^100)
print(BInt(1024) >> 5)  # 32
```

<!-- mdbook: page file="bigint/division.md" -->
### Division (BigInt)

BigInt supports two division conventions:

| Name              | Operator / Method                               | Quotient    | Python equivalent |
| ----------------- | ----------------------------------------------- | ----------- | ----------------- |
| Floor division    | `//`, `%`, `.__divmod__()`                      | Toward −∞   | `//`, `%`         |
| Truncate division | `/`, `.truncate_divide()`, `.truncate_modulo()` | Toward zero | C/Java `/`, `%`   |

`/` on a `BInt` is integer division, not a promotion to a decimal type. It
follows Mojo's own `Int`, where `Int(7) / Int(-2)` is `-3`: the quotient stays
in the type and rounds toward zero. So `/` is not the same as `//`: they
differ when the signs differ and the division is not exact.

The difference matters for negative operands:

```mojo
var a = BInt(7)
var b = BInt(-2)

# Floor division (Python semantics)
print(a // b)                    # -4
print(a % b)                     # -1

# Truncate division (C/Java semantics)
print(a / b)                     # -3
print(a.truncate_divide(b))      # -3
print(a.truncate_modulo(b))      #  1
```

Named methods exist for the floor forms too, and for rounding the quotient up:

```mojo
print(BInt(-7).floor_modulo(BInt(2)))   # 1, same as %
print(BInt(7).ceil_divide(BInt(2)))     # 4
print(BInt(-7).ceil_divide(BInt(2)))    # -3
```

<!-- mdbook: page file="bigint/math.md" -->
### Math and Number Theory (BigInt)

Powers, roots and number theory for `BInt`.

#### Mathematical Functions

##### Exponentiation <!-- omit from toc -->

```mojo
print(BInt(2).power(100))    # 2^100
print(BInt(2) ** 100)         # Same via ** operator
```

Both `power(exponent: Int)` and `power(exponent: BigInt)` are supported. The
exponent must be non-negative.

##### Integer square root <!-- omit from toc -->

```mojo
var x = BInt("100000000000000000000")
print(x.sqrt())    # 10000000000 (largest y such that y² ≤ x)
print(x.isqrt())   # Same as sqrt()
```

Raises if the value is negative. Three related methods:

```mojo
var r = BInt(30).sqrt_rem()          # (5, 5): 30 = 5*5 + 5
print(BInt(49).is_perfect_square())  # True
var p = BInt(1024).perfect_power()   # (2, 10): 1024 = 2**10
```

`perfect_power()` returns the largest exponent it can, and `(x, 1)` when there
is none above one.

##### Combinatorics <!-- omit from toc -->

```mojo
print(BInt(20).factorial())         # 2432902008176640000
print(BInt(9).double_factorial())   # 945 = 9*7*5*3*1
print(BInt(10).binomial(3))         # 120 ways to choose 3 of 10
print(BInt(10).permutation(3))      # 720 ordered choices of 3 of 10
print(BInt(100).fibonacci())        # 354224848179261915075
print(BInt(10).lucas())             # 123
```

#### Number Theory

`gcd`, `lcm`, `extended_gcd`, `mod_pow`, `mod_inverse`, `jacobi`, `legendre`,
`kronecker` and `sqrt_mod` are both methods and free functions. The rest of
this section is free functions only. Import them from `decimo`:

```mojo
from decimo import gcd, lcm, extended_gcd, mod_pow, mod_inverse
```

##### GCD — Greatest Common Divisor <!-- omit from toc -->

```mojo
var a = BInt(48)
var b = BInt(18)
print(a.gcd(b))      # 6
print(gcd(a, b))      # 6 (free function)
```

##### LCM — Least Common Multiple <!-- omit from toc -->

```mojo
print(BInt(12).lcm(BInt(18)))    # 36
print(lcm(BInt(12), BInt(18)))   # 36
```

##### Extended GCD <!-- omit from toc -->

Returns `(g, x, y)` such that `a*x + b*y = g`:

```mojo
var result = BInt(35).extended_gcd(BInt(15))
# result = (5, 1, -2)   — since 35×1 + 15×(−2) = 5
```

##### Modular Exponentiation <!-- omit from toc -->

Computes `base**exp % m` without computing the full power:

```mojo
print(BInt(2).mod_pow(BInt(100), BInt(1000000007)))
print(mod_pow(BInt(2), BInt(100), BInt(1000000007)))  # free function
```

##### Modular Inverse <!-- omit from toc -->

Finds `x` such that `a * x % m == 1`:

```mojo
print(BInt(3).mod_inverse(BInt(7)))      # 5 (since 3×5 = 15 ≡ 1 mod 7)
print(mod_inverse(BInt(3), BInt(7)))      # 5
```

##### Modular square roots and symbols <!-- omit from toc -->

```mojo
from decimo import jacobi, kronecker, legendre, sqrt_mod

var s = sqrt_mod(BInt(2), BInt(7))   # Optional: 3, since 3*3 = 9 = 2 mod 7
print(s.value())                     # 3
print(legendre(BInt(2), BInt(7)))    # 1: 2 is a square modulo the prime 7
print(jacobi(BInt(2), BInt(15)))     # 1
print(kronecker(BInt(2), BInt(15)))  # 1
```

`sqrt_mod` returns nothing when there is no square root. `sqrt_mod` and
`legendre` need a prime modulus; this is not checked.

##### Chinese remainder theorem <!-- omit from toc -->

`crt(residues, moduli)` finds `x` that leaves the same remainder as
`residues[i]` when divided by `moduli[i]`, for every `i`. It returns `(x, m)`, where `m` is the least common multiple of the moduli,
or nothing when there is no solution. The moduli need not be coprime.

```mojo
from decimo import crt

var residues: List[BInt] = [BInt(2), BInt(3)]
var moduli: List[BInt] = [BInt(3), BInt(5)]
var c = crt(residues, moduli)
print(c.value()[0], c.value()[1])    # 8 15
```

##### Primes <!-- omit from toc -->

```mojo
from decimo import is_prime, next_prime, prev_prime, primes_below

print(is_prime(BInt(2) ** 127 - 1))  # True
print(next_prime(BInt(100)))         # 101
print(prev_prime(BInt(100)))         # 97
print(primes_below(30))              # [2, 3, 5, 7, 11, 13, 17, 19, 23, 29]
```

##### Factorization and divisors <!-- omit from toc -->

```mojo
from decimo import factor, divisors, divisor_count, divisor_sum
from decimo import euler_phi, moebius, multiplicative_order

var f = factor(BInt(360))
print(f)                                      # 2^3 * 3^2 * 5
print(f.primes[0], f.powers[0])               # 2 3
print(divisors(BInt(12)))                     # [1, 2, 3, 4, 6, 12]
print(divisor_count(BInt(360)))               # 24
print(divisor_sum(BInt(12)))                  # 28
print(euler_phi(BInt(36)))                    # 12
print(moebius(BInt(30)))                      # -1
print(multiplicative_order(BInt(2), BInt(7))) # 3: 2**3 = 8 = 1 mod 7
```

`factor` returns a `Factorization`: the lists `primes` and `powers`, and a
`cofactor` it could not split. Factoring is hard for very large numbers, so
each of these functions takes an optional `budget`, the work it may spend.
When the budget runs out, `factor` returns what it found: `f.is_complete()` is
`False` and the `cofactor` holds the unfactored part. The other functions
raise `ValueError` instead.

##### Random numbers <!-- omit from toc -->

*To be in v0.18.0:* <!-- [forthcoming] --> `random_bits()`, `random_below()` and `RandomState`.

```mojo
print(BInt.random_bits(100))              # 0 to 2**100 - 1
print(BInt.random_below(BInt(10) ** 30))  # 0 to 10**30 - 1
```

Each number in the range is as likely as the others. These two start from the
random source of the system each time. For many numbers, or for the same
numbers each time, make a `RandomState`:

```mojo
from decimo import RandomState

var rng = RandomState(seed=42)
print(rng.random_bits(100))               # 480414542213658163576161879830
print(rng.random_below(BInt(10) ** 30))   # the next one
```

Without a seed, `RandomState()` starts from the random source of the system.

Do not use any of them for keys or passwords. The generator is xoshiro256**,
which is good for tests and simulations, but its numbers can be predicted.

<!-- mdbook: page file="bigint/conversion.md" -->
### Conversion and Queries (BigInt)

Turning a `BInt` into text and other types, asking about its value, and
the ready-made constants.

#### Conversion and Output

##### String conversions <!-- omit from toc -->

| Method                             | Example output      |
| ---------------------------------- | ------------------- |
| `String(x)`                        | `"12345"`           |
| `repr(x)`                          | `'BigInt("12345")'` |
| `x.to_string_with_separators("_")` | `"1_234_567"`       |
| `x.to_string_with_separators(",")` | `"1,234,567"`       |
| `x.to_hex_string()`                | `"0x1a2b3c"`        |
| `x.to_binary_string()`             | `"0b110101"`        |
| `x.to_octal_string()`              | `"0o17"`            |
| `x.to_string_in_base(36)`          | `"zz"`              |
| `x.to_string(line_width=20)`       | Multi-line output   |
| `x.to_chinese()`                   | `"十五"`            |

##### Numeric conversions <!-- omit from toc -->

| Method           | Description                                       |
| ---------------- | ------------------------------------------------- |
| `Int(x)`         | Convert to `Int` (raises if exceeds 64-bit range) |
| `Float64(x)`     | Convert to `Float64` (may lose precision)         |
| `x.to_biguint()` | Convert the magnitude to `BigUInt` (base-10^18)   |

```mojo
var x = BInt("123456789012345678901234567890")
print(x.to_string_with_separators())  # 123_456_789_012_345_678_901_234_567_890
print(x.to_hex_string())              # 0x...
```

`to_string_in_base(base)` writes any base from 2 to 36, lower case, with a `-` for a negative number and no prefix, so `BInt.from_string(text, base=base)` reads it back. `to_hex_string()`, `to_octal_string()` and `to_binary_string()` add the prefix, as Python's `hex()`, `oct()` and `bin()` do.

##### Bytes <!-- omit from toc -->

*To be in v0.18.0:* <!-- [forthcoming] --> `to_bytes()` and `from_bytes()`.

`to_bytes()` gives the bytes of a number as a `List[UInt8]`, and
`BInt.from_bytes()` reads them back. They work as the methods of Python's `int`
do:

```mojo
var x = BInt(1000)
print(x.to_bytes(4))                        # [0, 0, 3, 232]
print(x.to_bytes(4, little_endian=True))    # [232, 3, 0, 0]
print(BInt.from_bytes(x.to_bytes(4)))       # 1000
```

The most significant byte comes first unless `little_endian=True`. Without a
length, `to_bytes()` returns as few bytes as hold the number, but at least one.
A number that does not fit in the length raises `OverflowError`.

A negative number needs `signed=True` in both directions, for two's complement:

```mojo
var bytes = BInt(-200).to_bytes(2, signed=True)
print(bytes)                                # [255, 56]
print(BInt.from_bytes(bytes, signed=True))  # -200
print(BInt.from_bytes(bytes))               # 65336
```

##### Chinese numerals <!-- omit from toc -->

`to_chinese()` writes the number in Chinese numerals; see
[Chinese Numerals](#chinese-numerals) for the reading rules and the available
styles.

```mojo
print(BInt(15).to_chinese())          # 十五
print(BInt("123456789").to_chinese()) # 一亿二千三百四十五万六千七百八十九
```

#### Query Methods

These methods answer questions about a `BInt` without changing it.

| Method                 | Return | Description                           |
| ---------------------- | ------ | ------------------------------------- |
| `x.is_zero()`          | `Bool` | `True` if value is 0                  |
| `x.is_negative()`      | `Bool` | `True` if value < 0                   |
| `x.is_positive()`      | `Bool` | `True` if value > 0                   |
| `x.is_one()`           | `Bool` | `True` if value is 1                  |
| `x.is_integer()`       | `Bool` | Always `True`, as in Python           |
| `x.signum()`           | `BInt` | 1, -1, or 0 for zero                  |
| `x.bit_length()`       | `Int`  | Number of bits in the magnitude       |
| `x.bit_count()`        | `Int`  | Population count (number of set bits) |
| `x.number_of_words()`  | `Int`  | Number of `UInt64` words              |
| `x.number_of_digits()` | `Int`  | Number of decimal digits              |

```mojo
var x = BInt(13)
print(x.bit_length())       # 4  (13 = 0b1101)
print(x.bit_count())        # 3  (three 1-bits)
print(x.number_of_digits()) # 2
print(x.is_positive())      # True
```

*To be in v0.18.0:* <!-- [forthcoming] --> `is_integer()`, `signum()`, `as_integer_ratio()`
and `clamp()`. `x.as_integer_ratio()` is the pair of `x` and one, as in Python.
`x.clamp(lower, upper)` is `x` limited to an interval, and raises `ValueError`
if `lower` is above `upper`:

```mojo
print(BInt(13).clamp(0, 10))   # 10
print(BInt(-13).signum())      # -1
```

#### Constants and Factory Methods

Shortcuts for the `BInt` values you need most often.

| Method / Constant      | Value                                                     |
| ---------------------- | --------------------------------------------------------- |
| `BInt.zero()`          | 0                                                         |
| `BInt.one()`           | 1                                                         |
| `BInt.negative_one()`  | −1                                                        |
| `BigInt.ZERO`          | 0 (comptime; use `materialize[BigInt.ZERO]()` at runtime) |
| `BigInt.ONE`           | 1 (comptime; use `materialize[BigInt.ONE]()` at runtime)  |
| `BigInt.BITS_PER_WORD` | 64                                                        |

<!-- mdbook: page file="decimal/index.md" -->
## Part II — Decimal (`BDec`)

### Overview (Decimal)

`Decimal` is an arbitrary-precision decimal type — the Mojo-native equivalent of
Python's `decimal.Decimal`. It can represent numbers with unlimited digits and
decimal places, making it suitable for financial modeling, scientific computing,
and applications where floating-point errors are unacceptable.

| Property          | Value                 |
| ----------------- | --------------------- |
| Name              | `Decimal`             |
| Aliases           | `BigDecimal`, `BDec`  |
| Default precision | 28 significant digits |
| Python equivalent | `decimal.Decimal`     |

`Decimal`, `BigDecimal`, and `BDec` are all the same type. We recommend
`Decimal` for consistency with Python's `decimal.Decimal`.

<!-- mdbook: page file="decimal/precision.md" -->
### How Precision Works (Decimal)

A `Decimal` holds any number of digits, but most operations round their
result. This page says when they round and to how many digits.

- The default precision is **28** significant digits, matching Python's
  `decimal` module.
- **Operators** `+` `-` `*` `+=` `-=` `*=` (and reflected `__radd__` /
  `__rsub__` / `__rmul__`) round their result HALF_EVEN to the default precision
  (28 significant digits), matching Python `decimal.Decimal` default-context
  arithmetic.
- **Methods** `.add(other)` / `.subtract(other)` / `.multiply(other)` (and the
  in-place variants `.add_inplace(other)` / `.subtract_inplace(other)` /
  `.multiply_inplace(other)`) take an optional `precision: Int = 0` argument.
  The default `precision=0` returns the **exact, unrounded** result; passing
  `precision > 0` rounds HALF_EVEN to that many significant digits.
- **Division** and **mathematical functions** (`sqrt`, `ln`, `exp`, etc.) accept
  an optional `precision` parameter specifying the number of
  **significant digits** in the result.

```mojo
var a = Decimal("999999999999999999999999999999")  # 30 nines
var b = Decimal("1")

# Operators round to 28 digits (matches Python decimal default context)
print(a + b)             # 1.000000000000000000000000000E+30

# Methods at precision=0 (default) are exact
print(a.add(b))          # 1000000000000000000000000000000

# Methods accept an explicit precision
print(a.add(b, 50))      # 1000000000000000000000000000000 (exact, fits)
print(a.multiply(a, 40)) # 40-significant-digit rounded product
```

```mojo
var x = Decimal("2")
print(x.sqrt())                # 28 significant digits (default)
print(x.sqrt(precision=100))   # 100 significant digits
print(x.sqrt(precision=1000))  # 1000 significant digits
```

The exponent is an `Int`, so a `Decimal` cannot be arbitrarily large or small.
The limit is about `10^±2305843009213693951`. See
[Appendix E](#appendix-e--limits-and-overflow).

> [!NOTE]
> The default precision of 28 will be configurable globally in a
> future version when Mojo supports global variables.

<!-- mdbook: page file="decimal/construction.md" -->
### Construction (Decimal)

Decimal can be constructed from various types of input using the `Decimal()`
constructor or factory methods. Among these, the most common way is from a
**string representation** of the decimal number, which is the most accurate way
to create a Decimal without any precision loss.

#### From `String` (Decimal) <!-- omit from toc -->

It is highly recommended to construct `Decimal` from a string. Please consider
using this method whenever possible.

```mojo
var a = Decimal("123456789.123456789")  # Basic decimal string
var b = Decimal("1.23E+10")             # Scientific notation
var c = Decimal("-0.000001")            # Negative
var d = Decimal("1_000_000.50")         # Underscores between digits
```

#### Separators and decimal points <!-- omit from toc -->

`"1,5"` is fifteen in one country and one and a half in another, so a comma
raises `ValueError` unless you say what it means.

*To be in v0.18.0:* <!-- [forthcoming] --> `separator` and `decimal_point`.

```mojo
print(Decimal("1,234.56", separator=","))                     # 1234.56
print(Decimal("1.234,56", separator=".", decimal_point=","))  # 1234.56
print(Decimal("1,5", decimal_point=","))                      # 1.5
print(Decimal("1 234.5", separator=" "))                      # 1234.5
```

- Each is one character, such as `,`, `.`, `'`, a space or a narrow space. It
  cannot be a letter, a digit, a sign or `/`.
- A separator stands between two digits. The size of the groups is not
  checked, as `12,34,567` is usual in India. So `Decimal("1,5", separator=",")`
  is 15.
- A comma or a point as the separator cannot stand after the decimal point.
  `1,234.56` with `separator="."` and `decimal_point=","` raises and is not read
  as 1.23456.
- A single underscore between two digits, as in `1_000`, needs no declaration.
- Whitespace around the number is ignored.

The other types with a constructor from text follow the same rules, except
`BigComplex`, which reads only the syntax of Python's `complex()`. The two
characters have to differ, so an integer with points needs both arguments:
`BInt("1.234", separator=".", decimal_point=",")`. `from_string(text)` has
neither argument.

#### From zero (Decimal) <!-- omit from toc -->

```mojo
var x = Decimal("0")  # Explicitly from string
var y = Decimal()    # Default constructor creates zero, same as Decimal("0")
```

#### From `Int` or an integer literal (Decimal) <!-- omit from toc -->

```mojo
var x = Decimal(42)     # From Int
var y: Decimal = 100    # From an integer literal
var z: Decimal = 123456789012345678901234567890  # Wider than Int, still exact
var w = Decimal(2**200)  # Worked out exactly at compile time
```

An integer literal of any size is exact, as `decimal.Decimal(int)` is in
Python. A run-time `Int` is 64 bits, so `Decimal(n << 100)` for an `Int` `n`
has already lost its high bits before `Decimal` sees it.

#### From integral scalars <!-- omit from toc -->

```mojo
var x = Decimal(Int64(123456789))
var y = Decimal(UInt128(99999999999999))
```

Works with all integral SIMD types.
**Floating-point scalars are rejected at compile time** — use
`from_float_scalar()` instead.

#### From `BigInt` (Decimal) <!-- omit from toc -->

A `BigInt` converts exactly, and implicitly, so it can be passed wherever a
`Decimal` is expected:

```mojo
var d: Decimal = BInt(2) ** 100
print(d)   # 1267650600228229401496703205376
```

#### From floating-point — `from_float_scalar()` <!-- omit from toc -->

`from_float_scalar()` reads the bits of the float and returns the value the
float actually holds, not the literal that was written to produce it:
`from_float_scalar(0.1)` is
0.1000000000000000055511151231257827021181583404541015625, which is what
`decimal.Decimal(0.1)` gives as well.

Note that not all decimal numbers can be represented exactly as binary
floating-point. You may lose precision without awareness.

`Decimal()` does not take a float, so that a float's rounding error never
slips in unnoticed. Use `from_float_scalar()` instead. It takes any float
width: `Float16`, `BFloat16`, `Float32`, `Float64` and the 8-bit formats, as
each of them widens to `Float64` exactly.

Consider never using `Decimal.from_float_scalar()` in performance-sensitive
code, but use string construction instead.

```mojo
var x = Decimal.from_float_scalar(3.14159)
var y = Decimal.from_float_scalar(Float32(2.71828))
```

`from_float()` is the former name and still works, forwarding unchanged. It is
deprecated in favour of `from_float_scalar()`, which lines up with
`from_integral_scalar()`.

#### From Python — `from_python_decimal()` <!-- omit from toc -->

You can always safely construct a `Decimal` from a Python `decimal.Decimal`
using the `from_python_decimal()` method without worrying about precision loss.

```mojo
from std.python import Python

var decimal = Python.import_module("decimal")
var py_dec = decimal.Decimal("123.456")

var a = Decimal.from_python_decimal(py_dec)
var b = Decimal(py=py_dec)  # Alternative keyword-only syntax
```

#### From a fraction — `from_fraction()` <!-- omit from toc -->

`from_fraction(numerator, denominator, precision, rounding_mode)` divides two
`BigInt`s and rounds once, to `precision` significant digits (28 by default).
It gives what `Decimal(n) / Decimal(d)` gives in Python, and an exact quotient
has no padding zeros:

```mojo
print(Decimal.from_fraction(BigInt(1), BigInt(3)))      # 0.3333333333333333333333333333
print(Decimal.from_fraction(BigInt(1), BigInt(2)))      # 0.5
print(Decimal.from_fraction(BigInt(-2), BigInt(3), 5, ROUND_DOWN))  # -0.66666
```

`Rational.to_bigdecimal()` is the same conversion for a `Rational`.

#### Summary of Decimal constructors <!-- omit from toc -->

| Constructor                           | Description                         |
| ------------------------------------- | ----------------------------------- |
| `Decimal()`                           | Zero                                |
| `Decimal(value: IntLiteral)`          | From a literal of any size          |
| `Decimal(value: BigInt)`              | From `BigInt`, exact (implicit)     |
| `Decimal(value: String)`              | From string (raises)                |
| `Decimal(value: Scalar)`              | From any integral scalar (implicit) |
| `Decimal(py=py_obj)`                  | From Python `Decimal` (raises)      |
| `Decimal.from_integral_scalar(value)` | From any integral scalar type       |
| `Decimal.from_float_scalar(value)`    | From any float scalar (raises)      |
| `Decimal.from_float(value)`           | Deprecated alias of the above       |
| `Decimal.from_fraction(n, d)`         | `n / d`, rounded once (raises)      |
| `Decimal.from_string(value)`          | Explicit factory from string        |
| `Decimal.from_python_decimal(py_obj)` | From Python `Decimal` (raises)      |

Constructors that skip validation are in
[Appendix D](#appendix-d--internals).

<!-- mdbook: page file="decimal/arithmetic.md" -->
### Arithmetic (Decimal)

The operators `+`, `-` and `*` round their result HALF_EVEN to 28 significant
digits, as Python's `decimal` default context does. Use `.add()`, `.subtract()`
and `.multiply()` for the exact, unrounded result; see
[How Precision Works](#how-precision-works-decimal).

| Expression        | Description                           | Result               |
| ----------------- | ------------------------------------- | -------------------- |
| `a + b`           | Addition                              | Rounded to 28 digits |
| `a - b`           | Subtraction                           | Rounded to 28 digits |
| `a * b`           | Multiplication                        | Rounded to 28 digits |
| `a / b`           | True division (default precision=28)  | Rounded to precision |
| `a // b`          | Truncated division (toward zero)      | Integer part         |
| `a % b`           | Truncated modulo                      | —                    |
| `a ** b`          | Exponentiation (default precision=28) | Rounded to precision |
| `a.__divmod__(b)` | Returns `(a // b, a % b)`             | —                    |

Built-in integral types are **implicitly converted** when used in arithmetic:

```mojo
var c = Decimal("3.14") + 1        # Int → Decimal
var d = Decimal("100") * UInt(8)   # UInt → Decimal
```

In-place operators (`+=`, `-=`, `*=`) perform true in-place mutation for reduced
allocation.

```mojo
var a = Decimal("123456789.123456789")
var b = Decimal("1234.56789")
print(a + b)   # 123458023.691346789
print(a - b)   # 123455554.555566789
print(a * b)   # 152415787654.32099750190521
```

#### Result exponents (`Decimal` and `Dec128`)

decimo follows the **preferred-exponent** rules from IEEE 754-2008 §3.3
and the IBM General Decimal Arithmetic specification §4.1. Concretely:

- For `add`/`subtract`, the result exponent is `min(exp(a), exp(b))`.
- For `multiply`, the result exponent is `exp(a) + exp(b)` — even when the
  numerical value is zero. So `Decimal("123.45") * Decimal("0")` prints as
  `"0.00"`, not `"0"`, because both operands' scales are preserved in the
  product's scale (`-2 + 0 = -2`).
- For `divide`, the **ideal** exponent is `exp(a) - exp(b)`. The result
  exponent is the ideal one when the quotient is exact at that scale
  (`Decimal("10.5") / Decimal("2.5")` prints as `"4.2"`, not `"4.20"`), and
  otherwise the smallest exponent that still represents the exact value
  (`Decimal("123.45") / Decimal("-2")` prints as `"-61.725"`).
- The sign of zero is preserved (`Decimal("-0.00")` round-trips to
  `"-0.00"`).

This matches Python's `decimal.Decimal`, `System.Decimal` (.NET BCL,
both C# and VB.NET), and the GDA reference. It differs from
`rust_decimal`, which always pads multiplication-by-zero to the maximum
scale of the operands and pads exact divide quotients with trailing
zeros to the operand-scale difference. If you need rust_decimal-style
output, call `.quantize(...)` or `.normalize()` explicitly.

<!-- mdbook: page file="decimal/division.md" -->
### Division (Decimal)

Division is the primary operation where precision matters. Decimo provides
several variants:

#### `true_divide()` — recommended for decimal division <!-- omit from toc -->

```mojo
var a = Decimal("1")
var b = Decimal("3")
print(a.true_divide(b))                # 0.3333333333333333333333333333 (28 digits)
print(a.true_divide(b, precision=50))  # 50 significant digits
print(a.true_divide(b, precision=200)) # 200 significant digits
```

#### Operator `/` — true division with default precision <!-- omit from toc -->

```mojo
var result = a / b  # Same as a.true_divide(b, precision=28)
```

#### Operator `//` — truncated (integer) division <!-- omit from toc -->

```mojo
print(Decimal("7") // Decimal("4"))    # 1
print(Decimal("-7") // Decimal("4"))   # -1  (toward zero)
```

<!-- mdbook: page file="decimal/comparison.md" -->
### Comparison (Decimal)

All six comparison operators are supported:

```mojo
var a = Decimal("123.456")
var b = Decimal("123.4560")  # Same value, different scale
print(a == b)  # True (comparison by value)
print(a > 100) # True (Int implicitly converted)
```

Additional methods:

```mojo
a.compare(b)           # Returns Int8: 1, 0, or -1
a.compare_absolute(b)  # Compares |a| vs |b|
a.max(b)               # Returns the larger value
a.min(b)               # Returns the smaller value
a.clamp(lower, upper)  # Returns a limited to [lower, upper]
```

*To be in v0.18.0:* <!-- [forthcoming] --> `clamp()` and `is_close()`.

`a.is_close(b)` tells whether two values are nearly equal, by the rule of
Python's `math.isclose()`. The difference may be up to `rel_tol` times the
larger magnitude, or up to `abs_tol` if that is more:

```mojo
var third = Decimal(1) / 3
print((third * 3) == 1)                                       # False
print((third * 3).is_close(1))                                # True
print(Decimal("1.01").is_close(1, rel_tol=Decimal("0.001")))  # False
print(Decimal("1E-20").is_close(0))                           # False
print(Decimal("1E-20").is_close(0, abs_tol=Decimal("1E-9")))  # True
```

The defaults are `rel_tol=1E-9` and `abs_tol=0`, also as in Python. Give an
`abs_tol` if one of the values may be zero, as in the last two lines.

<!-- mdbook: page file="decimal/rounding.md" -->
### Rounding and Formatting (Decimal)

#### `round()` — round to decimal places <!-- omit from toc -->

```mojo
var x = Decimal("123.456")
print(x.round(2))                       # 123.46 (ROUND_HALF_EVEN)
print(x.round(1))                       # 123.5
print(x.round(0))                       # 123
print(x.round(-1))                      # 1.2E+2
print(x.round(2, ROUND_DOWN))           # 123.45
print(x.round(2, ROUND_UP))            # 123.46
```

Also works with `round()` builtin:

```mojo
print(round(Decimal("123.456"), 2))  # 123.46
```

#### `quantize()` — match scale of another decimal <!-- omit from toc -->

Adjusts the scale (number of decimal places) to match the scale of `exp`. The
actual value of `exp` is ignored — only its scale matters.

```mojo
var x = Decimal("1.2345")
print(x.quantize(Decimal("0.01")))   # 1.23 (2 decimal places)
print(x.quantize(Decimal("0.1")))    # 1.2  (1 decimal place)
print(x.quantize(Decimal("1")))      # 1    (0 decimal places)

# Currency formatting:
var price = Decimal("19.999")
print(price.quantize(Decimal("0.01")))  # 20.00
```

#### `normalize()` — remove trailing zeros <!-- omit from toc -->

```mojo
print(Decimal("1.2345000").normalize())  # 1.2345
```

#### `to_integral_value()` — round to a whole number <!-- omit from toc -->

The same as Python's `to_integral_value()`. It rounds half to even unless you
pass a mode, and a value with no digits after the point keeps its exponent:

```mojo
print(Decimal("2.5").to_integral_value())             # 2
print(Decimal("2.5").to_integral_value(ROUND_HALF_UP))  # 3
print(Decimal("1E+2").to_integral_value())            # 1E+2
```

`to_integral_exact()` gives the same value. In Python the two differ only in
the flags they set, and `Decimal` has no flags.

#### `__ceil__`, `__floor__`, `__trunc__` <!-- omit from toc -->

```mojo
print(Decimal("1.1").__ceil__())    # 2
print(Decimal("1.9").__floor__())   # 1
print(Decimal("-1.9").__trunc__())  # -1
```

#### RoundingMode

Every type in decimo that rounds uses the same seven modes. `RoundingMode` is
an `enum`, and each mode also has the name that Python's `decimal` gives it.

| Case         | Constant          | Description                             |
| ------------ | ----------------- | --------------------------------------- |
| `.down`      | `ROUND_DOWN`      | Truncate toward zero                    |
| `.up`        | `ROUND_UP`        | Round away from zero                    |
| `.half_up`   | `ROUND_HALF_UP`   | Round half away from zero (traditional) |
| `.half_down` | `ROUND_HALF_DOWN` | Round half toward zero                  |
| `.half_even` | `ROUND_HALF_EVEN` | Banker's rounding (default)             |
| `.ceiling`   | `ROUND_CEILING`   | Round toward +∞                         |
| `.floor`     | `ROUND_FLOOR`     | Round toward −∞                         |

`RoundingMode.down`, `RoundingMode.ROUND_DOWN` and `ROUND_DOWN` are the same
value. The short form `.down` works where the type is known, as in an argument.
`RoundingMode` and the constants are in the prelude.

```mojo
var x = Decimal("2.5")
print(x.round(0, ROUND_HALF_UP))    # 3
print(x.round(0, ROUND_HALF_EVEN))  # 2  (banker's rounding)
print(x.round(0, ROUND_DOWN))       # 2
print(x.round(0, ROUND_UP))         # 3
print(x.round(0, ROUND_CEILING))    # 3
print(x.round(0, ROUND_FLOOR))      # 2
print(x.round(0, .half_up))         # 3
```

A mode can be matched. The compiler warns when a case is missing.

```mojo
from decimo.prelude import *


def rounds_to_nearest(mode: RoundingMode) -> Bool:
    match mode:
        case .half_up | .half_down | .half_even:
            return True
        case .up | .down | .ceiling | .floor:
            return False


def main():
    print(rounds_to_nearest(.half_even))  # True
```

<!-- mdbook: page file="decimal/roots-and-powers.md" -->
### Roots and Powers (Decimal)

All mathematical functions accept an optional `precision` parameter
(default=28).

#### Square root <!-- omit from toc -->

```mojo
print(Decimal("2").sqrt())               # 1.414213562373095048801688724
print(Decimal("2").sqrt(precision=100))  # 100 significant digits
```

#### Cube root <!-- omit from toc -->

```mojo
print(Decimal("27").cbrt())  # 3.000000000000000000000000000
print(Decimal("2").cbrt(precision=50))
```

#### Nth root <!-- omit from toc -->

```mojo
print(Decimal("256").root(Decimal("8")))    # 2
print(Decimal("100").root(Decimal("3")))    # 4.641588833612778892...
```

#### Power / exponentiation <!-- omit from toc -->

```mojo
print(Decimal("2").power(exponent=Decimal("10")))                 # 1024
print(Decimal("2").power(exponent=Decimal("0.5"), precision=50))  # sqrt(2) to 50 digits
print(Decimal("2") ** 10)                                         # 1024
```

#### Factorial <!-- omit from toc -->

The factorial of a whole `Decimal` is exact by default. With a precision, it
is rounded, which keeps large factorials fast:

```mojo
print(Decimal(30).factorial())                # 265252859812191058636308480000000
print(Decimal(1000).factorial(precision=20))  # 4.0238726007709377354E+2567
```

#### Gamma function <!-- omit from toc -->

*To be in v0.18.0:* <!-- [forthcoming] --> `gamma()`, `lgamma()`, `digamma()`
and `beta()`.

`gamma()` extends the factorial beyond the integers. For a positive integer
`gamma(n)` is `(n - 1)!`, so the factorial of any `x` is `(x + 1).gamma()`:

```mojo
print(Decimal("0.5").gamma())   # 1.772453850905516027298167483
print(Decimal("3.5").gamma())   # 3.323350970447842551184064031
print(Decimal("-1.5").gamma())  # 2.363271801207354703064223311
print(Decimal(6).gamma())       # 120
```

`lgamma()` is the natural logarithm of `abs(gamma(x))`. Use it when `gamma(x)`
would be too large, for example in a ratio of two large factorials:

```mojo
print(Decimal("0.5").lgamma())    # 0.5723649429247000870717136757
print(Decimal("1E+100").lgamma())  # 2.292585092994045684017991455E+102
```

`digamma()` is the derivative of `lgamma()`. For a positive integer `n` it is
`1 + 1/2 + ... + 1/(n - 1)` minus Euler's constant:

```mojo
print(Decimal(1).digamma())      # -0.5772156649015328606065120901
print(Decimal("0.5").digamma())  # -1.963510026021423479440976333
```

`beta(a, b)` is `gamma(a) * gamma(b) / gamma(a + b)`, without the overflow that
the three gammas could have. The second value is a keyword:

```mojo
print(Decimal(2).beta(other=Decimal(3)))          # 0.08333333333333333333333333333
print(Decimal("0.5").beta(other=Decimal("0.5")))  # 3.141592653589793238462643383
print(Decimal("1E+10").beta(other=Decimal(2)))    # 9.999999999000000000100000000E-21
```

All four are correctly rounded in every rounding mode. Zero and the negative
integers raise `ValueError`, because `gamma()` has no value there. `beta()` still
has one if the other value is a positive integer and the sum is zero or
negative: `beta(-2, 1)` is `-0.5`. If only the sum is zero or a negative integer,
`beta()` is zero.

Above about `1.38E+17` the result of `gamma()` passes the
[largest exponent](#appendix-e--limits-and-overflow) and raises
`OverflowError`. So does `beta()` when both values are extremely large, because
the result is then too small.

#### Error function <!-- omit from toc -->

*To be in v0.18.0:* <!-- [forthcoming] --> `erf()` and `erfc()`.

`erf()` is the error function. A normally distributed value is within `k`
standard deviations of the mean with probability `erf(k / sqrt(2))`:

```mojo
var k = Decimal(2)
print((k / Decimal(2).sqrt()).erf(10))  # 0.9544997361
```

`erfc(x)` is `1 - erf(x)`. For a large `x` that difference is tiny, and a
subtraction would leave few digits of it or none. `erfc()` gets all of them
right:

```mojo
var x = Decimal(10)
print(Decimal(1) - x.erf())  # 0E-27
print(x.erfc())              # 2.088487583762544757000786295E-45
```

Both are correctly rounded in every rounding mode. Above about `2.304E+9` the
result of `erfc()` is too small to represent and raises `OverflowError`.

#### Zeta function <!-- omit from toc -->

*To be in v0.18.0:* <!-- [forthcoming] --> `zeta()`.

`zeta(x)` is the Riemann zeta function, `1 + 1/2^x + 1/3^x + ...` for an `x`
above one. It has a value for every other `x` too, except one:

```mojo
print(Decimal(2).zeta())      # 1.644934066848226436472415167
print(Decimal("0.5").zeta())  # -1.460354508809586812889499153
print(Decimal(-1).zeta())     # -0.08333333333333333333333333333
```

It is correctly rounded in every rounding mode. One raises `ValueError`. The
negative even integers give zero. Between them the values grow quickly, and
below about `-1.448E+17` they are too large to represent and raise
`OverflowError`.

<!-- mdbook: page file="decimal/exp-and-log.md" -->
### Exponential and Logarithmic (Decimal)

#### Exponential (e^x) <!-- omit from toc -->

```mojo
print(Decimal("1").exp())                # e ≈ 2.718281828459045235360287471
print(Decimal("10").exp(precision=50))   # e^10 to 50 digits
```

#### Near zero: `expm1` and `log1p` <!-- omit from toc -->

For a tiny `x`, `exp(x) - 1` and `ln(1 + x)` lose their digits to
cancellation. `expm1` and `log1p` keep them:

```mojo
var tiny = Decimal("1E-20")
print(tiny.exp(precision=30) - 1)    # 1.000000000E-20: most digits are lost
print(tiny.expm1(precision=30))      # 1.00000000000000000000500000000E-20
print(tiny.log1p(precision=30))      # 9.99999999999999999995000000000E-21
```

#### Natural logarithm <!-- omit from toc -->

```mojo
print(Decimal("10").ln(precision=50))    # ln(10) to 50 digits
```

For repeated calls, a `MathCache` can be used to avoid recomputing cached
constants:

```mojo
from decimo.bigdecimal.exponential import MathCache

var cache = MathCache()
var x1 = Decimal("2")
var x2 = Decimal("2.5")
var r1 = x1.ln(100, cache)
var r2 = x2.ln(100, cache)  # Reuses cached ln(2) and ln(1.25)
```

#### Logarithm with arbitrary base <!-- omit from toc -->

```mojo
print(Decimal("100").log(base=Decimal("10")))  # 2
print(Decimal("8").log(base=2))                # 3.000000000000000000000000000
```

`log`, `power`, `arctan2`, `hypot` and `beta` take the other value by keyword: `x.log(base=b)`, `x.power(exponent=e)`, `y.arctan2(other=x)`, `x.hypot(other=y)` and `x.beta(other=y)`. An `Int` converts to a `Decimal`, so a positional `x.log(100)` would read as base 100 while `x.ln(100)` means 100 digits; the keyword keeps the two apart. v0.17.0 still takes the positional form, with a deprecation warning. *To be in v0.18.0:* <!-- [forthcoming] --> the positional form is gone.

#### Base-10 logarithm <!-- omit from toc -->

```mojo
print(Decimal("1000").log10())  # 3 (exact for powers of 10)
print(Decimal("2").log10(precision=50))
```

<!-- mdbook: page file="decimal/trigonometric.md" -->
### Trigonometric Functions (Decimal)

All trigonometric functions take inputs in **radians** and accept an optional
`precision` parameter.

#### Basic functions <!-- omit from toc -->

```mojo
print(Decimal("0.5").sin(precision=50))
print(Decimal("0.5").cos(precision=50))
print(Decimal("0.5").tan(precision=50))
```

#### Reciprocal functions <!-- omit from toc -->

```mojo
print(Decimal("1").cot(precision=50))   # cos/sin
print(Decimal("1").csc(precision=50))   # 1/sin
print(Decimal("1").sec(precision=50))   # 1/cos
```

#### Inverse functions <!-- omit from toc -->

```mojo
print(Decimal("1").arctan(precision=50))  # π/4 to 50 digits
print(Decimal("0.5").arcsin(precision=30))  # 0.523598775598298873077107230547
print(Decimal("0.5").arccos(precision=30))  # 1.04719755119659774615421446109
```

#### Two-argument functions <!-- omit from toc -->

`y.arctan2(other=x)` is the angle of the point `(x, y)`, and `x.hypot(other=y)`
is its distance from the origin. Pass the other value by keyword.

On the x-axis the sign of a zero counts, as in IEEE `atan2`: `y = 0` gives `0`
for a positive `x` or `+0` and `π` for a negative `x` or `-0`, and `y = -0`
gives `-0` or `-π`. Before v0.17.0, two
zeros gave `0` whatever their signs, and `arctan2(0, 1)` gave a zero with an
exponent, such as `0E-43`.

```mojo
print(Decimal("1").arctan2(other=Decimal("1"), precision=30))  # π/4
print(Decimal("3").hypot(other=Decimal("4")))                  # 5
```

#### Hyperbolic functions <!-- omit from toc -->

```mojo
print(Decimal("1").sinh(precision=30))     # 1.17520119364380145688238185060
print(Decimal("1").cosh(precision=30))     # 1.54308063481524377847790562076
print(Decimal("1").tanh(precision=30))     # 0.761594155955764888119458282605
print(Decimal("1").arcsinh(precision=30))  # 0.881373587019543025232609324980
print(Decimal("2").arccosh(precision=30))  # 1.31695789692481670862504634731
print(Decimal("0.5").arctanh(precision=30))  # 0.549306144334054845697622618461
```

<!-- mdbook: page file="decimal/near-zero.md" -->
### Functions Near Zero (Decimal)

Near zero, each trigonometric function of `Decimal` comes very close to a
simple value: the sine to the argument itself, the cosine to one, the cosecant
to one over the argument. These values are usually exact in the result's
precision.
The functions add digits until the rounding is certain, but here the true
value is so close to an exact value that no practical number of digits shows
which side it is on.

The three nearest modes give the same answer on either side. The four directed
modes need to know the side.

```mojo
from decimo import Decimal, RoundingMode

var tiny = Decimal("1E-500")
print(tiny.sin(precision=20, rounding_mode=RoundingMode.ROUND_DOWN))
# 9.9999999999999999999E-501 -- the sine is below its argument
print(tiny.tan(precision=20, rounding_mode=RoundingMode.ROUND_DOWN))
# 1.0000000000000000000E-500 -- the tangent is above it
print(tiny.cos(precision=20, rounding_mode=RoundingMode.ROUND_DOWN))
# 0.99999999999999999999 -- the cosine is below one
```

So for such an argument, the side comes from the sign of the next term:
`sin(x) = x - x^3/6` is below `x`, and `tan(x) = x + x^3/3` is above it. At
`1E-500`, adding digits would never get far enough to see that term.

The same happens near any point where a function's value is a whole number.
`log10(1000)` is exactly 3, and `log10(1000 + 1E-500)` is 3 plus a correction
500 digits down.

```mojo
from decimo import Decimal, RoundingMode

var beside = Decimal("1000").add(Decimal("1E-500"))
print(beside.log10(precision=20, rounding_mode=RoundingMode.ROUND_UP))
# 3.0000000000000000001 -- above three, because the argument is above a thousand
print(beside.log10(precision=20, rounding_mode=RoundingMode.ROUND_DOWN))
# 3.0000000000000000000 -- and the same value truncated is three
```

`BigFloat` has the same answers for `ln` beside one, `log2` and `log10`
beside a power of their base, and `exp2` and `exp10` beside a whole
argument.

<!-- mdbook: page file="decimal/constants.md" -->
### Constants (Decimal)

#### π (pi) <!-- omit from toc -->

Computed using the **Chudnovsky algorithm** with binary splitting:

```mojo
print(Decimal.pi(precision=100))    # 100 digits of π
print(Decimal.pi(precision=1000))   # 1000 digits of π
```

#### e (Euler's number) <!-- omit from toc -->

Computed as `exp(1)`:

```mojo
print(Decimal.e(precision=100))     # 100 digits of e
print(Decimal.e(precision=1000))    # 1000 digits of e
```

<!-- mdbook: page file="decimal/conversion.md" -->
### Conversion and Output (Decimal)

#### String output <!-- omit from toc -->

The `to_string()` method provides flexible formatting:

```mojo
var x = Decimal("123456789.123456789")
print(x)                                          # 123456789.123456789
print(x.to_string(scientific=True))               # 1.23456789123456789E+8
print(x.to_string(engineering=True, force_exponent=True))  # 123.456789123456789E+6
print(x.to_string(separator="_"))                 # 123_456_789.123_456_789
print(x.to_string(separator=","))                 # 123,456,789.123456789
print(x.to_string(separator=".", decimal_point=","))  # 123.456.789,123456789
print(x.to_string(line_width=20))                 # Multi-line output
print(x.to_string(force_plain=True))              # Suppress auto-scientific notation
```

A comma or a point as the separator only groups the digits before the decimal
point; any other separator also groups those after it. The constructor reads
the text again with the same `separator` and `decimal_point`, as long as the two
differ.

Default output follows CPython's `Decimal.__str__()` rules: plain notation when
feasible, scientific notation when there would be more than 6 leading zeros
or the exponent is positive.

`Dec128` does not switch: it is bounded to 29 digits and a scale of 0 to 28,
so plain notation is never longer than 30 characters, and it always prints
plain (the .NET `System.Decimal` rule). The two types therefore print the
same value differently below `1E-6` and at a positive exponent:

```mojo
print(Decimal("1E-7"))                  # 1E-7
print(Dec128("1E-7"))                   # 0.0000001
print(Decimal("1E+28"))                 # 1E+28
print(Dec128("1E+28"))                  # 10000000000000000000000000000
print(Decimal("1E-6"), Dec128("1E-6"))  # 0.000001 0.000001
```

To get the other form: `Decimal.to_string(force_plain=True)` and
`Dec128.to_string(scientific=True)`.

Convenience aliases:

```mojo
x.to_scientific_string()               # to_string(scientific=True)
x.to_eng_string()                      # to_string(engineering=True)
x.to_string_with_separators("_")       # to_string(separator="_")
```

`to_chinese()` writes the number in Chinese numerals; see
[Chinese Numerals](#chinese-numerals) for the reading rules and the available
styles.

```mojo
print(Decimal("1050.07").to_chinese())  # 一千零五十点零七
```

#### `repr()` <!-- omit from toc -->

```mojo
print(repr(Decimal("123.45")))  # BigDecimal("123.45")
```

#### Decimal numeric conversions <!-- omit from toc -->

```mojo
var n = Int(Decimal("123.99").truncate())  # 123; Int() alone raises on a fraction
var f = Float64(Decimal("3.14"))   # 3.14 (may lose precision)
```

<!-- mdbook: page file="decimal/query.md" -->
### Query Methods (Decimal)

| Method                 | Return | Description                               |
| ---------------------- | ------ | ----------------------------------------- |
| `x.is_zero()`          | `Bool` | `True` if value is zero                   |
| `x.is_one()`           | `Bool` | `True` if value is exactly 1              |
| `x.is_integer()`       | `Bool` | `True` if no fractional part              |
| `x.is_negative()`      | `Bool` | `True` if negative                        |
| `x.is_positive()`      | `Bool` | `True` if strictly positive               |
| `x.is_odd()`           | `Bool` | `True` if odd integer                     |
| `x.number_of_digits()` | `Int`  | Total digits in coefficient               |
| `x.adjusted()`         | `Int`  | Adjusted exponent (≈ floor(log10(\|x\|))) |
| `x.exponent()`         | `Int`  | The power of ten of the last digit        |
| `x.significand()`      | `BInt` | The digits as an integer, without a sign  |
| `x.signum()`           | `Decimal` | 1, -1, or 0 for zero                   |
| `x.same_quantum(y)`    | `Bool` | `True` if both have same scale            |

*To be in v0.18.0:* <!-- [forthcoming] --> `exponent()`, `significand()` and `signum()`.

A `Decimal` is `significand() * 10^exponent()`, with a minus sign if it is
negative. Trailing zeros count:

```mojo
var x = Decimal("-1.50")
print(x.significand(), x.exponent(), x.signum())  # 150 -2 -1
```

#### `as_tuple()` — Python-compatible decomposition <!-- omit from toc -->

```mojo
var parts = Decimal("7.25").as_tuple()
# parts[0] = False (sign), parts[1] = [7, 2, 5] (digits), parts[2] = -2 (exponent)
# sign=False, digits=[7, 2, 5], exp=-2
```

#### `as_integer_ratio()` — the exact fraction <!-- omit from toc -->

```mojo
var ratio = Decimal("-0.75").as_integer_ratio()
# ratio[0] = -3, ratio[1] = 4: lowest terms, positive denominator
```

#### Other methods <!-- omit from toc -->

```mojo
x.copy_abs()             # Copy with positive sign
x.copy_negate()          # Copy with inverted sign
x.copy_sign(other)       # Copy of x with sign of other
x.fma(a, b)              # Fused multiply-add: x*a+b (exact)
x.scaleb(n)              # Multiply by 10^n (O(1), adjusts scale only)
```

<!-- mdbook: page file="decimal/python.md" -->
### Python Interoperability (Decimal)

#### From Python <!-- omit from toc -->

A Python `decimal.Decimal` converts without loss; see
[From Python](#from-python--from_python_decimal) on the Construction page.

#### Matching Python's API <!-- omit from toc -->

Many methods mirror Python's `decimal.Decimal` API:

| Python `Decimal` method | Decimo equivalent       |
| ----------------------- | ----------------------- |
| `d.quantize(exp)`       | `x.quantize(exp)`       |
| `d.normalize()`         | `x.normalize()`         |
| `d.as_tuple()`          | `x.as_tuple()`          |
| `d.as_integer_ratio()`  | `x.as_integer_ratio()`  |
| `d.to_integral_value()` | `x.to_integral_value()` |
| `d.to_integral_exact()` | `x.to_integral_exact()` |
| `d.copy_abs()`          | `x.copy_abs()`          |
| `d.copy_negate()`       | `x.copy_negate()`       |
| `d.copy_sign(other)`    | `x.copy_sign(other)`    |
| `d.fma(a, b)`           | `x.fma(a, b)`           |
| `d.adjusted()`          | `x.adjusted()`          |
| `d.same_quantum(other)` | `x.same_quantum(other)` |

<!-- mdbook: page file="bigfloat/index.md" -->
## Part III — BigFloat (`BFlt`)

### Overview (BigFloat)

`BigFloat` is an arbitrary-precision binary floating-point type, written in
Mojo with nothing to install. `Decimal` stores digits and a scale; `BigFloat`
stores a significand and a power of two. Use it for scientific work. A square
root, an exponential or a sine is rarely exact, so the result has to be
rounded, and every function here rounds correctly.

| Property       | Value                                                |
| -------------- | ---------------------------------------------------- |
| Name           | `BigFloat`                                           |
| Alias          | `BFlt`                                               |
| Value          | `(-1)^sign * significand * 2^exponent`               |
| Significand    | A `BigInt`, exactly `precision` bits when non-zero   |
| Exponent       | An `Int`, so from `Int.min` to `Int.max`             |
| Precision      | A field on the value, in bits, chosen per call       |
| Special values | `NaN`, `+Infinity`, `-Infinity`, `+0` and `-0`       |
| Rounding       | All seven [rounding modes](#roundingmode), correctly |
| Dependencies   | None                                                 |

The precision is a field on the value rather than a global context. Two values
of different precisions can be added, and the destination's precision is an
argument to the operation, not a setting somewhere else:

```mojo
from decimo import BigFloat
from decimo.bigfloat.arithmetics import add

var a = BigFloat.from_string("0.1", 53)      # 53 bits
var b = BigFloat.from_string("0.1", 200)     # 200 bits
print(a == b)                                 # False: b holds more of a tenth
print(add(a, b, 300).precision)               # 300: the caller says
print((a + b).precision)                      # 200: an operator takes the wider
```

<!-- mdbook: page file="bigfloat/construction.md" -->
### Construction (BigFloat)

`BigFloat(...)` takes text, an `Int`, a `Float64`, a literal or a `BigInt`.
The named forms `from_string()`, `from_int()`, `from_float64()`,
`from_bigint()` and `from_bigint_exactly()` work too.

```mojo
from decimo import BigDecimal, BigFloat

var from_text = BigFloat("3.14159")                    # rounds, 53 bits
var wider = BigFloat("3.14159", 120)                   # rounds, 120 bits
var from_int = BigFloat(42)                            # exact
var from_double = BigFloat(0.1)                        # exact: a double is one
var from_decimal = BigFloat.from_bigdecimal(BigDecimal("0.1"), 53)

var zero = BigFloat.zero(53, False)                    # a signed zero
var infinity = BigFloat.infinity(53, True)             # -Infinity
var nan = BigFloat.nan(53)
```

With a precision, and optionally a rounding mode, each constructor is a `from_` function under another name: `BigFloat(text, p, mode)` is `from_string`, `BigFloat(n, p, mode)` is `from_int`, `BigFloat(x, p, mode)` is `from_float64`. Without a precision, text and a `Float64` get 53 bits. An `Int` gets 53 bits, or its own number of significant bits when that is more, so unlike `from_int(n)` it never rounds:

```mojo
print(BigFloat(2).precision)                    # 53
print(BigFloat((1 << 60) + 1).precision)        # 61
print(BigFloat(1 << 62).precision)              # 53
```

An integer literal wider than `Int` and a `BigInt` are exact too, by the same rule: `var x: BigFloat = 123456789012345678901234567890` has 96 bits. With a precision, `BigFloat(2**100 + 1, 10)` rounds the whole literal, and `BigFloat(n, p, mode)` for a `BigInt` is `from_bigint`. The exact conversion has its own name, `from_bigint_exactly(n)`; `from_bigint(n)` rounds to 53 bits.

The `Int` and `Float64` constructors are implicit, so a literal can be on either side of an operator, and the in-place operators work too. Each operator rounds half to even at the wider of the two precisions (see the [overview](#part-iii--bigfloat-bflt)). A literal has at least 53 bits, so it widens a narrower float: with a 24-bit `x`, `x * 2` has 53 bits.

Mojo has no reflected comparisons, so in a comparison the literal goes on the right: `x < 2` works, but `2 > x` does not compile.

A `Float64` literal is the double it stands for, not the decimal: `x * 0.1` multiplies by the double nearest a tenth. For the decimal, write `x * BigFloat("0.1", p)`, or `x / 10`.

```mojo
var x = BigFloat(1.5)
print(1 + x)                                    # 2.5
print(3 / x)                                    # 2
print(x == 1.5)                                 # True
x += 1
x *= 2
print(x)                                        # 5
```

A `Float64` is a 53-bit binary float, so at 53 bits or more, every double
goes in and comes back out bit for bit. Asking for fewer bits rounds, so
`from_float64(0.1, 24)` is not `0.1`. And there is only one NaN, so a NaN's
sign and payload are lost.

`from_string` and `from_bigdecimal` round, because almost no decimal is a
binary float. They round correctly in any mode.

`from_fraction(numerator, denominator, precision, mode)` gives the float
nearest a quotient of two `BigInt`s, rounded once:
`BigFloat.from_fraction(BigInt(1), BigInt(3), 100)` is the 100-bit float
nearest one third. `Rational.to_bigfloat()` does the same for a `Rational`.

<!-- mdbook: page file="bigfloat/rounding.md" -->
### How Rounding Works (BigFloat)

Every function takes a precision and a rounding mode. It returns the float of
that precision nearest the true value, and the mode decides which side when
the true value is between two floats. This is stronger than "accurate to the
last bit or so", and the difference shows in the directed modes:

```mojo
from decimo.bigfloat import sqrt
from decimo import RoundingMode

var two = BigFloat.from_int(2, 53)
print(sqrt(two, 53, RoundingMode.ROUND_DOWN))      # toward zero
print(sqrt(two, 53, RoundingMode.ROUND_UP))        # away from zero
print(sqrt(two, 53, RoundingMode.ROUND_HALF_EVEN)) # the default
```

A function such as `exp` or `sin` cannot be computed exactly. So it is
computed with extra bits, and the result is returned only when the remaining
error cannot change the rounding. If it could, the function tries again with
more bits. This is why the last bit can be trusted.

<!-- mdbook: page file="bigfloat/math.md" -->
### Mathematical Functions (BigFloat)

| Function                                | Where                           |
| --------------------------------------- | ------------------------------- |
| `add`, `subtract`, `multiply`, `divide` | `decimo.bigfloat.arithmetics`   |
| `sqrt`, `exp`, `ln`                     | `decimo.bigfloat.exponential`   |
| `root`, `cbrt`                          | `decimo.bigfloat.exponential`   |
| `hypot`                                 | `decimo.bigfloat.exponential`   |
| `exp2`, `exp10`, `log2`, `log10`, `log` | `decimo.bigfloat.exponential`   |
| `expm1`, `log1p`                        | `decimo.bigfloat.exponential`   |
| `power`                                 | `decimo.bigfloat.power`         |
| `sin`, `cos`, `tan`                     | `decimo.bigfloat.trigonometric` |
| `cot`, `csc`, `sec`                     | `decimo.bigfloat.trigonometric` |
| `arcsin`, `arccos`, `arctan`            | `decimo.bigfloat.trigonometric` |
| `arctan2`                               | `decimo.bigfloat.trigonometric` |
| `sinh`, `cosh`, `tanh`                  | `decimo.bigfloat.hyperbolic`    |
| `arcsinh`, `arccosh`, `arctanh`         | `decimo.bigfloat.hyperbolic`    |
| `gamma`, `lgamma`, `digamma`            | `decimo.bigfloat.gamma`         |
| `beta`                                  | `decimo.bigfloat.beta`          |
| `erf`, `erfc`                           | `decimo.bigfloat.erf`           |
| `zeta`                                  | `decimo.bigfloat.zeta`          |
| `pi`, `ln2`, `ln10`, `e`                | `decimo.bigfloat.constants`     |
| `fma`, `remainder`, `fmod`              | `decimo.bigfloat.ieee`          |

Each takes its arguments, a precision in bits and an optional rounding mode
(half to even by default), and returns the float of that precision nearest
the true value. `log` takes the base as its second argument, before the
precision.

`cot` and `csc` have a pole at zero and return an infinity of the zero's
sign, the way a float does; `Decimal` raises there instead, having no
infinity to return.

*To be in v0.18.0:* <!-- [forthcoming] --> `gamma`, `lgamma`, `digamma`,
`beta`, `erf`, `erfc` and `zeta`. At zero `gamma` returns an infinity of the zero's sign, and
at a negative integer a NaN. `lgamma` is `ln(abs(gamma(x)))`, and is a positive
infinity at both. `digamma` is like `gamma`, but its infinity at zero has the
opposite sign. `beta` is an infinity of the zero's sign if one argument is
zero, and a NaN if one is a negative integer, except where `Decimal` has a value
too. For an infinite argument it is the limit, or a NaN if there is none. `zeta`
is a positive infinity at one, one at a positive infinity, and a NaN at a
negative one.

```mojo
from decimo.bigfloat.constants import pi
from decimo.bigfloat import exp, ln
from decimo.bigfloat.trigonometric import sin

print(pi(200).to_bigdecimal_rounded(60))
print(exp(BigFloat.from_int(1), 120))
print(ln(BigFloat.from_int(2), 120))
print(sin(BigFloat.from_string("1e10", 60), 53))
```

For a large argument, such as `1e10` in the last line, the sine needs more
bits of pi, so the number of bits grows with the argument. `sin(2^300)` uses
about 300 bits of pi. An argument with more integer bits than the largest
allowed precision raises an error.

Each function except the constants and the four arithmetic ones is also a method. `fma`, `remainder` and `fmod` always take a precision, as they do as functions. The rest come in two forms. Without a precision it keeps this value's own precision and rounds half to even. With a precision, and optionally a rounding mode, it behaves like the free function asked for those:

```mojo
var x = BigFloat.from_int(2, 53)
print(x.sin())                         # 53 bits, half to even
print(x.sin(200))                      # 200 bits, half to even
print(x.sin(200, RoundingMode.ROUND_UP))
print(BigFloat.from_int(8, 53).log2())        # 3
print(BigFloat.from_int(27, 53).log(base=BigFloat.from_int(3, 53)))  # 3
print(BigFloat.from_int(27, 53).log(200, base=3).precision)  # 200
```

The methods of two values, `log`, `power`, `hypot`, `arctan2` and `beta`, take the other value by keyword: `x.log(base=b)`, `x.power(exponent=e)`, `x.hypot(other=y)`, `y.arctan2(other=x)` and `x.beta(other=y)`. That keeps one rule for every method: a positional `Int` is a precision. Without a precision they keep the wider of the two precisions. v0.17.0 still takes the positional form, `x.log(b)`, with a deprecation warning. *To be in v0.18.0:* <!-- [forthcoming] --> the positional form is gone.

<!-- mdbook: page file="bigfloat/bases.md" -->
### Other Bases and Exact Results (BigFloat)

`log2`, `log10`, `log`, `exp2` and `exp10` have exact answers for some
arguments: `log2(8)` is exactly 3.

The retrying described in [How Rounding Works](#how-rounding-works-bigfloat)
cannot settle such an answer. However many bits it uses, the true value stays
exactly on a float, and the values just above and below it round to
different results. So these arguments are detected first and answered
exactly:

```mojo
from decimo.bigfloat import exp2, log, log10, log2

print(log2(BigFloat.power_of_two(-70), 53))        # exactly -70
print(log10(BigFloat.from_int(1000), 53))          # exactly 3
print(log(BigFloat.from_int(27), BigFloat.from_int(3), 53))   # exactly 3
print(log(BigFloat.from_int(3), BigFloat.from_int(9), 53))    # exactly 0.5
print(exp2(BigFloat.from_int(10), 53))             # exactly 1024
```

The exact cases are:

- `log2(x)`, when `x` is a power of two.
- `log10(x)`, when `x` is `10^k` with `k >= 0`. A negative power of ten is not
  a binary float, so `log10` of the float nearest `0.001` is not exactly `-3`.
  It is computed and rounded as usual.
- `log(x, base)`, when the answer is a float, such as `log(3, 9) = 0.5`. An
  exact answer that is not a float, such as `log(9, 27) = 2/3`, is computed
  and rounded as usual.
- `exp2(x)`, when `x` is a whole number, and `exp10(x)`, when `x` is a whole
  number, zero or more, and `10^x` fits in the precision.
- `expm1` and `log1p`, only at zero, where both return zero with the sign of
  the argument, and at `-Infinity`, where `expm1` is `-1`.

<!-- mdbook: page file="bigfloat/hypot-arctan2.md" -->
### `hypot` and `arctan2` (BigFloat)

`hypot(x, y, precision, mode)` is the length of the point and
`arctan2(y, x, precision, mode)` is its angle, with `x.hypot(other=y)` and
`y.arctan2(other=x)` as methods. Together they turn a point `(x, y)` into polar
form.

`hypot` computes `x*x + y*y` exactly, with integers, and rounds only once, at
the end. So `hypot(3, 4)` is exactly `5` in every mode. Rounding the squares
and the root separately could not promise that.

When one side is far smaller than the other, the true value is the larger
side plus a tiny amount. The nearest modes return the larger side, but
`ROUND_UP` returns the next float above it.

`arctan2` uses the sign of zero: `arctan2(0, -1)` is `pi` and
`arctan2(-0, -1)` is `-pi`. The sign tells which side of the negative x-axis
the point is on. As in other languages, `y` comes first.

```mojo
from decimo.bigfloat import arctan2, hypot
from decimo import BigFloat

def main() raises:
    var x = BigFloat.from_int(3, 53)
    var y = BigFloat.from_int(4, 53)
    print(hypot(x, y, 53))            # 5
    print(arctan2(y, x, 53))          # 0.92729521800161219
```

<!-- mdbook: page file="bigfloat/roots.md" -->
### Roots (BigFloat)

`root(x, degree, precision, mode)` and `cbrt(x, precision, mode)`, also
`x.root(n)` and `x.cbrt()`, take any positive degree.

A root is computed with an integer root and rounded once, with no retrying.
So an exact root is exact: `root(8, 3)` is `2` in every mode, including the
directed ones.

A negative value has a real root only for an odd degree. An even degree gives
NaN, as `sqrt` does. A zero keeps its sign for an odd degree and loses it for
an even one. A degree of zero or less raises an error.

<!-- mdbook: page file="bigfloat/power.md" -->
### Power (BigFloat)

`power(x, y, precision, mode)`, also `x.power(exponent=y)` and `x ** y`, raises one
value to another. In general it computes `exp(y * ln(x))`.

Many powers are exact: `2 ** 10` is `1024`, and `4 ** 0.5` is `2`. As with
[the other bases](#other-bases-and-exact-results-bigfloat), these are found
first and answered exactly:

- A whole exponent, when the result is short enough: the power is computed
  with integers and rounded once. A negative whole exponent is one correctly
  rounded division.
- A base that is a power of two, when the result is a power of two too.
- A fractional exponent `a / 2^b`, when `b` square roots of the base are all
  exact. The result is then a whole power of the last root.

Every other power is computed as `exp(y * ln(x))` and rounded correctly.

```mojo
from decimo.bigfloat import power
from decimo import BigFloat
from decimo import RoundingMode

def main() raises:
    var two = BigFloat.from_int(2, 53)
    print(two ** BigFloat.from_int(10, 53))      # 1024, in every mode
    print(BigFloat.from_int(4, 53) ** BigFloat.from_string("0.5", 53))  # 2
    print(power(two, BigFloat.from_string("0.5", 53), 53,
                RoundingMode.ROUND_DOWN))        # 1.4142135623730949
```

Special values follow IEEE 754's `pow`. An exponent of zero gives one for
every base, even NaN, and a base of one gives one for every exponent, even
NaN. A negative base with a fractional exponent gives NaN, as there is no real
answer. A finite result never overflows to infinity: the exponent is as wide
as an `Int`, and a result beyond that raises an error.

<!-- mdbook: page file="bigfloat/near-zero.md" -->
### Functions Near Zero (BigFloat)

`expm1(x)` is `exp(x) - 1` and `log1p(x)` is `ln(1 + x)`. For a small `x`,
the plain expressions lose the answer. `exp(2^-100)` rounds to one, so
subtracting one gives zero instead of about `2^-100`. `1 + 2^-100` also rounds
to one, so its logarithm is zero. These two functions compute the result
directly:

```mojo
from decimo.bigfloat import expm1, log1p

var tiny = BigFloat.power_of_two(-100000)
print(expm1(tiny, 53).internal_representation())   # 2^-100000, not zero
print(log1p(tiny, 53).internal_representation())   # just under 2^-100000
```

The hyperbolic functions use them, so `sinh(2^-100000)` is `2^-100000`, not
zero.

<!-- mdbook: page file="bigfloat/special-values.md" -->
### Special Values (BigFloat)

The special values follow IEEE 754 rather than `Decimal`'s rules, because this
is a float:

```mojo
from decimo.bigfloat import ln, sqrt
from decimo.bigfloat.trigonometric import arctan, sin

print(sqrt(BigFloat.from_int(-4), 53).is_nan())      # True, not an error
print(ln(BigFloat.zero(), 53))                        # -Infinity
print(sin(BigFloat.infinity(), 53).is_nan())          # True: no limit
print(arctan(BigFloat.infinity(), 53))                # pi/2: the limit
```

Three methods tell the kinds apart: `x.is_nan()`, `x.is_infinite()` and
`x.is_finite()`. A NaN is neither infinite nor finite.

A NaN is unordered, so every comparison with it is False except `!=`, even
against itself. The two zeros compare equal. For sorting, use
`compare_total(x, y)` from `decimo.bigfloat.comparison`. It orders every value
from `-Infinity` up to NaN, and orders equal values by their precision.

*To be in v0.18.0:* <!-- [forthcoming] --> `is_close()`. `x.is_close(y)` tells
whether two values are nearly equal, by the rule and the defaults of Python's
`math.isclose()`: `rel_tol=1E-9` and `abs_tol=0`. An infinity is close only to
itself, and a NaN to nothing.

A finite argument never gives infinity by overflow. The exponent is as wide
as an `Int`, and a result beyond that raises an error. For example, `exp(x)` raises
for `x` from about `6.4e18` up.

<!-- mdbook: page file="bigfloat/ieee754.md" -->
### IEEE 754 Functions (BigFloat)

IEEE 754 also defines a set of small operations that numerical code often
needs. They are in `decimo.bigfloat.ieee`, and each one is also a method:

| Function                             | What it gives                               |
| ------------------------------------ | ------------------------------------------- |
| `next_plus(x, p)`                    | The smallest value above `x` at `p` bits    |
| `next_minus(x, p)`                   | The largest value below it                  |
| `next_toward(x, y, p)`               | One step from `x` in the direction of `y`   |
| `logb(x)`                            | `floor(log2(abs(x)))`, as a `BigInt`        |
| `scaleb(x, n)`                       | `x * 2^n`, exactly                          |
| `copy_sign(x, y)`                    | `x` with the sign of `y`                    |
| `copy_abs(x)`, `copy_negate(x)`      | The sign dropped, the sign flipped          |
| `number_class(x)`                    | `+Normal`, `-Zero`, `NaN`, and so on        |
| `is_integer(x)`                      | Whether `x` is a whole number               |
| `truncate(x)`, `floor(x)`, `ceil(x)` | The three named roundings to a whole number |
| `round_to_integer(x, mode)`          | The same in any of the seven modes          |
| `fma(x, y, z, p, mode)`              | `x * y + z` with a single rounding          |
| `remainder(x, y, p)`                 | `x - y*n`, `n` the nearest integer          |
| `fmod(x, y, p)`                      | `x - y*n`, `n` the quotient truncated       |

```mojo
from decimo import BigFloat
from decimo.bigfloat import fma, next_plus, remainder

var one = BigFloat.from_float64(1.0)
print(next_plus(one, 53))                     # 1 + 2^-52
print(one.next_minus(53))                     # 1 - 2^-53, half a step away
print(String(BigFloat.from_float64(12.0).logb()))   # 3
print(one.scaleb(10))                          # 1024, nothing computed
print(BigFloat.from_string("-0.5", 53).ceil()) # -0, the sign surviving
print(remainder(BigFloat.from_float64(5.0), BigFloat.from_float64(3.0), 53))
# -1: six is nearer to five than three is. `fmod` of the same pair is 2.
```

`fma` matters most. Written out, `x * y + z` rounds the product first. If the
product nearly cancels `z`, the bits lost in that rounding were the answer.
`fma` computes the product exactly and rounds only the sum:

```mojo
var above = next_plus(one, 53)             # 1 + 2^-52
var product = above * above                 # rounded: 1 + 2^-51
print(product + (-product))                 # 0: the two-step answer
print(fma(above, above, -product, 53))      # 2^-104: what the rounding dropped
```

Two of these differ from a double. `number_class` never gives `+Subnormal` or
`-Subnormal`, because the significand always has its full precision, so every
finite non-zero value is normal. And `next_plus` and `next_minus` work in an
exponent range as wide as an `Int`: `next_plus(BigFloat.zero(), 53)` is
`2^(Int.min + 52)`, where a double gives `2^-1074`. Inside a double's range
they agree bit for bit.

`logb` returns a `BigInt`, because the position of the leading bit,
`exponent + precision - 1`, can be outside the range of an `Int`. It raises
for zero, infinity and NaN, where IEEE 754 returns infinities and NaN.

<!-- mdbook: page file="bigfloat/decimal-conversion.md" -->
### Decimal Conversion (BigFloat)

Every binary float is exactly a decimal, because `2^-k` is `5^k / 10^k`. So
converting to a decimal loses nothing, and you only choose how many digits:

```mojo
var tenth = BigFloat.from_float64(0.1)
print(tenth.to_bigdecimal())            # all 55 digits of the double
print(tenth.to_bigdecimal_rounded(17))  # 0.10000000000000001
print(tenth)                            # as many digits as 53 bits are worth
print(tenth.internal_representation())  # the significand, exponent, precision
```

The time depends on the number of digits asked for, not on the exponent. A
value whose exact expansion has 301,031 digits still gives 20 of them at once,
and the smallest and largest `BigFloat` values print like any other.

```mojo
var deep = BigFloat.power_of_two(-1000000)
print(deep.to_string(20))               # 1.0100340591980302247E-301030
```

Only `to_bigdecimal()`, which gives every digit, takes longer for a larger
exponent.

Parsing is fast at any exponent too. The time depends on the precision:

```mojo
var deep = BigFloat.from_string("1.5e-1000000", 53)
print(deep.to_string(17))                   # 1.5000000000000000E-1000000
print(BigFloat.from_string("7e1000000000", 53).to_string(17))
# 6.9999999999999999E+1000000000
```

`7e1000000000` is not exactly a 53-bit float, so the second line shows the
digits of the nearest one.

`to_float64()` is exact for a 53-bit value in the normal range of a double.
A subnormal double has fewer than 53 bits, so there the value is rounded
again, and that second rounding can be one step off. Converting from a wider
precision avoids that.

<!-- mdbook: page file="bigfloat/choosing.md" -->
### BigFloat, Decimal, or MPF

Use `Decimal` when the arithmetic has to be decimal — money, anything whose
digits are the point, anything that has to agree with Python's
`decimal.Decimal`. Use `BigFloat` for scientific computation at a chosen
precision, where binary is the natural base and the question is whether the
last bit is right.

`MPF`, a float that wraps the MPFR library, is in the source at
`decimo.mpf.mpf.MPF`. It is not exported and its interface may change. Using
it needs MPFR and a C wrapper. It is kept to test and benchmark `BigFloat`
against.

<!-- mdbook: page file="rational/index.md" -->
## Part IV — Rational (`Frac`)

An exact fraction of two arbitrary-precision integers. Nothing is ever
rounded: a third is a third, and a third times three is one.

`Rational` is not in the prelude, which carries the four types most programs
reach for. Import it by name, as itself or under the short name `Frac`:

```mojo
from decimo import Frac, Rational
```

The value is always in lowest terms with a positive denominator, so two equal
values have the same two parts and `==` is a comparison of integers rather
than of fractions. The two parts are the fields `numerator` and `denominator`:

```mojo
var r = Rational(6, -8)
print(r.numerator, r.denominator)   # -3 4
```

<!-- mdbook: page file="rational/construction.md" -->
### Construction (Rational)

```mojo
from decimo import Rational

print(Rational(3, 4))                      # 3/4
print(Rational(BigInt(6), BigInt(8)))      # 3/4, reduced on the way in
print(Rational("22/7"))                    # 22/7
print(Rational("0.25"))                    # 1/4, a decimal literal
print(Rational(10**30))                    # 1000000000000000000000000000000, a literal of any size
print(Rational.from_float_scalar(0.1))     # 3602879701896397/36028797018963968
```

The float constructor is exact and that is the point of it: a double holding
"0.1" is not a tenth, and this is the fraction it really holds. Use
`Rational("0.1")` for the tenth.

<!-- mdbook: page file="rational/arithmetic.md" -->
### Arithmetic (Rational)

The four operations, the comparisons and the in-place forms are all exact.
Multiplication and division reduce across the two fractions before
multiplying, so the intermediates stay near the size of the answer rather
than growing to the product of the denominators.

```mojo
from decimo import Rational

print(Rational(1, 2) + Rational(1, 3))     # 5/6
print(Rational(1, 2) / Rational(1, 3))     # 3/2
print(Rational(1, 3) < Rational(1, 2))     # True

var x = Rational(1, 2)
x += Rational(1, 3)                        # 5/6
x **= 3                                    # 125/216
```

An `Int` or a `BigInt` works on either side of an operator, so `1 + x` works
as `x + 1` does. In a comparison it goes on the right, because Mojo has no
reflected comparisons: `x > 1` works, but `1 < x` does not compile.

```mojo
var x = Rational(7, 2)
print(1 + x)                               # 9/2
print(BigInt(3) * x)                       # 21/2
print(1 / x)                               # 2/7
```

`//` rounds the quotient toward negative infinity, and `%` is what is left,
with the sign of the divisor, as in Python's `Fraction`. Both return a
`Rational`, so `//=` keeps the type; `to_integer()` gives a `BigInt`.

```mojo
print(Rational(-7, 2) // 1)                # -4
print(Rational(-7, 2) % 1)                 # 1/2
var q_and_r = Rational(7, 2).__divmod__(Rational(2, 3))
print(q_and_r[0], q_and_r[1])              # 5 1/6
```

A power takes a whole exponent, which may be negative:

```mojo
print(Rational(3, 2) ** 7)                 # 2187/128
print(Rational(3, 2) ** -2)                # 4/9
```

A fractional exponent is not accepted. Python's `Fraction` answers one with a
float, which throws away the exactness the type exists for; ask `BigFloat`
for that answer instead, where the precision is yours to choose.

<!-- mdbook: page file="rational/rounding.md" -->
### Rounding (Rational)

The four roundings all return a `Rational` with a denominator of one, and the
standard library's functions take this type:

```mojo
from decimo import Rational

from std.math import ceil, floor, trunc

var half_down = Rational(-7, 2)
print(floor(half_down))                    # -4
print(ceil(half_down))                     # -3
print(trunc(half_down))                    # -3, toward zero
print(round(half_down))                    # -4
print(round(Rational(5, 2)))               # 2, halves go to the even side
print(round(Rational(1, 8), 2))            # 3/25, which is 0.12
```

`round(x, n)` takes a negative `n` to round above the decimal point, as
Python's does: `round(Rational(1350), -2)` is 1400.

<!-- mdbook: page file="rational/closest-fraction.md" -->
### Closest Fraction (Rational)

`limit_denominator` answers the closest fraction whose denominator is at most
the limit, which is how a long exact value becomes a short readable one:

```mojo
from decimo import Rational

var pi_ish = Rational(BigInt(31415926535), BigInt(10000000000))
print(pi_ish.limit_denominator(BigInt(10)))     # 22/7
print(pi_ish.limit_denominator(BigInt(1000)))   # 355/113
```

It walks the continued fraction of the value, so the work is proportional to
the length of that walk and not to the size of the denominator it starts
from. Where two fractions are equally close it returns the same one Python's
`Fraction` does, which is not always the one with the smaller denominator.

<!-- mdbook: page file="rational/conversions.md" -->
### Conversions (Rational)

```mojo
from decimo import Rational

print(Rational(1, 3).to_float())           # 0.3333333333333333
print(Rational(1, 3).to_bigdecimal(20))    # 0.33333333333333333333
print(Rational(1, 3).to_bigfloat(100))     # the 100-bit float nearest 1/3
print(Rational(-7, 2).to_integer())        # -3, truncated toward zero
print(Rational(-7, 2).reciprocal())        # -2/7
```

`to_bigdecimal` takes the digits to keep, because a third has no decimal
expansion that ends, and `to_bigfloat` the bits. Everything else here is
exact.

<!-- mdbook: page file="bigcomplex/index.md" -->
## Part V — BigComplex (`BComplex`)

A complex number whose real and imaginary parts are each a `Decimal`. The
parts are held exactly as written, so `0.1+0.2j` is one tenth plus two tenths
times `i`, and they round as a `Decimal` rounds.

`BigComplex` is not in the prelude. Import it by name, as itself or under the
short name `BComplex`:

```mojo
from decimo import BigComplex, BComplex
```

The two parts are the fields `real` and `imag`, as in Python.

<!-- mdbook: page file="bigcomplex/construction.md" -->
### Construction and Text (BigComplex)

```mojo
from decimo import BigComplex

var z = BigComplex("1.5-2j")                    # from text
var w = BigComplex(Decimal("0.5"), Decimal(1))  # from two parts
var x: BigComplex = 3                           # a literal, Int or Decimal converts
print(z, w, x)              # (1.5-2j) (0.5+1j) (3+0j)
print(BigComplex("-j"))     # -1j
print(z.real, z.imag)       # 1.5 -2
```

Text reads as Python's `complex()` reads it: `1.5`, `2j`, `1.5-2j` or
`(1.5-2j)`, with whitespace around the number or inside the brackets but not
between its parts. `i` may stand for `j`. Infinity and NaN are refused,
because a `Decimal` has neither. `print()` and `String()` write the form of
Python's `repr(complex)`, with each part as a `Decimal` prints it: `(1.50-2j)`
where Python writes `(1.5-2j)`. The text reads back in Python and in Decimo.

A zero part keeps its sign, as in Python: `-0-0j` is not written as `0j`,
though the two are equal.

<!-- mdbook: page file="bigcomplex/arithmetic.md" -->
### Arithmetic (BigComplex)

```mojo
var z = BigComplex("1.5-2j")
var w = BigComplex("0.5+1j")
print(z * w)                     # (2.75+0.5j)
print(z / w)                     # (-1-2j)
print(BigComplex("1+1j") / 3)    # each part to 28 digits
print(z.multiply(w))             # exact
print(z.true_divide(w, 50))      # each part to 50 digits
print(-z, z.conjugate())         # (-1.5+2j) (1.5+2j)
```

The operators work as `Decimal`'s do. `+`, `-`, `*` and `/` round each part
to 28 significant digits, half to even. `add()`, `subtract()` and
`multiply()` are exact unless given a precision, and `true_divide()` takes
one, 28 by default. Each method also takes a rounding mode.

A product or quotient is worked out exactly and then rounded once per part,
so each part is the correctly rounded value of the true result. `==` compares
the values of both parts. There is no `<`, since complex numbers have no
order.

<!-- mdbook: page file="bigcomplex/modulus-and-angle.md" -->
### Modulus and Angle (BigComplex)

```mojo
var z = BigComplex("3+4j")
print(z.abs())                   # 5
print(BigComplex("1+1j").abs())  # 1.414213562373095048801688724
print(BigComplex("1j").arg())    # 1.570796326794896619231321692
print(BigComplex("-1-0j").arg()) # -3.141592653589793238462643383
```

`abs()` is the distance from zero and `arg()` the angle from the positive real
axis, in radians from `-π` to `π`. Both return a `Decimal`, correctly
rounded, and take a precision and a rounding mode. As in Python's
`cmath.phase()`, the sign of a zero imaginary part decides which side of the
negative real axis the number is on: `-1+0j` gives `π` and `-1-0j` gives `-π`.

<!-- mdbook: page file="bigcomplex/exp-and-log.md" -->
### Square Root, Exponential and Logarithm (BigComplex)

*To be in v0.18.0:* <!-- [forthcoming] --> `sqrt()`, `exp()` and `ln()`.

```mojo
print(BigComplex("3+4j").sqrt())     # (2+1j)
print(BigComplex("-4").sqrt())       # 2j
print(BigComplex("1+1j").exp(10))    # (1.468693940+2.287355287j)
print(BigComplex("1+1j").ln(10))     # (0.3465735903+0.7853981634j)
```

Each takes a precision, 28 digits by default, and a rounding mode. The real
and the imaginary part are each correctly rounded to that many digits, even
when one is far smaller than the other.

`sqrt()` returns the root whose real part is not negative. `ln()` returns
`ln(abs())` as the real part and `arg()` as the imaginary part, and raises for
zero. Both have a cut along the negative real axis. There the sign of a zero
imaginary part picks the side, as in Python's `cmath`: the square root of
`-4+0j` is `2j`, and that of `-4-0j` is `-2j`.

<!-- mdbook: page file="bigcomplex/power.md" -->
### Power (BigComplex)

*To be in v0.18.0:* <!-- [forthcoming] --> `power()` and `**`.

```mojo
var z = BigComplex("1+2j")
print(z ** 2)                                # (-3+4j)
print(BigComplex("3+4j") ** Decimal("1.5"))  # (2+11j)
print(z.power(10, exponent=BigComplex("1j")))
# (0.2291401860+0.2381701151j)
```

The exponent can be a `BigComplex`, a `Decimal` or an `Int`. `**` rounds each
part to 28 digits. `power()` takes a precision and a rounding mode, and the
exponent by keyword. Each part is correctly rounded, and a power that is exact
comes out exact.

The result is the principal value, `exp(w * ln(z))`. So the cut of `ln()` is
also that of a power: `(-4+0j) ** 0.5` is `2j` and `(-4-0j) ** 0.5` is `-2j`.
Zero to a power with a positive real part is zero. A negative real part raises
`ZeroDivisionError`. `0 ** 0` raises `ValueError`, as for `Decimal`.

`power()` raises in two extreme cases. The first is a complex exponent when it
and the base have extremely small parts of very different sizes. A directed
rounding mode may then find no answer, as for `(1+1E-1000000000j)` to the power
`2+1E-2000000000j`. The second is an angle too large to reduce to one turn, as
for `(0.6+0.8j) ** Decimal("1E+1000000000")`.

<!-- mdbook: page file="bigcomplex/trigonometric.md" -->
### Circular and Hyperbolic Functions (BigComplex)

*To be in v0.18.0:* <!-- [forthcoming] --> `sin()`, `cos()`, `tan()`, `sinh()`,
`cosh()` and `tanh()`.

```mojo
var z = BigComplex("1+2j")
print(z.sin(10))   # (3.165778513+1.959601041j)
print(z.cosh(10))  # (-0.6421481247+1.068607421j)
print(z.tan(10))   # (0.03381282608+1.014793616j)
```

Each takes a precision, 28 digits by default, and a rounding mode. Angles are
in radians. The real and the imaginary part are each correctly rounded, and the
signs of zeros follow Python's `cmath`.

A part too large or too small to represent raises `OverflowError`. For
`tan(1+1E+19j)` that is the real part, which is far below the smallest
`Decimal`. As for `Decimal`, the time and memory grow with the exponent of the
angle, so that of `1E+1000000` is out of reach.

<!-- mdbook: page file="bigcomplex/inverse_trigonometric.md" -->
### Inverse Circular and Hyperbolic Functions (BigComplex)

*To be in v0.18.0:* <!-- [forthcoming] --> `arcsin()`, `arccos()`, `arctan()`,
`arcsinh()`, `arccosh()` and `arctanh()`.

```mojo
var z = BigComplex("1+2j")
print(z.arcsin(10))   # (0.4270785864+1.528570919j)
print(z.arccosh(10))  # (1.528570919+1.143717740j)
print(z.arctan(10))   # (1.338972522+0.4023594781j)
```

Each takes a precision, 28 digits by default, and a rounding mode. The real and
the imaginary part are each correctly rounded.

The branch cuts are those of Python's `cmath`. On a cut, the sign of the zero
part picks the side:

```mojo
print(BigComplex("2+0j").arcsin(10))  # (1.570796327+1.316957897j)
print(BigComplex("2-0j").arcsin(10))  # (1.570796327-1.316957897j)
```

| Function                      | Branch cuts                                   |
| ----------------------------- | --------------------------------------------- |
| `arcsin`, `arccos`, `arctanh` | The real axis below `-1` and above `1`        |
| `arccosh`                     | The real axis below `1`                       |
| `arcsinh`, `arctan`           | The imaginary axis below `-1j` and above `1j` |

`arctanh()` of `1` and `-1`, and `arctan()` of `1j` and `-1j`, raise
`ValueError`. A part too small to represent raises `OverflowError`.

<!-- mdbook: page file="bigcomplex/gamma.md" -->
### Gamma Function (BigComplex)

*To be in v0.18.0:* <!-- [forthcoming] --> `gamma()`, `lgamma()`,
`digamma()` and `beta()`.

```mojo
var z = BigComplex("1+2j")
print(z.gamma(10))                       # (0.1519040027+0.01980488016j)
print(z.lgamma(10))                      # (-1.876078786+0.1296463163j)
print(BigComplex("100+200j").lgamma(10)) # (217.7733313+992.1387925j)
```

Each takes a precision, 28 digits by default, and a rounding mode. The real and
the imaginary part are each correctly rounded.

`lgamma()` is the logarithm of `gamma()`. Its real part is
`ln(gamma().abs())`. Its imaginary part changes continuously with `z`, so it is
not always between `-π` and `π`, as the last line shows. The branch cut is the
negative real axis, where the sign of a zero imaginary part picks the side:

```mojo
print(BigComplex("-0.5+0j").lgamma(10))  # (1.265512123-3.141592654j)
print(BigComplex("-0.5-0j").lgamma(10))  # (1.265512123+3.141592654j)
```

For a real number, `Decimal.lgamma()` is the real part of this.

`digamma()` is the derivative of `lgamma()`. It has no branch cut:

```mojo
print(BigComplex("1+2j").digamma(10))    # (0.7145915154+1.320807283j)
```

`beta()` takes the second value as a keyword. A part that is exactly zero is
`0`:

```mojo
var w = BigComplex("3+4j")
print(z.beta(10, other=w))               # (-0.06127416745+0.1975197562j)
print(z.beta(10, other=z.conjugate()))   # (0.02346705931+0j)
```

The values can be extremely large or small:

```mojo
var tiny = BigComplex("1E-5000+2E-5000j")
print(tiny.beta(10, other=w))            # (2.000000000E+4999-4.000000000E+4999j)
```

In some cases with an exponent above 1000 or below -1000, `beta()` cannot find
the digits of the result and raises an error. This is mostly so if both values
and their sum are that large, or if a part of the result is extremely close to a
short number.

Zero and the negative integers raise `ValueError`. For `beta()` that is so if
either value is one of them, except that two real values can still have a result:
`beta(-2, 1)` is `-0.5`. If only the sum is zero or a negative integer, `beta()`
is zero. A part too large or too small
to represent raises `OverflowError`. When it is `gamma()` that is too large,
`lgamma()` can still be used, up to about the largest exponent a `Decimal` has.

<!-- mdbook: page file="bigcomplex/error-function.md" -->
### Error Function (BigComplex)

*To be in v0.18.0:* <!-- [forthcoming] --> `erf()` and `erfc()`.

```mojo
var z = BigComplex("1+2j")
print(z.erf(10))                         # (-0.5366435658-5.049143703j)
print(z.erfc(10))                        # (1.536643566+5.049143703j)
```

Each takes a precision, 28 digits by default, and a rounding mode. The real and
the imaginary part are each correctly rounded.

`erfc(z)` is `1 - erf(z)`, with every digit right where the subtraction would
leave none:

```mojo
print(BigComplex("20+1j").erfc(10))      # (-1.030180008E-175-1.041515507E-175j)
```

A part too large or too small to represent raises `OverflowError`. So does a `z`
with two extremely large parts, such as `1E+1000000000+1E+1000000000j`, whose
angle would take too many digits of `π`.

<!-- mdbook: page file="bigcomplex/zeta-function.md" -->
### Zeta Function (BigComplex)

*To be in v0.18.0:* <!-- [forthcoming] --> `zeta()`.

`zeta(z)` is the Riemann zeta function. The second value here is next to its
first zero with a real part of `1/2`:

```mojo
print(BigComplex("2+3j").zeta(10))       # (0.7980219851-0.1137443081j)
print(BigComplex("0.5+14.1347j").zeta(10))
# (0.000003135364221-0.00001969336046j)
```

It takes a precision, 28 digits by default, and a rounding mode. The real and
the imaginary part are each correctly rounded.

One raises `ValueError`. A part too large or too small to represent raises
`OverflowError`.

The time grows with the imaginary part of `z`. Beyond about `8E+6` it raises
`OverflowError`, unless the real part is large enough for a few terms of
`1 + 1/2^z + 1/3^z + ...` to do. An extremely large one, from `1E+10000` on, can
raise even then.

<!-- mdbook: page file="decimal128/index.md" -->
## Part VI — Decimal128 (`Dec128`)

A decimal of fixed size, like `System.Decimal` in C# and .NET. It fits in 128
bits and holds up to 29 digits, with 0 to 28 of them after the point. It never
uses the heap, so it is fast and cheap to copy.

| Property        | Value                                                    |
| --------------- | -------------------------------------------------------- |
| Name            | `Decimal128`                                             |
| Alias           | `Dec128`                                                 |
| Value           | `(-1)^sign * coefficient * 10^(-scale)`                  |
| Coefficient     | 96 bits, from 0 to `2^96 - 1`                            |
| Scale           | 0 to 28 (`Dec128.MAX_SCALE`)                             |
| Digits          | Up to 29 (`Dec128.MAX_NUM_DIGITS`)                       |
| Largest value   | `Dec128.MAX()`, which is `79228162514264337593543950335` |
| Smallest step   | `1E-28`                                                  |
| Special values  | None: no NaN and no infinity, but `-0` is kept           |
| Rounding        | Half to even, the only mode for arithmetic and functions |
| Memory          | 16 bytes, no heap                                        |
| .NET equivalent | `System.Decimal`                                         |

The scale is the number of digits after the point, and a value keeps it:
`Dec128("1.50")` prints as `1.50` and is equal to `Dec128("1.5")`.

```mojo
var price = Dec128("19.99")
print(price * Dec128(3))                # 59.97
print(Dec128.MAX())                     # 79228162514264337593543950335
print(Dec128.MIN())                     # -79228162514264337593543950335
```

#### Decimal128 or Decimal <!-- omit from toc -->

Both are decimal types, so `0.1 + 0.2` is `0.3` in both. The difference is
size.

|                        | `Decimal128`                    | `Decimal`                     |
| ---------------------- | ------------------------------- | ----------------------------- |
| Digits                 | Up to 29                        | Any number                    |
| Digits after the point | 0 to 28                         | Any number                    |
| A result too large     | Raises `OverflowError`          | Grows                         |
| A result below `1E-28` | Rounds to zero                  | Kept                          |
| Arithmetic rounds to   | 29 digits, at most 28 after `.` | 28 significant digits         |
| Precision              | Fixed                           | Can be chosen                 |
| Functions              | Roots, powers, exp, log, trig   | Also inverse trig, hyperbolic |
| Memory                 | 16 bytes, no heap               | Grows on the heap             |

Choose `Dec128` for numbers that fit in 29 digits and have different numbers of
decimal places, when speed and a fixed size matter. It also matches .NET
`System.Decimal`, and it reads and writes the IEEE 754 decimal128 bytes that
BSON stores.

Choose [`FixedPointDecimal`](#part-vii--fixedpointdecimal) for prices, amounts
and rates, whose decimal places you know when you write the program.

Choose `Decimal` when a value can have more than 29 digits, when you need a
precision of your choice, a function that `Dec128` lacks, or results that
match Python's `decimal` digit for digit.

```mojo
print(Dec128(100) / Dec128(3))          # 33.333333333333333333333333333
print(Decimal(100) / Decimal(3))        # 33.33333333333333333333333333
```

`Dec128` fills its 29 digits; `Decimal` rounds to 28 significant digits.

`Dec128` is in the prelude. Its traits are listed in
[Appendix B](#appendix-b--traits-implemented).

<!-- mdbook: page file="decimal128/construction.md" -->
### Construction (Decimal128)

A `Dec128` can be built from an `Int`, an integer literal, a `String`, a float,
any integer scalar, or its raw parts.

| Constructor                                    | Example                                      | Result                 |
| ---------------------------------------------- | -------------------------------------------- | ---------------------- |
| `Dec128()`                                     | `Dec128()`                                   | `0`                    |
| `Dec128(n)`                                    | `Dec128(-42)`                                | `-42`                  |
| `Dec128(n, scale)`                             | `Dec128(12345, 2)`                           | `123.45`               |
| `Dec128(s)`, `Dec128.from_string(s)`           | `Dec128("1.50")`                             | `1.50`                 |
| `Dec128(f)`                                    | `Dec128(2.5)`                                | `2.5`                  |
| `Dec128.from_int(n, scale)`                    | `Dec128.from_int(-5, 3)`                     | `-0.005`               |
| `Dec128.from_integral_scalar(v)`               | `Dec128.from_integral_scalar(UInt64.max)`    | `18446744073709551615` |
| `Dec128.from_float_scalar(v)`                  | `Dec128.from_float_scalar(Float32(0.5))`     | `0.5`                  |
| `Dec128.from_uint128(c, scale, sign)`          | `Dec128.from_uint128(314, 2)`                | `3.14`                 |
| `Dec128.from_components(l, m, h, scale, sign)` | `Dec128.from_components(150, 0, 0, 2, True)` | `-1.50`                |
| `Dec128.from_words(l, m, h, flags)`            | `Dec128.from_words(150, 0, 0, 0x80020000)`   | `-1.50`                |
| `Dec128.from_decimal(d)`                       | `Dec128.from_decimal(Decimal("2.5"))`        | `2.5`                  |
| `Dec128.from_ieee754(bits)`                    | See [IEEE 754](#ieee-754-decimal128-bytes)   |                        |

The constants are static methods: `Dec128.ZERO()`, `ONE()`, `MAX()`, `MIN()`,
`PI()` and `E()`. `zero()` and `one()` are the same values for generic code.

#### From `Int` <!-- omit from toc -->

```mojo
var a = Dec128(42)
var b = Dec128(12345, 2)                # 123.45: the second number is the scale
var c = Dec128("1.23") + 1              # 2.23: an Int converts implicitly
```

The scale must be from 0 to 28. `Dec128(1, 29)` raises.

Text that is not a number raises `ValueError`, and a number that does not fit
raises `OverflowError`.

An integer scalar other than `Int`, such as `Int64` or `UInt128`, goes through
`from_integral_scalar()`. It raises `OverflowError` above `Dec128.MAX()`,
which only 128-bit and 256-bit scalars can reach. `Dec128(Int64(-5))` does
the same.

#### From an integer literal <!-- omit from toc -->

```mojo
var a: Dec128 = 123
var b: Dec128 = -79228162514264337593543950335   # Dec128.MIN()
```

A literal wider than `Int` works directly, up to `Dec128.MAX()`. A literal
beyond that is a compile-time error, which suggests `BigDecimal` instead:

```text
var c: Dec128 = 79228162514264337593543950336
# error: the literal is beyond what a Decimal128 can hold; use a BigDecimal instead
```

#### From `String` <!-- omit from toc -->

```mojo
print(Dec128("123.4500"))               # 123.4500, the scale is kept
print(Dec128("-1.5E-3"))                # -0.0015
print(Dec128("1.5e3"))                  # 1500
print(Dec128("1_000_000.50"))           # 1000000.50
print(Dec128("0.12345678901234567890123456789"))  # 0.1234567890123456789012345679
print(Dec128("1E-30"))                  # 0.0000000000000000000000000000
print(Dec128("1.234,50", separator=".", decimal_point=","))  # 1234.50
```

The text may have digits, one `.`, a sign in front, and an exponent after `e`
or `E`. A single `_` between two digits and whitespace around the number are
ignored. For anything else, see
[Separators and decimal points](#separators-and-decimal-points).

- More than 28 digits after the point are rounded, half to even.
- A value below `1E-28` rounds to zero; it does not raise.
- An integer part beyond `Dec128.MAX()` raises `OverflowError`.
- An empty string, or one with no digits such as `"."`, raises `ValueError`.

#### From a float <!-- omit from toc -->

```mojo
print(Dec128(2.5))                                  # 2.5
print(Dec128(0.1))                                  # 0.1
print(Dec128.from_float_scalar(Float32(0.1)))       # 0.100000001490116119384765625
```

This conversion is not exact. The float `0.1` really holds
`0.1000000000000000055511151231...`, but `Dec128(0.1)` gives `0.1`: the digits
after the point are worked out in floating point, and they stop where that
runs out. Do not trust more than 15 digits. (`Decimal.from_float_scalar()` is
exact.) For an exact value, write a string.

Infinity, NaN and a float of `2^96` or more raise an error.

#### From raw parts <!-- omit from toc -->

A `Dec128` is four `UInt32` words. `low`, `mid` and `high` hold the 96-bit
coefficient, low word first. `flags` holds the scale in bits 16 to 23 and the
sign in bit 31; the other bits must be zero.

```mojo
var x = Dec128.from_words(150, 0, 0, 0x80020000)
print(x)                                # -1.50
print(x.low, x.mid, x.high, hex(x.flags))   # 150 0 0 0x80020000
print(Dec128.from_components(0, 0, 1, 0, False))  # 18446744073709551616, 2^64
```

`from_words()` checks the flags and raises `ValueError` on a bad bit or a scale
above 28. `from_components()` takes the scale and the sign as separate
arguments. The four-word constructor `Dec128(low, mid, high, flags)` checks
nothing in a release build; use `from_words()` for data from outside.

<!-- mdbook: page file="decimal128/arithmetic.md" -->
### Arithmetic and Rounding (Decimal128)

| Operation                           | Result                               |
| ----------------------------------- | ------------------------------------ |
| `x + y`, `x - y`, `x * y`           | Sum, difference, product             |
| `x / y`                             | Quotient                             |
| `x // y`                            | Quotient truncated toward zero       |
| `x % y`                             | Remainder, with the sign of `x`      |
| `x.__divmod__(y)`                   | `(x // y, x % y)` in one call        |
| `x ** n`, `x.power(n)`              | Power; `n` is an `Int` or a `Dec128` |
| `-x`, `+x`, `abs(x)`                | Negation, copy, absolute value       |
| `+=`, `-=`, `*=`, `/=`, `//=`, `%=` | In-place forms                       |
| `==`, `!=`, `<`, `<=`, `>`, `>=`    | Compare by value: `1.0 == 1.00`      |
| `x.max(y)`, `x.min(y)`              | The larger or the smaller            |
| `x.clamp(lower, upper)`             | `x` limited to `[lower, upper]`      |
| `x.fma(y, z)`                       | `x * y + z`, rounded once            |

```mojo
var a = Dec128("123456789.123456789")
var b = Dec128("1234.56789")
print(a + b)                            # 123458023.691346789
print(a * b)                            # 152415787654.32099750190521
print(Dec128(7) // Dec128(2), Dec128(-7) // Dec128(2))   # 3 -3
print(Dec128(7) % Dec128(2), Dec128(-7) % Dec128(2))     # 1 -1
print(Dec128("1.0") == Dec128("1.00"))  # True
```

`//` and `%` work as in Python's `decimal`, not as for Python's `int`. The
builtin `divmod()` does not take a `Dec128`; call `x.__divmod__(y)`.

#### How results round <!-- omit from toc -->

The scale of a result follows the same rules as `Decimal`; see
[Result exponents](#result-exponents-decimal-and-dec128). When the exact
result does not fit, digits after the point are dropped until it has at most
29 digits and at most 28 after the point. The rest is rounded half to even.
Operators have no other rounding mode.

```mojo
print(Dec128(2) / Dec128(3))            # 0.6666666666666666666666666667
print(Dec128(100) / Dec128(3))          # 33.333333333333333333333333333
print(Dec128("1E-28") / Dec128(2))      # 0.0000000000000000000000000000
```

The last result is half of `1E-28`, which rounds to the even side, zero. A
result below the smallest step becomes zero without an error.

`fma` rounds once where `x * y + z` rounds twice, so it can keep one more
digit:

```mojo
var pi = Dec128("3.141592653589793238462643383")
print(pi.fma(pi, Dec128("-9.8")))       # 0.0696044010893586188344909981
print(pi * pi + Dec128("-9.8"))         # 0.069604401089358618834490998
```

#### Overflow <!-- omit from toc -->

There is no infinity. When the integer part of a result does not fit, the
operation raises `OverflowError`:

```mojo
try:
    print(Dec128.MAX() + Dec128(1))
except e:
    print("OverflowError")              # this branch runs
print(Dec128.MAX() + Dec128("0.4"))     # 79228162514264337593543950335
```

The second sum is exact as `...335.4`, which rounds back to `Dec128.MAX()`.

#### Rounding <!-- omit from toc -->

`round(ndigits, rounding_mode)` rounds to `ndigits` places after the point,
half to even by default. A negative `ndigits` rounds to the left of the point.
It takes all seven modes of [RoundingMode](#roundingmode).

```mojo
var x = Dec128("123.456")
print(x.round(2))                       # 123.46
print(x.round(-1))                      # 120
print(x.round(2, ROUND_DOWN))           # 123.45
print(x.round(5))                       # 123.45600
print(round(x, 2))                      # 123.46
print(round(Dec128("2.5")))             # 2, halves go to the even side
```

A `round()` that would need more than 29 digits raises `OverflowError`. The
builtin `round(x, n)` does not raise: it returns `x` unchanged instead.

`quantize(exp)` rounds to the scale of `exp`; the value of `exp` does not
matter. `normalize()` removes trailing zeros.

```mojo
print(Dec128("19.999").quantize(Dec128("0.01")))   # 20.00
print(Dec128("1.2345").quantize(Dec128("0.01"), ROUND_UP))   # 1.24
print(Dec128("1.2345000").normalize())  # 1.2345
```

The integer part, the fraction and the sign are methods too:

```mojo
var y = Dec128("-3.75")
print(y.trunc(), y.floor(), y.ceil())   # -3 -4 -3
print(y.fract())                        # -0.75
print(y.signum())                       # -1
```

The standard library's `floor()`, `ceil()` and `trunc()` do not take a
`Dec128`; use these methods.

<!-- mdbook: page file="decimal128/math.md" -->
### Mathematical Functions (Decimal128)

The functions are methods. Each one works with extra digits inside and rounds
once at the end, half to even. When the extra digits cannot decide the last
digit, it runs again with more. There is no precision argument: the result
always has up to 29 digits and up to 28 after the point.

| Method                      | Computes                   | Raises when                                         |
| --------------------------- | -------------------------- | --------------------------------------------------- |
| `x.sqrt()`                  | Square root                | `x < 0`                                             |
| `x.cbrt()`                  | Cube root                  | —                                                   |
| `x.root(n)`                 | `n`-th root                | `n <= 0`, or `n` is even and `x < 0`                |
| `x.power(e)`, `x ** e`      | `x` to the power `e`       | `x < 0` and `e` has a fraction, `x = 0` and `e < 0` |
| `x.exp()`                   | `e` to the power `x`       | `x` above about 66.54                               |
| `x.ln()`                    | Natural logarithm          | `x <= 0`                                            |
| `x.log10()`                 | Base-10 logarithm          | `x <= 0`                                            |
| `x.log(base)`               | Logarithm in `base`        | `x <= 0`, `base <= 0` or `base = 1`                 |
| `x.sin()`, `x.cos()`        | Sine, cosine (radians)     | —                                                   |
| `x.tan()`, `x.sec()`        | Tangent, secant            | Very near `pi/2 + k * pi`, if the result is too big |
| `x.cot()`, `x.csc()`        | Cotangent, cosecant        | `x = 0`, or very near `k * pi`                      |
| `Dec128.PI()`, `Dec128.E()` | `pi` and `e`, 28 places    | —                                                   |
| `factorial(n)`              | `n!`, for `n` from 0 to 27 | `n < 0` or `n > 27`                                 |

Any function also raises `OverflowError` when its result is above
`Dec128.MAX()`.

`factorial` is a function, not a method. Import it with
`from decimo.decimal128.special import factorial`.

```mojo
print(Dec128(2).sqrt())                 # 1.4142135623730950488016887242
print(Dec128(-8).cbrt())                # -2
print(Dec128(2).root(5))                # 1.1486983549970350067986269468
print(Dec128(2) ** 10)                  # 1024
print(Dec128(2) ** Dec128("0.5"))       # 1.4142135623730950488016887242
print(Dec128(1).exp())                  # 2.7182818284590452353602874714
print(Dec128(10).ln())                  # 2.3025850929940456840179914547
print(Dec128(8).log(Dec128(2)))         # 3
print(Dec128(1).sin())                  # 0.8414709848078965066525023216
print(Dec128("1E20").sin())             # -0.6452512852657808442058117113
```

A large angle is reduced with enough digits of `pi`, so `sin(1E20)` is right
to the last digit.

#### What it lacks <!-- omit from toc -->

`Dec128` has no inverse trigonometric functions (`arcsin`, `arccos`, `arctan`,
`arctan2`), no hyperbolic functions or their inverses, and no `expm1`,
`log1p` or `hypot`. `Decimal` has all of them. Convert, compute, and convert
back:

```mojo
var x = Dec128("0.5")
var y = Dec128.from_decimal(Decimal(String(x)).arctan(precision=40))
print(y)                                # 0.4636476090008061162142562315
```

<!-- mdbook: page file="decimal128/conversion.md" -->
### Conversion and Queries (Decimal128)

#### To a string <!-- omit from toc -->

`Dec128` always prints in plain notation, never as `1E-7`. See
[Conversion and Output (Decimal)](#conversion-and-output-decimal) for how
this differs from `Decimal`.

```mojo
var x = Dec128("12345.678")
print(x)                                # 12345.678
print(x.to_string(scientific=True))     # 1.2345678E+4
print(x.to_string(engineering=True))    # 12.345678E+3
print(x.to_string(separator="_"))       # 12_345.678
print(repr(Dec128("1.50")))             # Decimal128("1.50")
```

`to_scientific_string()`, `to_eng_string()` and
`to_string_with_separators("_")` are short forms of the three calls above.
`decimal_point` works as for `Decimal`.

#### To numbers <!-- omit from toc -->

```mojo
var x = Dec128("-123.99")
print(Int(x))                           # -123, toward zero
print(x.to_int64())                     # -123
print(x.to_int128())                    # -123
print(x.to_uint128())                   # 123, the integer part of abs(x)
print(Float64(x))                       # -123.99
print(Dec128.MAX().to_int128())         # 79228162514264337593543950335
```

`Int(x)`, `to_int()` and `to_int64()` drop the fraction and raise when the
result does not fit in 64 bits. This is unlike `Decimal`, where `Int()` raises
on a fraction. `to_int128()` and `to_uint128()` never raise, since every
`Dec128` fits. `Float64(x)` never raises, but it may lose digits.

#### To and from `Decimal` <!-- omit from toc -->

```mojo
var d = Decimal(String(Dec128("1.50")))
print(d)                                # 1.50
var e = Dec128.from_decimal(Decimal("3.14159265358979323846264338327950288"))
print(e)                                # 3.1415926535897932384626433833
```

`from_decimal()` rounds half to even to 29 digits, at most 28 after the point. It raises
`OverflowError` when the integer part does not fit.

#### Raw parts <!-- omit from toc -->

```mojo
var x = Dec128("-1.50")
print(x.coefficient(), x.scale(), x.is_negative())   # 150 2 True
print(x.repr_words())                   # Decimal128(0x96, 0x0, 0x0, 0x80020000)
var y = Dec128.from_words(x.low, x.mid, x.high, x.flags)
print(y)                                # -1.50
```

`as_tuple()` gives `(is_negative, coefficient, scale)` in one call, and
`repr_components()` prints the five parts that `from_components()` takes.

#### IEEE 754 decimal128 bytes <!-- omit from toc -->

`to_ieee754()` writes the value in the IEEE 754 decimal128 interchange format,
binary integer decimal encoding (what BSON and Intel's library use). The
sixteen bytes come back as one `UInt128`. `from_ieee754()` reads them back.
Trailing zeros are kept, so `1.0` and `1` give different bytes.

```mojo
from decimo.ieee754 import decimal128_to_bytes

var bits = Dec128("1.0").to_ieee754()
print(hex(bits))                        # 0x303e000000000000000000000000000a
print(Dec128.from_ieee754(bits))        # 1.0
var bytes = decimal128_to_bytes(bits)   # little-endian by default, as in BSON
print(bytes[0])                         # 10
```

The format holds 34 digits and a far wider exponent, so `from_ieee754()` can
round, ties to even. It raises `OverflowError` for a value above
`Dec128.MAX()` and `ValueError` for an infinity or a NaN. A value below
`1E-28` rounds to zero. `decimal128_from_bytes()` turns sixteen bytes back
into the `UInt128`.

#### Queries <!-- omit from toc -->

| Method                           | Return    | Description                                 |
| -------------------------------- | --------- | ------------------------------------------- |
| `is_zero()`                      | `Bool`    | Zero, of any sign and scale                 |
| `is_negative()`                  | `Bool`    | The sign bit is set, also for `-0`          |
| `is_positive()`                  | `Bool`    | Greater than zero                           |
| `is_integer()`                   | `Bool`    | No fraction: `2.00` is an integer           |
| `is_one()`                       | `Bool`    | Equal to 1, at any scale                    |
| `is_odd()`                       | `Bool`    | The integer part is odd                     |
| `scale()`                        | `Int`     | Digits after the point                      |
| `coefficient()`                  | `UInt128` | The digits as an integer: 150 for `1.50`    |
| `number_of_significant_digits()` | `Int`     | Digits in the coefficient                   |
| `number_of_trailing_zeros()`     | `Int`     | Trailing zeros in the coefficient           |
| `adjusted()`                     | `Int`     | Exponent of the first digit: 2 for `123.45` |
| `same_quantum(y)`                | `Bool`    | Same scale as `y`                           |

```mojo
var x = Dec128("123.4500")
print(x.scale(), x.coefficient())       # 4 1234500
print(x.number_of_significant_digits(), x.number_of_trailing_zeros())  # 7 2
print(x.adjusted(), x.is_integer())     # 2 False
print(Dec128("2.00").is_integer(), Dec128("1.000").is_one())   # True True
```

<!-- mdbook: page file="fixedpoint/index.md" -->
## Part VII — FixedPointDecimal

A decimal whose number of decimal places belongs to its type, like `DECIMAL(12, 2)`
in SQL and the decimal columns of Apache Arrow, Parquet and Spark. It is made
for money, rates and tables, where every value of a kind has the same number of
decimal places.

```mojo
from decimo.prelude import *

comptime Price = FixedPointDecimal[12, 2]


def main() raises:
    var price: Price = 19.99
    var shipping = Price("4.50")
    print(price * 3 + shipping)         # 64.47
```

`FixedPointDecimal[12, 2]` has 12 digits **in all**, 2 of them after the
decimal point. So its largest value is `9999999999.99`, with 10 digits before the
point. Give the type a short name with `comptime`, as above.

`FixedDec` is a shorter name of the same type: `FixedDec[12, 2]` and
`FixedPointDecimal[12, 2]` can be mixed freely. Error messages show the full name.

| Property           | Value                                                    |
| ------------------ | -------------------------------------------------------- |
| Alias              | `FixedDec`                                               |
| `precision`        | 1 to 38, all digits together                             |
| `scale`            | 0 to `precision`, the digits after the point             |
| Result too large   | Raises `OverflowError`                                   |
| Special values     | None: no NaN, no infinity, no `-0`                       |
| Memory             | 16 bytes, no heap                                        |
| Stored as          | The integer `value * 10^scale`, as in an Arrow decimal128 |

#### Which decimal to use <!-- omit from toc -->

- **`FixedPointDecimal`**: you know the decimal places when you write the
  program. Prices, amounts, tax rates, a `DECIMAL` column.
- **`Dec128`**: the decimal places differ from value to value, and 29 digits
  are enough.
- **`Decimal`**: the numbers can have any size, you need functions such as
  `sqrt()` and `ln()`, or you are not sure.

#### Where a number is rounded <!-- omit from toc -->

There are two rules.

1. Between two types, nothing is rounded unless you name a rounding mode.
2. Within one type, `*`, `/` and `round()` round once, half to even unless you
   give another mode. `+`, `-` and `x * n` with an integer are exact.

`Int(x)` cuts the decimal places off and `Float64(x)` takes the nearest binary
fraction. Those two leave the decimal world, so the rules do not cover them.

Types with a different precision or scale are different types. The compiler
refuses `price + rate` if their types differ, because a hidden conversion could
round. The next pages show what to write instead.

<!-- mdbook: page file="fixedpoint/construction.md" -->
### Construction (FixedPointDecimal)

| Form                                     | If a digit would be lost     |
| ---------------------------------------- | ---------------------------- |
| `var x: Price = 5`, `var x: Price = 1.25` | Does not compile             |
| `Price(n)` with any integer              | Nothing can be lost          |
| `Price("1.25")`                          | Raises `ValueError`          |
| `Price("1.239", rounding_mode=.half_even)` | Rounds                       |
| `Price.from_unscaled(125)`               | Nothing can be lost: `1.25`  |
| `Price.from_fixed(x)`                    | Raises `ValueError`          |
| `Price.from_decimal128(x)`               | Raises `ValueError`          |
| `Price.from_bigdecimal(x)`               | Raises `ValueError`          |

The last three take `rounding_mode` too. A number that is too large raises
`OverflowError`, or does not compile if it is a literal.

A decimal literal is exact here: the compiler keeps `0.1` as one tenth and not
as a binary fraction.

```mojo
comptime Price = FixedPointDecimal[12, 2]
var a: Price = 0.1
print(a)                                # 0.10
print(Price("1.2300"))                  # 1.23
print(Price("1.239", rounding_mode=.half_even))   # 1.24
print(Price("1.234,56", separator=".", decimal_point=","))  # 1234.56
comptime VAT: FixedPointDecimal[5, 4] = 0.19
print(VAT)                              # 0.1900
```

`Price("1.239")` raises, and the error says what to do:

```text
"1.239" has more decimal places than FixedPointDecimal[12, 2] keeps, which is 2.
Name a rounding mode, such as `.half_even`, to round it.
```

A constant needs the literal form, as above: reading text can raise, which a
`comptime` value must not.

With `separator="."` and `decimal_point=","`, the text `1.5` is fifteen. Give
these arguments only for text that is written that way.

`Price(x)` does not take a `Float64` variable, since a binary fraction such as
`0.1` is not exactly one tenth. Go through a `Decimal` and round:

```mojo
comptime Price = FixedPointDecimal[12, 2]
var f = Float64(0.1) * 3
var d = Decimal.from_float_scalar(f)
print(d.round(20))                                          # 0.30000000000000004441
print(Price.from_bigdecimal(d, rounding_mode=.half_even))   # 0.30
```

<!-- mdbook: page file="fixedpoint/arithmetic.md" -->
### Arithmetic (FixedPointDecimal)

#### One type <!-- omit from toc -->

```mojo
comptime Price = FixedPointDecimal[12, 2]
var a = Price("10.00")
var b = Price("3.00")
print(a + b, a - b)                     # 13.00 7.00
print(a / b, a // b, a % b)             # 3.33 3.00 1.00
print(a * 3, a / 4, a + 1)              # 30.00 2.50 11.00
print(a * 1.5, a / 1.5)                 # 15.00 6.67
print(a.true_divide(b, .up))            # 3.34
print(Price("0.05") * Price("0.05"))    # 0.00
print(Price("1.50") * 0.19)             # 0.28
```

The product of two prices has four decimal places, and `*` keeps two of them.
That is why `0.05 * 0.05` is `0.00`. `1.50 * 0.19` is `0.285`, which half to even
makes `0.28`; most tax rules want `0.29`. For a tax or a discount, use
`multiply_to` below.

A literal is read as the type of the number beside it, so `a * 0.0825` does not
compile for a price with two decimal places.

`//` cuts toward zero and `%` has the sign of the first number, as with the
other decimals. For both at once, write `a.__divmod__(b)`; the built-in `divmod`
does not take the decimal types. An integer variable works in `a * n` and
`a / n`. For `+`, `-`, `//` and `%`, make it a price first: `a + Price(n)`.

#### Two types <!-- omit from toc -->

| You want                       | Write                                     |
| ------------------------------ | ----------------------------------------- |
| A product, rounded once        | `price.multiply_to[12, 2](rate, .half_up)` |
| A quotient, rounded once       | `price.true_divide_to[12, 2](rate, .half_up)` |
| The exact sum                  | `a.add_exact(b)`, `a.subtract_exact(b)`   |
| The exact product              | `a.multiply_exact(b)`                     |
| The same number, another type  | `a.rescale[12, 2]()`, raises if a digit would be lost |
| A rounded number, another type | `a.rescale[12, 2](.half_up)`              |
| To compare                     | `a.rescale[12, 2]() < b`                  |

```mojo
comptime Price = FixedPointDecimal[12, 2]
comptime Rate = FixedPointDecimal[5, 4]
var net = Price("1.50")
var tax = Rate("0.1900")
print(net.multiply_to[12, 2](tax, .half_up))      # 0.29
print(net.multiply_exact(tax))                    # 0.285000
print(net.add_exact(tax))                         # 1.6900
print(Price.from_fixed(net.multiply_exact(tax), rounding_mode=.half_up))  # 0.29
```

The last line does the same as the first and names the type only once.

The exact results have a wider type, so they always fit: a sum gets one digit
more before the point, and a product has the digits of both numbers. Arrow and
Spark declare a product with one digit more, so `rescale` it to write such a
column. The type is part of the program, and you can write it out:

```mojo
var net = FixedPointDecimal[12, 2]("1.50")
var tax = FixedPointDecimal[5, 4]("0.1900")
var sum: FixedPointDecimal[15, 4] = net.add_exact(tax)
var product: FixedPointDecimal[17, 6] = net.multiply_exact(tax)
print(sum, product)                     # 1.6900 0.285000
```

An exact result with more than 38 digits does not compile. Use `multiply_to`, or
`rescale` the numbers to fewer digits first.

#### When the compiler refuses <!-- omit from toc -->

`price + rate` gives

```text
value passed to 'other' cannot be converted from 'FixedPointDecimal[Int(5), Int(4)]'
to 'FixedPointDecimal[Int(12), Int(2)]'
```

and `price * rate` says that there is no matching method, as `*` takes numbers
too. Both mean the same: the two types differ. Use a line of the table above.

`price.multiply_to[12, 2](0.0825, .half_up)` does not compile either, because the
literal has no precision or scale there. Give it a type first:

```mojo
var price = FixedPointDecimal[12, 2]("19.99")
var rate: FixedPointDecimal[5, 4] = 0.0825
print(price.multiply_to[12, 2](rate, .half_up))    # 1.65
```

#### Round once <!-- omit from toc -->

Rounding a rounded number can give another result than rounding the exact one.
The interest of one day is a product and a quotient. Keep the product exact, and
let the division round:

```mojo
var balance = FixedPointDecimal[14, 2]("9989.03")
var rate = FixedPointDecimal[6, 6]("0.043300")
var exact = balance.multiply_exact(rate)
print(exact.true_divide_to[14, 2](365, .half_up))           # 1.18
# The same in two steps, rounded twice:
print((exact / 365).rescale[14, 2](.half_up))               # 1.19
# Thirty days:
print((exact * 30).true_divide_to[14, 2](365, .half_up))    # 35.55
```

`x.round(1)` rounds to one decimal place and keeps the type. The built-in
`round(x, 1)` does not take this type, because it cannot raise when the result
does not fit.

```mojo
var x = FixedPointDecimal[12, 2]("123.45")
print(x.round(1), x.round(1, .half_up))    # 123.40 123.50
print(x.round(0, .floor), x.round(-2))     # 123.00 100.00
```

<!-- mdbook: page file="fixedpoint/recipes.md" -->
### Recipes (FixedPointDecimal)

#### An invoice <!-- omit from toc -->

```mojo
from decimo.prelude import *

comptime Price = FixedPointDecimal[12, 2]
comptime Rate = FixedPointDecimal[5, 4]


def main() raises:
    var prices: List[Price] = [19.99, 5.25, 0.99]
    var quantities = [3, 1, 10]
    var tax: Rate = 0.0825

    var net = Price.zero()
    for i in range(len(prices)):
        net += prices[i] * quantities[i]
    var tax_amount = net.multiply_to[12, 2](tax, .half_up)
    print(net, tax_amount, net + tax_amount)    # 75.12 6.20 81.32
```

Rounding the tax of each line and adding up can give a few cents more or less
than the tax of the total. The law or the contract says which one to use.

To find the tax inside a price that includes it, divide the exact product once:

```mojo
var gross = FixedPointDecimal[12, 2]("119.99")
var rate: FixedPointDecimal[5, 4] = 0.19
var inside = gross.multiply_exact(rate).true_divide_to[12, 2](rate + 1, .half_up)
print(inside)                                   # 19.16
```

#### Splitting a bill <!-- omit from toc -->

A third of `100.00` is `33.33`, and three of them are one cent short. Divide the
cents, and give the cents that are left to the first ones:

```mojo
comptime Price = FixedPointDecimal[12, 2]
var bill = Price("100.00")
var people = 3
var parts = List[Price]()
var share = bill.unscaled() // Int128(people)
var left = bill.unscaled() % Int128(people)
for i in range(people):
    var cents = share + Int128(1 if Int128(i) < left else 0)
    parts.append(Price.from_unscaled(cents))
print(parts[0], parts[1], parts[2])         # 33.34 33.33 33.33
```

This is for a bill that is not negative.

#### Adding up a column <!-- omit from toc -->

A sum of many values can need more digits than each of them, and the sum raises
on the way although the total would fit. Products of two values are rounded one
by one. So add in a wider type:

```mojo
comptime Price = FixedPointDecimal[5, 2]
var column = List[Price](length=100, fill=0.05)
var total = FixedPointDecimal[38, 2].zero()
var squares = FixedPointDecimal[38, 4].zero()
for x in column:
    total += x.rescale[38, 2]()
    squares += x.multiply_exact(x).rescale[38, 4]()
print(total, squares)                       # 5.00 0.2500
```

If the exact product would pass 38 digits, use
`x.multiply_to[38, 4](y, .half_even)`. A column with 38 digits has no wider type
yet; its sum raises if it does not fit.

The same is true of a function for any `Numeric` type, such as a matrix product:
it adds and multiplies in the type it gets.

#### A function for any precision <!-- omit from toc -->

```mojo
from decimo.prelude import *


def with_tax[
    p: Int, s: Int
](net: FixedPointDecimal[p, s], tax: FixedPointDecimal[5, 4]) raises -> (
    FixedPointDecimal[p, s]
):
    return net + net.multiply_to[p, s](tax, .half_up)


def main() raises:
    print(with_tax(FixedPointDecimal[12, 2]("10.00"), 0.0825))   # 10.83
    print(with_tax(FixedPointDecimal[18, 4]("10.00"), 0.0825))   # 10.8250
```

A type without digits before the point, such as `FixedPointDecimal[5, 5]`, has no
1. Generic code works with it until it calls `T.one()`, which does not compile.

#### Columns from Arrow, Parquet and databases <!-- omit from toc -->

A `List[FixedPointDecimal[12, 2]]` has the layout of an Arrow `decimal128(12, 2)`
column on a little-endian machine, which is every machine Mojo runs on today.
Arrow uses 16 bytes by default, and Spark exports every decimal that way.

- Mojo wants 16-byte values at addresses that are multiples of 16. Arrow only
  recommends 64 bytes and allows 8, so copy a buffer that is not aligned.
- Call `is_valid()` on values from another program, before any arithmetic. It is
  `False` if the integer has more digits than the type. Such a value gives wrong
  numbers later.
- Parquet and Arrow also store short decimals in 4 or 8 bytes. Take those one by
  one with `from_unscaled`, which accepts any integer type:

```mojo
comptime Price = FixedPointDecimal[9, 2]
var stored: List[Int32] = [1999, 450, -25]
var prices = List[Price]()
for value in stored:
    prices.append(Price.from_unscaled(value))
print(prices[0], prices[1], prices[2])      # 19.99 4.50 -0.25
# And back: nine digits always fit in an Int32.
print(Int32(prices[0].unscaled()))          # 1999
```

This copies the bytes of a column into a list:

```mojo
from std.memory import unsafe_memcpy

comptime Price = FixedPointDecimal[12, 2]
# 19.99 and -0.25 as an Arrow buffer, 16 bytes each
var bytes = List[UInt8](length=32, fill=0)
bytes[0] = 0xCF
bytes[1] = 0x07
bytes[16] = 0xE7
for i in range(17, 32):
    bytes[i] = 0xFF
var column = List[Price](length=2, fill=0)
unsafe_memcpy(
    dest=column.unsafe_ptr().unsafe_bitcast[UInt8](),
    src=bytes.unsafe_ptr(),
    count=32,
)
print(column[0], column[1])                 # 19.99 -0.25
print(column[0].is_valid())                 # True
```

Up to 9 digits fit in an `Int32` and up to 18 in an `Int64`. `Int32(...)` of a
larger number drops the high bits without an error.

If the precision and the scale are known only when the program runs, for example
from the schema of a file, a type cannot hold them. Go through a `Decimal`, which
is slow for a whole column:

```mojo
comptime Price = FixedPointDecimal[12, 2]
var stored = 1999000
var scale = 5
print(Price.from_bigdecimal(Decimal(stored).scaleb(-scale)))    # 19.99
```

A column with nulls needs Arrow's validity bitmap as well. The bytes under a null
can be anything, so `is_valid()` does not find it.

Databases round in their own ways. PostgreSQL rounds a half away from zero, which
is `.half_up`. ClickHouse cuts a quotient off and gives it the scale of the first
number: `true_divide_to` with that scale and `.down`.

#### Two sums in generic code (advanced) <!-- omit from toc -->

Mojo compares types as they are written. In a function over `s` and `t`, the
types of `a.add_exact(b)` and `b.add_exact(a)` are not the same to it, and `==`
between the two does not compile. Convert one of them, which raises if a digit
would be lost:

```mojo
from decimo.prelude import *


def same[
    s: Int, t: Int
](a: FixedPointDecimal[9, s], b: FixedPointDecimal[9, t]) raises -> Bool:
    var x = a.add_exact(b)
    var y = b.add_exact(a)
    return x == type_of(x).from_fixed(y)


def main() raises:
    print(same(FixedPointDecimal[9, 2](1.25), FixedPointDecimal[9, 3](0.125)))  # True
```

Do not use `rebind` for this. It looks at the storage only, which is the same for
all these types, so a wrong scale gives a wrong number without an error.

<!-- mdbook: page file="fixedpoint/conversion.md" -->
### Conversion and Queries (FixedPointDecimal)

| Method                              | Returns                                          |
| ----------------------------------- | ------------------------------------------------ |
| `String(x)`                         | All decimal places, never an exponent: `5.00`    |
| `repr(x)`                           | `FixedPointDecimal[12, 2]("5.00")`               |
| `x.to_string(separator=",")`        | `1,234.50`; `decimal_point` can be set too       |
| `x.unscaled()`                      | The stored integer, `123450` for `1234.50`       |
| `x.to_bigdecimal()`                 | A `Decimal` with the same decimal places         |
| `x.to_decimal128()`                 | A `Dec128`; raises if it has too many digits     |
| `Int(x)`                            | The whole part; raises if it does not fit        |
| `Float64(x)`                        | The nearest `Float64`                            |
| `x.sign()`                          | -1, 0 or 1                                       |
| `is_zero()`, `is_negative()`, `is_positive()` | `Bool`                                 |
| `is_valid()`                        | `False` only for bad data from another program   |
| `Price.zero()`, `one()`, `MAX()`, `MIN()` | The values of the type                     |

Some methods of `Dec128` are missing here on purpose. Use `x.round(0, .floor)` and
`x.round(0, .ceiling)` for a floor and a ceiling, `rescale` for `quantize()`, and
the built-in `min(x, y)` and `max(x, y)`, also instead of `clamp()`. There is no
`**`.

For a root or a logarithm, go through `Decimal` and round once:

```mojo
comptime Price = FixedPointDecimal[12, 2]
var x = Price("2.00").to_bigdecimal().sqrt(precision=50)
print(Price.from_bigdecimal(x, rounding_mode=.half_even))   # 1.41
print(Price("1234.5").to_string(separator=","))             # 1,234.50
print(Price("1234.5").unscaled())                           # 123450
```

<!-- mdbook: part title="Tools" -->
<!-- mdbook: skip -->

## Tools

<!-- mdbook: end skip -->

<!-- mdbook: page file="tools/chinese-numerals.md" -->
### Chinese Numerals

Both `BInt` and `Decimal` can write themselves in Chinese numerals with
`to_chinese()`:

```mojo
print(BInt(15).to_chinese())                    # 十五
print(Decimal("1050.07").to_chinese())          # 一千零五十点零七
print(Decimal("-100000001").to_chinese())       # 负一亿零一
```

The conversion works on the decimal *string* of the number rather than on a
particular numeric type, so it is not limited by any integer width. The
string-level entry point is available directly if you need it:

```mojo
from decimo.numerals import decimal_string_to_chinese

print(decimal_string_to_chinese("1050.07"))     # 一千零五十点零七
```

#### Reading rules <!-- omit from toc -->

The integer part is split into sections of eight digits, counted from the
decimal point. Within a section the digits take the 十/百/千 units, and the
upper four take 万. Sections are joined by 亿, which **multiplies everything
read before it** rather than labelling one section:

```mojo
print(BInt("1234567890123").to_chinese())
# 一万二千三百四十五亿六千七百八十九万零一百二十三  (12345亿 + 6789万 + 123)
```

Because 亿 is a multiplier, each further 亿 raises the magnitude by another
10^8 — 亿亿 is 10^16, 亿亿亿 is 10^24 — so arbitrarily large integers are
readable without the rarely-agreed-upon 兆/京/垓 units:

```mojo
print(BInt("10000000000000000").to_chinese())   # 一亿亿
print(BInt("10000000000000005").to_chinese())   # 一亿亿零五
```

Runs of zeros collapse into a single 零, and a leading 一十 is shortened to 十
(`BInt(15)` is 十五, not 一十五). The fractional part is read digit by digit
after 点, zeros included, so the written precision survives the conversion:

```mojo
print(Decimal("1.50").to_chinese())             # 一点五零 (not 一点五)
print(Decimal("2.000").to_chinese())            # 二点零零零
```

#### Styles <!-- omit from toc -->

The character tables are supplied by `ChineseNumeralStyle`, which ships with
four presets:

| Preset                    | Digits | Units  | 10^4 / 10^8 | Point | Example for `1050` |
| ------------------------- | ------ | ------ | ----------- | ----- | ------------------ |
| `simplified()` (default)  | 一二三 | 十百千 | 万 / 亿     | 点    | `一千零五十`       |
| `simplified_financial()`  | 壹贰叁 | 拾佰仟 | 万 / 亿     | 点    | `壹仟零伍拾`       |
| `traditional()`           | 一二三 | 十百千 | 萬 / 億     | 點    | `一千零五十`       |
| `traditional_financial()` | 壹貳參 | 拾佰仟 | 萬 / 億     | 點    | `壹仟零伍拾`       |

```mojo
from decimo import ChineseNumeralStyle

print(Decimal("1050.07").to_chinese(ChineseNumeralStyle.simplified_financial()))
# 壹仟零伍拾点零柒
print(Decimal("1050.07").to_chinese(ChineseNumeralStyle.traditional()))
# 一千零五十點零七
```

The financial (大写) styles keep the leading 一十 rather than shortening it,
since dropping a digit on a cheque would make the amount easier to tamper
with. A custom style can be built from the same constructor if you need a
table the presets do not cover.

#### Digit budget <!-- omit from toc -->

A Chinese numeral is always written out in full, so the cost depends on the
written length of the number, not on how short the input is.
`Decimal("1E+1000000000")` is a few characters of input but a billion digits
of output.

So the conversions take a `max_digits` limit, by default
`MAX_CHINESE_NUMERAL_DIGITS` (10 000), and raise a `ValueError` beyond it. The
check happens before the digits are written out, so a huge number fails at
once:

```mojo
_ = Decimal("1E+1000000000").to_chinese()          # raises ValueError
_ = BInt("1" + String("0") * 20000).to_chinese()   # raises ValueError

# Raise or lift the cap when a very long reading really is what you want:
print(Decimal("1E+20000").to_chinese(max_digits=0))
```

<!-- mdbook: page file="tools/expression-engine.md" -->
### Expression Engine

`eval()` takes an arithmetic expression as a string and works it out with
`Decimal` arithmetic. It is the same engine that drives the `decimo` CLI
calculator:

```mojo
from decimo import eval

print(eval("100 + e * pi"))
# 108.53973422267356706546355086954657449503488853577
print(eval("sqrt(2) + 1/3", precision=30))
# 1.74754689570642838213502205754
```

The result is rounded to `precision` significant digits, 50 by default, with
`rounding_mode` (see [RoundingMode](#roundingmode)), half-even by default:

```mojo
print(eval("1/3", precision=20))
# 0.33333333333333333333
print(eval("1/3", precision=5, rounding_mode=ROUND_CEILING))
# 0.33334
```

#### What you can write <!-- omit from toc -->

The operators are `+`, `-`, `*`, `/`, `^` (power), a unary minus or plus,
and parentheses. A unary minus binds looser than `^`, as in Python: `-2^2` is
`-4`. The constants are `pi` and `e`. The functions are `sqrt`, `cbrt`,
`root(x, n)`, `ln`, `log(x, base)`, `log10`, `exp`, `sin`, `cos`, `tan`, `cot`,
`csc`, and `abs`.

Names are case-sensitive: `pi` is the constant, `PI` is an unknown identifier.
(The CLI lower-cases each line before it reaches the engine, which is why `PI`
works there but not here.) Line breaks count as whitespace, so an expression
can span several lines:

```mojo
print(eval("""
    100 + 2 * 3
"""))                                           # 106
```

#### Variables <!-- omit from toc -->

Pass a `Dict` and the expression can refer to your own values. Any identifier
that is not a built-in constant or function is looked up there:

```mojo
from std.collections import Dict

var vars = Dict[String, Decimal]()
vars["x"] = Decimal.from_string("10")
vars["y"] = Decimal.from_string("3")
print(eval("x^2 + y", variables=vars))          # 103
```

#### Errors <!-- omit from toc -->

A syntax error, an unknown name, a division by zero, or a domain error raises,
and the message says where in the expression it went wrong:

```mojo
try:
    _ = eval("1 / 0")
except e:
    print(e.message)      # Error at position 2: division by zero
```

#### The individual stages <!-- omit from toc -->

`eval()` tokenizes, parses to reverse Polish notation, and evaluates. The three
stages are exported as well, in case you want to look at the tokens or the RPN
form:

```mojo
from decimo.expression import tokenize, parse_to_rpn, evaluate_rpn

var rpn = parse_to_rpn(tokenize("1 + 2 * 3"))
print(evaluate_rpn(rpn^, precision=50))         # 7
```

`evaluate()` is an alias of `eval()`.

<!-- mdbook: page file="tools/errors.md" -->
### Error Handling

*To be in v0.18.0:* <!-- [forthcoming] --> `BaseError`, `ErrorKind` and everything else in this section.

Every error of Decimo has a kind, named after the exceptions of Python. Catch a
`BaseError` and look at its `kind`:

```mojo
from decimo import BaseError, Decimal

try:
    print(Decimal(1) / Decimal(0))
except BaseError as e:
    if e.kind == .zero_division:
        print("the divisor is zero")    # this branch runs
    else:
        raise                           # pass any other error on
```

| Kind             | Function that builds it | Raised for                                   |
| ---------------- | ----------------------- | -------------------------------------------- |
| `.value`         | `ValueError()`          | Text that is not a number, `ln(-1)`          |
| `.overflow`      | `OverflowError()`       | A result that is too large or too small      |
| `.zero_division` | `ZeroDivisionError()`   | A division by zero, `cot(0)`                 |
| `.index`         | `IndexError()`          | An index out of range                        |
| `.key`           | `KeyError()`            | A key that is not in a `Dict`                |
| `.type`          | `TypeError()`           | Not raised by Decimo yet                     |
| `.runtime`       | `RuntimeError()`        | A failure that is not caused by the argument |
| `.other`         |                         | An error that does not come from Decimo      |

An error also has a `message`, and the methods `file()`, `line()`, `function()`
and `previous_error()`. Printing it shows a traceback like Python's,
with colours. For a log file or a user, print `e.message`.

**`except ValueError:` does not do what it does in Python.** Mojo reads
`ValueError` there as the name of a new variable, so the clause catches every
error. Always write `except BaseError as e:`.

The clause also catches other errors. The error of a `Dict` without the key has
the kind `.key`. That of `open()`, and any plain `Error`, such as that of
`Int("x")`, has the kind `.other`:

```mojo
var prices: Dict[String, String] = {"tea": "2.50"}
try:
    print(Decimal(prices["coffee"]) * 2)
except BaseError as e:
    print(e.message)        # The key is not in the Dict.
```

If something in the `try` raises another type, such as an error of your own, the
compiler says `unhandled error types in try body`. Add a clause for that type, or
a last `except as e:`.

`Int(x)` and `Float64(x)` are an exception: Mojo does not let them say what they
raise. With `except BaseError as e:` they behave like the rest.

You can raise the same errors in your own code. Declare the function with
`raises BaseError`, as every function of Decimo is. With a plain `raises` the
error becomes an `Error`, which is only text. `except BaseError as e:` reads the
kind back from that text, but it is better not to lose it. The file and the line
are added by themselves:

```mojo
from decimo import BaseError, Decimal
from decimo.errors import ValueError

def discount(price: Decimal, percent: Int) raises BaseError -> Decimal:
    if percent < 0 or percent > 100:
        raise ValueError(t"{percent} is not a percentage")
    return price * Decimal(100 - percent) / Decimal(100)

def main() raises:
    print(discount(Decimal("19.90"), 10))       # 17.91
```

`function="discount()"` adds the name of the function to the traceback. To add
something to an error, raise a new one and pass the old one as `previous_error`:

```mojo
def read_price(text: String) raises BaseError -> Decimal:
    try:
        return Decimal(text)
    except e:
        raise ValueError("the price is not valid", previous_error=e)
```

The traceback then shows both. `previous_error()` returns the old one as text.
Do not write `raise Error("the price is not valid: " + String(e))`, as the kind
is lost then and becomes `.other`.

A later version may add kinds, so a `match` on a kind needs a `case _`.

A function of Decimo does not fit where a function with a plain `raises` is
asked for. Wrap it in a `lambda`:

```mojo
from decimo.prelude import *


def twice(
    f: def(Decimal) thin raises -> Decimal, x: Decimal
) raises -> Decimal:
    return f(f(x))


def main() raises:
    print(twice(lambda x: x.sqrt(), Decimal(16)))       # 2
```

<!-- mdbook: part title="Appendices" -->
<!-- mdbook: skip -->

## Appendices

<!-- mdbook: end skip -->

<!-- mdbook: page file="appendix/import-paths.md" -->
### Appendix A — Import Paths

```mojo
# Recommended: import everything commonly needed
from decimo.prelude import *
# Brings in: BigInt, BInt, Decimal, BigDecimal, BDec, Decimal128, Dec128,
#   FixedPointDecimal, FixedDec, BigFloat, BFlt, BaseError, RoundingMode, ROUND_DOWN, ROUND_HALF_UP,
#   ROUND_HALF_DOWN, ROUND_HALF_EVEN, ROUND_UP, ROUND_CEILING, ROUND_FLOOR

# Or import specific types
from decimo import BInt, BigInt
from decimo import Decimal  # also available as BigDecimal or BDec
from decimo import BigFloat, BFlt
from decimo import RoundingMode

# The exact fraction and the complex number are exported but not in the
# prelude, which carries the five types most programs reach for.
from decimo import Rational
from decimo import BigComplex  # also available as BComplex

# The MPFR-backed float is in the source but not exported, and carries no
# promise of a stable interface. It also needs its C wrapper linked; see
# `src/decimo/mpf/__init__.mojo`.
from decimo.mpf.mpf import MPF

# Number-theory free functions
from decimo import gcd, lcm, extended_gcd, mod_pow, mod_inverse

# The binary float's own functions live in their modules; the top
# level exports the type and not its functions
from decimo.bigfloat import exp, exp2, exp10, expm1, ln, ln10, log
from decimo.bigfloat import log1p, log2, log10, sqrt
from decimo.bigfloat import power
from decimo.bigfloat import cbrt, root
from decimo.bigfloat import arctan2, hypot
from decimo.bigfloat import ceil, floor, number_class, truncate
from decimo.bigfloat import fma, logb, next_plus, remainder, scaleb
from decimo.bigfloat.trigonometric import cos, sin, tan

# Chinese numerals: the style presets are re-exported at the top level, the
# string-level engine lives in the `decimo.numerals` sub-package
from decimo import ChineseNumeralStyle
from decimo.numerals import (
    decimal_string_to_chinese,
    MAX_CHINESE_NUMERAL_DIGITS,
)

# Errors: the functions that build one are in `decimo.errors`
from decimo import BaseError, ErrorKind
from decimo.errors import ValueError, OverflowError, ZeroDivisionError
from decimo.errors import IndexError, KeyError, TypeError, RuntimeError

# Expression engine: `eval` at the top level, the individual stages in the
# `decimo.expression` sub-package
from decimo import eval
from decimo.expression import tokenize, parse_to_rpn, evaluate_rpn
```

<!-- mdbook: page file="appendix/traits.md" -->
### Appendix B — Traits Implemented

Most of these traits come from the Mojo standard library. Four are defined
by Decimo, in `decimo.traits`: **`Numeric`**, **`Parsable`**, **`Rootable`**
and **`Fallible`**, which the others build on. `BigInt`, `BigDecimal`, `BigFloat` and `Decimal128` conform to
all of them, and `Rational`, `BigComplex` and `FixedPointDecimal` to all but `Rootable`. Mojo checks conformance
by name, so these traits have to be defined in Decimo, not in the code that
uses them.

`Numeric` covers `zero()`, `one()`, `-x`, `+`, `-`, `*` and `/`. A generic
routine, such as a matrix or polynomial library, can be written once for
`T: Numeric` and work with any of these types.

`Parsable` requires a static `from_string(value)`, so generic code can also
build values from text. Use `T: Numeric & Parsable` to get both. The two
traits are separate because some types have only one: `MPF` (in the source,
not exported) can parse, but it is not `Copyable`, so it can never be
`Numeric`.

`Fallible` says what the operations of a type raise, as `T.Failure`. It is
`BaseError` for the types of Decimo and `Error` for a type that does not set it.
A generic function can declare `raises T.Failure` to pass the error on with its
kind. In a generic function the type of the error is not known, so a clause
`except BaseError as e:` does not compile. Write `except e:` and `BaseError(e).kind`.

If the operations of your own type raise a `BaseError`, the type has to say so:

```mojo
struct Money(Numeric):
    comptime Failure = BaseError
    # ... the methods, with `raises BaseError`
```

`Rootable` requires `sqrt()`, which is what a Cholesky or QR factorization
needs beyond arithmetic. Use `T: Numeric & Rootable` to get both. It is
separate for the same reason: `BigUInt` has a square root but no negation, so
it can never be `Numeric`. `Rootable` does not require `Copyable`, so `MPF`
conforms too, which makes six types in all.

Each type decides what its root means. On an integer type it truncates, so
`BigInt("10").sqrt()` is `3`, just as `/` truncates there. For a negative
value, the four exact types raise, while `BigFloat` and `MPF` return NaN.

`Hashable` gives `hash(x)`, so a value can be a `Dict` key. `BigUInt`,
`BigInt`, `BigDecimal`, `BigFloat`, `Rational`, `BigComplex`, `Decimal128` and
`FixedPointDecimal` all conform. Equal values have equal hashes, even when they are stored differently: `1.0`
and `1.00` hash alike, a half at 53 bits and a half at 500 bits hash alike,
and `0` and `-0` hash alike. Different values may still share a hash, as with
any hash; the dictionary then tells them apart with `==`.

Every type also supports `String(x)` and `repr(x)`. `String(x)` and
`print(x)` come from `Writable`, and `repr(x)` from the type's own
`__repr__`. Mojo has no `Stringable` or `Representable` trait, so generic
code that prints a value should ask for `Writable`.

#### BigInt <!-- omit from toc -->

| Trait              | What it enables                       |
| ------------------ | ------------------------------------- |
| `Absable`          | `abs(x)`                              |
| `Comparable`       | `<`, `<=`, `>`, `>=`, `==`, `!=`      |
| `Copyable`         | Value-semantic copy                   |
| `Movable`          | Move semantics                        |
| `FloatableRaising` | `Float64(x)`                          |
| `Hashable`         | `hash(x)`, a key in a dictionary      |
| `IntableRaising`   | `Int(x)`                              |
| `Numeric`          | Generic code over Decimo numbers      |
| `Parsable`         | `T.from_string(text)` in generic code |
| `Rootable`         | `x.sqrt()` in generic code            |
| `Writable`         | `print(x)`, `String(x)`               |

#### BigDecimal <!-- omit from toc -->

| Trait              | What it enables                       |
| ------------------ | ------------------------------------- |
| `Absable`          | `abs(x)`                              |
| `Comparable`       | `<`, `<=`, `>`, `>=`, `==`, `!=`      |
| `Copyable`         | Value-semantic copy                   |
| `Movable`          | Move semantics                        |
| `FloatableRaising` | `Float64(x)`                          |
| `Hashable`         | `hash(x)`, a key in a dictionary      |
| `IntableRaising`   | `Int(x)`                              |
| `Numeric`          | Generic code over Decimo numbers      |
| `Parsable`         | `T.from_string(text)` in generic code |
| `Rootable`         | `x.sqrt()` in generic code            |
| `Roundable`        | `round(x)`, `round(x, ndigits)`       |
| `Writable`         | `print(x)`, `String(x)`               |

#### Decimal128 <!-- omit from toc -->

| Trait                     | What it enables                       |
| ------------------------- | ------------------------------------- |
| `Absable`                 | `abs(x)`                              |
| `Boolable`                | `Bool(x)`, `if x`                     |
| `Comparable`              | `<`, `<=`, `>`, `>=`, `==`, `!=`      |
| `Floatable`               | `Float64(x)`, which cannot overflow   |
| `Hashable`                | `hash(x)`, a key in a dictionary      |
| `IntableRaising`          | `Int(x)`                              |
| `Numeric`                 | Generic code over Decimo numbers      |
| `Parsable`                | `T.from_string(text)` in generic code |
| `Rootable`                | `x.sqrt()` in generic code            |
| `Roundable`               | `round(x)`, `round(x, ndigits)`       |
| `TrivialRegisterPassable` | Passed in registers, copied bitwise   |
| `Writable`                | `print(x)`, `String(x)`               |

#### FixedPointDecimal <!-- omit from toc -->

| Trait                     | What it enables                       |
| ------------------------- | ------------------------------------- |
| `Absable`                 | `abs(x)`                              |
| `Boolable`                | `Bool(x)`, `if x`                     |
| `Comparable`              | `<`, `<=`, `>`, `>=`, `==`, `!=`      |
| `Floatable`               | `Float64(x)`, which cannot overflow   |
| `Hashable`                | `hash(x)`, a key in a dictionary      |
| `IntableRaising`          | `Int(x)`                              |
| `Numeric`                 | Generic code over Decimo numbers      |
| `Parsable`                | `T.from_string(text)` in generic code |
| `TrivialRegisterPassable` | Passed in registers, copied bitwise   |
| `Writable`                | `print(x)`, `String(x)`               |

#### BigFloat <!-- omit from toc -->

| Trait        | What it enables                       |
| ------------ | ------------------------------------- |
| `Absable`    | `abs(x)`                              |
| `Comparable` | `<`, `<=`, `>`, `>=`, `==`, `!=`      |
| `Copyable`   | Value-semantic copy                   |
| `Hashable`   | `hash(x)`, a key in a dictionary      |
| `Movable`    | Move semantics                        |
| `Numeric`    | Generic code over Decimo numbers      |
| `Parsable`   | `T.from_string(text)` in generic code |
| `Rootable`   | `x.sqrt()` in generic code            |
| `Writable`   | `print(x)`, `String(x)`               |

`Parsable` needs a `from_string(text)` with one argument, but a binary float
also needs a precision. So `BigFloat` has two forms: the one-argument form
gives 53 bits, and `from_string(text, precision, rounding_mode)` gives any
other. Generic code with `T: Parsable` gets 53-bit floats.

`Comparable` follows IEEE 754 for NaN: `<`, `<=`, `>`, `>=` and `==` are all
False and `!=` is True. So for NaN, none of less, equal and greater holds. For
a total order, use `compare_total(x, y)` from `decimo.bigfloat.comparison`.

`Numeric` needs `zero()` and `one()` without arguments, so these give 53-bit
values; `zero(precision, sign)` and `one(precision)` give other precisions.
The operators keep the wider of the two precisions and round half to even, so
generic code works at the precision of its inputs.

#### Rational <!-- omit from toc -->

| Trait                   | What it enables                       |
| ----------------------- | ------------------------------------- |
| `Absable`               | `abs(x)`                              |
| `Ceilable`, `Floorable` | `ceil(x)`, `floor(x)`                 |
| `Comparable`            | `<`, `<=`, `>`, `>=`, `==`, `!=`      |
| `Copyable`              | Value-semantic copy                   |
| `FloatableRaising`      | `Float64(x)`                          |
| `Hashable`              | `hash(x)`, a key in a dictionary      |
| `IntableRaising`        | `Int(x)`                              |
| `Movable`               | Move semantics                        |
| `Numeric`               | Generic code over Decimo numbers      |
| `Parsable`              | `T.from_string(text)` in generic code |
| `Roundable`             | `round(x)`, `round(x, ndigits)`       |
| `Truncable`             | `trunc(x)`                            |
| `Writable`              | `print(x)`, `String(x)`               |

#### BigComplex <!-- omit from toc -->

| Trait       | What it enables                       |
| ----------- | ------------------------------------- |
| `Copyable`  | Value-semantic copy                   |
| `Equatable` | `==`, `!=`                            |
| `Hashable`  | `hash(x)`, a key in a dictionary      |
| `Movable`   | Move semantics                        |
| `Numeric`   | Generic code over Decimo numbers      |
| `Parsable`  | `T.from_string(text)` in generic code |
| `Writable`  | `print(x)`, `String(x)`               |

There is no `Comparable`, since complex numbers have no order, and no
`Absable`, since `abs()` returns a `Decimal`, not a `BigComplex`.

<!-- mdbook: page file="appendix/api-tables.md" -->
### Appendix C — Complete API Tables

One table per type of the operators and methods. Free functions and longer
explanations are on the pages linked from each table.

#### BigFloat <!-- omit from toc -->

The free functions and their modules are listed in
[Mathematical Functions (BigFloat)](#mathematical-functions-bigfloat) and
[IEEE 754 Functions (BigFloat)](#ieee-754-functions-bigfloat).

| Operator / Method                           | Description                                  |
| ------------------------------------------- | -------------------------------------------- |
| `a + b`, `a - b`                            | At the wider precision, half to even         |
| `a * b`, `a / b`, `a ** b`                  | The same                                     |
| `BigFloat(text)`, `BigFloat(x)`             | At 53 bits; a `Float64` is exact             |
| `BigFloat(n)`                               | Exact, at 53 bits or more                    |
| `BigFloat(v, p, mode)`                      | At `p` bits, in `mode`                       |
| `1 + a`, `2 * a`, `2 ** a`, and the rest    | The literal converts, then as `a + b`        |
| `a += b`, `a -= b`, `a *= b`, `a /= b`      | As `a + b` and the rest                      |
| `a **= b`                                   | As `a ** b`                                  |
| `-a`, `abs(a)`                              | Exact                                        |
| `a == b`, `a < b`, and the rest             | False for a NaN, both zeros equal            |
| `a.sqrt()`                                  | At `a`'s own precision, half to even         |
| `a.fma(b, c, p)`                            | `a * b + c`, the product formed exactly      |
| `a.remainder(b, p)`, `a.fmod(b, p)`         | The two remainders                           |
| `a.next_plus(p)`, `a.next_minus(p)`         | The neighbours                               |
| `a.logb()`, `a.scaleb(n)`                   | The exponent, read and written               |
| `a.truncate()`, `a.floor()`, `a.ceil()`     | Rounded to a whole number                    |
| `a.round_to_integer(mode)`                  | The same in any mode                         |
| `a.number_class()`, `a.is_integer()`        | What kind of value it is                     |
| `a.exp()`, `a.ln()`                         | The same                                     |
| `a.exp2()`, `a.exp10()`                     | The same; a whole exponent is exact          |
| `a.log2()`, `a.log10()`                     | The same; a whole power of the base is exact |
| `a.log(base=b)`                             | At the wider precision, half to even         |
| `a.expm1()`, `a.log1p()`                    | The same; these keep a small argument        |
| `a.sin()`, `a.cos()`, `a.tan()`             | At `a`'s own precision, half to even         |
| `a.cot()`, `a.csc()`, `a.sec()`             | The same                                     |
| `a.arcsin()`, `a.arccos()`, `a.arctan()`    | The same                                     |
| `a.sinh()`, `a.cosh()`, `a.tanh()`          | The same                                     |
| `a.arcsinh()`, `a.arccosh()`, `a.arctanh()` | The same                                     |
| `a.gamma()`, `a.lgamma()`, `a.digamma()`    | The same                                     |
| `a.erf()`, `a.erfc()`, `a.zeta()`           | The same                                     |
| `a.exp(p)`, `a.exp(p, mode)`                | `sqrt`, and `exp` to `zeta`, at `p` bits     |
| `a.beta(other=b)`                           | At the wider precision, half to even         |
| `a.beta(p, mode, other=b)`                  | At `p` bits, in `mode`                       |
| `BigFloat.zero()`, `BigFloat.one()`         | At 53 bits                                   |
| `a.to_bigdecimal()`                         | The exact decimal expansion                  |
| `a.to_bigdecimal_rounded(n)`                | `n` significant digits                       |
| `a.to_float64()`                            | The nearest double                           |
| `a.internal_representation()`               | The significand, exponent and precision      |

#### BigInt <!-- omit from toc -->

Free functions: see [Number Theory](#number-theory).

| Operator / Method                                 | Accepts              | Raises? | Description                  |
| ------------------------------------------------- | -------------------- | ------- | ---------------------------- |
| `a + b`                                           | `BInt`, `Int`        | No      | Addition                     |
| `a - b`                                           | `BInt`, `Int`        | No      | Subtraction                  |
| `a * b`                                           | `BInt`, `Int`        | No      | Multiplication               |
| `a / b`                                           | `BInt`, `Int`        | Yes     | Truncating division          |
| `a // b`                                          | `BInt`, `Int`        | Yes     | Floor division               |
| `a % b`                                           | `BInt`, `Int`        | Yes     | Floor modulo                 |
| `a ** b`                                          | `BInt`, `Int`        | Yes     | Power                        |
| `a << n`                                          | `Int`                | No      | Left shift                   |
| `a >> n`                                          | `Int`                | No      | Right shift                  |
| `a & b`                                           | `BInt`, `Int`        | No      | Bitwise AND                  |
| `a \| b`                                          | `BInt`, `Int`        | No      | Bitwise OR                   |
| `a ^ b`                                           | `BInt`, `Int`        | No      | Bitwise XOR                  |
| `~a`                                              | —                    | No      | Bitwise NOT                  |
| `-a`                                              | —                    | No      | Negation                     |
| `abs(a)`                                          | —                    | No      | Absolute value               |
| `a.sqrt()`                                        | —                    | Yes     | Integer square root          |
| `a.gcd(b)`                                        | `BInt`               | Yes     | GCD                          |
| `a.lcm(b)`                                        | `BInt`               | Yes     | LCM                          |
| `a.extended_gcd(b)`                               | `BInt`               | Yes     | Extended GCD                 |
| `a.mod_pow(e, m)`                                 | `BInt`/`Int`, `BInt` | Yes     | Modular exponentiation       |
| `a.mod_inverse(m)`                                | `BInt`               | Yes     | Modular inverse              |
| `a.__divmod__(b)`                                 | `BInt`               | Yes     | Floor quotient and remainder |
| `a.truncate_divide(b)`, `a.truncate_modulo(b)`    | `BInt`               | Yes     | Division toward zero         |
| `a.floor_modulo(b)`                               | `BInt`               | Yes     | Same as `%`                  |
| `a.ceil_divide(b)`                                | `BInt`               | Yes     | Quotient rounded up          |
| `a.sqrt_rem()`                                    | —                    | Yes     | Root and remainder           |
| `a.is_perfect_square()`                           | —                    | Yes     | Whether a square             |
| `a.perfect_power()`                               | —                    | Yes     | `(base, exponent)`           |
| `a.factorial()`, `a.double_factorial()`           | —                    | Yes     | `n!`, `n!!`                  |
| `a.binomial(k)`, `a.permutation(k)`               | `Int`                | Yes     | Choices of `k`               |
| `a.fibonacci()`, `a.lucas()`                      | —                    | Yes     | The `n`th number             |
| `a.test_bit(i)`                                   | `Int`                | Yes     | Whether bit `i` is set       |
| `a.set_bit(i)`, `a.clear_bit(i)`, `a.flip_bit(i)` | `Int`                | Yes     | A copy with bit `i` changed  |
| `a.to_bytes(length)`                              | `Int`                | Yes     | Bytes, as Python's `int`     |
| `a.bit_count()`                                   | —                    | No      | Number of set bits           |
| `a.trailing_zeros()`                              | —                    | No      | Zero bits at the low end     |

#### Decimal <!-- omit from toc -->

The precision is in significant digits, 28 by default. Most functions also
take a `rounding_mode`, half to even by default.

| Function                        | Signature                           | Description                    |
| ------------------------------- | ----------------------------------- | ------------------------------ |
| `sqrt`, `cbrt`                  | `x.sqrt(precision=28)`              | Square and cube root           |
| `root`                          | `x.root(n, precision)`              | `n`th root                     |
| `power`                         | `x.power(exponent=e, precision=28)` | Power                          |
| `exp`, `expm1`                  | `x.exp(precision=28)`               | `e**x`, and `e**x - 1`         |
| `ln`, `log1p`                   | `x.ln(precision=28)`                | Natural log, and `ln(1 + x)`   |
| `log`                           | `x.log(base=b, precision=28)`       | Logarithm in any base          |
| `log10`                         | `x.log10(precision=28)`             | Base-10 logarithm              |
| `sin`, `cos`, `tan`             | `x.sin(precision=28)`               | In radians                     |
| `cot`, `csc`, `sec`             | `x.cot(precision=28)`               | In radians                     |
| `arcsin`, `arccos`, `arctan`    | `x.arcsin(precision=28)`            | In radians                     |
| `arctan2`                       | `y.arctan2(other=x, precision=28)`  | Angle of the point `(x, y)`    |
| `hypot`                         | `x.hypot(other=y, precision=28)`    | `sqrt(x*x + y*y)`              |
| `sinh`, `cosh`, `tanh`          | `x.sinh(precision=28)`              | Hyperbolic functions           |
| `arcsinh`, `arccosh`, `arctanh` | `x.arcsinh(precision=28)`           | Their inverses                 |
| `factorial`                     | `x.factorial(precision=0)`          | Exact unless a precision given |
| `gamma`, `lgamma`               | `x.gamma(precision=28)`             | Gamma, and `ln(abs(gamma(x)))` |
| `digamma`                       | `x.digamma(precision=28)`           | The derivative of `lgamma`     |
| `beta`                          | `x.beta(other=y, precision=28)`     | Beta function                  |
| `erf`, `erfc`                   | `x.erf(precision=28)`               | Error function, and `1 - erf`  |
| `zeta`                          | `x.zeta(precision=28)`              | Riemann zeta function          |
| `pi`, `e`                       | `Decimal.pi(precision)`             | The constants                  |

#### Rational <!-- omit from toc -->

| Operator / Method                  | Description                                   |
| ---------------------------------- | --------------------------------------------- |
| `a + b`, `a - b`, `a * b`, `a / b` | Exact, and the in-place forms                 |
| `a ** n`                           | Exact, for an `Int` or `BigInt` exponent      |
| `-a`, `abs(a)`                     | Exact                                         |
| `a == b`, `a < b`, and the rest    | Exact comparison                              |
| `floor(a)`, `ceil(a)`, `trunc(a)`  | Rounded to a whole number                     |
| `round(a)`, `round(a, n)`          | Half to even, to a whole number or `n` places |
| `a.numerator`, `a.denominator`     | The two parts, in lowest terms                |
| `a.reciprocal()`                   | `1 / a`                                       |
| `a.limit_denominator(n)`           | The closest fraction with denominator `<= n`  |
| `a.is_integer()`, `a.is_zero()`    | What kind of value it is                      |
| `a.sign()`                         | `-1`, `0` or `1`                              |
| `a.to_integer()`, `a.to_int()`     | Truncated toward zero                         |
| `a.to_float()`                     | The nearest double                            |
| `a.to_bigdecimal(precision)`       | A `Decimal`, rounded once                     |

#### BigComplex <!-- omit from toc -->

| Operator / Method                            | Description                                    |
| -------------------------------------------- | ---------------------------------------------- |
| `a + b`, `a - b`, `a * b`, `a / b`           | Each part rounded to 28 digits; in-place forms |
| `-a`, `+a`, `a.conjugate()`                  | Exact                                          |
| `a == b`, `a != b`                           | Both parts equal in value                      |
| `a.add(b)`, `a.subtract(b)`                  | Exact, or rounded when given a precision       |
| `a.multiply(b)`                              | Exact, or rounded when given a precision       |
| `a.true_divide(b, precision)`                | Each part rounded once                         |
| `a.abs(precision)`, `a.arg(precision)`       | The modulus and the angle, as a `Decimal`      |
| `a.sqrt(precision)`                          | The principal square root                      |
| `a.exp(precision)`, `a.ln(precision)`        | `e^a` and the principal natural logarithm      |
| `a ** b`, `a.power(exponent=b)`              | The principal power                            |
| `a.sin(precision)`, `cos`, `tan`             | The circular functions, in radians             |
| `a.sinh(precision)`, `cosh`, `tanh`          | The hyperbolic functions                       |
| `a.arcsin(precision)`, `arccos`, `arctan`    | The inverse circular functions                 |
| `a.arcsinh(precision)`, `arccosh`, `arctanh` | The inverse hyperbolic functions               |
| `a.gamma(precision)`, `a.lgamma(precision)`  | The gamma function and its logarithm           |
| `a.digamma(precision)`                       | The derivative of `lgamma()`                   |
| `a.beta(precision, other=b)`                 | The beta function of two values                |
| `a.erf(precision)`, `a.erfc(precision)`      | The error function and one minus it            |
| `a.zeta(precision)`                          | The Riemann zeta function                      |
| `a.real`, `a.imag`                           | The two parts                                  |
| `a.is_zero()`                                | Both parts zero                                |
| `BigComplex.from_string(text)`               | Python's `complex()` syntax, `i` or `j`        |

<!-- mdbook: page file="appendix/internals.md" -->
### Appendix D — Internals

Most code never needs this page. It shows how `BigInt` and `Decimal` store
their values, and the constructors that skip validation. For `BigFloat` and
`Decimal128`, see the tables in their overviews.

| Type      | Stored as                                                                          |
| --------- | ---------------------------------------------------------------------------------- |
| `BigInt`  | A sign and a `Magnitude` of `UInt64` words in base 2^64, least significant first   |
| `Decimal` | A sign, a scale and a `BigUInt` coefficient of words in base 10^18, 18 digits each |

The constructors below do not check their input. The caller must make sure
the data is valid.

#### BigInt <!-- omit from toc -->

| Constructor                            | Description                               |
| -------------------------------------- | ----------------------------------------- |
| `BInt(uninitialized_capacity=n)`       | Empty words list with reserved capacity   |
| `BInt(raw_words=Magnitude, sign=Bool)` | From raw words, no leading-zero stripping |

`Magnitude` is exported from `decimo`. A literal is `[UInt64(1)]`, and an
existing `List[UInt64]` goes in as
`BInt(raw_words=Magnitude(words^), sign=False)`.

#### Decimal <!-- omit from toc -->

| Constructor                                               | Description                                  |
| --------------------------------------------------------- | -------------------------------------------- |
| `Decimal(coefficient: BigUInt, scale: Int, sign: Bool)`   | From raw components                          |
| `Decimal.from_raw_components(words, scale=0, sign=False)` | From raw `List[BigUInt.Word]` words (unsafe) |
| `Decimal.from_raw_components(word, scale=0, sign=False)`  | From a single `BigUInt.Word` (unsafe)        |

<!-- mdbook: page file="appendix/limits.md" -->
### Appendix E — Limits and Overflow

A number in Decimo can meet two limits. One is memory, which bounds how many
digits it has. The other is the size of its exponent, which bounds how large
or how close to zero it is. The exponent is a 64-bit `Int`, so it has a
largest value, and a result past it overflows.

| Type                    | Digits limited by | Size limited to                 | Result too large | Result too small |
| ----------------------- | ----------------- | ------------------------------- | ---------------- | ---------------- |
| `BigInt`, `Rational`    | Memory            | No limit but memory             | —                | —                |
| `Decimal`, `BigComplex` | Memory            | About `10^±2305843009213693951` | `OverflowError`  | `OverflowError`  |
| `BigFloat`              | Memory            | About `10^±2776511644261678566` | `OverflowError`  | `OverflowError`  |
| `Decimal128`            | 29 digits         | `1E-28` to about `7.9E+28`      | `OverflowError`  | Rounds to zero   |
| `FixedPointDecimal`     | The type, 38 at most | Chosen with the type         | `OverflowError`  | Rounds to zero   |

For `BigComplex`, the limits apply to each part.

#### Memory <!-- omit from toc -->

A gigabyte holds about two billion digits. When the memory runs out the
program aborts, and `try` cannot catch that. In practice it takes an exact
operation, or a function that needs every digit of its argument:

- `Decimal("1E+1000000000000000000").add(1)` is exact, so it needs `10^18`
  digits. The operator `+` rounds to 28 digits and is fine.
- `sin()` of `1E+1000000000000` needs that many digits of π.

#### The exponent of a `Decimal` <!-- omit from toc -->

A `Decimal` is an integer times a power of ten: `1.5E+10` is `15 × 10^9`. The
limit is on that power, the exponent of the **last** digit. It goes from `-M`
to `M`, where

```text
M = 2^61 - 1 = 2305843009213693951
```

This is a quarter of the largest `Int`. The rest is room for adding two
exponents, so that Decimo can see an overflow before the `Int` wraps around.

```mojo
var largest = Decimal("1E+2305843009213693951")
print(largest * 9)              # 9E+2305843009213693951
try:
    print(largest * largest)
except e:
    print("OverflowError")      # too large

var smallest = Decimal("1E-2305843009213693951")
try:
    print(smallest / 3)
except e:
    print("OverflowError")      # too small
```

As the limit is on the last digit, the first digit can be past it. This number
has 28 digits, so its first digit is 27 places higher:

```mojo
print(Decimal("9999999999999999999999999999E+2305843009213693951"))
# 9.999999999999999999999999999E+2305843009213693978
```

At the small end it is the other way round. More digits need a smaller
exponent, so `1E-2305843009213693951` fits and `1.5E-2305843009213693951` does
not.

The exponent written in a string has the same limit, so the 28-digit number
above cannot be read back from the text it prints.

#### When a `Decimal` overflows <!-- omit from toc -->

The result is rounded first and checked after that. If its exponent is then
above `M` or below `-M`, the operation raises `OverflowError`. There is no
infinity, and a result that is too small does not become zero.

Python's `decimal` has lower limits: 999999 by default, and
999999999999999999 at most. By default it raises for a result that is too
large, as Decimo does, but one that is too small becomes zero.

For a function, the limit on the result is also one on the argument:

| Function                     | Fits, at 28 digits                                  |
| ---------------------------- | --------------------------------------------------- |
| `Decimal(10) ** n`           | Up to `n = 2305843009213693951`                     |
| `x.exp()`, `x` above zero    | Up to about `x = 5.3094E+18`, which is `M × ln(10)` |
| `x.exp()`, `x` below zero    | Down to `x = -5309399739799983562`                  |
| `x.gamma()`                  | Up to about `x = 1.38E+17`                          |
| `x.erfc()`                   | Up to about `x = 2.304E+9`                          |
| `x.zeta()`                   | Down to about `x = -1.448E+17`                      |

#### `BigFloat` <!-- omit from toc -->

A `BigFloat` is an integer times a power of **two**, and that exponent can be
any `Int`. A finite result past it raises `OverflowError` and does not give
infinity. `exp(x)` fits up to `6393154322601327829`, which is `2^63 × ln(2)`,
rounded down.

#### `Decimal128` <!-- omit from toc -->

The largest value is `79228162514264337593543950335`, which is `2^96 - 1`, and
a larger result raises `OverflowError`. There are at most 28 digits after the
point. A result with more is rounded, so a very small one becomes zero without
an error.

#### Conversions <!-- omit from toc -->

The target type can also be too small for the value. `Int(x)` of a `BigInt`
raises `OverflowError` outside the range of an `Int`. `Float64(x)` of a
`Decimal` gives infinity above about `1.8E+308`, and zero for a value too close
to zero.
