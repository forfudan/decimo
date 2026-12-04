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

"""Number-theoretic transform multiplication for base-2^64 magnitudes.

Multiplying two `n`-word magnitudes is a convolution of their digit sequences,
and a convolution is a pointwise product under a discrete Fourier transform.
Toom-3 gets the exponent down to `log_3(5) = 1.465` by evaluating at five
points; the transform evaluates at `L` points at once and brings the exponent
down to `n log n`.

The transform runs over the integers modulo the Goldilocks prime

    P = 2^64 - 2^32 + 1

rather than over the complex numbers, so every value is exact and there is no
error analysis to get wrong: the answer either is the product or is not, and
the tests decide which. `P - 1 = 2^32 * (2^32 - 1)` is divisible by `2^32`, so
`P` has primitive roots of unity of every power-of-two order up to `2^32`,
which is the only property the transform needs. It also sits just under `2^64`,
so a residue is one machine word and reduction after a multiplication costs a
shift, a subtract and two conditional fixups rather than a division.

Reduction rests on `2^64 = 2^32 - 1 (mod P)`. Writing a 128-bit product as
`hi * 2^64 + lo` and `hi` as `h1 * 2^32 + h0`,

    hi * 2^64 + lo = lo - h1 + h0 * (2^32 - 1)   (mod P)

and each of the three terms is already a single word, so `mod_mul()` finishes
with one subtract and one add. See `mod_mul()` for why no term can overflow.

Reduction is lazy. `P` leaves no spare bit in a word, so the usual trick of
keeping values below `2 * P` is not available; but a word holds every value
below `2^64`, which is only `2^32 - 1` more than `P` does. Inside the
transforms a value is therefore any word that is congruent to it, reduced or
not. `mod_mul()` takes such words and returns a reduced one, and with one
reduced operand an addition or a subtraction needs a single fixup. Both
transforms multiply first and add second, so the product is always that
operand. See `_add_lazy()`.

The operands are re-cut before the transform. A base-2^64 magnitude is a bit
string, and nothing forces the transform to see it in word-sized pieces: cutting it
into `chunk_bits`-bit pieces instead trades the number of coefficients against
how large each convolution coefficient can grow. That freedom is what
`_plan()` spends, and it is worth up to a factor of two - see there.
"""

from std.bit import count_leading_zeros
from std.memory import unsafe_memset_zero

from decimo.bigint.bigint import Magnitude

# ===----------------------------------------------------------------------=== #
# Field arithmetic modulo the Goldilocks prime
# ===----------------------------------------------------------------------=== #

comptime NTT_PRIME: UInt64 = 0xFFFF_FFFF_0000_0001
"""The Goldilocks prime `2^64 - 2^32 + 1`."""

comptime _P_COMPLEMENT: UInt64 = 0xFFFF_FFFF
"""`2^64 - NTT_PRIME`, the amount a wrapped 64-bit sum is short by."""

comptime _NTT_GENERATOR: UInt64 = 7
"""A primitive root modulo `NTT_PRIME`, so `7^((P-1)/2^k)` has order `2^k`."""

comptime MAX_TRANSFORM_LOG: Int = 32
"""`P - 1` is divisible by `2^32` and no more, capping the transform length."""


@always_inline
def _reduce(a: UInt64) -> UInt64:
    """Brings any word into `[0, P)` where `P` is the Goldilocks prime.

    One subtract is enough, because `2^64 < 2 * P`.

    Args:
        a: Any word.

    Returns:
        The word's residue modulo `NTT_PRIME`, in `[0, P)`.
    """
    return a - NTT_PRIME if a >= NTT_PRIME else a


@always_inline
def _add_lazy(a: UInt64, b: UInt64) -> UInt64:
    """Adds a reduced residue to any word, without reducing the sum.

    A wrapped sum is short by `2^64`, and `2^64 = 2^32 - 1 (mod P)`, so the
    fixup adds `_P_COMPLEMENT`. That add cannot wrap again: `b < P` puts the
    true sum below `2^64 + P`, so the wrapped value is below `P`, and
    `P + _P_COMPLEMENT = 2^64`.

    Two unreduced words would need a second fixup, which is why `b` must be
    reduced.

    Args:
        a: Any word.
        b: A residue in `[0, P)`.

    Returns:
        A word congruent to `a + b`, not necessarily below `P`.
    """
    var total = a + b
    if total < a:
        total += _P_COMPLEMENT
    return total


