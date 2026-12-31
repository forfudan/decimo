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

"""Implements `RoundingMode`, the rounding modes the decimal types accept."""

comptime ROUND_DOWN = RoundingMode.down
"""Truncate, that is, round toward zero."""
comptime ROUND_HALF_UP = RoundingMode.half_up
"""Round to the nearest, and a tie away from zero."""
comptime ROUND_HALF_DOWN = RoundingMode.half_down
"""Round to the nearest, and a tie toward zero."""
comptime ROUND_HALF_EVEN = RoundingMode.half_even
"""Round to the nearest, and a tie to the even digit (banker's rounding)."""
comptime ROUND_UP = RoundingMode.up
"""Round away from zero."""
comptime ROUND_CEILING = RoundingMode.ceiling
"""Round toward positive infinity."""
comptime ROUND_FLOOR = RoundingMode.floor
"""Round toward negative infinity."""


enum RoundingMode(Copyable, Equatable, ImplicitlyCopyable, Movable, Writable):
    """How to round a result that does not fit.

    Where the type is known, as in an argument, the short form is enough:
    `x.sqrt(rounding_mode=.floor)`. The names of Python's `decimal` are here
    too: `RoundingMode.ROUND_FLOOR` and `ROUND_FLOOR` are `RoundingMode.floor`.
    """

    case down
    """Truncate, that is, round toward zero."""
    case half_up
    """Round to the nearest, and a tie away from zero."""
    case half_even
    """Round to the nearest, and a tie to the even digit (banker's rounding)."""
    case up
    """Round away from zero."""
    case ceiling
    """Round toward positive infinity."""
    case floor
    """Round toward negative infinity."""
    case half_down
    """Round to the nearest, and a tie toward zero."""

    comptime ROUND_DOWN = Self.down
    """Truncate, that is, round toward zero."""
    comptime ROUND_HALF_UP = Self.half_up
    """Round to the nearest, and a tie away from zero."""
    comptime ROUND_HALF_EVEN = Self.half_even
    """Round to the nearest, and a tie to the even digit (banker's rounding)."""
    comptime ROUND_UP = Self.up
    """Round away from zero."""
    comptime ROUND_CEILING = Self.ceiling
    """Round toward positive infinity."""
    comptime ROUND_FLOOR = Self.floor
    """Round toward negative infinity."""
    comptime ROUND_HALF_DOWN = Self.half_down
    """Round to the nearest, and a tie toward zero."""

    @deprecated("Write it without the parentheses, as in `RoundingMode.up`.")
    def __call__(self) -> Self:
        """The mode itself, so that the old `RoundingMode.up()` still works.

        Returns:
            The same mode.
        """
        return self

    def write_to[W: Writer](self, mut writer: W):
        """Writes the name of the mode, as Python's `decimal` has it.

        Parameters:
            W: The type of the writer.

        Args:
            writer: The writer to write to.
        """
        match self:
            case .down:
                writer.write("ROUND_DOWN")
            case .half_up:
                writer.write("ROUND_HALF_UP")
            case .half_even:
                writer.write("ROUND_HALF_EVEN")
            case .up:
                writer.write("ROUND_UP")
            case .ceiling:
                writer.write("ROUND_CEILING")
            case .floor:
                writer.write("ROUND_FLOOR")
            case .half_down:
                writer.write("ROUND_HALF_DOWN")
