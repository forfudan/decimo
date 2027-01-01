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
"""
# Implements functions for calculating common constants.
"""

from decimo.bigdecimal.bigdecimal import BigDecimal
import decimo.bigdecimal.cache as bigdecimal_cache
import decimo.bigdecimal.trigonometric as bigdecimal_trigonometric
import decimo.bigint.arithmetics as bigint_arithmetics
from decimo.bigint.bigint import BigInt, Magnitude
from decimo.bigint.chudnovsky import (
    chudnovsky_split,
    chudnovsky_split_dropping_p,
)
import decimo.bigint.exponential as bigint_exponential
from decimo.biguint.biguint import BigUInt
from decimo.errors import BaseError, ValueError
from decimo.rounding_mode import RoundingMode

comptime PI_1024 = BigDecimal(
    coefficient=BigUInt(
        raw_words=[
            BigUInt.Word(572_010_654_858_632_789),
            BigUInt.Word(92_164_201_989_380_952),
            BigUInt.Word(130_019_278_766_111_959),
            BigUInt.Word(577_805_321_712_268_066),
            BigUInt.Word(537_875_937_519_577_818),
            BigUInt.Word(687_311_595_628_638_823),
            BigUInt.Word(35_982_534_904_287_554),
            BigUInt.Word(814_206_171_776_691_473),
            BigUInt.Word(387_528_865_875_332_083),
            BigUInt.Word(311_881_710_100_031_378),
            BigUInt.Word(82_533_446_850_352_619),
            BigUInt.Word(553_469_083_026_425_223),
            BigUInt.Word(160_963_185_950_244_594),
            BigUInt.Word(780_499_510_597_317_328),
            BigUInt.Word(72_113_499_999_983_729),
            BigUInt.Word(297_747_713_099_605_187),
            BigUInt.Word(608_640_344_181_598_136),
            BigUInt.Word(420_199_561_121_290_219),
            BigUInt.Word(507_922_796_892_589_235),
            BigUInt.Word(534_301_465_495_853_710),
            BigUInt.Word(787_214_684_409_012_249),
            BigUInt.Word(427_577_896_091_736_371),
            BigUInt.Word(452_635_608_277_857_713),
            BigUInt.Word(694_051_320_005_681_271),
            BigUInt.Word(767_523_846_748_184_676),
            BigUInt.Word(27_705_392_171_762_931),
            BigUInt.Word(371_907_021_798_609_437),
            BigUInt.Word(860_213_949_463_952_247),
            BigUInt.Word(336_733_624_406_566_430),
            BigUInt.Word(279_381_830_119_491_298),
            BigUInt.Word(673_518_857_527_248_912),
            BigUInt.Word(480_744_623_799_627_495),
            BigUInt.Word(819_326_117_931_051_185),
            BigUInt.Word(595_919_530_921_861_173),
            BigUInt.Word(116_094_330_572_703_657),
            BigUInt.Word(665_213_841_469_519_415),
            BigUInt.Word(600_113_305_305_488_204),
            BigUInt.Word(917_153_643_678_925_903),
            BigUInt.Word(815_209_209_628_292_540),
            BigUInt.Word(870_066_063_155_881_748),
            BigUInt.Word(72_602_491_412_737_245),
            BigUInt.Word(104_543_266_482_133_936),
            BigUInt.Word(456_485_669_234_603_486),
            BigUInt.Word(867_831_652_712_019_091),
            BigUInt.Word(334_461_284_756_482_337),
            BigUInt.Word(819_644_288_109_756_659),
            BigUInt.Word(596_446_229_489_549_303),
            BigUInt.Word(841_027_019_385_211_055),
            BigUInt.Word(594_081_284_811_174_502),
            BigUInt.Word(446_095_505_822_317_253),
            BigUInt.Word(865_132_823_066_470_938),
            BigUInt.Word(253_421_170_679_821_480),
            BigUInt.Word(62_862_089_986_280_348),
            BigUInt.Word(209_749_445_923_078_164),
            BigUInt.Word(841_971_693_993_751_058),
            BigUInt.Word(384_626_433_832_795_028),
            BigUInt.Word(31_415_926_535_897_932),
        ]
    ),
    scale=1024,
    sign=False,
)
"""Pi to 1024 digits of precision."""


comptime _PI_SLACK = 1
"""Units in the last place `pi_chudnovsky_binary_split()` may be off by.

It sums the series in a scale nine digits wider than it is asked for and
takes three terms beyond what that width needs, so what it rounds is already
good to a small fraction of a unit of the width it returns, and the one
rounding into that width costs half of one.
"""