@always_inline
def _sub_lazy(a: UInt64, b: UInt64) -> UInt64:
    """Subtracts a reduced residue from any word, without reducing the result.

    A wrapped difference is `2^64` too large, so the fixup takes
    `_P_COMPLEMENT` away. That cannot wrap again: `b < P` puts the wrapped
    value above `2^64 - P`, which is `_P_COMPLEMENT`.

    Args:
        a: Any word.
        b: A residue in `[0, P)`.

    Returns:
        A word congruent to `a - b`, not necessarily below `P`.
    """
    var difference = a - b
    if a < b:
        difference -= _P_COMPLEMENT
    return difference


@always_inline
def mod_mul(a: UInt64, b: UInt64) -> UInt64:
    """Multiplies two words modulo `P`. Neither has to be reduced.

    With the product written `hi * 2^64 + lo` and `hi = h1 * 2^32 + h0`, the
    identity `2^64 = 2^32 - 1 (mod P)` gives `lo - h1 + h0 * (2^32 - 1)`. That
    is formed in two steps, each with one fixup:

    - `t0 = lo - h1`. If it wraps it is `2^64` too large, and taking
      `_P_COMPLEMENT` away cannot wrap again, since `h1 < 2^32`. `t0` is any
      word.
    - `t1 = h0 * (2^32 - 1)` is at most `(2^32 - 1)^2 = P - 2^32`, so it is
      reduced. Adding it is written as subtracting `u = P - t1`, which lies in
      `[2^32, P]`. If `t0 < u` the sum `t0 + t1` is below `P` and is the
      answer; otherwise the answer is `t0 - u`, at most
      `2^64 - 1 - 2^32 = P - 2`.

    So the result is reduced whatever the operands were, at the cost of one
    compare. `u` is computed as `P + h0 - (h0 << 32)`: the first add may wrap
    and the subtract wraps it back.

    Args:
        a: Any word.
        b: Any word.

    Returns:
        The product modulo `NTT_PRIME`, in `[0, P)`.
    """
    var product = UInt128(a) * UInt128(b)
    var lo = UInt64(product & 0xFFFF_FFFF_FFFF_FFFF)
    var hi = UInt64(product >> 64)
    var h0 = hi & 0xFFFF_FFFF
    var h1 = hi >> 32
    var t0 = lo - h1
    if lo < h1:
        t0 -= _P_COMPLEMENT
    var u = NTT_PRIME + h0 - (h0 << 32)
    var result = t0 - u
    if t0 < u:
        result += NTT_PRIME
    return result


def mod_power(base: UInt64, exponent: UInt64) -> UInt64:
    """Raises `base` to `exponent` modulo `NTT_PRIME`.

    Args:
        base: The base, a residue in `[0, P)`.
        exponent: The exponent.

    Returns:
        `base^exponent` modulo `NTT_PRIME`.
    """
    var result: UInt64 = 1
    var current = base
    var remaining = exponent
    while remaining > 0:
        if (remaining & 1) != 0:
            result = mod_mul(result, current)
        current = mod_mul(current, current)
        remaining >>= 1
    return result


# ===----------------------------------------------------------------------=== #
# Choosing the transform length and the chunk width
# ===----------------------------------------------------------------------=== #


@fieldwise_init
struct _TransformPlan(Copyable, Movable):
    """How one product will be cut up and transformed."""

    var chunk_bits: Int
    """Width in bits of each transform coefficient taken from the operands."""
    var coefficients_a: Int
    """Number of coefficients the first operand occupies."""
    var coefficients_b: Int
    """Number of coefficients the second operand occupies."""
    var log_length: Int
    """Base-two logarithm of the transform length."""
    var length: Int
    """The transform length, a power of two."""


