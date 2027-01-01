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

"""Implements random `BigInt` numbers.

The generator is xoshiro256** of Blackman and Vigna, whose state is four 64-bit
words. An integer seed becomes a state by SplitMix64, as its authors advise.
It is good for tests and simulations. It is not for cryptography: a few of its
numbers give away all that follow.
"""

from decimo.bigint.bigint import BigInt, Magnitude
from decimo.errors import BaseError, RuntimeError, ValueError


struct RandomState(Copyable, Movable):
    """A generator of random numbers.

    With a seed it gives the same numbers each time. Without one it starts from
    the random source of the system. Do not use it for keys or passwords.

    Examples:

    ```mojo
    from decimo import BInt, RandomState

    var rng = RandomState(seed=42)
    print(rng.random_bits(100))             # 0 to 2**100 - 1
    print(rng.random_below(BInt(10) ** 30))  # 0 to 10**30 - 1
    ```
    """

    var _state: Array[UInt64, 4]
    """The four words of the state, not all zero."""

    def __init__(out self) raises BaseError:
        """Starts from the random source of the system.

        Raises:
            BaseError: If the system's random source cannot be read.
        """
        var bytes: List[UInt8]
        with open("/dev/urandom", "r") as source:
            bytes = source.read_bytes(32)
        if len(bytes) != 32:
            raise RuntimeError(
                message="The random source of the system gave too few bytes.",
                function="RandomState()",
            )
        self._state = Array[UInt64, 4](fill=0)
        for i in range(32):
            self._state[i // 8] = (self._state[i // 8] << 8) | UInt64(bytes[i])

    def __init__(out self, *, seed: Int):
        """Starts from a seed.

        Args:
            seed: Any integer. The same seed gives the same numbers.
        """
        self._state = Array[UInt64, 4](fill=0)
        var x = UInt64(seed)
        for i in range(4):
            # One step of SplitMix64.
            x += 0x9E3779B97F4A7C15
            var z = x
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) * 0x94D049BB133111EB
            self._state[i] = z ^ (z >> 31)

    def next_word(mut self) -> UInt64:
        """Returns the next 64 random bits.

        Returns:
            A number from 0 to `2^64 - 1`, each as likely as the others.
        """
        var product = self._state[1] * 5
        var result = ((product << 7) | (product >> 57)) * 9
        var shifted = self._state[1] << 17
        self._state[2] ^= self._state[0]
        self._state[3] ^= self._state[1]
        self._state[1] ^= self._state[2]
        self._state[0] ^= self._state[3]
        self._state[2] ^= shifted
        self._state[3] = (self._state[3] << 45) | (self._state[3] >> 19)
        return result

    def random_bits(mut self, bits: Int) raises BaseError -> BigInt:
        """Returns a random number of at most this many bits, as Python's
        `random.getrandbits()` does.

        Args:
            bits: The number of bits, zero or more.

        Returns:
            A number from 0 to `2^bits - 1`, each as likely as the others.

        Raises:
            ValueError: If `bits` is negative.
        """
        if bits < 0:
            raise ValueError(
                message="The number of bits cannot be negative.",
                function="random_bits()",
            )
        var count = bits // 64
        var rest = bits % 64
        var words = Magnitude(capacity=count + 1)
        for _ in range(count):
            words.append(self.next_word())
        if rest > 0 or count == 0:
            var top = self.next_word() >> UInt64(64 - rest) if rest > 0 else 0
            words.append(top)
        var result = BigInt(raw_words=words^, sign=False)
        result._normalize()
        return result^

    def random_below(mut self, bound: BigInt) raises BaseError -> BigInt:
        """Returns a random number below a bound, as Python's
        `random.randrange()` does.

        Args:
            bound: The bound, above zero.

        Returns:
            A number from 0 to `bound - 1`, each as likely as the others.

        Raises:
            ValueError: If `bound` is not above zero.
        """
        if not bound.is_positive():
            raise ValueError(
                message="The bound must be above zero.",
                function="random_below()",
            )
        # A remainder would favour the small numbers. Drawing again does not,
        # and takes fewer than two draws on average.
        var bits = (bound - 1).bit_length()
        while True:
            var result = self.random_bits(bits)
            if result < bound:
                return result^