def pi(precision: Int) raises BaseError -> BigDecimal:
    """Calculates π using the fastest available algorithm.

    Args:
        precision: The number of significant digits to compute.

    Returns:
        The value of π to the specified precision.

    Raises:
        ValueError: If the precision is negative.
    """

    if precision < 0:
        raise ValueError(
            message="Precision must be non-negative", function="pi()"
        )

    # The table answers everything up to its own length by rounding, and
    # `test_pi_gives_what_the_series_gives_at_every_precision()` pins that at
    # every precision it covers: the rounded table is the digits the series
    # gives. Below a thousand digits the series costs microseconds and the
    # table costs a copy and a rounding, so the table answers.
    if precision <= 1024:
        return _pi_from_the_table(precision)

    # Above the table the series computes it, and what it computes is kept:
    # a second request at that precision or a narrower one is a rounding of
    # what is already here rather than the series summed again, which is 2.0
    # milliseconds at 20,000 digits against a microsecond or two. The
    # rounding is decided against the kept value, never assumed; see
    # `bigdecimal.cache`.
    #
    # The binary layer holds the same series and was measured in its place:
    # it is level at a million digits, 716 milliseconds against 712, and
    # worse at the widths that are actually asked for -- 3.3 milliseconds
    # against 2.0 at 20,000 digits. Its own cached constant does not rescue
    # it, because the conversion to decimal is not cached and runs on every
    # call. The sharing worth having is a layer down, where both sides
    # already run the same split in `bigint.chudnovsky`.
    return bigdecimal_cache.rounded[pi_chudnovsky_binary_split, _PI_SLACK](
        bigdecimal_cache.PI, precision, RoundingMode.half_even
    )


