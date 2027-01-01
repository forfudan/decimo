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
A TOML parser for Mojo, implementing the core TOML v1.0 specification.

Supports:
- All basic types: strings, integers, floats, booleans
- Inline tables: {key = "value", port = 8080}
- Dotted keys: a.b.c = "value" → nested tables
- Dotted table headers: [a.b.c] → nested tables
- Quoted keys: "my key" = "value"
- Array of tables: [[section]]
- Multiline arrays with comments and trailing commas
- Unicode escape sequences: \\uXXXX, \\UXXXXXXXX
- Duplicate key detection
"""

from std.collections import Dict

from decimo.errors import BaseError, OverflowError, ValueError
from decimo.str import shortened

from .tokenizer import Token, Tokenizer, TokenType


struct TOMLValue(Copyable, Deinitable, Movable):
    """Represents a value in the TOML document."""

    var type: TOMLValueType
    """The value's TOML type."""
    var string_value: String
    """The string content when type is `STRING`."""
    var int_value: Int
    """The integer content when type is `INTEGER`."""
    var float_value: Float64
    """The float content when type is `FLOAT`."""
    var bool_value: Bool
    """The boolean content when type is `BOOLEAN`."""
    var array_values: List[Self]
    """The array elements when type is `ARRAY`."""
    var table_values: Dict[String, Self]
    """The key-value pairs when type is `TABLE`."""

    def __init__(out self):
        """Initialize an empty TOML value."""
        self.type = TOMLValueType.null
        self.string_value = ""
        self.int_value = 0
        self.float_value = 0.0
        self.bool_value = False
        self.array_values = List[Self]()
        self.table_values = Dict[String, Self]()

    def __init__(out self, string_value: String):
        """Initialize a string TOML value.

        Args:
            string_value: The string content.
        """
        self.type = TOMLValueType.string
        self.string_value = string_value
        self.int_value = 0
        self.float_value = 0.0
        self.bool_value = False
        self.array_values = List[TOMLValue]()
        self.table_values = Dict[String, TOMLValue]()

    def __init__(out self, int_value: Int):
        """Initialize an integer TOML value.

        Args:
            int_value: The integer content.
        """
        self.type = TOMLValueType.integer
        self.string_value = ""
        self.int_value = int_value
        self.float_value = 0.0
        self.bool_value = False
        self.array_values = List[TOMLValue]()
        self.table_values = Dict[String, TOMLValue]()

    def __init__(out self, float_value: Float64):
        """Initialize a float TOML value.

        Args:
            float_value: The float content.
        """
        self.type = TOMLValueType.float
        self.string_value = ""
        self.int_value = 0
        self.float_value = float_value
        self.bool_value = False
        self.array_values = List[TOMLValue]()
        self.table_values = Dict[String, TOMLValue]()

    def __init__(out self, bool_value: Bool):
        """Initialize a boolean TOML value.

        Args:
            bool_value: The boolean content.
        """
        self.type = TOMLValueType.boolean
        self.string_value = ""
        self.int_value = 0
        self.float_value = 0.0
        self.bool_value = bool_value
        self.array_values = List[TOMLValue]()
        self.table_values = Dict[String, TOMLValue]()

    def __init__(out self, *, copy: Self):
        """Creates a copy of an existing `TOMLValue`.

        Args:
            copy: The instance to copy from.
        """
        self.type = copy.type
        self.string_value = copy.string_value
        self.int_value = copy.int_value
        self.float_value = copy.float_value
        self.bool_value = copy.bool_value
        self.array_values = copy.array_values.copy()
        self.table_values = copy.table_values.copy()

    def __deinit__(deinit self):
        """Destructor to clean up resources."""
        self.array_values.clear()
        self.table_values.clear()

    def is_table(self) -> Bool:
        """Checks if this value is a table.

        Returns:
            `True` if this value is a table, `False` otherwise.
        """
        return self.type == TOMLValueType.table

    def is_array(self) -> Bool:
        """Checks if this value is an array.

        Returns:
            `True` if this value is an array, `False` otherwise.
        """
        return self.type == TOMLValueType.array

    def as_string(self) -> String:
        """Converts the value to a string representation.

        Returns:
            The value as a string, or an empty string for unsupported types.
        """
        if self.type == TOMLValueType.string:
            return self.string_value
        elif self.type == TOMLValueType.integer:
            return String(self.int_value)
        elif self.type == TOMLValueType.float:
            return String(self.float_value)
        elif self.type == TOMLValueType.boolean:
            return "true" if self.bool_value else "false"
        else:
            return ""

    def as_int(self) -> Int:
        """Returns the value as an integer.

        Returns:
            The integer value, or `0` if the type is not `INTEGER`.
        """
        if self.type == TOMLValueType.integer:
            return self.int_value
        else:
            return 0

    def as_float(self) -> Float64:
        """Returns the value as a float.

        Returns:
            The float value, or `0.0` if the type is not numeric.
        """
        if self.type == TOMLValueType.float:
            return self.float_value
        elif self.type == TOMLValueType.integer:
            return Float64(self.int_value)
        else:
            return 0.0

    def as_bool(self) -> Bool:
        """Returns the value as a boolean.

        Returns:
            The boolean value, or `False` if the type is not `BOOLEAN`.
        """
        if self.type == TOMLValueType.boolean:
            return self.bool_value
        else:
            return False

    def as_table(self) -> Dict[String, TOMLValue]:
        """Returns the value as a table dictionary.

        Returns:
            A copy of the table's key-value pairs, or an empty dictionary.
        """
        if self.type == TOMLValueType.table:
            return self.table_values.copy()
        return Dict[String, TOMLValue]()

    def as_array(self) -> List[TOMLValue]:
        """Returns the value as an array.

        Returns:
            A copy of the array elements, or an empty list.
        """
        if self.type == TOMLValueType.array:
            return self.array_values.copy()
        return List[TOMLValue]()


