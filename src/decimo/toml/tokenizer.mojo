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
A TOML tokenizer for Mojo, implementing the core TOML v1.0 specification.
"""

comptime WHITESPACE = " \t"
"""Characters treated as whitespace between tokens."""
comptime COMMENT_START = "#"
"""Character that begins a TOML comment."""
comptime QUOTE = '"'
"""Character for basic (double-quoted) strings."""
comptime LITERAL_QUOTE = "'"
"""Character for literal (single-quoted) strings."""


def _is_scalar_value(codepoint: Int) -> Bool:
    """Returns whether a codepoint is a Unicode scalar value.

    TOML's `\\u` and `\\U` escapes must name one: at most `0x10FFFF`, and
    not a surrogate, `0xD800` to `0xDFFF`. `chr()` aborts on anything else.

    Args:
        codepoint: The codepoint.

    Returns:
        Whether it is a Unicode scalar value.
    """
    return codepoint <= 0x10FFFF and not (0xD800 <= codepoint <= 0xDFFF)


def _hex_value(digits: String) -> Int:
    """Returns the value of hexadecimal digits already checked as valid.

    Args:
        digits: The digits, `0-9`, `a-f` or `A-F`.

    Returns:
        Their value.
    """
    var value = 0
    for byte in digits.as_bytes():
        var digit = Int(byte)
        value *= 16
        if digit >= ord("0") and digit <= ord("9"):
            value += digit - ord("0")
        elif digit >= ord("a") and digit <= ord("f"):
            value += digit - ord("a") + 10
        else:
            value += digit - ord("A") + 10
    return value


struct Token(Copyable, Movable):
    """Represents a token in the TOML document."""

    var type: TokenType
    """The token's category."""
    var value: String
    """The token's text content."""
    var line: Int
    """The line number where this token appears (1-based)."""
    var column: Int
    """The column number where this token starts (1-based)."""

    def __init__(
        out self, type: TokenType, value: String, line: Int, column: Int
    ):
        """Creates a new `Token`.

        Args:
            type: The token's category.
            value: The token's text content.
            line: The line number where this token appears.
            column: The column number where this token starts.
        """
        self.type = type
        self.value = value
        self.line = line
        self.column = column


struct SourcePosition:
    """Tracks position in the source text."""

    var line: Int
    """The current line number (1-based)."""
    var column: Int
    """The current column number (1-based)."""
    var index: Int
    """The byte offset in the source string."""

    def __init__(out self, line: Int = 1, column: Int = 1, index: Int = 0):
        """Creates a new `SourcePosition`.

        Args:
            line: The initial line number.
            column: The initial column number.
            index: The initial byte offset.
        """
        self.line = line
        self.column = column
        self.index = index

    def advance(mut self, char: String):
        """Advances the position past the given character.

        Args:
            char: The character to advance past.
        """
        if char == "\n":
            self.line += 1
            self.column = 1
        else:
            self.column += 1
        self.index += char.byte_length()


enum TokenType(Copyable, Equatable, ImplicitlyCopyable, Movable):
    """The kinds of token in a TOML text."""

    case key
    """TOML keys."""
    case string
    """String values."""
    case integer
    """Integer values."""
    case float
    """Floating-point values."""
    case boolean
    """Boolean values."""
    case datetime
    """Datetime values."""
    case array_start
    """Array opening bracket `[`."""
    case array_end
    """Array closing bracket `]`."""
    case table_start
    """Table header opening bracket `[`."""
    case table_end
    """Table header closing bracket `]`."""
    case array_of_tables_start
    """Array-of-tables opening `[[`."""
    case equal
    """The `=` separator."""
    case comma
    """The `,` separator."""
    case newline
    """Newline characters."""
    case dot
    """The `.` separator in dotted keys."""
    case eof
    """End of file."""
    case error
    """Lexer errors."""
    case inline_table_start
    """Inline table opening brace `{`."""
    case inline_table_end
    """Inline table closing brace `}`."""