@no_inline
def _pi_from_the_table(precision: Int) raises BaseError -> BigDecimal:
    """Pi to `precision` digits, rounded off `PI_1024`.

    Args:
        precision: The number of significant digits to return, at most the
            table's own 1024.

    Returns:
        The value of pi, the digits `pi_chudnovsky_binary_split()` gives.

    Raises:
        ValueError: If the precision is zero, from the rounding.

    Notes:

    `@no_inline` is the point of the function. `materialize[PI_1024]()` emits
    the whole table, and `pi()` is called from a dozen places in
    `bigdecimal.trigonometric` alone; inlined at each of them it hangs the
    compiler, which stops at no error and sits on a semaphore instead. Out of
    line the table is emitted once.
    """
    var rounded = materialize[PI_1024]()
    rounded.round_to_precision_inplace(
        precision,
        RoundingMode.half_even,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    return rounded^


def pi_chudnovsky_binary_split(precision: Int) raises BaseError -> BigDecimal:
    """Calculates π using Chudnovsky algorithm with binary splitting.

    Notes:

    Use the formula:
    π = 426880 * √10005 / Σ(k=0 to ∞) [M(k) * L(k) / X(k)],
    where:
    (1) M(k) = (6k)! / ((3k)! * (k!)³)
    (2) L(k) = 545140134*k + 13591409
    (3) X(k) = (-262537412640768000)^k

    The series is evaluated with the `P`/`Q`/`T` binary splitting recurrence
    (see `ChudnovskyPartialSum`), which never forms `M(k)` or `X(k)` for any
    individual `k`: the sum over the whole range comes back as the single exact
    fraction `T / Q`, and π = 426880 * √10005 * Q / T.

    Args:
        precision: The number of significant digits to compute.

    Returns:
        The value of π to the specified precision.

    Raises:
        BaseError: If an arithmetic error occurs during computation.
    """

    var working_precision = precision + 9  # 1 words

    # Each term of the series is worth log10(151931373056000) = 14.18 digits,
    # so `ceil(working_precision / 14)` terms already cover the target with a
    # little to spare, and three more terms are 42 digits of margin on top.
    # The margin used to be a flat nine terms on top of `precision // 14`,
    # which is invisible at 10 000 digits but nearly doubles the work at 100:
    # 16 terms where 11 will do.
    var iterations = (working_precision + 13) // 14 + 3

    # Binary splitting to compute the series sum as a single rational number.
    #
    # The two halves are joined here rather than through
    # `ChudnovskyPartialSum.combine()` because `p` is dead at the root: the
    # formula below reads only `q` and `t`, so the `left.p * right.p` that
    # `combine()` would compute is a full-width multiplication whose result is
    # discarded. Three multiplications at the top instead of four.
    var mid = iterations // 2
    var left = chudnovsky_split(0, mid)
    var right = chudnovsky_split_dropping_p(mid, iterations)
    var series_q = left.q * right[0]
    var series_t = left.t * right[0] + left.p * right[1]

    # Trim both operands to the digits that will actually survive.
    #
    # Binary splitting hands back two operands of tens of thousands of digits,
    # of which only `working_precision` outlive the division. Shifting both by
    # the same number of bits leaves the ratio unchanged to within a relative
    # error of 2^-guard_bits, and keeps everything below proportional to the
    # digits wanted rather than to the digits the splitting happened to
    # produce.
    var guard_bits = (working_precision + 32) * 10 // 3  # 10/3 > log2(10)
    var shared_bits = min(series_q.bit_length(), series_t.bit_length())
    var numerator = series_q^
    var denominator = series_t^
    if shared_bits > guard_bits:
        var shift = shared_bits - guard_bits
        numerator = numerator >> shift
        denominator = denominator >> shift

    # `q / t` is formed as a single fixed-point integer division rather than as
    # `BigDecimal(q).true_divide(BigDecimal(t))`. The latter converts *both*
    # operands from base 2^64 to base 10^18 before dividing, and base conversion
    # is the one cost a binary bignum library never pays at all. Scaling in
    # binary and converting only the quotient halves that bill: the scaling
    # multiply and the binary division together come to less than the
    # conversion they replace.
    #
    # `5^s << s` rather than `10^s`: the two are equal, but the power is taken
    # over the smaller base and the factor of `2^s` is a word shift, so both
    # the exponentiation and the multiply shrink by about a third.
    #
    # The scale has to cover the leading zeros of `q / t` as well as the digits
    # actually wanted. Rather than hard-code that `q / t` is around 7.4e-8,
    # bound it from the bit lengths: a fraction whose denominator is `d` bits
    # longer than its numerator has fewer than `d * log10(2)` leading zeros
    # after the point. `31/100` rounds that up, and two more digits absorb the
    # truncation of the division itself.
    var lead_bits = max(0, denominator.bit_length() - numerator.bit_length())
    var scale_digits = working_precision + (lead_bits * 31 + 99) // 100 + 2

    var scaled = (numerator * BigInt(5).power(scale_digits)) << scale_digits
    var quotient = scaled.truncate_divide(denominator)

    # Final formula: π = 426880 * √10005 * (q / t).
    #
    # Written as `426880 * 10005 / √10005` so that the irrational factor enters
    # as a *reciprocal* square root, which Newton computes without a single
    # division. `426880 * 10005 = 4270934400`, which still fits in a word.
    #
    # All three factors are combined in `BigInt` and converted to base 10^18
    # exactly once, at the end. The obvious alternative - build a `BigDecimal`
    # from `quotient` and multiply it by `sqrt_via_reciprocal_iteration()` - converts here
    # instead of at the end, and then does the square root and both final
    # multiplications in base 10^9, where the same multiplication costs about
    # 2.8x what it does in base 2^32. Same number of conversions, three
    # expensive stages moved to the cheaper base.
    #
    # `quotient` takes the word factor first: `(quotient * r) >> fractional_bits`
    # would truncate before the multiplication and turn one unit in the last
    # place into 4.3 billion of them.
    var fractional_bits = (scale_digits + 32) * 10 // 3  # 10/3 > log2(10)
    var reciprocal_root = bigint_exponential.reciprocal_sqrt_fixed_point(
        UInt64(10005), fractional_bits
    )
    var magnitude = (
        (bigint_arithmetics.absolute(quotient) * BigInt(4270934400))
        * reciprocal_root
    ) >> fractional_bits

    var result = BigDecimal(magnitude.to_biguint(), scale_digits, quotient.sign)

    result.round_to_precision_inplace(
        precision,
        RoundingMode.half_even,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    return result^


def pi_machin(precision: Int) raises BaseError -> BigDecimal:
    """π by Machin's formula, kept as an independent check on Chudnovsky.

    Nothing in the library calls this. `pi()` always takes
    `pi_chudnovsky_binary_split()`, which is 250 to 2500 times faster over
    the first thousand digits. This is a different series with a different
    convergence argument, and the two agreeing to a thousand digits checks
    each other in a way no table can -- see
    `test_the_two_pi_algorithms_agree_with_each_other`. Dead in the
    dispatcher, alive in the tests; do not delete it as unused.

    Args:
        precision: The number of significant digits to compute.

    Returns:
        The value of π to the specified precision.

    Raises:
        BaseError: If an arithmetic error occurs during computation.
    """

    var working_precision = precision + 9

    var bdec_1 = BigDecimal.from_raw_components(BigUInt.Word(1))
    var bdec_4 = BigDecimal.from_raw_components(BigUInt.Word(4))
    var bdec_5 = BigDecimal.from_raw_components(BigUInt.Word(5))
    var bdec_239 = BigDecimal.from_raw_components(BigUInt.Word(239))

    # Calculate 4 * arctan(1/5)
    var one_fifth = bdec_1.true_divide(bdec_5, working_precision)
    var term1 = bdec_4.multiply(
        bigdecimal_trigonometric.arctan_taylor_series(
            one_fifth, working_precision
        )
    )

    # Calculate arctan(1/239)
    var one_239 = bdec_1.true_divide(bdec_239, working_precision)
    var term2 = bigdecimal_trigonometric.arctan_taylor_series(
        one_239, working_precision
    )

    # π/4 = 4*arctan(1/5) - arctan(1/239)
    var pi_over_4 = term1.subtract(term2)
    var result = bdec_4.multiply(pi_over_4)

    result.round_to_precision_inplace(
        precision,
        RoundingMode.half_even,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    return result^
