"""
Test `BigInt.to_bytes()` and `BigInt.from_bytes()`.

Every expected value comes from CPython's `int.to_bytes()` and
`int.from_bytes()`, including which calls raise. The sizes cross the ends of
the bytes and of the 64-bit words.
"""

from std import testing
from std.python import Python, PythonObject

from decimo.bigint.bigint import BigInt


comptime _REFERENCE = """
import random

def order(little):
    return "little" if little else "big"

def write(n, length, little, signed):
    try:
        data = n.to_bytes(length, order(little), signed=signed)
    except OverflowError:
        return "raises"
    return "[" + ", ".join(map(str, data)) + "]"

def cases():
    rng = random.Random("bytes")
    numbers = {0, 1, 2}
    for bits in (7, 8, 15, 16, 31, 55, 56, 63, 64, 65, 127, 128, 192, 520):
        numbers |= {2**bits - 1, 2**bits, 2**bits + 1}
    for _ in range(60):
        numbers.add(rng.getrandbits(rng.randint(1, 700)))
    # A long run of zero bits, where the carry of two's complement goes on.
    numbers |= {rng.getrandbits(40) << shift for shift in (64, 100, 128, 200)}
    out = []
    for n in sorted(numbers | {-n for n in numbers}):
        near = (n.bit_length() + 7) // 8
        for length in {max(near - 1, 0), near, near + 1, near + 11}:
            if n == -1 and length == 0:
                continue  # Some versions of Python return no bytes at all.
            for little in (False, True):
                for signed in (False, True):
                    out.append([str(n), length, little, signed,
                                write(n, length, little, signed)])
    return out

def inputs():
    rng = random.Random("inputs")
    out = []
    for size in range(40):
        for fill in (None, 0, 0x7F, 0x80, 0xFF):
            data = [rng.randrange(256) if fill is None else fill
                    for _ in range(size)]
            if fill is not None and size > 1:
                data[rng.randrange(size)] = rng.choice([0, 1, 0x80, 0xFF])
            for little in (False, True):
                for signed in (False, True):
                    n = int.from_bytes(bytes(data), order(little),
                                       signed=signed)
                    out.append([data, little, signed, str(n)])
    return out
"""


def _reference() raises -> PythonObject:
    """The names that `_REFERENCE` defines."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    return namespace


def test_to_bytes_against_python() raises:
    """The bytes, and which lengths are too short."""
    for row in _reference()["cases"]():
        var value = BigInt(String(row[0]))
        var length = Int(py=row[1])
        var little = Bool(py=row[2])
        var signed = Bool(py=row[3])
        var expected = String(row[4])
        var label = String(row)
        if expected == "raises":
            with testing.assert_raises(contains="OverflowError"):
                _ = value.to_bytes(length, little_endian=little, signed=signed)
            continue
        var data = value.to_bytes(length, little_endian=little, signed=signed)
        testing.assert_equal(String(data), expected, label)
        var back = BigInt.from_bytes(data, little_endian=little, signed=signed)
        testing.assert_true(back == value, label + " read back")


def test_from_bytes_against_python() raises:
    """Any bytes, with zeros and sign bytes in front."""
    for row in _reference()["inputs"]():
        var data = List[UInt8]()
        for byte in row[0]:
            data.append(UInt8(Int(py=byte)))
        var value = BigInt.from_bytes(
            data, little_endian=Bool(py=row[1]), signed=Bool(py=row[2])
        )
        testing.assert_equal(String(value), String(row[3]), String(row))
        # The words have no leading zeros, and zero has no sign.
        testing.assert_true(value == BigInt(String(row[3])), String(row))
        testing.assert_equal(
            value.number_of_words(),
            BigInt(String(row[3])).number_of_words(),
            String(row),
        )


def test_the_shortest_length() raises:
    """Without a length there are as few bytes as possible, but one for zero."""
    testing.assert_equal(String(BigInt(0).to_bytes()), "[0]")
    testing.assert_equal(String(BigInt(0).to_bytes(signed=True)), "[0]")
    testing.assert_equal(String(BigInt(255).to_bytes()), "[255]")
    testing.assert_equal(String(BigInt(256).to_bytes()), "[1, 0]")
    testing.assert_equal(String(BigInt(1000).to_bytes()), "[3, 232]")
    testing.assert_equal(String(BigInt(127).to_bytes(signed=True)), "[127]")
    testing.assert_equal(String(BigInt(128).to_bytes(signed=True)), "[0, 128]")
    testing.assert_equal(String(BigInt(-1).to_bytes(signed=True)), "[255]")
    testing.assert_equal(String(BigInt(-128).to_bytes(signed=True)), "[128]")
    testing.assert_equal(
        String(BigInt(-129).to_bytes(signed=True)), "[255, 127]"
    )
    testing.assert_equal(
        String(BigInt(-129).to_bytes(signed=True, little_endian=True)),
        "[127, 255]",
    )
    testing.assert_equal(len((-(BigInt(1) << 127)).to_bytes(signed=True)), 16)
    testing.assert_equal(len((BigInt(1) << 127).to_bytes(signed=True)), 17)


def test_the_defaults_of_from_bytes() raises:
    """The most significant byte is first, and there is no sign."""
    testing.assert_equal(String(BigInt.from_bytes([0x03, 0xE8])), "1000")
    testing.assert_equal(String(BigInt.from_bytes([0xFF, 0x38])), "65336")


def test_minus_zero_is_zero() raises:
    """A zero with a sign, which the representation allows, writes as zero."""
    var zero = BigInt(raw_words=[UInt64(0)], sign=True)
    testing.assert_true(zero.sign)
    testing.assert_equal(String(zero.to_bytes(3)), "[0, 0, 0]")
    testing.assert_equal(String(zero.to_bytes(3, signed=True)), "[0, 0, 0]")


def test_what_raises() raises:
    """The kind of error and what it says."""
    with testing.assert_raises(contains="length cannot be negative"):
        _ = BigInt(1).to_bytes(-1)
    with testing.assert_raises(contains="ValueError"):
        _ = BigInt(1).to_bytes(-1)
    with testing.assert_raises(contains="needs signed=True"):
        _ = BigInt(-1).to_bytes(8)
    with testing.assert_raises(contains="needs signed=True"):
        _ = BigInt(-1).to_bytes()
    with testing.assert_raises(contains="needs 2 bytes"):
        _ = BigInt(256).to_bytes(1)
    with testing.assert_raises(contains="needs 1 bytes"):
        _ = BigInt(-1).to_bytes(0, signed=True)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