enum TOMLValueType(Copyable, Equatable, ImplicitlyCopyable, Movable):
    """Types of values in TOML."""

    case null
    """Uninitialized or empty values."""
    case string
    """String values."""
    case integer
    """Integer values."""
    case float
    """Floating-point values."""
    case boolean
    """Boolean values."""
    case array
    """Array values."""
    case table
    """Table values."""

    comptime NULL = Self.null
    """Uninitialized or empty values."""
    comptime STRING = Self.string
    """String values."""
    comptime INTEGER = Self.integer
    """Integer values."""
    comptime FLOAT = Self.float
    """Floating-point values."""
    comptime BOOLEAN = Self.boolean
    """Boolean values."""
    comptime ARRAY = Self.array
    """Array values."""
    comptime TABLE = Self.table
    """Table values."""

    def to_string(self) -> String:
        """Returns the name of this type in capital letters.

        Returns:
            A string such as `"STRING"` or `"INTEGER"`.
        """
        match self:
            case .null:
                return "NULL"
            case .string:
                return "STRING"
            case .integer:
                return "INTEGER"
            case .float:
                return "FLOAT"
            case .boolean:
                return "BOOLEAN"
            case .array:
                return "ARRAY"
            case .table:
                return "TABLE"


struct TOMLDocument(Copyable, Movable):
    """Represents a parsed TOML document."""

    var root: Dict[String, TOMLValue]
    """The top-level key-value pairs."""

    def __init__(out self):
        """Initializes the instance."""
        self.root = Dict[String, TOMLValue]()

    def get(self, key: String) raises BaseError -> TOMLValue:
        """Retrieves a value from the document by key.

        Args:
            key: The key to look up.

        Returns:
            The value for `key`, or an empty `TOMLValue` if not found.

        Raises:
            BaseError: Propagated from the underlying dictionary operations.
                Missing keys are handled gracefully and do not raise.
        """
        if key in self.root:
            return self.root[key].copy()
        return TOMLValue()

    def get_table(
        self, table_name: String
    ) raises BaseError -> Dict[String, TOMLValue]:
        """Retrieves a table from the document by name.

        Args:
            table_name: The name of the table to retrieve.

        Returns:
            A copy of the table's key-value pairs, or an empty dictionary.

        Raises:
            BaseError: Propagated from the underlying dictionary operations.
                Missing tables are handled gracefully and do not raise.
        """
        if (
            table_name in self.root
            and self.root[table_name].type == TOMLValueType.table
        ):
            return self.root[table_name].table_values.copy()
        return Dict[String, TOMLValue]()

    def get_array(self, key: String) raises BaseError -> List[TOMLValue]:
        """Retrieves an array from the document by key.

        Args:
            key: The key of the array to retrieve.

        Returns:
            A copy of the array elements, or an empty list.

        Raises:
            BaseError: Propagated from the underlying dictionary operations.
                Missing keys are handled gracefully and do not raise.
        """
        if key in self.root and self.root[key].type == TOMLValueType.array:
            return self.root[key].array_values.copy()
        return List[TOMLValue]()

    def get_array_of_tables(
        self, key: String
    ) raises BaseError -> List[Dict[String, TOMLValue]]:
        """Retrieves an array of tables from the document by key.

        Args:
            key: The key of the array of tables to retrieve.

        Returns:
            A list of table dictionaries, or an empty list.

        Raises:
            BaseError: Propagated from the underlying dictionary operations.
                Missing keys are handled gracefully and do not raise.
        """
        var result = List[Dict[String, TOMLValue]]()

        if key in self.root:
            var value = self.root[key].copy()
            if value.type == TOMLValueType.array:
                for table_value in value.array_values:
                    if table_value.type == TOMLValueType.table:
                        result.append(table_value.table_values.copy())

        return result^


