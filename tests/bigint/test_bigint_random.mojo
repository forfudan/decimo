"""Tests for the random numbers of `BigInt`."""

from std import testing

from decimo import BigInt, RandomState


def test_the_words_are_those_of_xoshiro() raises:
    """The numbers are from a separate version of xoshiro256** and SplitMix64,
    which was checked against the published ones."""
    var seeds = [0, 42, -1]
    var words: List[List[UInt64]] = [
        [11091344671253066420, 13793997310169335082, 1900383378846508768],
        [1546998764402558742, 6990951692964543102, 12544586762248559009],
        [10328197420357168392, 14156678507024973869, 9357971779955476126],
    ]
    for i in range(3):
        var rng = RandomState(seed=seeds[i])
        for expected in words[i]:
            testing.assert_equal(rng.next_word(), expected)
    var rng = RandomState(seed=42)
    testing.assert_equal(
        String(rng.random_bits(100)), "480414542213658163576161879830"
    )


def test_random_below_with_a_seed() raises:
    """The numbers are from the same separate version. A bound that is a power
    of two needs no second draw."""
    var rng = RandomState(seed=42)
    var one = BigInt(1)
    testing.assert_equal(
        String(rng.random_below(one << 64)), "1546998764402558742"
    )
    testing.assert_equal(
        String(rng.random_below(BigInt(10) ** 30)),
        "862057438166658548636660611710",
    )
    testing.assert_equal(
        String(rng.random_below(one << 70)), "1179202450752883876001"
    )
    testing.assert_equal(String(rng.random_below(1000)), "788")


def test_a_seed_and_a_copy_give_the_same_numbers() raises:
    """And two generators without a seed do not."""
    var a = RandomState(seed=7)
    var b = RandomState(seed=7)
    _ = a.random_bits(1000)
    _ = b.random_bits(1000)
    var c = a.copy()
    var expected = a.random_bits(200)
    testing.assert_true(b.random_bits(200) == expected)
    testing.assert_true(c.random_bits(200) == expected)

    var d = RandomState()
    var e = RandomState()
    testing.assert_true(d.random_bits(200) != e.random_bits(200))
    testing.assert_true(BigInt.random_bits(200) != BigInt.random_bits(200))


def test_random_bits_uses_every_bit() raises:
    """In 200 numbers each bit is both 0 and 1, and none is past the end."""
    var rng = RandomState(seed=1)
    for bits in [0, 1, 7, 63, 64, 65, 128, 200]:
        var any = BigInt(0)
        var all = (BigInt(1) << bits) - 1
        for _ in range(200):
            var value = rng.random_bits(bits)
            value.assert_invariant()
            testing.assert_false(value.is_negative())
            testing.assert_true(value.bit_length() <= bits)
            any = any | value
            all = all & value
        testing.assert_true(any == (BigInt(1) << bits) - 1, String(bits))
        testing.assert_true(all.is_zero(), String(bits))


def test_random_below_is_even() raises:
    """Each number comes about as often as the others, for a bound where a
    remainder of a few bits would not be even."""
    var rng = RandomState(seed=2)
    for bound in [1, 2, 5, 8]:
        var counts = List[Int](length=bound, fill=0)
        for _ in range(1000 * bound):
            counts[rng.random_below(bound).to_int()] += 1
        for count in counts:
            testing.assert_true(850 < count < 1150, String(count))

    # Just above a power of two, where half of the draws are too large.
    var bound = (BigInt(1) << 128) + 1
    for _ in range(100):
        var value = rng.random_below(bound)
        testing.assert_true(value < bound and not value.is_negative())
        testing.assert_true(BigInt.random_below(bound) < bound)


def test_what_raises() raises:
    """A negative number of bits, and a bound that leaves no number."""
    var rng = RandomState(seed=3)
    with testing.assert_raises(contains="bits cannot be negative"):
        _ = rng.random_bits(-1)
    with testing.assert_raises(contains="bits cannot be negative"):
        _ = BigInt.random_bits(-1)
    for bound in [0, -5]:
        with testing.assert_raises(contains="bound must be above zero"):
            _ = rng.random_below(bound)
        with testing.assert_raises(contains="bound must be above zero"):
            _ = BigInt.random_below(bound)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
