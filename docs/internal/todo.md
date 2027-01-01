# TODO

Decided work only, one item each with the reason. Measurements and settled questions are in `notes.md`; designs for larger work are in `plans/`; finished plans are in `archived/`. Updated at each release.

Last updated 2027-01-01.

## Order of work

Work goes down this list. A release follows Mojo's release, not this list: when Mojo releases, decimo releases what is done.

1. `FixedPointDecimal`: `to_bytes()` and `from_bytes()` in both byte orders, which Parquet and network formats need.
2. `FixedPointDecimal` with 39 to 76 digits in 32 bytes, the widest decimal of Apache Arrow.
3. `Decimal128.__float__()` returns the nearest `Float64`. It divides two rounded numbers, so the last bit can be wrong.

## Before a release

- **Regenerate `docs/benchmarks.md`** with `pixi run benchdoc` on an idle machine, after the version is raised, and commit it with the changelog. Not in CI, where the hardware differs from run to run, and not in other PRs.

## Performance

- **`Decimal128` division depends on the layout of the code.** In some programs it is about 15% slower since errors have a kind, with the same number of instructions; in others it is not slower. The cause in the processor is not known.
- **Compile time of long expressions.** In `Decimal128` and `FixedPointDecimal` it grows faster than the length of a function with many products and quotients. Fewer inlined methods may help.
- **Text of `FixedPointDecimal`.** Reading and writing take four to five times as long as for `Decimal128`: a list of digits on the way in, several strings on the way out. It matters for large CSV files.
- **Large multiplication: Schönhage-Strassen.** At 10^6 digits we are about 2.3x GMP (3.8x measured, before lazy reduction gave 1.65x), and division and `sqrt` inherit it. The transform has no cheap idea left; Schönhage-Strassen multiplies by a root of unity with a shift, which is what would close the gap.
- **Audit 128-bit and 256-bit divisions by a runtime value** in `decimal128/`, `rational/` and `bigint/exponential.mojo`. Each one is a software helper costing 20-40 ns. A constant divisor is fine.
- **`BigInt.from_string(text)` spends most of its time normalizing the text.** At a million digits it is 6-7x slower than `from_string(text, base=10)`, which converts the same digits with the same code. The underscores, point and exponent need not cost a pass this slow.
- **`true_divide` keeps 90 digits to answer 28.** With a long divisor the `+2` guard words keep five base-10^18 words. Argue any cut against the tie-detection fallback.
- **`gamma()`, `lgamma()` and `beta()` at low precision.** At 28 and 100 digits they are several times slower than mpmath with GMP, for real arguments more than for complex ones. After the functions still missing.
- **`BigComplex.gamma()` and `lgamma()` at high precision.** Moving the argument multiplies full-width factors even when the argument has only a few digits; an exact product over powers of ten would keep them short. The sine and the cosine of the same angle are two separate series, and one could give both.

## Python package

- **The extension runs the same Mojo code ~2.8x slower** than a plain shared library. Send a minimal repro upstream before tuning more here.
- **`Decimal(x)` where `x` is already a `Decimal`** costs 71 ns against `decimal`'s 35. The widest single gap in the package.
- **`.pyi` stub for `Decimal128`.** Only `Decimal` has one.
- **Register `Decimal` with `numbers.Number`**, so it joins Python's numeric tower.

## API

- **Arithmetic with `Int` without an implicit conversion**, on the arbitrary-precision types.

## Functions

The order and the reasons are in `plans/math_functions.md`.

- **`BigComplex.zeta()` for a large imaginary part.** It raises beyond about `8E+6`, and the time grows with the imaginary part before that. The Riemann-Siegel formula needs only about its square root in terms, and far less memory at a high precision.
- **Numerics:** `findroot`, tanh-sinh quadrature.

## Rational

- **`continued_fraction()` and `mediant()`.**
- **Benchmarks.** There are none yet.

## Mojo

- **Recheck the Mojo 1.3 traps at each Mojo release:** `find()` compared with `-1`, and `IntLiteral` powers that become `Int`. They look like Mojo bugs; the workarounds can go once they are fixed. Details in `notes.md`.

## CLI and limo

- **Unit tests for limo's `LineEditor`:** buffer edits, cursor moves, history.
- **limo: history saved to a file, UTF-8 input and wide-character width.**