# ---------------------------------------------------------------------------
# Helper: create a TOMLValue wrapping a Dict as a TABLE
# ---------------------------------------------------------------------------
def _make_table(var d: Dict[String, TOMLValue]) -> TOMLValue:
    var v = TOMLValue()
    v.type = TOMLValueType.table
    v.table_values = d^
    return v^


# ---------------------------------------------------------------------------
# Helper: set a value at a nested path inside a table dict, creating
# intermediate tables as needed.  Detects duplicate keys.
# path = ["a", "b"] and key = "c" means root["a"]["b"]["c"] = value
# ---------------------------------------------------------------------------
def _set_value(
    mut root: Dict[String, TOMLValue],
    path: List[String],
    key: String,
    var value: TOMLValue,
) raises BaseError:
    """Set a key-value pair at the given table path inside root.

    Navigates through `path` (creating intermediate tables as needed),
    then sets `key = value` in the target table.  Raises on duplicate
    non-table keys.

    Raises:
        ValueError: If a duplicate key is found or a key exists but is not a table.
    """
    if len(path) == 0:
        # Set directly in root
        if key in root:
            # Both existing and new are tables → merge
            if (
                root[key].type == TOMLValueType.table
                and value.type == TOMLValueType.table
            ):
                var existing = root[key].table_values.copy()
                for entry in value.table_values.items():
                    if entry.key in existing:
                        raise ValueError(
                            message="Duplicate key: " + key + "." + entry.key,
                            function="parse()",
                        )
                    existing[entry.key] = entry.value.copy()
                root[key] = _make_table(existing^)
                return
            raise ValueError(
                message="Duplicate key: " + key, function="parse()"
            )
        root[key] = value^
        return

    # Navigate / create intermediate tables
    var first = path[0]
    if first not in root:
        root[first] = _make_table(Dict[String, TOMLValue]())
    elif root[first].type != TOMLValueType.table:
        # If it's an array-of-tables, we add to the last element
        if root[first].type == TOMLValueType.array:
            var arr = root[first].array_values.copy()
            if len(arr) > 0:
                var last_tbl = arr[len(arr) - 1].table_values.copy()
                var remaining = List[String]()
                for i in range(1, len(path)):
                    remaining.append(path[i])
                _set_value(last_tbl, remaining, key, value^)
                arr[len(arr) - 1] = _make_table(last_tbl^)
                root[first].array_values = arr^
                return
        raise ValueError(
            message="Key exists but is not a table: " + first,
            function="parse()",
        )

    var table = root[first].table_values.copy()
    var remaining = List[String]()
    for i in range(1, len(path)):
        remaining.append(path[i])
    _set_value(table, remaining, key, value^)
    root[first] = _make_table(table^)