def _plan(bits_a: Int, bits_b: Int) -> _TransformPlan:
    """Chooses the cheapest chunk width and transform length for one product.

    The transform costs `L log L` for a length `L` that must be a power of two,
    so the whole game is to make `L` small. Cutting the operands into
    `chunk_bits`-bit coefficients pulls in two directions:

    - Wider chunks mean fewer coefficients, so a shorter transform.
    - Wider chunks mean larger coefficients. A convolution coefficient is a sum
      of at most `min(coefficients_a, coefficients_b)` products of two chunks,
      and it must stay below `P` or the answer wraps and is silently wrong.

    Fixing the chunk width at 16 bits - one half-word, the obvious choice -
    leaves the transform length rounding up to a power of two on its own, and
    the rounding is pure waste. At 10400 words a 16-bit cut needs 41599
    coefficients and so a transform of 65536, where 25 bits needs 26623 and
    fits in 32768: the same product, half the transform. Letting the width
    float lands the coefficient count just under a power of two instead, which
    is worth a factor of two whenever the fixed width overshoots and nothing
    when it does not.

    The search runs the width up while the magnitude bound holds. That bound
    fails monotonically - the coefficient count falls like `1/chunk_bits` while
    the square of a chunk grows like `4^chunk_bits` - so the first failure ends
    it.

    Args:
        bits_a: Bit length of the first operand, rounded up to whole words.
        bits_b: Bit length of the second operand, rounded up to whole words.

    Returns:
        The plan to hand to `_multiply_planned()`.
    """
    var best_bits = 1
    var best_a = bits_a
    var best_b = bits_b

    for chunk_bits in range(1, 33):
        var count_a = (bits_a + chunk_bits - 1) // chunk_bits
        var count_b = (bits_b + chunk_bits - 1) // chunk_bits
        var terms = UInt128(min(count_a, count_b))
        var chunk_max = UInt128((UInt64(1) << UInt64(chunk_bits)) - 1)
        if terms * chunk_max * chunk_max >= UInt128(NTT_PRIME):
            break
        best_bits = chunk_bits
        best_a = count_a
        best_b = count_b

    var needed = best_a + best_b - 1
    var log_length = 0
    while (1 << log_length) < needed:
        log_length += 1

    return _TransformPlan(
        best_bits, best_a, best_b, log_length, 1 << log_length
    )


# ===----------------------------------------------------------------------=== #
# Twiddle tables
# ===----------------------------------------------------------------------=== #


def build_twiddles(
    log_length: Int, mut forward: List[UInt64], mut inverse: List[UInt64]
):
    """Fills the twiddle tables for a transform of `2^log_length`.

    The two transforms read their twiddles differently, so the tables differ.

    The forward transform uses one twiddle for a whole block, and at level `l`
    block `i` needs `w^(bitrev(i) * L / 2^(l+1))`. Written as
    `w^(bitrev_L(i) >> 1)`, with the reversal taken over all `log2(L)` bits,
    that does not depend on the level, so one table of `L / 2` entries serves
    every level: level `l` reads its first `2^l`. The table doubles itself:
    entries `2^l` to `2^(l+1)` are the first `2^l` times a root of order
    `2^(l+2)`.

    The inverse transform advances its twiddle by one per butterfly, so each
    of its levels is stored contiguously, which turns a strided gather into a
    linear scan. The levels have sizes `1, 2, ..., L/2`, so they fit in `L`
    entries with one to spare. Every level is a stride subsample of the powers
    `w^k`, which are the only values chained.

    Args:
        log_length: Base-two logarithm of the transform length.
        forward: Destination for the forward twiddles, `L / 2` of them.
        inverse: Destination for the inverse twiddles.
    """
    var length = 1 << log_length
    var half = length >> 1
    var root = mod_power(_NTT_GENERATOR, (NTT_PRIME - 1) >> UInt64(log_length))

    # `root^k` for `k < half`, generated in blocks rather than as one chain.
    # Chaining every power makes the build latency-bound on `mod_mul()` for
    # `half` steps in a row; splitting it into blocks of about `sqrt(half)`
    # leaves only `sqrt(half)` steps on the chain and makes the rest - one
    # independent multiply per entry - throughput-bound instead.
    var powers = List[UInt64](capacity=half if half > 0 else 1)
    powers.resize(unsafe_uninit_length=half if half > 0 else 1)
    var power_scratch = powers.unsafe_ptr()
    if half > 0:
        var block = 1
        while block * block < half:
            block <<= 1

        var current: UInt64 = 1
        var head = min(block, half)
        for j in range(head):
            power_scratch[unsafe_offset=j] = current
            current = mod_mul(current, root)

        var step = current  # root^block
        var start = step
        var base = block
        while base < half:
            var count = min(block, half - base)
            for j in range(count):
                power_scratch[unsafe_offset=base + j] = mod_mul(
                    start, power_scratch[unsafe_offset=j]
                )
            start = mod_mul(start, step)
            base += block

    # Forward: entry `i` is `w^(bitrev(i) >> 1)`. Multiplying the first `2^l`
    # entries by a root of order `2^(l+2)` gives the next `2^l`, so every
    # entry is one independent multiply.
    var forward_size = half if half > 0 else 1
    forward.resize(unsafe_uninit_length=forward_size)
    inverse.resize(unsafe_uninit_length=length)
    var power_ptr = powers.unsafe_ptr()
    var forward_ptr = forward.unsafe_ptr()
    var inverse_ptr = inverse.unsafe_ptr()
    forward_ptr[unsafe_offset=0] = UInt64(1)
    var filled = 1
    var level_log = 0
    while filled < half:
        var step_root = mod_power(
            _NTT_GENERATOR, (NTT_PRIME - 1) >> UInt64(level_log + 2)
        )
        for i in range(filled):
            forward_ptr[unsafe_offset=filled + i] = mod_mul(
                forward_ptr[unsafe_offset=i], step_root
            )
        filled <<= 1
        level_log += 1

    # Inverse level `l` joins blocks of `2 << l`, so its twiddles are the
    # conjugates `w^(-(j << (log_length - 1 - l)))` and there are `1 << l` of
    # them. `w^(-k) = w^(L - k) = -w^(L/2 - k)`, which is where the negation
    # comes from; the table of positive powers is the only one stored.
    for level in range(log_length):
        var offset = (1 << level) - 1
        var count = 1 << level
        var shift = log_length - 1 - level
        for j in range(count):
            var k = j << shift
            if k == 0:
                inverse_ptr[unsafe_offset=offset + j] = UInt64(1)
            else:
                inverse_ptr[unsafe_offset=offset + j] = (
                    NTT_PRIME - power_ptr[unsafe_offset=half - k]
                )


