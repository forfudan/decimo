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


"""The Bernoulli numbers, as exact fractions.

The gamma function sums a series whose coefficients are the even Bernoulli
numbers, and Euler's constant uses the same ones. They are exact, so one table
serves every precision: a wider call needs more of them, never better ones.

The table comes from the tangent numbers `T(1), T(2), ...`, which are integers
and need only additions and multiplications by small integers (Brent and
Harvey, "Fast computation of Bernoulli, Tangent and Secant numbers", 2011):

    |B(2k)| = 2k T(k) / (4^k (4^k - 1))

The denominator in lowest terms is known in advance. By the theorem of von
Staudt and Clausen it is the product of the primes `p` for which `p - 1`
divides `2k`.
"""

from std.atomic import Atomic
from std.ffi import _Global
from std.math import log2
from std.memory import ArcPointer

from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError


comptime _TABLE_FLOOR = 32
"""The fewest numbers a table is built with, enough for about 300 bits."""


struct BernoulliTable(Movable):
    """The magnitudes of `B(2), B(4), ..., B(2n)`, in lowest terms.

    The signs are not stored: they alternate, and `B(2)` is positive.
    """

    var numerator: List[BigInt]
    """The numerator of `|B(2k)|`, at index `k - 1`."""
    var denominator: List[BigInt]
    """The denominator of `|B(2k)|`, at index `k - 1`."""

    def __init__(out self, count: Int) raises BaseError:
        """Computes the first `count` even Bernoulli numbers.

        Args:
            count: How many, at least one.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self.denominator = _denominators(count)
        self.numerator = List[BigInt](capacity=count)
        var tangent = _tangent_numbers(count)
        for index in range(count):
            var k = index + 1
            # The division is exact, and the powers of two are taken out by a
            # shift first.
            var scaled = tangent[index] * self.denominator[index]
            scaled = (scaled * BigInt(2 * k)) >> (2 * k)
            var divisor = (BigInt.one() << (2 * k)) - BigInt.one()
            self.numerator.append(scaled.truncate_divide(divisor))

    def count(self) -> Int:
        """How many numbers the table holds.

        Returns:
            The count.
        """
        return len(self.numerator)


def _tangent_numbers(count: Int) raises BaseError -> List[BigInt]:
    """The tangent numbers `T(1)` to `T(count)`: 1, 2, 16, 272, 7936.

    Args:
        count: How many, at least one.

    Returns:
        The numbers.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var tangent = List[BigInt](capacity=count)
    tangent.append(BigInt.one())
    for k in range(2, count + 1):
        tangent.append(tangent[k - 2] * BigInt(k - 1))
    for k in range(2, count + 1):
        for j in range(k, count + 1):
            var value = tangent[j - 1] * BigInt(j - k + 2)
            if j > k:
                value += tangent[j - 2] * BigInt(j - k)
            tangent[j - 1] = value^
    return tangent^


def _denominators(count: Int) raises BaseError -> List[BigInt]:
    """The denominators of `B(2)` to `B(2 count)` in lowest terms.

    Args:
        count: How many, at least one.

    Returns:
        The denominators: 6, 30, 42, 30, 66.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    # Two and three divide every one of them.
    var result = List[BigInt](capacity=count)
    for _ in range(count):
        result.append(BigInt(6))
    var largest = 2 * count + 1
    var composite = List[Bool](length=largest + 1, fill=False)
    for p in range(3, largest + 1, 2):
        if composite[p]:
            continue
        for multiple in range(p * p, largest + 1, 2 * p):
            composite[multiple] = True
        if p == 3:
            continue
        # `p - 1` divides `2k` when half of `p - 1` divides `k`.
        var step = (p - 1) // 2
        for k in range(step, count + 1, step):
            result[k - 1] = result[k - 1] * BigInt(p)
    return result^


struct _BernoulliCache(Movable):
    """The longest table built so far."""

    var busy: Atomic[Int64]
    """Zero when no thread is inside the cache."""
    var table: Optional[ArcPointer[BernoulliTable]]
    """The table, or nothing before the first call."""

    def __init__(out self):
        """An empty cache."""
        self.busy = Atomic[Int64](0)
        self.table = None


def _make_bernoulli_cache() -> _BernoulliCache:
    """Builds the process-wide cache.

    Returns:
        An empty cache.
    """
    return _BernoulliCache()


comptime _SHARED_BERNOULLI = _Global[
    "decimo_bernoulli_numbers", _make_bernoulli_cache
]
"""One cache for the whole process, with the same rule as the constants'.

A thread that finds it busy builds its own table and does not store it.
"""


def bernoulli_table(count: Int) raises BaseError -> ArcPointer[BernoulliTable]:
    """A table of at least `count` even Bernoulli numbers.

    Args:
        count: How many are needed.

    Returns:
        The table, shared and never changed once built.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    A longer table is built from the start, since the numbers are found all
    together, so it is made half as long again as the last one at least.
    """
    var cache = _SHARED_BERNOULLI.get_or_create_ptr()
    if cache[].busy.fetch_add(1) != 0:
        _ = cache[].busy.fetch_sub(1)
        return ArcPointer(BernoulliTable(max(count, _TABLE_FLOOR)))
    try:
        var wanted = max(count, _TABLE_FLOOR)
        if cache[].table:
            var held = cache[].table.value()
            if held[].count() >= count:
                _ = cache[].busy.fetch_sub(1)
                return held^
            wanted = max(wanted, held[].count() * 3 // 2)
        var fresh = ArcPointer(BernoulliTable(wanted))
        cache[].table = fresh
        _ = cache[].busy.fetch_sub(1)
        return fresh^
    except error:
        _ = cache[].busy.fetch_sub(1)
        raise error


def terms_of_the_series(log2_z: Float64, scale: Int) -> Int:
    """How many terms an asymptotic series in `B(2k) / z^2k` needs.

    Args:
        log2_z: The base-two logarithm of `z`, which has to be large enough
            for the series to reach the scale: `2 pi z` above `scale * ln 2`.
        scale: The bits the sum is taken to.

    Returns:
        A count that is right or a little high. It only decides how many
        Bernoulli numbers to ask for, so the sum does not rely on it.

    Notes:

    `|B(2k)| / z^2k` is about `4 sqrt(pi k) (m / (2 pi e z))^m` with
    `m = 2k`. It falls until `m` is `2 pi z`, and the loop bisects for the
    `m` at which it is below `2^-scale`.
    """
    # The logarithms of `2 pi e` and of `2 pi`.
    var falling = log2_z + 4.0945
    var low = 2
    var high = scale + 4
    if log2_z < 40:
        high = min(high, Int(2.0 ** (log2_z + 2.6514)) + 2)
    while low < high:
        var middle = (low + high) // 2
        var m = Float64(middle)
        if m * (log2(m) - falling) + 0.5 * log2(m) + 3 < -Float64(scale):
            high = middle
        else:
            low = middle + 1
    return low // 2 + 2
