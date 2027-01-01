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
Implements functions for comparison operations on BigInt objects.
"""

from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError, ValueError


def compare_magnitudes(x1: BigInt, x2: BigInt) -> Int8:
    """Compares the magnitudes (absolute values) of two BigInt numbers.

    The comparison is performed on the unsigned word arrays in base-2^64:
    first by word count (more words → larger magnitude), then by comparing
    words from most-significant to least-significant.

    Args:
        x1: First number.
        x2: Second number.

    Returns:
        Ternary value indicating the comparison result:
        (1)  1 if |x1| > |x2|.
        (2)  0 if |x1| = |x2|.
        (3) -1 if |x1| < |x2|.
    """
    var n1 = len(x1.words)
    var n2 = len(x2.words)

    # More words means larger magnitude
    if n1 != n2:
        return Int8(1) if n1 > n2 else Int8(-1)

    # Same number of words: compare from most-significant to least-significant
    for i in range(n1 - 1, -1, -1):
        if x1.words.unsafe_get(i) != x2.words.unsafe_get(i):
            return Int8(1) if x1.words.unsafe_get(i) > x2.words.unsafe_get(
                i
            ) else Int8(-1)

    return 0


def compare(x1: BigInt, x2: BigInt) -> Int8:
    """Compares two BigInt objects and returns the result.

    Args:
        x1: First number.
        x2: Second number.

    Returns:
        Ternary value indicating the comparison result:
        (1)  1 if x1 > x2.
        (2)  0 if x1 = x2.
        (3) -1 if x1 < x2.
    """
    # Both zero
    if x1.is_zero() and x2.is_zero():
        return 0

    # Different signs: negative < positive
    if x1.sign != x2.sign:
        return Int8(-1) if x1.sign else Int8(1)

    # Same signs: compare magnitudes
    var magnitude_comparison = compare_magnitudes(x1, x2)

    # If both negative, reverse the comparison result
    return magnitude_comparison if not x1.sign else -magnitude_comparison


def greater(x1: BigInt, x2: BigInt) -> Bool:
    """Checks if the first number is greater than the second.

    Args:
        x1: First signed integer.
        x2: Second signed integer.

    Returns:
        True if x1 > x2, False otherwise.
    """
    return compare(x1, x2) > 0


def greater_equal(x1: BigInt, x2: BigInt) -> Bool:
    """Checks if the first number is greater than or equal to the second.

    Args:
        x1: First signed integer.
        x2: Second signed integer.

    Returns:
        True if x1 >= x2, False otherwise.
    """
    return compare(x1, x2) >= 0


def less(x1: BigInt, x2: BigInt) -> Bool:
    """Checks if the first number is less than the second.

    Args:
        x1: First signed integer.
        x2: Second signed integer.

    Returns:
        True if x1 < x2, False otherwise.
    """
    return compare(x1, x2) < 0


def less_equal(x1: BigInt, x2: BigInt) -> Bool:
    """Checks if the first number is less than or equal to the second.

    Args:
        x1: First signed integer.
        x2: Second signed integer.

    Returns:
        True if x1 <= x2, False otherwise.
    """
    return compare(x1, x2) <= 0


def equal(x1: BigInt, x2: BigInt) -> Bool:
    """Checks if two numbers are equal.

    Args:
        x1: First signed integer.
        x2: Second signed integer.

    Returns:
        True if x1 == x2, False otherwise.
    """
    return compare(x1, x2) == 0


def not_equal(x1: BigInt, x2: BigInt) -> Bool:
    """Checks if two numbers are not equal.

    Args:
        x1: First signed integer.
        x2: Second signed integer.

    Returns:
        True if x1 != x2, False otherwise.
    """
    return compare(x1, x2) != 0


def clamp(x: BigInt, lower: BigInt, upper: BigInt) raises BaseError -> BigInt:
    """Clamps `x` into the closed interval `[lower, upper]`.

    Args:
        x: The value to clamp.
        lower: The inclusive lower bound.
        upper: The inclusive upper bound.

    Returns:
        `lower` if `x < lower`, `upper` if `x > upper`, otherwise `x`.

    Raises:
        ValueError: If `lower > upper`.
    """
    if compare(lower, upper) > 0:
        raise ValueError(
            message="`lower` must be less than or equal to `upper`.",
            function="BigInt.clamp()",
        )
    if compare(x, lower) < 0:
        return lower.copy()
    if compare(x, upper) > 0:
        return upper.copy()
    return x.copy()