# ===----------------------------------------------------------------------=== #
# The transforms
# ===----------------------------------------------------------------------=== #


@always_inline
def _forward_four[
    o: Origin[mut=True]
](
    values: Pointer[UInt64, o],
    i0: Int,
    i1: Int,
    i2: Int,
    i3: Int,
    twiddle: UInt64,
    twiddle_low: UInt64,
    twiddle_high: UInt64,
):
    """Runs two forward levels on four values at once.

    The first level pairs `i0` with `i2` and `i1` with `i3` under `twiddle`.
    The second pairs `i0` with `i1` under `twiddle_low` and `i2` with `i3`
    under `twiddle_high`. Doing both while the four values are in registers
    halves the loads and stores.
    """
    var a = values[unsafe_offset=i0]
    var b = values[unsafe_offset=i1]
    var c = mod_mul(values[unsafe_offset=i2], twiddle)
    var d = mod_mul(values[unsafe_offset=i3], twiddle)
    var a1 = _add_lazy(a, c)
    var c1 = _sub_lazy(a, c)
    var b1 = mod_mul(_add_lazy(b, d), twiddle_low)
    var d1 = mod_mul(_sub_lazy(b, d), twiddle_high)
    values[unsafe_offset=i0] = _add_lazy(a1, b1)
    values[unsafe_offset=i1] = _sub_lazy(a1, b1)
    values[unsafe_offset=i2] = _add_lazy(c1, d1)
    values[unsafe_offset=i3] = _sub_lazy(c1, d1)


def transform_forward[
    o: Origin[mut=True]
](
    values: Pointer[UInt64, o],
    length: Int,
    log_length: Int,
    twiddles: Pointer[UInt64, _],
):
    """Performs forward transform: natural order in, bit-reversed out.

    Pairing this with an inverse that takes bit-reversed input is what lets
    both skip the bit-reversal permutation entirely - the pointwise product in
    the middle does not care what order the points are in, as long as both
    operands agree.

    Each level halves its blocks. A block that holds the values modulo
    `x^(2h) - c` becomes `low + r * high` and `low - r * high`, the values
    modulo `x^h - r` and `x^h + r`, where `r` is a square root of `c`. So a
    butterfly multiplies first and then adds and subtracts, which is the shape
    lazy reduction wants: the product is reduced, and the sum and difference
    are left as they fall (see `_add_lazy()`). `r` is the same for the whole
    block, so the inner loop loads no twiddle.

    The first level is peeled off because its only twiddle is `1`. After it
    the levels are taken two at a time (see `_forward_four()`).

    Parameters:
        o: The origin of the mutable pointer.

    Args:
        values: The `length` points, transformed in place. Any words go in,
            and the words that come out are not reduced below `P`.
        length: The transform length, a power of two.
        log_length: Base-two logarithm of `length`.
        twiddles: The forward table from `build_twiddles()`.
    """
    if length < 2:
        return

    var half = length >> 1
    for j in range(half):
        var low = values[unsafe_offset=j]
        var high = _reduce(values[unsafe_offset=j + half])
        values[unsafe_offset=j] = _add_lazy(low, high)
        values[unsafe_offset=j + half] = _sub_lazy(low, high)

    # `blocks` blocks of `2 * half` values each are left to split.
    var blocks = 2
    half >>= 1
    while half >= 4:
        var quarter = half >> 1
        var block = half << 1
        for i in range(blocks):
            var twiddle = twiddles[unsafe_offset=i]
            var twiddle_low = twiddles[unsafe_offset=2 * i]
            var twiddle_high = twiddles[unsafe_offset=2 * i + 1]
            var start = i * block
            for j in range(start, start + quarter):
                _forward_four(
                    values,
                    j,
                    j + quarter,
                    j + half,
                    j + half + quarter,
                    twiddle,
                    twiddle_low,
                    twiddle_high,
                )
        blocks <<= 2
        half >>= 2

    # Two levels or one are left, on blocks of four or two neighbours.
    if half == 2:
        for i in range(blocks):
            var j = 4 * i
            _forward_four(
                values,
                j,
                j + 1,
                j + 2,
                j + 3,
                twiddles[unsafe_offset=i],
                twiddles[unsafe_offset=2 * i],
                twiddles[unsafe_offset=2 * i + 1],
            )
    elif half == 1:
        for i in range(blocks):
            var low = values[unsafe_offset=2 * i]
            var high = mod_mul(
                values[unsafe_offset=2 * i + 1], twiddles[unsafe_offset=i]
            )
            values[unsafe_offset=2 * i] = _add_lazy(low, high)
            values[unsafe_offset=2 * i + 1] = _sub_lazy(low, high)