struct Tokenizer:
    """Tokenizes TOML source text."""

    var source: String
    """The TOML source string to tokenize."""
    var position: SourcePosition
    """The current position in the source."""
    var current_char: String
    """The character at the current position."""

    def __init__(out self, source: String):
        """Creates a new `Tokenizer` for the given source.

        Args:
            source: The TOML source string to tokenize.
        """
        self.source = source
        self.position = SourcePosition()
        if source.byte_length() > 0:
            self.current_char = String(source[byte=0])
        else:
            self.current_char = ""

    def _get_char(self, index: Int) -> String:
        """Get character at given index or empty string if out of bounds."""
        if index >= self.source.byte_length():
            return ""
        return String(self.source[byte=index])

    def _advance(mut self):
        """Move to the next character."""
        self.position.advance(self.current_char)
        self.current_char = self._get_char(self.position.index)

    def _skip_whitespace(mut self):
        """Skip whitespace characters."""
        while self.current_char and self.current_char in WHITESPACE:
            self._advance()

    def _skip_comment(mut self):
        """Skip comment lines."""
        if self.current_char == COMMENT_START:
            while self.current_char:
                # Stop at LF or CR
                if self.current_char == "\n":
                    break
                if self.current_char == "\r":
                    # If next char is \n, treat as CRLF and break
                    if self._get_char(self.position.index + 1) == "\n":
                        break
                    else:
                        break
                self._advance()

    def _read_string(mut self) -> Token:
        """Read a quoted string value (basic or literal).

        Handles:
        - Basic strings ("..."): escape sequences \\, \", \n, \t, \r, \b, \f
        - Literal strings ('...'): no escape processing
        - Multi-line basic strings (triple double quotes)
        - Multi-line literal strings (triple single quotes)
        """
        var start_line = self.position.line
        var start_column = self.position.column
        var quote_char = self.current_char

        # Check for multi-line string (triple quotes)
        var is_multiline = False
        if (
            self._get_char(self.position.index + 1) == quote_char
            and self._get_char(self.position.index + 2) == quote_char
        ):
            is_multiline = True
            self._advance()  # skip 1st quote
            self._advance()  # skip 2nd quote
            self._advance()  # skip 3rd quote
            # A newline immediately after the opening delimiter is trimmed
            if self.current_char == "\n":
                self._advance()
            elif (
                self.current_char == "\r"
                and self._get_char(self.position.index + 1) == "\n"
            ):
                self._advance()
                self._advance()
        else:
            # Single-line: skip opening quote
            self._advance()

        var is_literal = quote_char == "'"
        var chars = List[String]()

        while self.current_char:
            if is_multiline:
                # Check for closing triple quotes
                if (
                    self.current_char == quote_char
                    and self._get_char(self.position.index + 1) == quote_char
                    and self._get_char(self.position.index + 2) == quote_char
                ):
                    self._advance()  # skip 1st
                    self._advance()  # skip 2nd
                    self._advance()  # skip 3rd
                    # One or two quotes may stand right before the closing
                    # delimiter, so the last three of a run close the string.
                    for _ in range(2):
                        if self.current_char == quote_char:
                            chars.append(quote_char)
                            self._advance()
                    return Token(
                        TokenType.string,
                        String.join("", chars),
                        start_line,
                        start_column,
                    )
                # Multi-line strings allow newlines
                if not is_literal and self.current_char == "\\":
                    # Process escape sequence
                    var next_ch = self._get_char(self.position.index + 1)
                    if next_ch == "\n" or next_ch == "\r":
                        # Line ending backslash: skip whitespace continuation
                        self._advance()  # skip backslash
                        while self.current_char and (
                            self.current_char == " "
                            or self.current_char == "\t"
                            or self.current_char == "\n"
                            or self.current_char == "\r"
                        ):
                            self._advance()
                        continue
                    var escaped = self._read_escape_sequence()
                    if not escaped:
                        return Token(
                            TokenType.error,
                            "Escape is not a Unicode scalar value",
                            start_line,
                            start_column,
                        )
                    chars.append(escaped.take())
                else:
                    chars.append(self.current_char)
                    self._advance()
            else:
                # Single-line string
                if self.current_char == quote_char:
                    # Closing quote
                    self._advance()
                    return Token(
                        TokenType.string,
                        String.join("", chars),
                        start_line,
                        start_column,
                    )
                if self.current_char == "\n" or self.current_char == "\r":
                    # Newlines not allowed in single-line strings
                    return Token(
                        TokenType.error,
                        "Newline in single-line string",
                        start_line,
                        start_column,
                    )
                if not is_literal and self.current_char == "\\":
                    # Process escape sequence
                    var escaped = self._read_escape_sequence()
                    if not escaped:
                        return Token(
                            TokenType.error,
                            "Escape is not a Unicode scalar value",
                            start_line,
                            start_column,
                        )
                    chars.append(escaped.take())
                else:
                    chars.append(self.current_char)
                    self._advance()

        return Token(
            TokenType.error, "Unterminated string", start_line, start_column
        )

    def _read_escape_sequence(mut self) -> Optional[String]:
        """Read and return the character for a backslash escape sequence.

        Assumes current_char is '\\'. Advances past the full sequence.
        Handles the escapes TOML defines, `\\uXXXX` and `\\UXXXXXXXX`
        included.

        Returns:
            The character, or None for a `\\u` or `\\U` escape that is not a
            Unicode scalar value, which is an error.
        """
        self._advance()  # skip the backslash
        var esc = self.current_char
        self._advance()  # skip the escape character

        if esc == "\\":
            return "\\"
        elif esc == '"':
            return '"'
        elif esc == "'":
            return "'"
        elif esc == "n":
            return "\n"
        elif esc == "t":
            return "\t"
        elif esc == "r":
            return "\r"
        elif esc == "b":
            return "\x08"
        elif esc == "f":
            return "\x0c"
        elif esc == "u":
            # \uXXXX — 4-digit unicode codepoint
            var hex_str = String("")
            for _ in range(4):
                if not self.current_char:
                    return "\\u" + hex_str  # Truncated escape
                var ch = self.current_char
                if not (
                    (ch >= "0" and ch <= "9")
                    or (ch >= "a" and ch <= "f")
                    or (ch >= "A" and ch <= "F")
                ):
                    return "\\u" + hex_str  # Invalid hex digit
                hex_str += ch
                self._advance()
            var codepoint = _hex_value(hex_str)
            if not _is_scalar_value(codepoint):
                return None
            return chr(codepoint)
        elif esc == "U":
            # \UXXXXXXXX — 8-digit unicode codepoint
            var hex_str = String("")
            for _ in range(8):
                if not self.current_char:
                    return "\\U" + hex_str  # Truncated escape
                var ch = self.current_char
                if not (
                    (ch >= "0" and ch <= "9")
                    or (ch >= "a" and ch <= "f")
                    or (ch >= "A" and ch <= "F")
                ):
                    return "\\U" + hex_str  # Invalid hex digit
                hex_str += ch
                self._advance()
            var codepoint = _hex_value(hex_str)
            if not _is_scalar_value(codepoint):
                return None
            return chr(codepoint)
        else:
            # Unknown escape: keep as-is (backslash + char)
            return "\\" + esc

    def _read_number(mut self, sign: String = "") -> Token:
        """Read a number value.

        Handles:
        - Plain integers: 42
        - Signed numbers: +42, -42, +3.14, -3.14
        - Underscored numbers: 1_000, 1_000.5
        - Hex: 0xFF, Octal: 0o77, Binary: 0b1010
        - Scientific notation: 1e10, 1.5e-3, 6.022E+23
        - Float: 3.14
        """
        var start_line = self.position.line
        var start_column = self.position.column
        var result = sign
        var is_float = False

        # Check for hex/octal/binary prefixes: 0x, 0o, 0b.
        # The next character is empty at the end of the input, and an empty
        # string is `in` every string.
        var next_ch = self._get_char(self.position.index + 1)
        if self.current_char == "0" and next_ch and next_ch in "xXoObB":
            result += self.current_char  # '0'
            self._advance()
            result += self.current_char  # 'x'/'o'/'b'
            self._advance()
            # Determine valid digit set based on the base prefix
            var base_char = String(
                result[byte=result.byte_length() - 1]
            )  # 'x'/'o'/'b'
            var digits_found = False

            if base_char == "x" or base_char == "X":
                # Hexadecimal: 0-9, a-f, A-F
                while self.current_char and (
                    self.current_char.is_ascii_digit()
                    or self.current_char in "abcdefABCDEF_"
                ):
                    if self.current_char != "_":
                        result += self.current_char
                        digits_found = True
                    self._advance()
            elif base_char == "o" or base_char == "O":
                # Octal: 0-7 only
                while self.current_char and (self.current_char in "01234567_"):
                    if self.current_char != "_":
                        result += self.current_char
                        digits_found = True
                    self._advance()
            else:
                # Binary: 0-1 only
                while self.current_char and (self.current_char in "01_"):
                    if self.current_char != "_":
                        result += self.current_char
                        digits_found = True
                    self._advance()

            if not digits_found:
                return Token(
                    TokenType.error,
                    "No digits after " + result,
                    start_line,
                    start_column,
                )
            return Token(TokenType.integer, result, start_line, start_column)

        # Read digits, dots, underscores, and exponents
        while self.current_char and (
            self.current_char.is_ascii_digit()
            or self.current_char == "."
            or self.current_char == "_"
            or self.current_char == "e"
            or self.current_char == "E"
        ):
            if self.current_char == ".":
                is_float = True
                result += self.current_char
                self._advance()
            elif self.current_char == "e" or self.current_char == "E":
                is_float = True
                result += self.current_char
                self._advance()
                # Optional sign after exponent
                if self.current_char == "+" or self.current_char == "-":
                    result += self.current_char
                    self._advance()
            elif self.current_char == "_":
                # Skip underscores (TOML allows them as visual separators)
                self._advance()
            else:
                result += self.current_char
                self._advance()

        if is_float:
            return Token(TokenType.float, result, start_line, start_column)
        else:
            return Token(TokenType.integer, result, start_line, start_column)

    def _read_key(mut self) -> Token:
        """Read a key identifier."""
        var start_line = self.position.line
        var start_column = self.position.column
        var result = String("")

        while self.current_char and (
            self.current_char.is_ascii_digit()
            or self.current_char.isupper()
            or self.current_char.islower()
            or self.current_char == "_"
            or self.current_char == "-"
        ):
            result += self.current_char
            self._advance()

        return Token(TokenType.key, result, start_line, start_column)

    def next_token(mut self) -> Token:
        """Returns the next token from the source.

        Returns:
            The next `Token` from the source.
        """
        self._skip_whitespace()

        if not self.current_char:
            return Token(
                TokenType.eof, "", self.position.line, self.position.column
            )

        if self.current_char == COMMENT_START:
            self._skip_comment()
            return self.next_token()

        # Handle CRLF and LF newlines
        if self.current_char == "\r":
            # Check for CRLF
            if self._get_char(self.position.index + 1) == "\n":
                var token = Token(
                    TokenType.newline,
                    "\r\n",
                    self.position.line,
                    self.position.column,
                )
                self._advance()  # Skip \r
                self._advance()  # Skip \n
                return token^
            else:
                var token = Token(
                    TokenType.newline,
                    "\r",
                    self.position.line,
                    self.position.column,
                )
                self._advance()
                return token^
        elif self.current_char == "\n":
            var token = Token(
                TokenType.newline,
                "\n",
                self.position.line,
                self.position.column,
            )
            self._advance()
            return token^

        if self.current_char == "=":
            var token = Token(
                TokenType.equal, "=", self.position.line, self.position.column
            )
            self._advance()
            return token^

        if self.current_char == ",":
            var token = Token(
                TokenType.comma, ",", self.position.line, self.position.column
            )
            self._advance()
            return token^

        if self.current_char == ".":
            var token = Token(
                TokenType.dot, ".", self.position.line, self.position.column
            )
            self._advance()
            return token^

        if self.current_char == "[":
            # Check if next char is also [
            if self._get_char(self.position.index + 1) == "[":
                # This is an array of tables start
                var token = Token(
                    TokenType.array_of_tables_start,
                    "[[",
                    self.position.line,
                    self.position.column,
                )
                self._advance()  # Skip first [
                self._advance()  # Skip second [
                return token^
            else:
                # Regular table start
                var token = Token(
                    TokenType.table_start,
                    "[",
                    self.position.line,
                    self.position.column,
                )
                self._advance()
                return token^

        if self.current_char == "]":
            var token = Token(
                TokenType.array_end,
                "]",
                self.position.line,
                self.position.column,
            )
            self._advance()
            return token^

        if self.current_char == "{":
            var token = Token(
                TokenType.inline_table_start,
                "{",
                self.position.line,
                self.position.column,
            )
            self._advance()
            return token^

        if self.current_char == "}":
            var token = Token(
                TokenType.inline_table_end,
                "}",
                self.position.line,
                self.position.column,
            )
            self._advance()
            return token^

        if self.current_char == QUOTE or self.current_char == LITERAL_QUOTE:
            return self._read_string()

        # Handle sign prefixes: +42, -42, +3.14, -3.14, +inf, -inf, +nan, -nan
        if self.current_char == "+" or self.current_char == "-":
            var sign_char = self.current_char
            var next_ch = self._get_char(self.position.index + 1)
            if next_ch.is_ascii_digit():
                self._advance()  # skip the sign
                return self._read_number(sign_char)
            # +inf, -inf, +nan, -nan
            # Look further only past an ASCII character: the byte after the
            # start of a longer one is not a character boundary.
            if (
                next_ch == "i"
                and self._get_char(self.position.index + 2) == "n"
                and self._get_char(self.position.index + 3) == "f"
            ):
                var start_line = self.position.line
                var start_col = self.position.column
                self._advance()  # skip sign
                self._advance()  # skip i
                self._advance()  # skip n
                self._advance()  # skip f
                if sign_char == "-":
                    return Token(
                        TokenType.float,
                        "-inf",
                        start_line,
                        start_col,
                    )
                return Token(TokenType.float, "inf", start_line, start_col)
            if (
                next_ch == "n"
                and self._get_char(self.position.index + 2) == "a"
                and self._get_char(self.position.index + 3) == "n"
            ):
                var start_line = self.position.line
                var start_col = self.position.column
                self._advance()  # skip sign
                self._advance()  # skip n
                self._advance()  # skip a
                self._advance()  # skip n
                return Token(TokenType.float, "nan", start_line, start_col)

        if self.current_char.is_ascii_digit():
            return self._read_number()

        if (
            self.current_char.is_ascii_digit()
            or self.current_char.isupper()
            or self.current_char.islower()
            or self.current_char == "_"
        ):
            return self._read_key()

        # Unrecognized character
        var token = Token(
            TokenType.error,
            "Unexpected character: " + self.current_char,
            self.position.line,
            self.position.column,
        )
        self._advance()
        return token^

    def tokenize(mut self) -> List[Token]:
        """Tokenizes the entire source text.

        Returns:
            A list of all tokens from the source.
        """
        var tokens = List[Token]()
        var token = self.next_token()

        while token.type != TokenType.eof and token.type != TokenType.error:
            tokens.append(token^)
            token = self.next_token()

        # The last token is the EOF, or the error that stopped the tokenizer.
        tokens.append(token^)

        return tokens^