# ---------------------------------------------------------------------------
# Helper: ensure a table path exists and return a mutable reference-path
# For [a.b.c], ensure root["a"]["b"]["c"] exists as a table.
# ---------------------------------------------------------------------------
def _ensure_table_path(
    mut root: Dict[String, TOMLValue], path: List[String]
) raises BaseError:
    """Ensure all tables along `path` exist in `root`.

    Raises:
        ValueError: If a key exists but is not a table.
    """
    if len(path) == 0:
        return

    var first = path[0]
    if first not in root:
        root[first] = _make_table(Dict[String, TOMLValue]())
    elif root[first].type == TOMLValueType.array:
        # For array-of-tables: navigate into the last element
        var arr = root[first].array_values.copy()
        if len(arr) > 0:
            var last_tbl = arr[len(arr) - 1].table_values.copy()
            var remaining = List[String]()
            for i in range(1, len(path)):
                remaining.append(path[i])
            _ensure_table_path(last_tbl, remaining)
            arr[len(arr) - 1] = _make_table(last_tbl^)
            root[first].array_values = arr^
            return
    elif root[first].type != TOMLValueType.table:
        raise ValueError(
            message="Key exists but is not a table: " + first,
            function="parse()",
        )

    if len(path) > 1:
        var table = root[first].table_values.copy()
        var remaining = List[String]()
        for i in range(1, len(path)):
            remaining.append(path[i])
        _ensure_table_path(table, remaining)
        root[first] = _make_table(table^)


# ---------------------------------------------------------------------------
# Helper: for [[a.b.c]], ensure path and append a new empty table to the
# array at the final key.
# ---------------------------------------------------------------------------
def _append_array_of_tables(
    mut root: Dict[String, TOMLValue], path: List[String]
) raises BaseError:
    """Append a new empty table to the array-of-tables at `path`.

    Raises:
        ValueError: If the path is empty or a key cannot be redefined as array of tables.
    """
    if len(path) == 0:
        raise ValueError(
            message="Array of tables path cannot be empty",
            function="parse()",
        )

    if len(path) == 1:
        var key = path[0]
        if key not in root:
            # Create new array with one empty table
            var arr_val = TOMLValue()
            arr_val.type = TOMLValueType.array
            arr_val.array_values = List[TOMLValue]()
            arr_val.array_values.append(_make_table(Dict[String, TOMLValue]()))
            root[key] = arr_val^
        elif root[key].type == TOMLValueType.array:
            root[key].array_values.append(
                _make_table(Dict[String, TOMLValue]())
            )
        else:
            raise ValueError(
                message="Cannot redefine as array of tables: " + key,
                function="parse()",
            )
        return

    # Multi-part path: navigate to the parent, then handle the last key
    var first = path[0]
    if first not in root:
        root[first] = _make_table(Dict[String, TOMLValue]())

    if root[first].type == TOMLValueType.table:
        var table = root[first].table_values.copy()
        var remaining = List[String]()
        for i in range(1, len(path)):
            remaining.append(path[i])
        _append_array_of_tables(table, remaining)
        root[first] = _make_table(table^)
    elif root[first].type == TOMLValueType.array:
        # Navigate into last element of the array
        var arr = root[first].array_values.copy()
        if len(arr) > 0:
            var last_tbl = arr[len(arr) - 1].table_values.copy()
            var remaining = List[String]()
            for i in range(1, len(path)):
                remaining.append(path[i])
            _append_array_of_tables(last_tbl, remaining)
            arr[len(arr) - 1] = _make_table(last_tbl^)
            root[first].array_values = arr^
    else:
        raise ValueError(
            message="Key exists but is not a table or array: " + first,
            function="parse()",
        )