def transform_inverse[
    o: Origin[mut=True]
](
    values: Pointer[UInt64, o],
    length: Int,
    log_length: Int,
    twiddles: Pointer[UInt64, _],
):
    """Performs decimation-in-time transform: bit-reversed order in, natural
    out.

    Undoes `transform_forward()` up to the factor of `length` that a
    forward-then-inverse pair leaves behind, which the final scaling removes.

    A butterfly here also multiplies first, so reduction is lazy in the same
    way as in the forward transform. The first two levels need one twiddle
    between them other than `1`, and are done together on four neighbours.
    The levels after that are taken two at a time, with one on its own first
    when their number is odd.

    Parameters:
        o: The origin of the mutable pointer.

    Args:
        values: The `length` points, transformed in place. Any words go in;
            the scaling leaves every word that comes out reduced below `P`.
        length: The transform length, a power of two.
        log_length: Base-two logarithm of `length`.
        twiddles: The inverse table from `build_twiddles()`.
    """
    if length == 2:
        var low = values[unsafe_offset=0]
        var high = _reduce(values[unsafe_offset=1])
        values[unsafe_offset=0] = _add_lazy(low, high)
        values[unsafe_offset=1] = _sub_lazy(low, high)
    elif length >= 4:
        # Level 0 pairs neighbours under the twiddle 1. Level 1 pairs the sums
        # under 1 again and the differences under a fourth root of unity.
        var fourth_root = twiddles[unsafe_offset=2]
        for start in range(0, length, 4):
            var a = values[unsafe_offset=start]
            var b = _reduce(values[unsafe_offset=start + 1])
            var c = values[unsafe_offset=start + 2]
            var d = _reduce(values[unsafe_offset=start + 3])
            var a1 = _add_lazy(a, b)
            var b1 = _sub_lazy(a, b)
            var c1 = _reduce(_add_lazy(c, d))
            var d1 = mod_mul(_sub_lazy(c, d), fourth_root)
            values[unsafe_offset=start] = _add_lazy(a1, c1)
            values[unsafe_offset=start + 1] = _add_lazy(b1, d1)
            values[unsafe_offset=start + 2] = _sub_lazy(a1, c1)
            values[unsafe_offset=start + 3] = _sub_lazy(b1, d1)

        # Level `l` joins two runs of `half = 2^l` values, and its twiddles
        # start at `half - 1` in the table.
        var level = 2
        var half = 4
        if ((log_length - level) & 1) != 0:
            var table = half - 1
            for start in range(0, length, 2 * half):
                for j in range(half):
                    var low = values[unsafe_offset=start + j]
                    var high = mod_mul(
                        values[unsafe_offset=start + j + half],
                        twiddles[unsafe_offset=table + j],
                    )
                    values[unsafe_offset=start + j] = _add_lazy(low, high)
                    values[unsafe_offset=start + j + half] = _sub_lazy(
                        low, high
                    )
            level += 1
            half <<= 1

        while level < log_length:
            # Levels `level` and `level + 1` together, on four runs of `half`.
            var table = half - 1
            var table_next = 2 * half - 1
            for start in range(0, length, 4 * half):
                for j in range(half):
                    var twiddle = twiddles[unsafe_offset=table + j]
                    var i0 = start + j
                    var i1 = i0 + half
                    var i2 = i1 + half
                    var i3 = i2 + half
                    var a = values[unsafe_offset=i0]
                    var b = mod_mul(values[unsafe_offset=i1], twiddle)
                    var c = values[unsafe_offset=i2]
                    var d = mod_mul(values[unsafe_offset=i3], twiddle)
                    var a1 = _add_lazy(a, b)
                    var b1 = _sub_lazy(a, b)
                    var c1 = mod_mul(
                        _add_lazy(c, d), twiddles[unsafe_offset=table_next + j]
                    )
                    var d1 = mod_mul(
                        _sub_lazy(c, d),
                        twiddles[unsafe_offset=table_next + j + half],
                    )
                    values[unsafe_offset=i0] = _add_lazy(a1, c1)
                    values[unsafe_offset=i1] = _add_lazy(b1, d1)
                    values[unsafe_offset=i2] = _sub_lazy(a1, c1)
                    values[unsafe_offset=i3] = _sub_lazy(b1, d1)
            level += 2
            half <<= 2

    var scale = mod_power(UInt64(length) % NTT_PRIME, NTT_PRIME - 2)
    for k in range(length):
        values[unsafe_offset=k] = mod_mul(values[unsafe_offset=k], scale)


