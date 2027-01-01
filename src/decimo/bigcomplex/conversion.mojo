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
"""Reads and writes `BigComplex` as text, in Python's form.

`parse()` reads what Python's `complex(text)` reads, limited to ASCII, and
takes `i` as well as `j`: `1.5`, `2j`, `1.5-2j` and `(1.5-2j)`, with
whitespace around the number or inside the brackets, but not between its
parts. Infinity and NaN are refused, since `BigDecimal` has neither.

`write()` writes what Python's `repr(complex)` writes, with each part as
`BigDecimal` writes it: `(1.5-2j)`, or `2j` when the real part is `+0`.
"""

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.errors import BaseError, ValueError
from decimo.str import shortened


def _is_space(byte: UInt8) -> Bool:
    """Returns whether a byte is ASCII whitespace.

    Args:
        byte: The byte.

    Returns:
        True for space, tab, newline, carriage return, form feed and vertical
        tab.
    """
    return byte == UInt8(ord(" ")) or (byte >= 9 and byte <= 13)


def _is_digit(byte: UInt8) -> Bool:
    """Returns whether a byte is an ASCII digit.

    Args:
        byte: The byte.

    Returns:
        True for `0` to `9`.
    """
    return byte >= UInt8(ord("0")) and byte <= UInt8(ord("9"))


def _digit_part(
    bytes: Span[UInt8, _], mut i: Int, end: Int, mut out: List[UInt8]
) -> Bool:
    """Reads digits with single underscores between them, as Python does.

    The digits go to `out` without the underscores, so that `BigDecimal`
    reads plain digits. `i` stops after the last digit.

    Args:
        bytes: The text.
        i: Where to start; moved past what was read.
        end: Where the text stops.
        out: Where the digits go.

    Returns:
        Whether there was at least one digit and no stray underscore. An
        underscore must stand between two digits: `1_000` but not `1__0`
        or `1_`.
    """
    if i >= end or not _is_digit(bytes[i]):
        return False
    out.append(bytes[i])
    i += 1
    while i < end:
        if _is_digit(bytes[i]):
            out.append(bytes[i])
            i += 1
        elif (
            bytes[i] == UInt8(ord("_"))
            and i + 1 < end
            and _is_digit(bytes[i + 1])
        ):
            i += 1
        else:
            break
    return True


def _real_number(bytes: Span[UInt8, _], start: Int, end: Int) -> String:
    """Checks one part against Python's syntax for a float, without `inf`.

    The syntax is `[sign] (digits [. [digits]] | . digits) [e [sign]
    digits]`. Checking it here, rather than leaving it to `BigDecimal`,
    keeps out what `BigDecimal` accepts and Python does not, such as commas
    and spaces.

    Args:
        bytes: The text.
        start: The first byte of the part.
        end: One past its last byte.

    Returns:
        The part without its underscores, ready for `BigDecimal`, or an
        empty string if it is not a number.
    """
    var out = List[UInt8](capacity=end - start)
    var i = start
    if i < end and (bytes[i] == UInt8(ord("+")) or bytes[i] == UInt8(ord("-"))):
        out.append(bytes[i])
        i += 1

    var whole = _digit_part(bytes, i, end, out)
    var fraction = False
    if i < end and bytes[i] == UInt8(ord(".")):
        out.append(bytes[i])
        i += 1
        fraction = _digit_part(bytes, i, end, out)
    if not whole and not fraction:
        return String()

    if i < end and (bytes[i] | 0x20) == UInt8(ord("e")):
        out.append(UInt8(ord("e")))
        i += 1
        if i < end and (
            bytes[i] == UInt8(ord("+")) or bytes[i] == UInt8(ord("-"))
        ):
            out.append(bytes[i])
            i += 1
        if not _digit_part(bytes, i, end, out):
            return String()

    if i != end:
        return String()
    return String(unsafe_from_utf8=out)


def parse(text: StringSpan) raises BaseError -> BigComplex:
    """Reads a complex number with the syntax of Python's `complex()`.

    The text is split at the sign that starts the imaginary part: the last
    `+` or `-` before the final `j`, not counting the first byte or a sign
    just after an `e`. Each side is then checked as a float.

    Args:
        text: The text to read.

    Returns:
        The complex number.

    Raises:
        ValueError: If the text is not a complex number.
        OverflowError: If an exponent is beyond what `BigDecimal` holds.

    Examples:
        `parse("1.5-2j")` and `parse(" (1.5-2J) ")` are `1.5 - 2i`.
        `parse("-j")` is `-1i`, with a real part of `+0`, as in Python.
        `parse("1e-5+1e5i")` splits at the `+`, not at the `-` of `e-5`.
        `parse("1 + 2j")` raises, as it does in Python.
    """
    var bytes = text.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and _is_space(bytes[start]):
        start += 1
    while end > start and _is_space(bytes[end - 1]):
        end -= 1
    if (
        end - start >= 2
        and bytes[start] == UInt8(ord("("))
        and bytes[end - 1] == UInt8(ord(")"))
    ):
        start += 1
        end -= 1
        while start < end and _is_space(bytes[start]):
            start += 1
        while end > start and _is_space(bytes[end - 1]):
            end -= 1

    var real = String()
    var imag = String()
    var valid = start < end
    if valid:
        var last = bytes[end - 1] | 0x20
        if last != UInt8(ord("j")) and last != UInt8(ord("i")):
            real = _real_number(bytes, start, end)
            imag = String("0")
            valid = real.byte_length() > 0
        else:
            var body_end = end - 1
            var split = start
            for k in range(body_end - 1, start, -1):
                var byte = bytes[k]
                if (byte == UInt8(ord("+")) or byte == UInt8(ord("-"))) and (
                    bytes[k - 1] | 0x20
                ) != UInt8(ord("e")):
                    split = k
                    break
            if split > start:
                real = _real_number(bytes, start, split)
                valid = real.byte_length() > 0
            else:
                real = String("0")
            # A bare sign, or nothing, before the `j` stands for one.
            var count = body_end - split
            if count == 0:
                imag = String("1")
            elif count == 1 and (
                bytes[split] == UInt8(ord("+"))
                or bytes[split] == UInt8(ord("-"))
            ):
                imag = String(chr(Int(bytes[split]))) + "1"
            else:
                imag = _real_number(bytes, split, body_end)
                valid = valid and imag.byte_length() > 0

    if not valid:
        raise ValueError(
            function="BigComplex.from_string()",
            message=(
                '"'
                + shortened(text)
                + '" is not a complex number. Write it as 1.5, 2j, 1.5-2j or'
                " (1.5-2j)."
            ),
        )
    return BigComplex(
        BigDecimal.from_string(real), BigDecimal.from_string(imag)
    )


def write[W: Writer](value: BigComplex, mut writer: W):
    """Writes a complex number as Python's `repr(complex)` does.

    The imaginary part always carries its sign, `-0` included, so that the
    text reads back to the same value. The brackets are left out only when
    the real part is `+0`, as Python leaves them out: `2j`, but `(-0+2j)`.

    Parameters:
        W: A type conforming to the `Writer` interface.

    Args:
        value: The complex number.
        writer: Where the text goes.
    """
    var bare = value.real.is_zero() and not value.real.sign
    if not bare:
        writer.write("(", value.real)
        if not value.imag.sign:
            writer.write("+")
    writer.write(value.imag, "j")
    if not bare:
        writer.write(")")