struct TOMLParser:
    """Parses TOML source text into a TOMLDocument."""

    var tokens: List[Token]
    """The list of tokens to parse."""
    var pos: Int
    """The current position in the token list."""

    def __init__(out self, source: String):
        """Creates a new `TOMLParser` from a TOML source string.

        Args:
            source: The TOML source string to parse.
        """
        var tokenizer = Tokenizer(source)
        self.tokens = tokenizer.tokenize()
        self.pos = 0

    def __init__(out self, tokens: List[Token]):
        """Creates a new `TOMLParser` from a pre-tokenized token list.

        Args:
            tokens: The pre-tokenized token list.
        """
        self.tokens = tokens.copy()
        self.pos = 0

    # ---- token helpers ---------------------------------------------------

    def _tok(self) -> Token:
        """Get current token."""
        if self.pos < len(self.tokens):
            return self.tokens[self.pos].copy()
        return Token(TokenType.eof, "", 0, 0)

    def _advance(mut self):
        """Move to next token."""
        self.pos += 1

    def _skip_newlines(mut self):
        """Skip NEWLINE tokens."""
        while self._tok().type == TokenType.newline:
            self._advance()

    def _skip_ws(mut self):
        """Skip NEWLINE and COMMA tokens (for arrays)."""
        while (
            self._tok().type == TokenType.newline
            or self._tok().type == TokenType.comma
        ):
            self._advance()

    def _is_key_token(self) -> Bool:
        """Check if current token can be a key (KEY or STRING)."""
        return (
            self._tok().type == TokenType.key
            or self._tok().type == TokenType.string
        )

    # ---- key parsing (supports dotted and quoted keys) -------------------

    def _parse_key_path(mut self) raises BaseError -> List[String]:
        """Parse a dotted key path like a.b."c d".e.

        Returns a list of key parts.  Accepts both KEY and STRING tokens
        as key components.

        Raises:
            ValueError: If a key token is expected but not found.
        """
        var parts = List[String]()

        if not self._is_key_token():
            raise ValueError(message="Expected key", function="parse()")

        parts.append(self._tok().value)
        self._advance()

        # Continue while we see DOT followed by another key
        while self._tok().type == TokenType.dot:
            self._advance()  # skip dot
            if not self._is_key_token():
                raise ValueError(
                    message="Expected key after dot", function="parse()"
                )
            parts.append(self._tok().value)
            self._advance()

        return parts^

    # ---- value parsing ---------------------------------------------------

    def _parse_integer(self, token: Token) raises BaseError -> TOMLValue:
        """Parse an integer token, handling hex/octal/binary prefixes."""
        ref val_str = token.value
        if val_str.byte_length() > 2:
            var prefix = String(val_str[byte=:2])
            if prefix == "0x" or prefix == "0X":
                var hex_str = String(val_str[byte=2:])
                var result: Int = 0
                for i in range(hex_str.byte_length()):
                    var ch = String(hex_str[byte=i])
                    result *= 16
                    if ch >= "0" and ch <= "9":
                        result += ord(ch) - ord("0")
                    elif ch >= "a" and ch <= "f":
                        result += ord(ch) - ord("a") + 10
                    elif ch >= "A" and ch <= "F":
                        result += ord(ch) - ord("A") + 10
                return TOMLValue(result)
            elif prefix == "0o" or prefix == "0O":
                var oct_str = String(val_str[byte=2:])
                var result: Int = 0
                for i in range(oct_str.byte_length()):
                    result = result * 8 + (
                        ord(String(oct_str[byte=i])) - ord("0")
                    )
                return TOMLValue(result)
            elif prefix == "0b" or prefix == "0B":
                var bin_str = String(val_str[byte=2:])
                var result: Int = 0
                for i in range(bin_str.byte_length()):
                    result = result * 2 + (
                        ord(String(bin_str[byte=i])) - ord("0")
                    )
                return TOMLValue(result)
        try:
            return TOMLValue(atol(val_str))
        except:
            raise OverflowError(
                message=String(
                    "The integer ",
                    shortened(val_str),
                    " does not fit in an Int at line ",
                    token.line,
                    ", column ",
                    token.column,
                ),
                function="parse()",
            )

    def _parse_float(self, val_str: String) raises BaseError -> TOMLValue:
        """Parse a float string, handling inf/nan."""
        if val_str == "inf" or val_str == "+inf":
            return TOMLValue(Float64.max)
        elif val_str == "-inf":
            return TOMLValue(-Float64.max)
        elif val_str == "nan" or val_str == "+nan" or val_str == "-nan":
            return TOMLValue(atof("nan"))
        return TOMLValue(atof(val_str))

    def _parse_value(mut self) raises BaseError -> TOMLValue:
        """Parse a TOML value."""
        var token = self._tok()
        self._advance()

        if token.type == TokenType.string:
            return TOMLValue(token.value)

        elif token.type == TokenType.integer:
            return self._parse_integer(token)

        elif token.type == TokenType.float:
            return self._parse_float(token.value)

        elif token.type == TokenType.key:
            if token.value == "true":
                return TOMLValue(True)
            elif token.value == "false":
                return TOMLValue(False)
            elif token.value == "inf":
                return TOMLValue(Float64.max)
            elif token.value == "nan":
                return TOMLValue(atof("nan"))
            # Bare key used as a value — treat as string
            return TOMLValue(token.value)

        elif token.type == TokenType.array_start:
            return self._parse_array()

        elif token.type == TokenType.table_start:
            # In value context, [ is an array start (tokenizer emits
            # TABLE_START for all [ tokens; the parser provides context)
            return self._parse_array()

        elif token.type == TokenType.inline_table_start:
            return self._parse_inline_table()

        # Default
        return TOMLValue()

    # ---- arrays (with newline/comment support) ---------------------------

    def _parse_array(mut self) raises BaseError -> TOMLValue:
        """Parse an array value (opening [ already consumed)."""
        var elements = List[TOMLValue]()

        self._skip_newlines()

        while (
            self._tok().type != TokenType.array_end
            and self._tok().type != TokenType.eof
        ):
            elements.append(self._parse_value())
            self._skip_newlines()

            # Skip comma (optional trailing comma allowed)
            if self._tok().type == TokenType.comma:
                self._advance()
                self._skip_newlines()

        # Skip closing ]
        if self._tok().type == TokenType.array_end:
            self._advance()

        var result = TOMLValue()
        result.type = TOMLValueType.array
        result.array_values = elements^
        return result^

    # ---- inline tables ---------------------------------------------------

    def _parse_inline_table(mut self) raises BaseError -> TOMLValue:
        """Parse an inline table { key = value, ... } (opening { consumed).

        Raises:
            ValueError: If a syntax error or duplicate key is found.
        """
        var table = Dict[String, TOMLValue]()

        if self._tok().type == TokenType.inline_table_end:
            self._advance()
            return _make_table(table^)

        while True:
            # Parse key (may be dotted)
            var key_parts = self._parse_key_path()

            # Expect equals
            if self._tok().type != TokenType.equal:
                raise ValueError(
                    message="Expected '=' in inline table",
                    function="parse()",
                )
            self._advance()

            # Parse value
            var value = self._parse_value()

            # Set value at potentially nested path
            if len(key_parts) == 1:
                if key_parts[0] in table:
                    raise ValueError(
                        message="Duplicate key in inline table: "
                        + key_parts[0],
                        function="TOMLParser._parse_inline_table()",
                    )
                table[key_parts[0]] = value^
            else:
                # Dotted key: build nested structure
                var last_key = key_parts[len(key_parts) - 1]
                var path = List[String]()
                for i in range(len(key_parts) - 1):
                    path.append(key_parts[i])
                _set_value(table, path, last_key, value^)

            # Check what's next
            if self._tok().type == TokenType.comma:
                self._advance()
            elif self._tok().type == TokenType.inline_table_end:
                self._advance()
                break
            else:
                raise ValueError(
                    message="Expected ',' or '}' in inline table",
                    function="parse()",
                )

        return _make_table(table^)

    # ---- table header parsing --------------------------------------------

    def _parse_table_header(mut self) raises BaseError -> List[String]:
        """Parse [a.b.c] and return the path.  Opening [ already consumed.

        Raises:
            ValueError: If the closing ']' is missing.
        """
        var path = self._parse_key_path()

        # Expect closing ]
        if self._tok().type == TokenType.array_end:
            self._advance()
        else:
            raise ValueError(
                message="Expected ']' after table header",
                function="parse()",
            )

        return path^

    def _parse_array_of_tables_header(
        mut self,
    ) raises BaseError -> List[String]:
        """Parse [[a.b.c]] and return the path.  Opening [[ already consumed.

        Raises:
            ValueError: If the closing ']]' is missing.
        """
        var path = self._parse_key_path()

        # Expect closing ]]
        if self._tok().type == TokenType.array_end:
            self._advance()
        else:
            raise ValueError(
                message="Expected ']]' after array of tables header",
                function="parse()",
            )
        if self._tok().type == TokenType.array_end:
            self._advance()
        else:
            raise ValueError(
                message="Expected ']]' after array of tables header",
                function="parse()",
            )

        return path^

    # ---- main parse loop -------------------------------------------------

    def parse(mut self) raises BaseError -> TOMLDocument:
        """Parses the tokens into a `TOMLDocument`.

        Returns:
            The parsed `TOMLDocument`.

        Raises:
            BaseError: If the token stream is malformed (e.g., duplicate keys or
                invalid table headers), or the tokenizer stopped at an
                error, such as an unterminated string.
        """
        var count = len(self.tokens)
        if count > 0 and self.tokens[count - 1].type == TokenType.error:
            ref error = self.tokens[count - 1]
            raise ValueError(
                message=String(
                    error.value,
                    " at line ",
                    error.line,
                    ", column ",
                    error.column,
                ),
                function="parse()",
            )
        var document = TOMLDocument()
        var current_path = List[String]()
        var is_array_of_tables = False

        while self.pos < len(self.tokens):
            var token = self._tok()

            if token.type == TokenType.newline:
                self._advance()
                continue

            elif token.type == TokenType.eof:
                break

            elif token.type == TokenType.table_start:
                # [table.path]
                self._advance()  # skip [
                current_path = self._parse_table_header()
                is_array_of_tables = False
                _ensure_table_path(document.root, current_path)
                self._skip_newlines()

            elif token.type == TokenType.array_of_tables_start:
                # [[array.of.tables]]
                self._advance()  # skip [[
                current_path = self._parse_array_of_tables_header()
                is_array_of_tables = True
                _append_array_of_tables(document.root, current_path)
                self._skip_newlines()

            elif self._is_key_token():
                # Key-value pair (may have dotted key)
                var key_parts = self._parse_key_path()

                # Expect =
                if self._tok().type != TokenType.equal:
                    self._advance()
                    continue
                self._advance()  # skip =

                var value = self._parse_value()

                # Build the full path: current_path + key_parts[:-1]
                var last_key = key_parts[len(key_parts) - 1]
                var full_path = List[String]()
                for p in current_path:
                    full_path.append(p)
                for i in range(len(key_parts) - 1):
                    full_path.append(key_parts[i])

                if is_array_of_tables:
                    # We need to set inside the last element of the array
                    _set_value(document.root, full_path, last_key, value^)
                else:
                    _set_value(document.root, full_path, last_key, value^)

                self._skip_newlines()

            else:
                # Unknown token — skip
                self._advance()

        return document^


def parse_string(input: String) raises BaseError -> TOMLDocument:
    """Parses a TOML string into a document.

    Args:
        input: The TOML-formatted string to parse.

    Returns:
        The parsed `TOMLDocument`.

    Raises:
        BaseError: If the text is not valid TOML that the parser recognizes:
            an unterminated string, a newline in a single-line string, an
            escape that is not a Unicode scalar value, a malformed value,
            a duplicate key, or unsupported syntax.
    """
    var parser = TOMLParser(input)
    return parser.parse()


def parse_file(file_path: String) raises BaseError -> TOMLDocument:
    """Parses a TOML file into a document.

    Args:
        file_path: The path to the TOML file.

    Returns:
        The parsed `TOMLDocument`.

    Raises:
        BaseError: If the file cannot be opened or read, or propagated from
            the underlying tokenizer/parser when an invalid construct is
            explicitly detected.
    """

    var content: String
    with open(file_path, "r") as file:
        content = file.read()

    return parse_string(content)