# ===----------------------------------------------------------------------=== #
# Packing magnitudes into coefficients and back
# ===----------------------------------------------------------------------=== #


def _pack[
    o: Origin[mut=True]
](
    destination: Pointer[UInt64, o],
    words: ImmSpan[UInt64, _],
    count: Int,
    chunk_bits: Int,
):
    """Cuts `words` into `count` chunks of `chunk_bits` bits each, LSB first.

    A chunk starts at an arbitrary bit offset, so the read takes the two words
    straddling it and shifts. `_plan()` never returns a width above 32, so a
    chunk never spans more than two words however the offset falls.
    """
    var word_count = len(words)
    var source = words.unsafe_ptr()
    var mask = (UInt64(1) << UInt64(chunk_bits)) - 1
    for i in range(count):
        var bit = i * chunk_bits
        var index = bit >> 6
        var shift = bit & 63
        var low = source[unsafe_offset=index] if index < word_count else UInt64(
            0
        )
        var high = source[
            unsafe_offset=index + 1
        ] if index + 1 < word_count else UInt64(0)
        # A shift of a whole word is undefined, and at offset zero there is
        # nothing above to pull down anyway.
        var value = low >> UInt64(shift)
        if shift != 0:
            value |= high << UInt64(64 - shift)
        destination[unsafe_offset=i] = value & mask


def _unpack(
    coefficients: Pointer[UInt64, _],
    count: Int,
    chunk_bits: Int,
    word_count: Int,
) -> Magnitude:
    """Reassembles `sum(coefficients[k] * 2^(k * chunk_bits))` into words.

    The coefficients overlap once `chunk_bits` is not a multiple of the step,
    and each is far wider than its own chunk - it is a sum of products, not a
    chunk - so this is a carry propagation rather than a concatenation.

    The walk steps 32 bits at a time even though the words are 64, which is
    what keeps the accumulator inside 128 bits: the coefficients landing on
    one step number about `32 / chunk_bits`, each below `2^62` and shifted by
    at most 31. Stepping a whole word instead would shift by up to 63 and
    take twice as many of them, and the accumulator would no longer fit.
    """
    var result = Magnitude(capacity=word_count)
    result.resize(unsafe_uninit_length=word_count)
    var destination = result.unsafe_ptr()
    var half_count = word_count << 1

    var accumulator = UInt128(0)
    var next_half = 0
    for k in range(count):
        var bit = k * chunk_bits
        var index = bit >> 5
        var shift = bit & 31
        while next_half < index and next_half < half_count:
            var piece = UInt64(accumulator & 0xFFFF_FFFF)
            if next_half & 1 == 0:
                destination[unsafe_offset=next_half >> 1] = piece
            else:
                destination[unsafe_offset=next_half >> 1] |= piece << 32
            accumulator >>= 32
            next_half += 1
        if next_half >= half_count:
            break
        accumulator += UInt128(coefficients[unsafe_offset=k]) << UInt128(shift)

    while next_half < half_count:
        var piece = UInt64(accumulator & 0xFFFF_FFFF)
        if next_half & 1 == 0:
            destination[unsafe_offset=next_half >> 1] = piece
        else:
            destination[unsafe_offset=next_half >> 1] |= piece << 32
        accumulator >>= 32
        next_half += 1

    var length = word_count
    while length > 1 and result[length - 1] == 0:
        length -= 1
    while len(result) > length:
        result.shrink(len(result) - 1)
    return result^


