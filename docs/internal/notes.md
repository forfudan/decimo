# Notes

What was measured and what was learned, grouped by topic, including the results that turned out negative, which are easy to lose and expensive to rediscover. To-dos are in `todo.md`; designs are in `plans/`.

Current figures are not kept here. They are generated into `docs/benchmarks.md` by `pixi run benchdoc`; numbers quoted below are dated and may have moved.

## Goals

Two targets, both about being competitive with the established libraries rather than beating them everywhere.

**1. `pi(10^6)` within 1.2x of mpmath+GMP.** It was 2.6x in October 2026 (720 ms against 275 ms) and is 1.8x since lazy reduction in the transform (498 ms on 20261202; mpmath's 275 was not measured again). Newton reciprocal division was dropped (see "Settled by measurement" below), so the lever left is multiplication: at 10^6 digits `BigInt` multiply was 3.8x GMP before lazy reduction made it 1.65x faster, and the Chudnovsky splitting is built from it.

**2. Beat CPython's `decimal` on small numbers. Met (20260827).** Natively every operation but divide and parse wins at 9 digits, and both are within 1.3x. Through the Python binding the gap is the extension build itself; see `todo.md`.

## Inconsistencies between libraries

- For power functionality: `BigDecimal.power()`, Python's decimal, WolframAlpha
  give the same result, but `mpmath` gives a different result. Examples:
  - `0.123456789 ** 1000`
  - `1234523894766789 ** 1098.1209848`
- For sin functionality: `BigDecimal.sin()` and WolframAlpha give the same
  results, but `mpmath` gives a different result. This occurs mainly for
  pi-related values. Examples:
  - `sin(3.1415926535897932384626433833)`, precision 50:
    - Decimo:       -2.0497115802830600624894179025055407692183593713791E-29
    - WolframAlpha: -2.0497115802830600624894179025055407692183593713791 x 10-29
    - mpmath:       -2.049711580283060062489453928920860542175349360102e-29
  - `sin(6.2831853071795864769252867666)`, precision 50:
    - Decimo:       4.0994231605661201249788358050110815384367187427582E-29
    - WolframAlpha: 4.0994231605661201249788358050110815384367187427582 x 10-29
    - mpmath:       4.0994231605661201249789078578417210843506987202039e-29

## `pi()` — how it is computed and where the time goes

- #94. Implementing pi() with Machin's formula. Time taken for precision 2048:
  33.580649 seconds.
- #95. Implementing pi() with Chudnovsky algorithm (binary splitting). Time
  taken for precision 2048: 1.771954 seconds.
- #97. Implementing Karatsuba multiplication for BigUInt. Time taken for
  precision 2048: 0.60656999994535 seconds.
- #105. Implementing Burnikel-Ziegler division for BigUInt. Time taken for
  precision 2048: 0.5454419999732636 seconds.

The entries above were each measured on the machine of the day, so they are a
record of direction rather than a comparable series. The three below were all
re-measured together (Apple silicon, best of three runs, `pi(2048)`), so the
ratios between them are meaningful:

| Stage                                              | `pi(2048)` | vs. previous |
| -------------------------------------------------- | ---------- | ------------ |
| `2e81976` - Chudnovsky over `BigInt10` (base 10^9) | 0.2539 s   | -            |
| `51e5896` - Chudnovsky over `BigInt` (base 2^32)   | 0.1408 s   | 1.80x        |
| common powers of two divided out in `combine()`    | 0.0974 s   | 1.45x        |
| `P`/`Q`/`T` binary splitting recurrence            | 0.0007 s   | 139x         |

Notes on the last two, both in `bigdecimal/constants.mojo`:

- Moving binary splitting from `BigInt10` to `BigInt` was a 5x *regression*
  before it was a win. `BigInt` arithmetic is the faster of the two (at 20 000
  digits: multiply 798 vs. 690 us, divide 2285 vs. 3049 us), but the split
  hands back two operands of tens of thousands of digits that then have to
  cross from base 2^32 to base 10^9. Profiling `pi(1000)`: split 15.9 ms, the
  two base conversions 44.5 ms, the division that consumes them 0.082 ms. Two
  fixes: `BigInt.to_biguint()` reuses the divide-and-conquer conversion that
  `to_string()` already had (above 128 words), and both operands are shifted
  right by a common bit count before the conversion, which leaves their ratio
  intact but converts only the digits the quotient actually needs.
- Dividing the common powers of two out of `p` and `q` at each combine is two
  shifts, no gcd. `q` is dense in factors of two - it is built from `(k!)^3`
  and `262537412640768000^k`, and 262537412640768000 alone contributes 2^18 per
  term - so this reclaims a large constant factor for almost nothing.

Measured over the whole split (not just `pi`), at 640 terms (~9 000 digits):

| Reduction at each combine         | Time   | Final `p` size  |
| --------------------------------- | ------ | --------------- |
| none                              | 15.2 s | 16 232 668 bits |
| common powers of two (two shifts) | 10.0 s | 11 958 706 bits |
| full gcd                          | 14.8 s | 36 921 bits     |

The full gcd is not the disaster its cost per step suggests: it collapses the
operands by a factor of ~440, so it is already break-even at 9 000 digits and
wins outright beyond that. It is not used because the shifts get most of the
benefit for a fraction of the cost, and because `BigInt`'s gcd is binary
(Stein's), which is quadratic; a subquadratic gcd would change this trade-off.

### The `P`/`Q`/`T` recurrence

The base cases used to be the remaining structural inefficiency: each leaf `k`
rebuilt `(6k)!/(3k)!`, `(k!)^3` and `C^k` from scratch, O(k) big-integer
multiplications per leaf and O(n^2) overall. That has been replaced with the
textbook `P`/`Q`/`T` recurrence, in which the leaf is O(1) and those factors
telescope through the combines.

The leaf cost was the visible half of the problem and the smaller half. The
larger half was what the old shape did to the operands. Carrying each term as
an evaluated fraction means `combine()` multiplies the two denominators, so the
denominator at the root is the *product* of all `n` term denominators - about
O(n^2 log n) bits. With `P`/`Q`/`T` the same root denominator is
`((n-1)!)^3 (C^3/24)^(n-1)`, the denominator of a *single* term, about
O(n log n) bits. That is where the two-to-three orders of magnitude come from,
and why the win grows with precision:

| `pi(n)`   | Fraction leaves | `P`/`Q`/`T` | Speedup |
| --------- | --------------- | ----------- | ------- |
| 1 000     | 10.46 ms        | 0.25 ms     | 43x     |
| 2 048     | 86.01 ms        | 0.69 ms     | 125x    |
| 5 000     | 1.464 s         | 3.30 ms     | 443x    |
| 10 000    | 13.658 s        | 8.81 ms     | 1 551x  |
| 20 000    | -               | 27.92 ms    | -       |
| 50 000    | -               | 96.89 ms    | -       |
| 100 000   | -               | 288.84 ms   | -       |

Two consequences worth recording:

- **The common-powers-of-two trick is gone, and it is not a loss.** The triple
  is homogeneous of degree one in each child, so dividing all three fields of a
  subrange by a common factor does propagate correctly. But `P` is a product of
  `(6k-5)(2k-1)(6k-1)`, all three of which are odd, so `P` is always odd and
  the common factor is always one. There is nothing left to strip. The
  reduction the old code did was reclaiming bloat the old shape created.
- **The split stopped being the whole cost, then became the largest single
  piece again.** When the `P`/`Q`/`T` shape landed, the split was 66 ms of the
  289 ms of a `pi(100000)`, the rest being base conversion, the final division
  and `sqrt(10005)`. Those three have since been cut hard enough that the split
  is back on top at roughly 45% - see the stage table below. Further work on
  the series itself is now the thing with the most left to win, and it means
  faster multiplication rather than a better recurrence.

### Where the rest of `pi()` goes

Measured per stage, in milliseconds:

| Stage                     | 5 000 digits | 10 000 | 50 000 |
| ------------------------- | ------------ | ------ | ------ |
| binary splitting          | 0.54         | 1.58   | 21.1   |
| `5^s` and the scaling mul | 0.09         | 0.26   | 3.5    |
| final division, binary    | 0.17         | 0.49   | 6.2    |
| base 2^32 -> 10^9, x1     | 0.19         | 0.62   | 7.1    |
| `sqrt(10005)`             | 0.18         | 0.57   | 7.4    |
| final multiplies, round   | 0.10         | 0.30   | 3.8    |

Two stages of that table used to be one line reading `base 2^32 -> 10^9, x2`,
and it cost 0.43 / 1.33 / 23.9. The final step of the evaluation built a
`BigDecimal` out of each of `q` and `t` and divided those, so both operands
crossed from binary to decimal. Base conversion is the one cost a binary bignum
library never pays at all, so the fix is to stay in binary as long as possible:
scale `q` by `10^s` there, take a single integer division, and convert only the
quotient. That trades one whole conversion for a multiplication, and the
multiplication is the cheaper of the two. `10^s` is spelled `5^s << s`, which
takes the power over the smaller base and leaves the factor of `2^s` to a word
shift.

A third of what remains is the binary splitting, and most of what was shaved
off that was not arithmetic at all. `P(k)`, `Q(k)` and `T(k)` fit in a
`UInt128` for every `k` below four million, so a leaf can pack its words
directly instead of composing itself out of about ten small `BigInt` operands;
there are `precision / 14` leaves, and at 1 000 digits that allocation traffic
was half of the whole split. The root of the split also stopped computing
`left.p * right.p`, which is a full-width multiplication the final formula
never reads.

`sqrt(10005)` used to head this table - 1.61 ms, 4.59 ms and 36.8 ms, ahead of
the split itself - because `pi()` called the public `sqrt()`, which is
`sqrt_exact()`. That function reproduces CPython's `Decimal.sqrt()` bit for bit
by computing an exact integer square root and then testing whether the input is
a perfect square; both cost full-size divisions, and neither means anything for
a fixed non-square constant used as an intermediate. `pi()` now calls
`sqrt_via_reciprocal_iteration()`, whose Newton iteration is division-free.

Against mpmath 1.4.1 on its pure-Python backend, best of N for both sides on
the same machine, comparing against its `to_str` timing since decimo returns
decimal digits and mpmath's `pi_fixed` does not:

| digits  | decimo   | mpmath   |
| ------- | -------- | -------- |
| 100     | 0.011 ms | 0.008 ms |
| 500     | 0.039    | 0.043    |
| 1 000   | 0.110    | 0.116    |
| 5 000   | 1.19     | 1.67     |
| 10 000  | 3.55     | 5.11     |
| 50 000  | 47.9     | 61.5     |
| 100 000 | 148      | 189      |

"Pure-Python mpmath" still multiplies and divides in C: what the
backend switch turns off is gmpy2, not CPython's own Karatsuba `int`. Only the
orchestration is Python.

Below about 500 digits decimo is still behind, and the profile there is flat -
no single stage dominates, it is fixed overhead spread across a dozen small
allocations. That is the remaining piece worth looking at, along with the
`to_biguint()` in the table above, which is still two thirds the cost of the
division it feeds.

### Toom-3 helps the multiply much more than it helps `pi()`

Toom-3 on `BigInt` is 1.15x Karatsuba at 400 words, 1.26x at 5 000 and 1.51x at
22 000, but on its own `pi(100000)` only went 152 -> 142 ms. The tree shape
explains it: doubling the term count multiplies the split's cost by 3.06, so the
top level is only 35% of the total and each level below adds 65% of the one
above. Toom-3 reaches the top three or four levels; the rest is Karatsuba as
before.

So a faster multiply only pays across a *wide* size range. Toom-4 would move
the same few levels again; only an FFT changes the exponent everywhere.

Where the time goes, after the rest of the 2026-08-24 work took it to 78 ms:

| Stage                                  | ms   | Base |
| -------------------------------------- | ---- | ---- |
| binary splitting, below the root       | 24.5 | 2^32 |
| base 2^32 -> 10^9                      | 12.5 | both |
| `sqrt_via_reciprocal_iteration(10005)` | 11.1 | 10^9 |
| root join, 3 full-width multiplies     | 9.7  | 2^32 |
| final division                         | 9.6  | 2^32 |
| final multiplies and round             | 6.0  | 10^9 |
| `5^s` and the scaling multiply         | 4.9  | 2^32 |

17 ms still runs in base 10^9, where the same multiply costs more than it does
in base 2^32 (6.0 ms against 3.4 at 100 000 digits). Neither stage has to be
decimal. See `plans/bigdecimal_enhancement.md` T-PI4.

**Update (T-PI4, done).** The square root and the final multiplies moved to
`BigInt`; only the one conversion still runs in base 10^9. What made it work
was writing `π = 426880 * √10005 * (q/t)` as `426880 * 10005 / √10005 * (q/t)`

- as a *reciprocal* root it needs no division, and `426880 * 10005` is still
one word. 58.2 → 50.2 ms.

### The exact `sqrt()` spends 87% of its time after Newton has finished

`sqrt(10005, 50000)` takes 18.3 ms;
`sqrt_via_reciprocal_iteration(10005, 50000)` takes 2.36 ms and agrees to every
digit checked. The difference is `sqrt_exact()`'s exact-integer tail: rescale
`c`, one `c.floor_divide(n)` refinement step, and the `n * n == c`
perfect-square test. Instrumenting the refinement loop shows it runs **once**,
so this is not a convergence problem - it is one full-width division plus one
full-width square, both in base 10^9.

That is why rearranging `isqrt_via_reciprocal_seed()`'s Newton step around the
residual, which was worth 1.6x in `sqrt_via_reciprocal_iteration()`, is worth
only 6% here. The exactness guarantee costs a divide and a square at full width,
and the fix is to stop paying for them in base 10^9 (T-Sq2, same argument as
T-PI4).

### Why `pi()`'s exponent is 1.38 and not 1.1

Current timings live in `docs/benchmarks.md`. What that table does not say is
why the gap widens with size.

Empirical exponent `t ~ digits^k` over 100k->1M: decimo 1.38, mpmath+GMP 1.24,
MPFR 1.24, pure-Python mpmath 1.67. The exponent is the whole story of the
widening ratio — 1.47x behind mpmath+GMP at 10 000 digits becomes ~3x at 10^6
purely by compounding 1.38 against 1.24.

decimo is at 1.38 rather than the ~1.1 a fully-transformed pipeline would show
because 39% of `pi(10^6)` is division and base conversion, which run at
Toom-3's 1.465: Burnikel-Ziegler reaches multiplication only through operands
half the size and smaller, where the transform has not opened up. The binary
splitting stage itself measures 1.38 rather than ~1.05 for the same reason —
only the top few levels of its tree clear the transform's crossover.

decimo wins outright at 100 and 1 000 digits, including against MPFR, and that
is not a warm-up artifact: every engine is measured in a cold process and
verified to produce the same digits first.

### MPFR computes pi by AGM, mpmath by Chudnovsky

Why MPFR is the *slower* of the two GMP-backed engines, which is otherwise
surprising. At 10^6 digits a single `gmpy2.agm()` costs 341 ms and
`mpfr_const_pi` costs 371 ms: `mpfr_const_pi` is one Brent-Salamin AGM plus
change. The AGM needs a full-precision square root per iteration and about
`log2(bits)` iterations — 22 sqrt at 12.5 ms is already 275 ms of the 371.
mpmath instead runs Chudnovsky with binary splitting over GMP integers, the
same algorithm we use, and lands at 262 ms. Both are `O(M(n) log n)` and both
measure an exponent of 1.24; the difference is entirely the constant, which is
why every pi record uses Chudnovsky and not AGM.

## Addition and subtraction

### The 1000-digit deficit was never the loop

Subtracting the 9-digit time from the 1000-digit time separates the per-call
overhead from the loop, and the two numbers say different things:

| operation | our loop | their loop | our fixed | their fixed |
| --------- | -------- | ---------- | --------- | ----------- |
| add       | 78.6 ns  | 75.6 ns    | 45.4 ns   | 35.6 ns     |
| subtract  | 69.6 ns  | 49.7 ns    | 46.3 ns   | 32.5 ns     |
| divide    | 24.4 us  | 14.3 us    | 137 ns    | 51 ns       |

Before the change, our add loop already matched libmpdec's *despite* base-10^9
giving us 2.1x their word count — per word we were twice as fast, and the whole
1.12x deficit was fixed per-call cost. That is why the kernel work fixed add
outright and why what is left of subtract is not a loop problem either.

Two things measured along the way turned out not to be where the time was.
Rounding to the working precision costs 2-4 ns at 1000 digits, not the pass it
looks like, so libmpdec's add being slower than its own subtract is not
explained by add needing a rounding pass. And the `BigDecimal` layer over
`BigUInt` costs 1-2 ns, so the alignment and sign handling are not in the way.

## Multiplication and the transform

### Where the NTT actually wins, and where it does not

Per-stage timings for `pi(1000000)`, in milliseconds, before and after the
transform landed:

| Stage                     | before | after |
| ------------------------- | ------ | ----- |
| binary splitting          | 627    | 436   |
| base 2^32 -> 10^9         | 206    | 204   |
| final division, binary    | 145    | 135   |
| `sqrt(10005)`             | 62     | 44    |
| final multiplies          | 56     | 25    |
| scaling multiply          | 52     | 12    |
| `5^s`                     | 26     | 15    |

Every stage that is a multiplication moved. The two that did not are the two
that are divisions, and the reason is worth recording: Burnikel-Ziegler is
built out of multiplications, but of operands half the size and smaller, where
the transform's advantage has not opened up yet, and its own constant did not
change. Division measured 2.64x a same-size multiplication before the
transform and 4.9x after — the denominator got cheaper and the numerator did
not. That inverts the earlier assessment of reciprocal-Newton division: it was
worth about 4% of `pi` when division was 2.64x a multiply, and it is worth
about 20% now.

### GMP is on FFT from ~32 000 digits, and that is most of the gap

Superseded in part by the table above — the 6.1x multiply gap it describes is
now 4.1x, and the FFT half of it is closed. Kept for the measurement method.

`mpz_mul` normalised to Toom-3's exponent, `t / n^1.465` with `n` in 64-bit
limbs, is flat until it suddenly isn't:

| digits  | limbs | mul    | t/n^1.465 |
| ------- | ----- | ------ | --------- |
| 20 000  | 1 039 | 147 us | 5.58      |
| 30 000  | 1 558 | 263    | 5.53      |
| 40 000  | 2 077 | 220    | 3.03      |
| 100 000 | 5 191 | 412    | 1.49      |
| 180 000 | 9 343 | 742    | 1.13      |

40 000 digits is faster in *absolute* terms than 30 000, so Schonhage-Strassen
takes over between them, at roughly 1 600-2 000 limbs.

Extrapolating the flat part to 100 000 digits gives ~1 550 us for a GMP that
had stayed on Toom. It actually takes 412, so FFT is worth 3.7x there; our
2 500 us against that 1 550 is 1.6x, and that 1.6x is base case, glue and
assembly.

Of the 6.1x multiply gap at 100 000 digits, then, 3.7x is algorithm and 1.6x
is code. NTT is not a >=10^6-digit concern - it is the largest single lever at
the sizes we already benchmark, and it makes Toom-4 (which by the tree-shape
argument above would be worth a couple of percent on `pi`) not worth doing.

## Division

### The remainder was there all along (20260826)

Every division path computes the remainder on the way to the quotient — the
scalar paths leave it in a carry, Knuth D in its running window,
Burnikel-Ziegler carries it from block to block — and every one of them threw
it away. `floor_modulo()` then rebuilt it as `x - y * quotient`, and
`true_divide_general()` tested exactness the same way. Handing it back through
an argument (a `BigUInt` still cannot be moved out of a returned tuple,
modular/modular#5330) removed both.

| operation                           | before   | after    |
| ----------------------------------- | -------- | -------- |
| `BigUInt` modulo, 2000 by 1000 dig. | 60.7 us  | 51.8 us  |
| `BigDecimal` divide, 10^4 digits    | 539 us   | 409 us   |
| `BigDecimal` divide, 10^5 digits    | 13.10 ms | 10.62 ms |
| `BigInt` floor divide, 100 digits   | 451 ns   | 395 ns   |

Two things were not obvious. The exactness multiply was worth 1-2%, not the
~10% the operand widths suggest — it is a lopsided multiply against a division
that is already superlinear. And handing the remainder back cost *more* than
the multiply saved until the buffer stopped being reallocated: the argument
arrives holding a buffer, and assigning a fresh `BigUInt` to it frees that one
and allocates another. `overwrite_with_word()` and
`BigUInt.zero_with_capacity()` turn that into a store, which is where the
short-divisor gain actually came from (9-digit divide 168 ns -> 131 ns).

The same tuple limitation was costing a copy at every level of both
Burnikel-Ziegler recursions, base-10^9 and base-2^32. Worth ~3% each.

### GMP's own division and base-conversion ratios, as a target

Measured at 104 200 words (10^6 digits), against a same-size multiply:

| operation           | GMP      | ratio to mul | decimo ratio |
| ------------------- | -------- | ------------ | ------------ |
| mul n x n           | 5.83 ms  | 1.00         | 1.00         |
| divmod 2n / n       | 15.69 ms | 2.69         | 4.90         |
| base 2^k -> decimal | 33.71 ms | 5.78         | 8.50         |

Two things to take from this. GMP's division is 2.69x a multiply *with* all of its Newton-reciprocal machinery, so 2.7x is the realistic floor for a Newton reciprocal division — not the ~2.1x the textbook operation count suggests. And our raw multiply is 24.0 ms against GMP's 5.83, a 4.1x gap that is pure constant factor: same algorithm class, thirty years of tuning apart.

### Where the last of a 1000-digit division goes (20260826)

After the multiply-subtract and the base-case remainder, a 226-by-112 word
division is 13.4 us. Splitting it against the work it cannot avoid:

| part                        | ns    | share |
| --------------------------- | ----- | ----- |
| 4 base cases, 56-by-28      | 6390  | 48%   |
| 2 multiplies, 56x56         | 1759  | 13%   |
| 4 multiplies, 28x28         | 1207  | 9%    |
| **essential**               | 9356  | 70%   |
| **recursion bookkeeping**   | 4035  | 30%   |

The multiplies are Burnikel-Ziegler's own `q * B0` step and cannot go. The
30% is allocation, the shifts that place a partial quotient, and the O(n)
compares in the correction path. Removing it means restructuring the
recursion around preallocated buffers rather than returning fresh `BigUInt`
values at every node -- the single largest remaining item in division, and
not a small change.

Two smaller things were measured and left alone. The `+ 2` guard words in
`true_divide_general()` push a 1000-digit dividend from 224 words to 226,
just past `2n`, which costs 6% because the driver then runs three blocks
instead of two; the guard is load-bearing for rounding and is not worth 6% on
a guess. And the base case copies its dividend twice, once into a slice and
once into Knuth D's running window, worth about 1.5%.

### Cross-run timing lies at the 5% scale

Twice in one day a change looked like a 5-12% win when measured as "run the
benchmark, change the code, run it again", and both times an interleaved
measurement said it was nothing.

The 64-bit quotient estimate is the clearest case. Separate runs said 13.39 us
against 12.75 us, a 4.8% win. Building both versions as two binaries and
alternating them said 14.10 against 14.09 -- neutral. It was rejected twice on
that basis, hours apart, having looked like a win both times.

The rule that follows: below about 10%, a comparison is only real if both
sides run inside one process, or as two binaries alternated in one shell. A
number from one run against a number written down earlier is not evidence,
and that includes numbers written down in this file.

## Allocation and small operations

### Small operations are allocation, not arithmetic

|                                             | ns   |
| ------------------------------------------- | ---- |
| `+=` in place, no allocation                | 5.6  |
| one `List[UInt32]` alloc + free             | 33   |
| `mpd_new()` + `mpd_del()` (two allocations) | 22.9 |

An operation's speed is very nearly its allocation count: ~4 ns of arithmetic
against ~33 ns per allocation. libmpdec is not avoiding allocation — it does
two for ~23 ns where one of ours costs ~33 — so per allocation it is roughly
three times cheaper. Inline storage would therefore put us clearly ahead
rather than merely level.

# ... and then falls straight through into the general subtraction
```

With no `return`, the equal case sets `x` to one zero word and then subtracts
`y` from it: the vectorized loop runs over `len(y.words)` words, reads and
writes past the end of `x`, and `normalize_borrows()` tidies the garbage into
something that looks like a number. `x -= x` returned `877910460` for one
18-word operand.

It reached past `-=`. B-Z's schoolbook base case computes `a_slice -= q *
b_slice`, and a block that divides exactly makes those equal, so `//` and `%`
returned wrong quotients: 676 wrong in 5 148 over a sweep of
`b * (10^9)^k + j * (b - 1)`.

Two lessons. Test every in-place op against its out-of-place twin over a grid
of widths, *including equal operands* - that differential is now
`test_biguint_inplace_arithmetics_match_out_of_place`. And random dividends
never land on the recursion's internal block boundaries, so structured
adversarial inputs are the only thing that finds this class of bug.

### Could the public `Rational` carry the split?

Asked and measured, because it would be one type fewer. The answer is no, but
not for the reason the old `_UnreducedFraction` docstring gave.

The natural `Rational` formulation carries two fractions per node - the partial
sum `S` and the running term ratio `R` - and combines them as
`S = S_left + R_left * S_right`, `R = R_left * R_right`. That is a faithful
translation, and it agrees with the `P`/`Q`/`T` result exactly at every size
tested, which is a useful independent check on the implementation. It is also
much slower, and falls further behind as the range grows:

| Terms | `P`/`Q`/`T` | Two `Rational`s | Root denominator, reduced |
| ----- | ----------- | --------------- | ------------------------- |
| 80    | 0.17 ms     | 2.60 ms         | 84% of unreduced          |
| 160   | 0.28 ms     | 8.77 ms         | 81%                       |
| 320   | 0.58 ms     | 31.24 ms        | 78%                       |
| 640   | 1.60 ms     | 119.72 ms       | 75%                       |
| 1 280 | 4.65 ms     | 481.02 ms       | 72%                       |

The reason is in the last column. `Rational`'s invariant forces a gcd at every
node, and here it buys almost nothing: the operands are only about a quarter
smaller after full reduction, because the `P`/`Q`/`T` products are already
close to coprime by construction. Paying a gcd per node to shave 25% off the
operands is a bad trade at any size, and it gets worse, not better, as the
numbers grow. `Rational` is the right type for exact fractions; it is the wrong
type for a splitting tree whose whole point is that the fractions never need to
be in lowest terms.

## Calling decimo from Python

### The Python wrapper class cost more than the arithmetic (20260826)

`decimo.Decimal` used to be a Python class holding a Mojo `BigDecimal` in a
`_inner` slot, and every operator went through a Python-level `__add__` that
built a second object. Timed against the native type it was the single largest
cost of a call, larger than the addition itself. One call, in nanoseconds:

| layer                     | add |
| ------------------------- | --- |
| Python wrapper class      | 74  |
| call into Mojo and back   | 25  |
| two `downcast_value_ptr`  | 44  |
| the `BigDecimal` addition | 47  |
| wrapping the result       | 28  |

Two of those went away. `Decimal` is now the Mojo type itself, with no Python
class above it, and the type check on `self` is gone: CPython has already
checked that argument against the bound type before the call, so
`unchecked_downcast_value_ptr` is right there and the checked one was pure
duplication. The right operand still has to be checked, but comparing its type
against the type of `self` is about half the price of the checked downcast, and
it doubles as the branch that converts an `int` or a `str`.

| operation | before | after  |
| --------- | ------ | ------ |
| `a + b`   | 215 ns | 107 ns |
| `a - b`   | 224 ns | 115 ns |
| `a * b`   | 215 ns | 114 ns |
| `a / b`   | 333 ns | 226 ns |

The ranked list had predicted this differently: it expected ~18 ns from
exposing operator slots instead of `.mul()`. The slot itself is worth nothing —
`a + b` and `a.add(b)` time the same to within noise. What the slots buy is
permission to delete the wrapper class, and that is where the 74 ns was.

What is left is 60 ns above the arithmetic: 25 ns of call, 28 ns of result
allocation, 10 ns of type guard. The allocation is the next lever and it needs
the bindings to embed the value in the PyObject instead of allocating it
separately, which is not something this side can do today.

### A real context costs 25 ns, and it is worth it (20260827)

Making `decimo.Decimal` a drop-in replacement means `getcontext().prec` has to
drive the operators, which means every operator reads a number that used to be
a compile-time constant. Two builds, alternated three times, best of each:

| build                                    | `a + b` | `a / b` |
| ---------------------------------------- | ------- | ------- |
| `+` operator, precision comptime 28      | 116 ns  | 213 ns  |
| `.add(other, 28)`, constant folded       | 127 ns  | 230 ns  |
| `.add(other, precision())`, real context | 141 ns  | 241 ns  |

So ~11 ns for taking the precision as an argument rather than a parameter, and
~14 ns for reading `std.ffi._Global`. The global read measured 4.8 ns in a
tight Mojo loop, where the compiler can hoist it; in a real call it is a full
`KGEN_CompilerRT_GetOrCreateGlobal`, which hashes the name.

Paid without much argument: without a context there is no drop-in replacement,
and 25 ns of 141 is a smaller thing than the 110 ns of fixed call overhead
sitting underneath it.

Since 2027-01-01 the context is a Python object in a `ContextVar`, one for each
thread, as in `decimal`. `PyContextVar_Get` and the check that the context is the
same as last time cost 3 to 5 ns more, 5% to 14% of the cheapest operations.
Looking the function up by name on each call would cost 130 ns, so its address
is kept.

### Where decimo actually stands against CPython's `decimal` (20260827)

Now that the same source file runs under both (`python/benchmarks/compare.py`),
the comparison is direct rather than inferred:

|                             | decimo  | decimal |                  |
| --------------------------- | ------- | ------- | ---------------- |
| four ops, 28 digits         | 347 ns  | 73 ns   | 4.8x slower      |
| four ops, 200 digits        | 593 ns  | 385 ns  | 1.5x slower      |
| four ops, 1000 digits       | 4.75 us | 5.85 us | **1.23x faster** |
| pi by Machin, 500 digits    | 1.20 ms | 528 us  | 2.3x slower      |
| sqrt by Newton, 1000 digits | 267 us  | 238 us  | 1.1x slower      |

Worth holding next to `docs/benchmarks.md`, which says decimo beats libmpdec
at every operation at 1000 digits. Both are true. The Mojo arithmetic is
competitive or better; the Python call around it is not, and below ~500 digits
the call is most of the cost. The crossover is where the arithmetic grows past
the ~110 ns of overhead.

One number in `benchmarks.md` deserves a second look because of this:
libmpdec's add at 9 digits is recorded there as 46 ns, measured through the C
harness, while CPython's `decimal` does an entire `a + b` — interpreter,
allocation and all — in 33 ns. The harness appears to carry ~15 ns of its own.
Not chased yet; it does not affect any of the large-size comparisons.

### What a small operation is actually made of (20260827)

Taking a 28-digit operation apart, from the Python call inwards. Every number
is a measured difference, not an estimate:

| layer                              | before | after |
| ---------------------------------- | ------ | ----- |
| CPython dispatch to a C slot       | ~20 ns | same  |
| reaching the operand               | 22 ns  | ~2 ns |
| reading the working precision      | 14 ns  | ~4 ns |
| the arithmetic (`add`, 28 digits)  | 44 ns  | 17 ns |
| allocating the result `PyObject`   | 42 ns  | ~9 ns |

The three that moved, in order of size:

**The allocator was the arithmetic.** A four-word `BigUInt` add cost 40 ns,
of which 38 was one call to the allocator: the same addition in place was
1.2 ns, and the cost of `add` barely moved with size -- 36.7 ns at one word
against 67.2 at sixty-four. `WordList` keeps small values in the struct and
the 40 became 3.5.

**A binary operator was going through the type dictionary.** A type built
from a spec keeps `__add__` in its dictionary and CPython fills `nb_add`
with `slot_nb_add`, which looks the name up and calls it as a Python method.
The tell was that the operator cost *more* than the method:

|                | `a + b` | `D.__add__(a, b)` |
| -------------- | ------- | ----------------- |
| decimo, before | 69.7 ns | 64.8 ns           |
| decimal        | 41.5 ns | 59.6 ns           |

CPython's is 18 ns *cheaper* through the operator because its `nb_add` is a
plain function pointer. Ours are now too.

**Three separate 128-bit divisions.** See the next note.

### 128-bit is free to multiply into and expensive to divide by (20260827)

Three of the day's biggest wins were the same mistake in three places, and
the rule that came out of it is worth keeping:

- A `UInt128` **accumulator** is cheap. `64 x 64 -> 128` is one instruction,
  and adding into a 128-bit register is two.
- A `UInt128` or `UInt256` on the **left of a `/` or `%`** is a call to a
  software helper -- arm64 has no 128-bit divide -- at 20-40 ns.

Where they were:

1. `floor_divide_by_uint128`, taken for any divisor of three or four words on
   the reasoning that a divisor fitting one machine word should be divided in
   one machine word. It is written in `UInt256`, so it called the 256-bit
   helper twice per four dividend words. It lost to Knuth D by 2.5x at a
   20-word dividend, and the gap grew with length.
2. Knuth D's quotient estimate built a three-word numerator and a two-word
   divisor as `UInt128` and divided them, once per quotient word. Knuth's own
   step D3 does it with one 64-bit division.
3. Comba's column accumulator reduced with `% BASE` and `// BASE` in
   `UInt128` once per result word. A column of at most sixteen partial
   products fits in 64 bits.

None of them was *wrong* -- 555 operand shapes confirmed the first one before
it was removed. They were all slow in the same way.

### Timing a small operation is mostly a fight with the optimizer (20260827)

Four separate measurements this day were wrong before they were right:

- `List` and raw `malloc`/`free` in a loop both timed at 0.0 ns. LLVM
  recognizes an allocation whose pointer does not escape and deletes it.
  The number that held up came from comparing two things that both allocate:
  `add` against `add_inplace`.
- A sweep indexed by `Dict[Int, BigUInt]` charged every measurement ~30 ns of
  dictionary lookup and made it look like a fixed cost in the arithmetic.
- `floor_divide_modulo_schoolbook` compared against `floor_divide_modulo`
  looked identical at every size because the first *is* the second -- the
  "two paths" were one function.
- Reading `INLINE_WORDS` as a sweep of one run each gave a non-monotonic mess;
  three runs each made the answer obvious.

The reliable shapes: make the sink depend on a value the callee computed, and
compare two builds alternated in one session.

### `INLINE_WORDS_BIGUINT` stays at 5 (20260828)

Sweep of 5, 6 and 8 inline words on the Python binding (`compare.py`, two
runs, best of five inside each) and a list of 100 000 `Decimal`s sorted and
summed:

| workload                       | 5       | 6       | 8       |
| ------------------------------ | ------- | ------- | ------- |
| add/sub/mul/div, 28 digits     | 70 ns   | 72 ns   | 75 ns   |
| add/sub/mul/div, 200 digits    | 308 ns  | 306 ns  | 305 ns  |
| e series, 500 digits           | 201 us  | 203 us  | 208 us  |
| sqrt Newton, 1000 digits       | 146 us  | 148 us  | 147 us  |
| sort 100 000 x 28 digits       | 28.4 ms | 27.5 ms | 27.8 ms |
| sum 100 000 x 100 digits       | 12.3 ms | 11.6 ms | 7.6 ms  |

Everything but the last row is inside the run-to-run noise (the 28-digit
micro moved from 105 ns to 70 ns between two runs of the same build). The one
real effect is at 8 words: a 100-digit sum stops allocating its results and
gains 40%. That is one synthetic workload against a struct 24 bytes fatter
for every 28-digit value, which is the stated goal, so 5 stays. Revisit only
with a real workload that holds 100-digit values in bulk.

### Two allocations to carry one word, in four places (20260827)

`WordList` made a pattern expensive that had been merely wasteful. Anything
that built a `List[UInt32]` and handed it to `BigUInt(raw_words=)` now
allocated twice: once for the list, once to copy it into the inline storage.
Four of those were on hot paths, and each was worth more than any tuning
around it:

| where                           | cost before              | after    |
| ------------------------------- | ------------------------ | -------- |
| `from_unsigned_integral_scalar` | one-word add 43.1 ns     | 9.0 ns   |
| `from_absolute_integral_scalar` | `Decimal + int` 340 ns   | 57 ns    |
| `from_string`                   | parse 9 digits 95.2 ns   | 52.3 ns  |
| Knuth D's running remainder     | 28-digit divide 112.5 ns | 108.7 ns |

The first one is the one worth remembering. `add` sends one-word operands to
`from_unsigned_integral_scalar(x + y)`, so addition of *small* values was five
times the cost of addition of large ones -- which is how it surfaced, as `add`
reading 46.5 ns at 9 digits in `benchdoc` where `subtract` read 13.4 from
kernels that time the same in isolation. It looked like a cold start in the
harness. It was not.

The Knuth D one was the worst-written: it gave a `BigUInt` room for `len + 1`
words, then assigned `x.words.copy()` over it -- throwing that buffer away,
allocating a second of exactly `len`, and leaving the `append` of the guard
word able to grow it a third time.

### Four division ideas that did not work (20260827)

Kept so they are not tried again. Each was measured with two builds alternated
in one session, three pairs:

- **Calling Knuth D without the second dispatch.** `floor_divide_modulo`
  normalizes and then called `floor_divide_modulo_schoolbook`, which re-runs
  the zero tests, the comparison, the single- and double-word cases and
  `is_power_of_10()`. Extracting Knuth D so it could be called directly made
  it 5% *slower*, and neutral with `@always_inline`: the compiler had already
  inlined the whole thing.
- **Padding the dividend by digits instead of whole words.** Saves a quotient
  word -- 36 digits of padding where 30 will do -- and costs more than it
  saves, because `multiply_by_power_of_base` only prepends zero words while
  `multiply_by_power_of_ten` walks the whole number. 112.5 -> 117 ns.
- **Hoisting the quotient estimator's invariants** out of the loop, so the
  divisor's top two words and the running pointer are read once rather than
  once per quotient word. Neutral.
- **Raising the inline capacity past ten.** Twelve and sixteen are the same as
  ten on division and slightly worse on everything else.

What was left in division was that a 28-digit value took four base-10^9 words
here and two in libmpdec. Base 10^18 (20260828) closed that; the words match
now.

## Settled by measurement (2026-08 to 2026-12)

Each was measured, and the answer was no or done. Kept so the idea is not tried again from scratch.

- **Newton reciprocal division: dropped (20260902).** A 2n-by-n division now costs 1.6-3.3 same-size multiplications (1.70 at 1 000 digits, 3.25 at 10^6). A one-shot Barrett divide costs 4-5, and only ~2 when the divisor is reused, which `pi()`'s splitting never does. Division is built from multiplication; that is the lever.
- **Radix-4 NTT: dropped (20260902).** For our prime `2^48` is a fourth root of unity, so the multiply becomes a shift. The shift path is slower: 2.61 ns against 2.18 serial, 0.75 against 0.70 in throughput, because `mul` and `umulh` pipeline. The butterfly is not memory-bound either (2^15 to 2^19 words costs 9% more per butterfly), so fewer passes buy little.
- **Shoup twiddles: impossible here.** The remainder lives in `[0, 2P)`, and with `P` this close to `2^64` that overflows a `UInt64` in 25% of cases. The trick needs `P < 2^63`.
- **Branchless `mod_add` / `mod_sub` in the NTT: neutral.** The compiler already emits `CSEL`. (Both were replaced by the lazy add and subtract on 20261202.)
- **The NTT butterfly is near its floor.** It was about 4.7 cycles at an IPC of 4.5 before lazy reduction (next item), so it is bound by instruction count; 94% of a 10^6-digit multiply is the three transforms. GMP is faster because Schönhage-Strassen multiplies by a root of unity with a bit shift.
- **Lazy reduction in the NTT: done (20261202).** `P` leaves no spare bit, so values cannot be kept below `2P`; but a word holds every value below `2^64`, only `2^32 - 1` more than `P` does. Values are left as any congruent word, a product comes out reduced for one compare, and an add or subtract with a reduced operand needs one fixup. Both transforms multiply first, so the product is that operand. A butterfly went from 1.36-1.55 ns to 0.91-1.02. The estimate had been 1.15x.
- **Two transform levels a pass: done (20261202).** Four values stay in registers for two levels, which halves the loads and stores: 0.91-1.02 ns a butterfly to 0.78-0.86. This is not the radix-4 that was dropped above; the multiplies are ordinary ones. Together with lazy reduction a multiply is 1.55-1.66x faster from 1 536 words to 4 million digits, a 2n-by-n division 1.24-1.46x from 16 384 words, and `pi(10^6)` went from 674 ms to 498.
- **The NTT crossover, fitted again (20261202).** `BigInt` 0.34 to 0.32, `BigUInt` 0.313 to 0.25 (its Toom-3 gained less than its transform). Toom-3's cost is now `long * short^0.465` instead of `(a * b)^0.7325`: on a long operand times a short one Toom-3 follows the long one, and the old form kept 8 192 by 1 024 words on Toom-3 at 2.4x the time. Three shapes are still 6-12% on the wrong side (2 560 by 1 100, 6 144 by 1 100, 16 384 by 1 100).
- **The 64-bit limb (20260828).** Predicted 2x for schoolbook and Knuth D, 1.5x for Karatsuba, ~1x for the transform. Measured 1.86-1.99x on division, 1.18x on a 1 000-digit multiply, 1.04x at 10^6.
- **Splitting the add carry chain: done (20260902).** Four interleaved segments, stitched afterwards: 1.75 to ~1.05 cycles a word, where GMP's `ADCS` chain runs. Four separate loops would not work; the reorder window does not span a segment. The gain does not reach multiply or divide (under 3%, noise).
- **Splitting the subtract borrow chain: done (20261123).** The same four segments as addition. `a - b` is 1.4x faster at 128 words and 1.55-1.7x from 256 to 4 096; nothing changes below 32 words, and at 16 384 memory dominates.
- **A dedicated square: done (20261123).** `x * x` is 1.3-1.7x faster than `x * y` of the same size, from schoolbook (half the word products) to the transform (two transforms instead of three). Squaring needs no NTT cost model of its own: Toom-3 against the transform gives the same ratio for a square as for a product, within 5% from 1 024 to 8 192 words.
- **`CUTOFF_KARATSUBA` re-measured: still 64 (20261123).** 48 ties up to 128 words and loses 4-6% at 192; 96 and 128 lose 10-27%. The square's own cutoff is 96.
- **`subtract_inplace()` copied its right operand to flip a sign: fixed (20260902).** Subtraction now costs what addition costs, 3.3x faster at 100 digits, where the copy reached the allocator.
- **`math.sqrt` on an integer is a software root,** 21 ns against 0.45 for the `Float64` one. `decimo.utility.isqrt_uint64()` takes the float root and corrects it; the correction is needed because `Float64` rounds values just under `2^64` up to `2^64`.
- **Kept the `UInt128` phase of `_sqrt_precision_doubling_fast()`.** The 128-bit divide is a software helper, but the word-list path it would fall back to is slower: 100-digit `sqrt` 155 ns to 204 without it.
- **A branchless borrow in Knuth D: slower.** It puts the loaded word in the loop-carried chain; the branch is worth 1.38x at 1 000 digits.
- **A `UInt128` accumulator for the paired add and subtract: slower.** It does not become `ADDS`/`ADCS`; add at 10 000 digits went 279 ns to 391.
- **A precomputed reciprocal for Knuth D's quotient estimate: slower with a 32-bit limb only.** 64-by-32 is one `UDIV`. With a 64-bit limb, 128-by-64 has no instruction and the reciprocal becomes the only fast way.
- **A constant divisor is not a software call.** LLVM turns `UInt128 // <constant>` into a multiply-high: 0.40 ns for `// 10^18`, and a hand-written Möller-Granlund reciprocal is slower (0.50).
- **`floor_divide()` does not slow down across Burnikel-Ziegler blocks (20260826).** Crossing a block boundary costs 3.9%, because the first block only takes the dividend's real top slice.
- **The Python extension is ~2.8x slower than the same code in a plain shared library (20260902).** It lands on memory: arithmetic without the heap is 1.28x, a parse that allocates 2.84x, and the extension is 1.48 MB against 108 KB. Ruled out: optimization level, the `decimo.mojoc` boundary, the per-call binding, the context global, the tuple access, the `try`, the block pool, and the constructor overload.
- **The Mojo compile cache never evicts.** 81 GB built up locally in eight days. `mojo --clear-cache -f` empties it; a CI cache of it needs a rolling key or pruning.
- **conda-forge: not now (20260902).** Mojo itself is not on conda-forge, so a feedstock cannot build the extension. The library is already a conda package on `modular-community`, and the wheel works inside conda. Revisit if Mojo reaches conda-forge.

## Traps worth remembering

### A constant-size copy is not the same as a small one (20260827)

`WordList`'s move copies the whole inline array, and copying only the words
in use is slower -- 60% of an addition slower. A constant count inlines to a
couple of vector moves; a variable one becomes a call to `memcpy`.

### Editing a Mach-O file gets the process killed, silently (20260827)

`install_name_tool` invalidates a binary's code signature, and macOS answers an
invalid signature by killing the process: SIGKILL, exit 137, no exception, no
message, nothing on stderr. `import decimo` simply produced no output.

The cure is one line — `codesign --force --sign - <file>` after every edit —
but the diagnosis is the hard part, because the failure looks like nothing at
all. Worse, the bug hid itself: with the pixi environment present, dyld found
the runtime libraries through the interpreter's own rpath, so removing the
vendored copies made the import *start working again*. The only test that means
anything is a Python from outside the environment; a Homebrew interpreter and a
fresh venv settled it in one command.

### A type built from a spec has empty operator slots

`def_method[f]("__add__")` puts `__add__` in the type's dictionary, and
`a.__add__(b)` works, but `a + b` still reports an unsupported operand.
CPython fills the `nb_add` slot that `+` actually reads in
`fixup_slot_dispatchers`, which runs when a class is *created* from a
namespace, not when a type is built from a spec the way the Mojo bindings build
one. Assigning the attribute back onto the type from Python
(`Decimal.__add__ = Decimal.__dict__["__add__"]`) goes through `type_setattro`,
which does run the fixup. That loop is in `python/decimo/__init__.py`.

The same mechanism explains why `__repr__` cannot be registered from Mojo at
all: the bindings install their own from `Representable` after ours, so it has
to be assigned from Python too.

### Passing one pointer as both source and destination

The exclusivity checker rejects `kernel(p, p, ...)` when the destination
parameter requires `Origin[mut=True]`: `list.unsafe_ptr()` carries
`origin_of(list.words)`, and two arguments tied to the same origin, one of them
mutable, is an aliasing error even when the aliasing is the whole point of an
in-place loop. `decimo.utility.alias_as_immutable_source()` re-hands the
mutable pointer as its own read source, which is what every in-place add and
subtract kernel uses. It asserts that the overlap is total; do not reach for it
to alias two different buffers.

Reading a 32-bit word array two words at a time needs
`ptr.unsafe_bitcast[UInt64]().unsafe_load[alignment=4](i)`. Without the
explicit alignment the load claims 8-byte alignment, which a slice starting at
an odd word offset does not have — and the Karatsuba and Toom-3 helpers pass
exactly those. Both number types store 64-bit words now, so this applies only
to code that still pairs 32-bit ones.

### A stray `.mojoc` silently wins over `-I src`

Mojo resolves imports from the compiled file's own directory before the `-I`
path. A `decimo.mojoc` left in the scratch directory meant a whole afternoon of
benchmarks measured a package from a previous session: the "before" and "after"
trees produced identical numbers, and the change looked worthless. The tests
were unaffected only by luck — they live in `tests/biguint/`, one level below
the `tests/decimo.mojoc` that would have shadowed them.

Nothing warns. The check that settles it in one command is to append a syntax
error to the file you think is being read and confirm the build now fails; if
it still compiles, you are measuring something else. Worth doing before
believing any benchmark that says a change did nothing.

### `_data` is not a substitute for `unsafe_ptr()` on an appended list

`list._data` reads the wrong address for a list built with `append()`: the
element at index 0 comes back as zero while every later index reads correctly.
It cost an afternoon in the NTT twiddle table, where the first entry of the
root-of-unity table is `w^0 = 1` and silently became `0`. `unsafe_ptr()` is
right in every case, and it is now the only one used: `_data` has no callers
left in `src/decimo`.

### Two size points are not a size sweep

`floor_divide_by_uint128()` dropped the quotient of its leading partial group
for over a year: a three-word divisor lost a factor of 10^9 when the dividend
had `4k + 3` words, and crashed outright when the dividend *was* the leading
group. `BigUInt("23334504672441144935") // BigUInt("1854056525350022197")`
faulted.

Both randomized division cross-checks against Python used fixed sizes —
2 214 digits over 810, and 200 000 over 14 000. `random_decimal_string(n)`
counts 18-digit chunks, not digits, so both are far above
`CUTOFF_BURNIKEL_ZIEGLER` and both take the B-Z path. The whole
`len(y.words) <= 4` branch had no randomized cross-check at all.

The dispatch has four branches and the three-or-four-word one behaves
differently for each residue of the dividend length mod 4. Two samples cannot
cross that. `test_biguint_divide_across_the_dispatch_boundaries_against_python`
now walks divisor 1-40 digits against dividend up to 90.

### Mojo 1.3: two traps that look like bugs (20261218)

Recheck both at each Mojo release. If Mojo fixes them, simplify the code
that works around them.

**`find()` compared with `-1`.** `String.find()` and `rfind()` return
`Optional[Int]` since Mojo 1.3. `s.find(x) == -1` and `!= -1` still compile,
with no warning: the `-1` becomes an `Optional` holding `-1`, so `== -1` is
always False and `!= -1` always True. `>= 0` is a compile error, so only the
equality forms slip through. Write `if s.find(x):` and `.value()`, and keep in
mind that a match at index 0 is truthy. The migration checked every call
site; a grep for `find(` with `-1` near it finds any new one (skip the
`.or_else(-1)` calls, which are correct).

**`IntLiteral` arithmetic that leaves the literal type.**

1. `B ** h` has the type `Int`, not `IntLiteral`, when the exponent `h`
   depends on a parameter. `*` and `//` with the same dependent value stay
   literals, and so does `**` with a dependent base and a plain exponent.
   With `h = 30`, `comptime q = (10 ** 40) // 10 ** h` gives `-1`.
2. A literal too large for `Int` is cut to 64 bits without an error:
   `var x: Int = 1000000000000000000000000000000` prints
   `5076944270305263616`. Point 1 is dangerous because of this one.
3. A power of two plain numbers is worked out when it is seen, even in a
   `comptime if` branch that is never taken. `10^(18 × 65536)` written out
   made every compile from source two minutes longer.

`BigUInt._literal_words_split()` works around all three: each exponent is
written out, and the base comes in as a parameter. If `B ** h` keeps the
literal type again, it can go back to one line, `B ** (C // 2)`.

## Test suite timing

### The harness prints milliseconds, not seconds

`std.testing.TestSuite` renders every duration through `_format_nsec`, which
divides nanoseconds by 1 000 000 and prints `NNN.NNN` with no unit. So

```
    PASS [ 118.116 ] test_biguint_truncate_divide_huge_random_numbers_against_python
```

is 118 **milliseconds**, not 118 seconds. Calibrated against a spin loop:

| Spin  | Reported  |
| ----- | --------- |
| 0.1 s |   100.003 |
| 0.5 s |   500.000 |
| 1.0 s |  1000.000 |

Worth remembering before optimising anything on the strength of those numbers.
The slowest-looking test in the repo takes about a tenth of a second.

### Where the wall clock actually goes

Warm compile cache, this machine, `bash tests/test.sh decimo` (50 files):

| Quantity                                   | Time   |
| ------------------------------------------ | ------ |
| Sum of all test bodies (harness durations) | 0.78 s |
| Wall clock, sequential                     | 67.4 s |

About 99% of the run is fixed per-file cost: one `mojo run` process each, with
process start, compile-cache validation, `decimo.mojoc` load and libpython
init. A bare `mojo run` on a two-line hello-world is already 0.27 s; a decimo
test file that asserts nothing measurable still costs ~0.6 s.

Nothing inside the tests is worth optimising at this ratio. The cost is the
test file compiling, not the process: a warm `mojo run` is ~1.1 s per file
and a cold one 6-12 s, of which the flags are at most a quarter. Merging
files does not help cold (it goes with body size, not file count). So
`tests/test.sh` keeps each built test binary in `temp/tests/` and reuses it
until the file or `decimo.mojoc` changes: a re-run with nothing changed is
2.5 s for the whole suite. The other lever is to
stop paying that cost 50 times in series. The files are independent, so
`tests/test.sh` runs `DECIMO_TEST_JOBS` of them concurrently, buffering each
file's output and replaying it whole, in the original order, so the transcript
is unchanged:

| `DECIMO_TEST_JOBS` | `test.sh decimo` | `test.sh all` |
| ------------------ | ---------------- | ------------- |
| 1                  | 67.4 s           | 68.4 s        |
| 4                  | 21.4 s           |               |
| 8                  | 13.3 s           | 15.2 s        |
| 14 (= `hw.ncpu`)   | 10.6 s           | 13.1 s        |

Same 1062 passing tests either way, and the normalised transcripts are
identical. Note that these numbers all assume a warm cache: the first run after
`src/decimo` changes recompiles every test file and takes ~320 s sequentially.

The default is the machine's logical CPU count, from `nproc` or from
`sysctl -n hw.logicalcpu` on macOS, falling back to 1 if neither is available.
A five-fold saving on every local run is worth more than an incrementally
arriving transcript, and the replayed output is byte-identical to the
sequential one anyway - it just all arrives at the end of the suite.

CI keeps the sequential default, keyed off the `CI` environment variable that
GitHub Actions and every other provider set. There, each suite is already its
own job on a runner with few cores to share, and when the only evidence of a
crash is a log file, a transcript that stops at the offending line is worth
more than one that has to be read backwards.
