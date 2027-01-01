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
Implements the errors of Decimo.

An error is a `BaseError`. Its `kind` says what sort of error it is, and its
text looks like a Python traceback:

```
Traceback (most recent call last):
  File "./src/decimo/bigint/bigint.mojo", line 42, in my_function
ValueError: description of what went wrong
```

An error is raised by the name of its kind:

```mojo
raise ValueError(function="my_function", message="what went wrong")
raise ValueError("what went wrong")
raise ValueError(t"{x} is not a positive number")
```

The file and the line of the `raise` are added by themselves. The path is made
relative (e.g. `./src/...`, `./tests/...`) for readability and privacy. The name
of the function has to be given, as Mojo has no way to get it at run time.

A caller asks for the kind:

```mojo
try:
    print(Decimal(1) / Decimal(0))
except BaseError as e:
    if e.kind == .zero_division:
        print("the divisor is zero")
```
"""

from std.collections.dict import DictKeyError
from std.io import IOError
from std.memory import ArcPointer
from std.reflection import call_location


# ===----------------------------------------------------------------------=== #
# ANSI colour codes
#
# Mimics Python/Rich traceback colouring style. The colours also mark the parts
# of the text that `_from_text()` reads back, so changing one of them changes
# both sides at once.
# ===----------------------------------------------------------------------=== #

comptime _RESET = "\033[0m"
comptime _BOLD = "\033[1m"
comptime _DIM = "\033[2m"

comptime _RED = "\033[31m"
comptime _GREEN = "\033[32m"
comptime _YELLOW = "\033[33m"
comptime _MAGENTA = "\033[35m"

# Semantic aliases for error formatting.
comptime _CLR_ERROR_TYPE = _BOLD + _RED  # Error type name (e.g., ValueError)
comptime _CLR_TRACEBACK = _BOLD  # "Traceback (most recent call last):"
comptime _CLR_FILE_PATH = _MAGENTA  # File path
comptime _CLR_LINE_NUM = _GREEN  # Line number
comptime _CLR_FUNC_NAME = _YELLOW  # Function name
comptime _CLR_MSG_TEXT = _BOLD  # Error message text
comptime _CLR_CHAIN_MSG = _DIM  # Chained error separator message


# ===----------------------------------------------------------------------=== #
# Path shortening
# ===----------------------------------------------------------------------=== #


def _shorten_path(full_path: String) -> String:
    """Shorten an absolute file path to a relative path.

    Looks for known directory markers (`src/`, `tests/`, `benches/`) and
    returns a `./`-prefixed relative path from the rightmost marker found.
    If no marker is found, returns just the filename.

    Uses `rfind` (reverse search) to handle paths that contain a marker more
    than once, e.g. `/home/user/src/projects/decimo/src/decimo/bigint.mojo`
    correctly shortens to `./src/decimo/bigint.mojo`.  When more than one
    marker type appears, the rightmost position wins to produce the shortest
    possible relative path.

    Args:
        full_path: The absolute file path to shorten.

    Returns:
        A shortened relative path string.
    """
    var src_idx = full_path.rfind("src/").or_else(-1)
    var tests_idx = full_path.rfind("tests/").or_else(-1)
    var benches_idx = full_path.rfind("benches/").or_else(-1)

    # We need to handle the cases like the following paths:
    # .../tests/.../src/...
    # .../benches/.../src/...
    var idx = src_idx
    if tests_idx > idx:
        idx = tests_idx
    if benches_idx > idx:
        idx = benches_idx

    if idx >= 0:
        return "./" + String(full_path[byte=idx:])
    var last_slash = full_path.rfind("/")
    if last_slash:
        return String(full_path[byte = last_slash.value() + 1 :])
    return full_path


# ===----------------------------------------------------------------------=== #
# The kinds
# ===----------------------------------------------------------------------=== #


enum ErrorKind(Equatable, ImplicitlyCopyable, Writable):
    """The sort of an error, named after the exceptions of Python.

    A later version may add kinds, so a `match` on a kind needs a `case _`.
    """

    case value
    """`ValueError`: an argument with a value that is not allowed."""
    case overflow
    """`OverflowError`: a result or an argument that is too large or too small."""
    case zero_division
    """`ZeroDivisionError`: a division by zero."""
    case index
    """`IndexError`: an index that is out of range."""
    case key
    """`KeyError`: a key that does not exist."""
    case type
    """`TypeError`: an argument of the wrong type."""
    case runtime
    """`RuntimeError`: a failure that is not the fault of the arguments."""
    case other
    """An `Error` that does not come from Decimo."""


def _name_of(kind: ErrorKind) -> StaticString:
    """The name of a kind in Python, which is also what the text shows."""
    if kind == .value:
        return "ValueError"
    if kind == .overflow:
        return "OverflowError"
    if kind == .zero_division:
        return "ZeroDivisionError"
    if kind == .index:
        return "IndexError"
    if kind == .key:
        return "KeyError"
    if kind == .type:
        return "TypeError"
    if kind == .runtime:
        return "RuntimeError"
    return "Error"


def _kind_of(name: String) -> ErrorKind:
    """The kind with a name, or `.other`."""
    if name == "ValueError":
        return .value
    if name == "OverflowError":
        return .overflow
    if name == "ZeroDivisionError":
        return .zero_division
    if name == "IndexError":
        return .index
    if name == "KeyError":
        return .key
    if name == "TypeError":
        return .type
    if name == "RuntimeError":
        return .runtime
    return .other


# ===----------------------------------------------------------------------=== #
# The error
# ===----------------------------------------------------------------------=== #


struct _Cause(Movable):
    """The text of the error that caused another one, if there is one.

    It exists so that `previous_error=` takes an `Error`, a `BaseError` or
    nothing.
    """

    var text: Optional[String]

    def __init__(out self):
        self.text = None

    @implicit
    def __init__(out self, error: Error):
        self.text = String(error)

    @implicit
    def __init__(out self, error: BaseError):
        self.text = String(error)

    @always_inline
    @implicit
    def __init__[K: KeyElement, //](out self, error: DictKeyError[K]):
        self = Self(BaseError(error))

    @implicit
    def __init__(out self, error: IOError):
        self.text = String(error)


struct _Details(Movable):
    """What an error knows besides its kind and message."""

    var file: String
    var line: Int
    var function: String
    var previous_error: Optional[String]

    def __init__(
        out self,
        var file: String,
        line: Int,
        var function: String,
        var previous_error: Optional[String],
    ):
        self.file = file^
        self.line = line
        self.function = function^
        self.previous_error = previous_error^


struct BaseError(ImplicitlyCopyable, Movable, Writable):
    """An error with a kind.

    `ValueError()` and the other functions named after a kind build one.

    Notes:

    The details are behind a pointer to keep the struct as small as an `Error`.
    Every call of a function that can raise one has to make room for it, and a
    larger struct slows down the calls that succeed.
    """

    var kind: ErrorKind
    """What sort of error it is."""
    var message: String
    """What went wrong."""
    var _details: ArcPointer[_Details]
    """Where it was raised, and what caused it."""

    def __init__(
        out self,
        kind: ErrorKind,
        message: String,
        *,
        file: String = "",
        line: Int = 0,
        function: String = "",
        var previous_error: Optional[String] = None,
    ):
        """Creates an error from its parts.

        Args:
            kind: What sort of error it is.
            message: What went wrong.
            file: The source file, already shortened.
            line: The line in that file.
            function: The name of the function.
            previous_error: The text of the error that caused this one.
        """
        self.kind = kind
        self.message = _without_escapes(message)
        self._details = ArcPointer(
            _Details(
                _without_escapes(file),
                max(line, 0),
                _without_escapes(function),
                previous_error^,
            )
        )

    def __init__(out self, *, text: String):
        """Creates an error that does not come from Decimo.

        Args:
            text: The text of the error, which is kept as it is.
        """
        self.kind = .other
        self.message = text
        self._details = ArcPointer(_Details("", 0, "", None))

    @implicit
    def __init__(out self, error: Error):
        """Reads an `Error` back.

        An `Error` is only text. If Decimo wrote it, everything is read back
        from it. The kind of any other `Error` is `.other`, and its message is
        its whole text.

        Args:
            error: The error to read.
        """
        self = _from_text(String(error))

    @always_inline
    @implicit
    def __init__[K: KeyElement, //](out self, error: DictKeyError[K]):
        """Converts the error of a lookup in a `Dict`.

        The place is that of the conversion, as the error itself has none: the
        lookup in a function that `raises BaseError`, or the `except` clause.

        Parameters:
            K: The type of the key.

        Args:
            error: The error to convert.
        """
        var location = call_location()
        self = _build(
            .key,
            location.file_name(),
            location.line(),
            "The key is not in the Dict.",
            "",
            _Cause(),
        )

    @implicit
    def __init__(out self, error: IOError):
        """Converts the error of a file, which has the kind `.other`.

        Args:
            error: The error to convert.
        """
        self = BaseError(text=String(error))

    def __init__(out self, error: BaseError):
        """Copies an error, so that `BaseError(e)` is right for any `e`.

        Args:
            error: The error to copy.
        """
        self = error.copy()

    def file(self) -> String:
        """Returns the source file that raised the error.

        Returns:
            The path, or an empty string if it is not known.
        """
        return self._details[].file

    def line(self) -> Int:
        """Returns the line that raised the error.

        Returns:
            The line, or 0 if it is not known.
        """
        return self._details[].line

    def function(self) -> String:
        """Returns the name of the function that raised the error.

        Returns:
            The name, or an empty string if it is not known.
        """
        return self._details[].function

    def previous_error(self) -> Optional[String]:
        """Returns the text of the error that caused this one.

        Returns:
            The text, or `None` if there is no such error.
        """
        return self._details[].previous_error.copy()

    def write_to[W: Writer, //](self, mut writer: W):
        """Writes the error like a Python traceback.

        ```
        Traceback (most recent call last):
          File "./src/decimo/bigint/bigint.mojo", line 10, in inner_function
        ValueError: inner error message

        The above exception was the direct cause of the following exception:

        Traceback (most recent call last):
          File "./src/decimo/bigint/bigint.mojo", line 20, in outer_function
        ValueError: outer error message
        ```

        An error that does not come from Decimo is only its text.

        Parameters:
            W: A type conforming to the `Writer` interface.

        Args:
            writer: The writer instance.
        """
        ref details = self._details[]
        if self.kind == .other:
            writer.write(self.message)
            return
        if details.previous_error:
            writer.write(details.previous_error.value(), _AFTER_CAUSE)
        writer.write(_BEFORE_FILE, details.file, _BEFORE_LINE, details.line)
        if details.function:
            writer.write(_BEFORE_FUNCTION, details.function)
        writer.write(_BEFORE_NAME, _name_of(self.kind))
        writer.write(_BEFORE_MESSAGE, self.message, _END)


# ===----------------------------------------------------------------------=== #
# The text
#
# `write_to()` writes these parts, and `_from_text()` looks for the same ones.
# ===----------------------------------------------------------------------=== #

comptime _BEFORE_FILE = _CLR_TRACEBACK + "Traceback (most recent call last):" + _RESET + '\n  File "' + _CLR_FILE_PATH
comptime _BEFORE_LINE = _RESET + '", line ' + _CLR_LINE_NUM
comptime _BEFORE_FUNCTION = _RESET + ", in " + _CLR_FUNC_NAME
comptime _BEFORE_NAME = _RESET + "\n" + _CLR_ERROR_TYPE
comptime _BEFORE_MESSAGE = _RESET + ": " + _CLR_MSG_TEXT
comptime _END = _RESET + "\n"
comptime _AFTER_CAUSE = "\n" + _CLR_CHAIN_MSG + "The above exception was the direct cause of the following exception:" + _RESET + "\n\n"


def _without_escapes(text: String) -> String:
    """The text with visible escape characters, which colours start with.

    So the parts above are never inside a message.
    """
    return text.replace("\x1b", "\\x1b") if "\x1b" in text else text


def _take_until(mut rest: String, mark: String) -> Optional[String]:
    """Cuts off the text before a mark, and the mark itself."""
    var at = rest.find(mark)
    if not at:
        return None
    var taken = String(rest[byte = : at.value()])
    var left = String(rest[byte = at.value() + mark.byte_length() :])
    rest = left^
    return taken^


@no_inline
def _from_text(text: String) -> BaseError:
    """Reads back what `BaseError.write_to()` wrote.

    Any other text, such as a traceback of Python, becomes an error of the kind
    `.other`.
    """
    var head = String(_BEFORE_FILE)
    var end = String(_END)
    var after_cause = String(_AFTER_CAUSE)
    var start = text.rfind(head)
    if not start or not text.endswith(end):
        return BaseError(text=text)
    var cause = String(text[byte = : start.value()])
    if cause and not cause.endswith(after_cause):
        return BaseError(text=text)
    var rest = String(text[byte = start.value() + head.byte_length() :])
    var file = _take_until(rest, String(_BEFORE_LINE))
    var location = _take_until(rest, String(_BEFORE_NAME))
    var name = _take_until(rest, String(_BEFORE_MESSAGE))
    if not file or not location or not name:
        return BaseError(text=text)
    # The name of the function may be missing. Then only the line is there.
    var place = location.value()
    var line = _take_until(place, String(_BEFORE_FUNCTION))
    if not line:
        line = place
        place = ""
    var kind = _kind_of(name.value())
    if kind == .other:
        return BaseError(text=text)
    var number = 0
    for digit in line.value().as_bytes():
        if digit < 48 or digit > 57:
            return BaseError(text=text)
        number = number * 10 + Int(digit) - ord("0")
    var previous_error: Optional[String] = None
    if cause:
        previous_error = String(
            cause[byte = : cause.byte_length() - after_cause.byte_length()]
        )
    return BaseError(
        kind,
        String(rest[byte = : rest.byte_length() - end.byte_length()]),
        file=file.value(),
        line=number,
        function=place,
        previous_error=previous_error^,
    )


# ===----------------------------------------------------------------------=== #
# The functions that build an error
#
# Each one is `@always_inline`, so that `call_location()` is the line of the
# `raise` and not a line of this file. The work is in `_build()`, which is not
# inlined, to keep it out of every function that can raise.
# ===----------------------------------------------------------------------=== #


@no_inline
def _build(
    kind: ErrorKind,
    file: StaticString,
    line: Int,
    message: String,
    function: String,
    var previous_error: _Cause,
) -> BaseError:
    """Builds an error, with a shorter path."""
    return BaseError(
        kind,
        message,
        file=_shorten_path(String(file)),
        line=line,
        function=function,
        previous_error=previous_error.text.copy(),
    )


@always_inline
def ValueError[
    T: Writable, //
](
    message: T,
    *,
    function: String = "",
    var previous_error: _Cause = _Cause(),
) -> BaseError:
    """Builds an error for an argument with a value that is not allowed.

    Parameters:
        T: The type of the message, such as a `String` or a t-string.

    Args:
        message: What went wrong.
        function: The name of the function that raises.
        previous_error: The error that caused this one.

    Returns:
        An error of the kind `.value`.
    """
    var location = call_location()
    return _build(
        .value,
        location.file_name(),
        location.line(),
        String(message),
        function,
        previous_error^,
    )


@always_inline
def OverflowError[
    T: Writable, //
](
    message: T,
    *,
    function: String = "",
    var previous_error: _Cause = _Cause(),
) -> BaseError:
    """Builds an error for a result or an argument that is too large or too small.

    Parameters:
        T: The type of the message, such as a `String` or a t-string.

    Args:
        message: What went wrong.
        function: The name of the function that raises.
        previous_error: The error that caused this one.

    Returns:
        An error of the kind `.overflow`.
    """
    var location = call_location()
    return _build(
        .overflow,
        location.file_name(),
        location.line(),
        String(message),
        function,
        previous_error^,
    )


@always_inline
def ZeroDivisionError[
    T: Writable, //
](
    message: T,
    *,
    function: String = "",
    var previous_error: _Cause = _Cause(),
) -> BaseError:
    """Builds an error for a division by zero.

    Parameters:
        T: The type of the message, such as a `String` or a t-string.

    Args:
        message: What went wrong.
        function: The name of the function that raises.
        previous_error: The error that caused this one.

    Returns:
        An error of the kind `.zero_division`.
    """
    var location = call_location()
    return _build(
        .zero_division,
        location.file_name(),
        location.line(),
        String(message),
        function,
        previous_error^,
    )


@always_inline
def IndexError[
    T: Writable, //
](
    message: T,
    *,
    function: String = "",
    var previous_error: _Cause = _Cause(),
) -> BaseError:
    """Builds an error for an index that is out of range.

    Parameters:
        T: The type of the message, such as a `String` or a t-string.

    Args:
        message: What went wrong.
        function: The name of the function that raises.
        previous_error: The error that caused this one.

    Returns:
        An error of the kind `.index`.
    """
    var location = call_location()
    return _build(
        .index,
        location.file_name(),
        location.line(),
        String(message),
        function,
        previous_error^,
    )


@always_inline
def KeyError[
    T: Writable, //
](
    message: T,
    *,
    function: String = "",
    var previous_error: _Cause = _Cause(),
) -> BaseError:
    """Builds an error for a key that does not exist.

    Parameters:
        T: The type of the message, such as a `String` or a t-string.

    Args:
        message: What went wrong.
        function: The name of the function that raises.
        previous_error: The error that caused this one.

    Returns:
        An error of the kind `.key`.
    """
    var location = call_location()
    return _build(
        .key,
        location.file_name(),
        location.line(),
        String(message),
        function,
        previous_error^,
    )


@always_inline
def TypeError[
    T: Writable, //
](
    message: T,
    *,
    function: String = "",
    var previous_error: _Cause = _Cause(),
) -> BaseError:
    """Builds an error for an argument of the wrong type.

    Parameters:
        T: The type of the message, such as a `String` or a t-string.

    Args:
        message: What went wrong.
        function: The name of the function that raises.
        previous_error: The error that caused this one.

    Returns:
        An error of the kind `.type`.
    """
    var location = call_location()
    return _build(
        .type,
        location.file_name(),
        location.line(),
        String(message),
        function,
        previous_error^,
    )


@always_inline
def RuntimeError[
    T: Writable, //
](
    message: T,
    *,
    function: String = "",
    var previous_error: _Cause = _Cause(),
) -> BaseError:
    """Builds an error for a failure that is not the fault of the arguments.

    Parameters:
        T: The type of the message, such as a `String` or a t-string.

    Args:
        message: What went wrong.
        function: The name of the function that raises.
        previous_error: The error that caused this one.

    Returns:
        An error of the kind `.runtime`.
    """
    var location = call_location()
    return _build(
        .runtime,
        location.file_name(),
        location.line(),
        String(message),
        function,
        previous_error^,
    )


@deprecated("Use `ValueError()` or `OverflowError()` instead.")
@always_inline
def ConversionError[
    T: Writable, //
](
    message: T,
    *,
    function: String = "",
    var previous_error: _Cause = _Cause(),
) -> BaseError:
    """Builds an error for a conversion that fails.

    Use `ValueError()` or `OverflowError()` instead.

    Parameters:
        T: The type of the message, such as a `String` or a t-string.

    Args:
        message: What went wrong.
        function: The name of the function that raises.
        previous_error: The error that caused this one.

    Returns:
        An error of the kind `.value`.
    """
    var location = call_location()
    return _build(
        .value,
        location.file_name(),
        location.line(),
        String(message),
        function,
        previous_error^,
    )