# ===----------------------------------------------------------------------=== #
# Entry point
# ===----------------------------------------------------------------------=== #


def _bit_length(words: ImmSpan[UInt64, _]) -> Int:
    """Returns the bit length of a magnitude, or zero for a zero magnitude."""
    var top = len(words)
    while top > 0 and words[top - 1] == 0:
        top -= 1
    if top == 0:
        return 0
    return top * 64 - Int(count_leading_zeros(words[top - 1]))


comptime CUTOFF_NTT: Int = 1024
"""Below this many words the transform is never considered.

A floor, not the crossover: `should_multiply_ntt()` decides the crossover from
the cost models, and the transform first wins at about 1250 words. Below this
floor Toom-3 is ahead everywhere, apart from a tie at 768 words. The floor only
keeps the planning arithmetic off the path of the small multiplications that
dominate the recursion of every other algorithm.
"""

comptime TOOM3_EXPONENT_MINUS_ONE: Float64 = 0.465
"""`log_3(5) - 1`: the exponent on the short operand in Toom-3's cost.

Toom-3 does five products of a third the size, so `n` by `n` words cost
`n^log_3(5) = n^1.465`. Three places are enough: the next digits change the
cost by 0.03% at 100000 words, and the cost constants are fitted with this
value in place.
"""

comptime _NTT_RELATIVE_COST: Float64 = 0.32
"""Cost of one `L * log2(L)` transform step against one `n^1.465` Toom-3 step.

It was 1.10 while a word was 32 bits. Both terms are written over word counts,
and only one of them still means the same thing at 64: the transform's `L`
comes from the *bit* length, which a wider word leaves alone, while Toom-3's
`n^1.465` is over words, and the same value now has half as many. So the
constant had to be re-fitted rather than reasoned about, and the crossover
moved from about 8000 words to about 2300. That fit gave 0.34 (2026-08).

Both sides have moved since, each by about 1.6x: Toom-3 with its base case,
and the transform with lazy reduction and two levels a pass. So the constant
landed close to where it was. Measured against
Toom-3 on the same operands on 2026-12-02, Apple Silicon arm64, two passes,
best of nine within each (microseconds):

    words     1024  1280  1536  1792  2048  2304  3072  3328  3584  4096  8192
    Toom-3     113   158   205   265   328   391   590   673   758   788  1687
    transform  148   150   150   318   322   323   328   666   676   687  1434

The transform is flat inside a transform length and steps when `L` doubles,
which is why the winner alternates rather than crossing once -- and why the
answer has to come from comparing the two models rather than from a word count.
Each size wants `_NTT_RELATIVE_COST` on one side of its own `n^1.465 / (L *
log2 L)`: above 0.254 for Toom-3 to keep 1792 words, and below 0.328 for the
transform to take 3584. The two are within 3% of each other at 2048 and at 3328
words (0.309 and 0.294), and 0.32 gives both to Toom-3. A tie going to Toom-3
is the right way round, since it allocates far less. Adjust if benchmarking on
another target shows better.
"""


def should_multiply_ntt(len_a: Int, len_b: Int) -> Bool:
    """Reports whether the transform is the cheaper way to form this product.

    A flat word count cannot answer this. The transform length has to be a
    power of two, so its cost climbs in steps while Toom-3's climbs smoothly,
    and the winner alternates: the transform loses at 1024 words, wins at
    1280 and 1536, loses again at 1792 where `L` has just doubled, and wins
    from 2304 up apart from a tie just after each of the next doublings. What
    settles it is comparing the two cost models directly.

    Toom-3's `n^1.465` is written `long * short^0.465`, which is the same
    thing when the operands are equal. When they are not, Toom-3 does about
    `long / short` products of the short size, so its cost follows the long
    operand. It used to be written `(len_a * len_b)^0.7325`, which grows more
    slowly than that and kept 8192 by 1024 words on Toom-3, 2.4x slower
    than the transform there.

    Args:
        len_a: Word count of the first operand.
        len_b: Word count of the second operand.

    Returns:
        True if the transform should be used.
    """
    if len_a < CUTOFF_NTT or len_b < CUTOFF_NTT:
        return False

    var plan = _plan(len_a * 64, len_b * 64)
    if plan.log_length > MAX_TRANSFORM_LOG:
        return False

    var transform_cost = (
        Float64(plan.length) * Float64(plan.log_length) * _NTT_RELATIVE_COST
    )
    var toom3_cost = (
        Float64(max(len_a, len_b))
        * Float64(min(len_a, len_b)) ** TOOM3_EXPONENT_MINUS_ONE
    )
    return transform_cost < toom3_cost


