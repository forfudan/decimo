# TODO

Decided work only, one item each with the reason. Measurements and settled questions are in `notes.md`; designs for larger work are in `plans/`; finished plans are in `archived/`. Updated at each release.

Last updated 2026-12-30.

## Order of work

Work goes down this list. A release follows Mojo's release, not this list: when Mojo releases, decimo releases what is done.

1. The special functions over `BigComplex`.
2. `BigInt.to_bytes()` and `from_bytes()`.
3. Random big numbers.
4. The small API items: `signum()` and `clamp()`, `is_integer()`, `exponent()` and `significand()`, `is_close()`.
5. Bind `BigInt` in Python.

## Before a release

- **Regenerate `docs/benchmarks.md`** with `pixi run benchdoc` on an idle machine, after the version is raised, and commit it with the changelog. Not in CI, where the hardware differs from run to run, and not in other PRs.

## Performance

- **Large multiplication: Schönhage-Strassen.** At 10^6 digits we are about 2.3x GMP (3.8x measured, before lazy reduction gave 1.65x), and division and `sqrt` inherit it. The transform has no cheap idea left; Schönhage-Strassen multiplies by a root of unity with a shift, which is what would close the gap.
- **Audit 128-bit and 256-bit divisions by a runtime value** in `decimal128/`, `rational/` and `bigint/exponential.mojo`. Each one is a software helper costing 20-40 ns. A constant divisor is fine.
- **`BigInt.from_string(text)` spends most of its time normalizing the text.** At a million digits it is 6-7x slower than `from_string(text, base=10)`, which converts the same digits with the same code. The commas, point and exponent need not cost a pass this slow.
- **`true_divide` keeps 90 digits to answer 28.** With a long divisor the `+2` guard words keep five base-10^18 words. Argue any cut against the tie-detection fallback.
- **`gamma()`, `lgamma()` and `beta()` at low precision.** At 28 and 100 digits they are several times slower than mpmath with GMP, for real arguments more than for complex ones. After the functions still missing.
- **`BigComplex.gamma()` and `lgamma()` at high precision.** Moving the argument multiplies full-width factors even when the argument has only a few digits; an exact product over powers of ten would keep them short. The sine and the cosine of the same angle are two separate series, and one could give both.

## Python package

- **The extension runs the same Mojo code ~2.8x slower** than a plain shared library. Send a minimal repro upstream before tuning more here.
- **`Decimal(x)` where `x` is already a `Decimal`** costs 71 ns against `decimal`'s 35. The widest single gap in the package.
- **`.pyi` stub for `Decimal128`.** Only `Decimal` has one.
- **Register `Decimal` with `numbers.Number`**, so it joins Python's numeric tower.
- **Bind `BigInt`.** Only the decimal types are exposed.

## API

- **`BigInt.to_bytes()` and `from_bytes()`**, as in Python's `int`: a length, big or little endian, signed or not. Hashing, cryptography and file formats need them.
- **Random big numbers:** `random_bits(n)` and `random_below(n)` on `BigInt`. For tests, Monte Carlo and Miller-Rabin bases. The generator and its seeding need a decision first.
- **`BigDecimal.exponent()` and `significand()`**, so the public fields can change without breaking callers.
- **`signum()` and `clamp()` on `BigDecimal` and `BigInt`.** `Decimal128` has both.
- **`is_integer()` and `as_integer_ratio()` on `BigInt`.** Only the Python layer has them.
- **`is_close(other, rel_tol, abs_tol)`.** No `decimal` counterpart, so the signature needs a decision first.
- **Arithmetic with `Int` without an implicit conversion**, on the arbitrary-precision types.
- **Rounding mode as an enum**, once Mojo has enums.

## Functions

The order and the reasons are in `plans/math_functions.md`.

- **`BigComplex`** over two `BigDecimal`s. Gamma and zeta matter mostly off the real line, so it comes first. The type and the elementary functions are done. Design in `plans/big_complex.md`.
- **The special functions over `BigComplex`:** `erf`, `erfc` and `zeta`. `gamma`, `lgamma`, `digamma` and `beta` are done, and so are all of them for real arguments.
- **Numerics:** `findroot`, tanh-sinh quadrature.

## Rational

- **`continued_fraction()` and `mediant()`.**
- **Benchmarks.** There are none yet.

## Mojo

- **Recheck the Mojo 1.3 traps at each Mojo release:** `find()` compared with `-1`, and `IntLiteral` powers that become `Int`. They look like Mojo bugs; the workarounds can go once they are fixed. Details in `notes.md`.

## CLI and limo

- **Unit tests for limo's `LineEditor`:** buffer edits, cursor moves, history.
- **limo: history saved to a file, UTF-8 input and wide-character width.**