def multiply_magnitudes_ntt(
    a: ImmSpan[UInt64, _], b: ImmSpan[UInt64, _]
) -> Magnitude:
    """Multiplies two magnitudes through a number-theoretic transform.

    The caller guarantees both operands are non-empty and non-zero.
    `should_multiply_ntt()` answers whether this is the cheaper way to form a
    given product, and rejects any size whose transform length would exceed
    `MAX_TRANSFORM_LOG`; correctness here does not depend on going through it,
    only cost does.

    Args:
        a: First magnitude (little-endian UInt64 words).
        b: Second magnitude (little-endian UInt64 words).

    Returns:
        The product magnitude as a new word list.
    """
    var plan = _plan(_bit_length(a), _bit_length(b))
    var length = plan.length

    var forward_twiddles = List[UInt64]()
    var inverse_twiddles = List[UInt64]()
    build_twiddles(plan.log_length, forward_twiddles, inverse_twiddles)

    var left = List[UInt64](capacity=length)
    left.resize(unsafe_uninit_length=length)
    var right = List[UInt64](capacity=length)
    right.resize(unsafe_uninit_length=length)
    var left_ptr = left.unsafe_ptr()
    var right_ptr = right.unsafe_ptr()

    unsafe_memset_zero(ptr=left_ptr, count=length)
    unsafe_memset_zero(ptr=right_ptr, count=length)
    _pack(left_ptr, a, plan.coefficients_a, plan.chunk_bits)
    _pack(right_ptr, b, plan.coefficients_b, plan.chunk_bits)

    var forward_ptr = forward_twiddles.unsafe_ptr()
    var inverse_ptr = inverse_twiddles.unsafe_ptr()
    transform_forward(left_ptr, length, plan.log_length, forward_ptr)
    transform_forward(right_ptr, length, plan.log_length, forward_ptr)
    for i in range(length):
        left_ptr[unsafe_offset=i] = mod_mul(
            left_ptr[unsafe_offset=i], right_ptr[unsafe_offset=i]
        )
    transform_inverse(left_ptr, length, plan.log_length, inverse_ptr)

    return _unpack(
        left_ptr,
        plan.coefficients_a + plan.coefficients_b - 1,
        plan.chunk_bits,
        len(a) + len(b),
    )


def square_magnitude_ntt(a: ImmSpan[UInt64, _]) -> Magnitude:
    """Squares a magnitude through a number-theoretic transform.

    `multiply_magnitudes_ntt()` with one operand: it is packed and transformed
    once, and each point is squared, so a square costs two transforms where a
    product costs three. The caller guarantees the operand is non-zero.

    Args:
        a: The magnitude (little-endian UInt64 words).

    Returns:
        The square as a new word list.
    """
    var bits = _bit_length(a)
    var plan = _plan(bits, bits)
    var length = plan.length

    var forward_twiddles = List[UInt64]()
    var inverse_twiddles = List[UInt64]()
    build_twiddles(plan.log_length, forward_twiddles, inverse_twiddles)

    var values = List[UInt64](capacity=length)
    values.resize(unsafe_uninit_length=length)
    var values_ptr = values.unsafe_ptr()
    unsafe_memset_zero(ptr=values_ptr, count=length)
    _pack(values_ptr, a, plan.coefficients_a, plan.chunk_bits)

    transform_forward(
        values_ptr, length, plan.log_length, forward_twiddles.unsafe_ptr()
    )
    for i in range(length):
        var value = values_ptr[unsafe_offset=i]
        values_ptr[unsafe_offset=i] = mod_mul(value, value)
    transform_inverse(
        values_ptr, length, plan.log_length, inverse_twiddles.unsafe_ptr()
    )

    return _unpack(
        values_ptr,
        2 * plan.coefficients_a - 1,
        plan.chunk_bits,
        2 * len(a),
    )
