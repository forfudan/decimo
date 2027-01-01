"""Tests for the TOML parser: keys, tables, arrays, strings, and numbers."""

from std import testing

from decimo.errors import BaseError
from decimo.toml import TOMLValueType, parse_file, parse_string


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()


# ---------------------------------------------------------------------------
# 1. Basic key-value pairs
# ---------------------------------------------------------------------------
def test_basic_key_value() raises:
    var doc = parse_string(
        """
title = "TOML Example"
count = 42
pi = 3.14
enabled = true
"""
    )
    assert_true(doc.get("title").as_string() == "TOML Example", "basic string")
    assert_true(doc.get("count").as_int() == 42, "basic int")
    assert_true(doc.get("enabled").as_bool() == True, "basic bool")


# ---------------------------------------------------------------------------
# 2. Standard tables
# ---------------------------------------------------------------------------
def test_table() raises:
    var doc = parse_string(
        """
[server]
host = "localhost"
port = 1018
"""
    )
    var srv = doc.get_table("server")
    assert_true(srv["host"].as_string() == "localhost", "table host")
    assert_true(srv["port"].as_int() == 1018, "table port")


# ---------------------------------------------------------------------------
# 3. Simple array
# ---------------------------------------------------------------------------
def test_array() raises:
    var doc = parse_string(
        """
colors = ["red", "green", "blue"]
numbers = [1, 2, 3]
"""
    )
    var colors = doc.get("colors").as_array()
    assert_true(len(colors) == 3, "array len")
    assert_true(colors[0].as_string() == "red", "array[0]")
    assert_true(colors[2].as_string() == "blue", "array[2]")


# ---------------------------------------------------------------------------
# 4. Multiline array with trailing comma & comments
# ---------------------------------------------------------------------------
def test_multiline_array() raises:
    var doc = parse_string(
        """
fruits = [
    "apple",
    "banana",
    "orange",
]
"""
    )
    var fruits = doc.get("fruits").as_array()
    assert_true(len(fruits) == 3, "multiline array len")
    assert_true(fruits[1].as_string() == "banana", "multiline array[1]")


# ---------------------------------------------------------------------------
# 5. Dotted keys
# ---------------------------------------------------------------------------
def test_dotted_keys() raises:
    var doc = parse_string(
        """
fruit.name = "apple"
fruit.color = "red"
fruit.size.width = 10
fruit.size.height = 20
"""
    )
    var fruit_val = doc.get("fruit")
    assert_true(fruit_val.is_table(), "dotted key creates table")
    var fruit = fruit_val.as_table()
    assert_true(fruit["name"].as_string() == "apple", "dotted key name")
    assert_true(fruit["color"].as_string() == "red", "dotted key color")

    var size = fruit["size"].as_table()
    assert_true(size["width"].as_int() == 10, "dotted key nested width")
    assert_true(size["height"].as_int() == 20, "dotted key nested height")


# ---------------------------------------------------------------------------
# 6. Dotted table headers
# ---------------------------------------------------------------------------
def test_dotted_table_headers() raises:
    var doc = parse_string(
        """
[a.b.c]
key = "value"
"""
    )
    var a = doc.get("a")
    assert_true(a.is_table(), "dotted header a is table")
    ref b = a.as_table()["b"]
    assert_true(b.is_table(), "dotted header b is table")
    ref c = b.as_table()["c"]
    assert_true(c.is_table(), "dotted header c is table")
    assert_true(c.as_table()["key"].as_string() == "value", "dotted header val")


# ---------------------------------------------------------------------------
# 7. Quoted keys
# ---------------------------------------------------------------------------
def test_quoted_keys() raises:
    var doc = parse_string(
        """
"my key" = "value1"
'bare-literal' = "value2"
"""
    )
    assert_true(doc.get("my key").as_string() == "value1", "quoted key")


# ---------------------------------------------------------------------------
# 8. Inline tables
# ---------------------------------------------------------------------------
def test_inline_table() raises:
    var doc = parse_string(
        """
point = {x = 1, y = 2}
"""
    )
    var pt = doc.get("point")
    assert_true(pt.is_table(), "inline table is table")
    var t = pt.as_table()
    assert_true(t["x"].as_int() == 1, "inline table x")
    assert_true(t["y"].as_int() == 2, "inline table y")


# ---------------------------------------------------------------------------
# 9. Nested inline tables
# ---------------------------------------------------------------------------
def test_inline_table_nested() raises:
    var doc = parse_string(
        """
animal = {type.name = "cat"}
"""
    )
    var animal = doc.get("animal").as_table()
    var type_tbl = animal["type"].as_table()
    assert_true(type_tbl["name"].as_string() == "cat", "nested inline table")


# ---------------------------------------------------------------------------
# 10. Array of tables
# ---------------------------------------------------------------------------
def test_array_of_tables() raises:
    var doc = parse_string(
        """
[[products]]
name = "Hammer"
sku = 738594937

[[products]]
name = "Nail"
sku = 284758393
"""
    )
    var products = doc.get_array_of_tables("products")
    assert_true(len(products) == 2, "AoT length")
    assert_true(products[0]["name"].as_string() == "Hammer", "AoT[0] name")
    assert_true(products[1]["name"].as_string() == "Nail", "AoT[1] name")


# ---------------------------------------------------------------------------
# 11. Array of tables with dotted header
# ---------------------------------------------------------------------------
def test_array_of_tables_dotted() raises:
    var doc = parse_string(
        """
[[fruits]]
name = "apple"

[[fruits]]
name = "banana"
"""
    )
    var fruits = doc.get_array_of_tables("fruits")
    assert_true(len(fruits) == 2, "dotted AoT len")
    assert_true(fruits[0]["name"].as_string() == "apple", "dotted AoT[0]")
    assert_true(fruits[1]["name"].as_string() == "banana", "dotted AoT[1]")


# ---------------------------------------------------------------------------
# 12. Unicode escape sequences
# ---------------------------------------------------------------------------
def test_unicode_escapes() raises:
    var doc = parse_string(
        """
smile = "\\u0041"
"""
    )
    # \u0041 = 'A'
    assert_true(doc.get("smile").as_string() == "A", "unicode \\u0041 = A")


def test_escapes_outside_unicode_raise() raises:
    """An escape that is not a Unicode scalar value raises: past `0x10FFFF`,
    or a surrogate. It used to abort the process in `chr()`."""
    var ok = parse_string('a = "\\U0010FFFF\\uD7FF\\uE000"')
    assert_true(
        ok.get("a").as_string() == chr(0x10FFFF) + chr(0xD7FF) + chr(0xE000),
        "the edges of the valid range",
    )
    var bad: List[String] = [
        'a = "\\U00110000"',
        'a = "\\uD800"',
        'a = "\\uDFFF"',
        'a = """\\U7FFFFFFF"""',
    ]
    for text in bad:
        var caught = False
        try:
            _ = parse_string(text)
        except e:
            caught = True
            assert_true(
                "Unicode scalar value" in String(e), "the message: " + String(e)
            )
        assert_true(caught, text + " should raise")


def test_tokenizer_errors_raise() raises:
    """A string the tokenizer cannot read raises, rather than ending the
    document there."""
    var bad: List[String] = [
        'a = 1\nk = "unterminated\nb = 2',
        'a = 1\nk = "x\ny"\nb = 2',
    ]
    for text in bad:
        var caught = False
        try:
            _ = parse_string(text)
        except e:
            caught = True
            assert_true("line 2" in String(e), "the line: " + String(e))
        assert_true(caught, text + " should raise")


def test_a_zero_at_the_end_of_the_input() raises:
    """A document may end in `0` with no newline. The missing next character
    was read as a base prefix, so the value was lost."""
    for text in ["a = 0", "a = -0", "a = +0", "b = 1\r\na = 0"]:
        var doc = parse_string(text)
        assert_true("a" in doc.root, text + ": the key")
        assert_true(doc.get("a").type == TOMLValueType.INTEGER, text)
        assert_true(doc.get("a").as_int() == 0, text)
    var caught = False
    try:
        _ = parse_string("a = 0x")
    except e:
        caught = True
        assert_true("No digits after 0x" in String(e), String(e))
    assert_true(caught, "a prefix with no digits should raise")


def test_quotes_before_a_closing_delimiter() raises:
    """One or two quotes may stand right before the closing delimiter of a
    multi-line string."""
    var doc = parse_string(
        'a = """x""""\nb = """x"""""\nc = \'\'\'x\'\'\'\'\nd = """"""\ne = 1'
    )
    assert_true(doc.get("a").as_string() == 'x"', "one quote")
    assert_true(doc.get("b").as_string() == 'x""', "two quotes")
    assert_true(doc.get("c").as_string() == "x'", "one literal quote")
    assert_true(doc.get("d").as_string() == "", "an empty string")
    assert_true(doc.get("e").as_int() == 1, "the next line")


def test_a_sign_before_a_wide_character_raises() raises:
    """A sign before a character of more than one byte raises. Looking past
    that character aborted the process."""
    for text in ["a = +é", "a = -é\n", "a = +漢"]:
        var caught = False
        try:
            _ = parse_string(text)
        except e:
            caught = True
        assert_true(caught, text + " should raise")


# ---------------------------------------------------------------------------
# 13. Integer bases: hex, octal, binary
# ---------------------------------------------------------------------------
def test_integer_bases() raises:
    var doc = parse_string(
        """
hex = 0xDEADBEEF
oct = 0o755
bin = 0b11010110
dec = 1_000_000
"""
    )
    assert_true(doc.get("hex").as_int() == 0xDEADBEEF, "hex int")
    assert_true(doc.get("oct").as_int() == 0o755, "octal int")
    assert_true(doc.get("bin").as_int() == 0b11010110, "binary int")
    assert_true(doc.get("dec").as_int() == 1000000, "underscore int")


# ---------------------------------------------------------------------------
# 14. Special float values (inf, nan)
# ---------------------------------------------------------------------------
def test_special_floats() raises:
    var doc = parse_string(
        """
pos_inf = inf
neg_inf = -inf
not_a_number = nan
"""
    )
    assert_true(doc.get("pos_inf").as_float() == Float64.max, "inf")
    assert_true(doc.get("neg_inf").as_float() == -Float64.max, "-inf")


# ---------------------------------------------------------------------------
# 15. Multiline basic strings
# ---------------------------------------------------------------------------
def test_multiline_strings() raises:
    var src = String('[test]\nml = """line1\nline2\nline3"""\n')
    var doc = parse_string(src)
    var tbl = doc.get_table("test")
    var ml = tbl["ml"].as_string()
    # The multiline string should contain the newlines
    assert_true(ml.byte_length() > 0, "multiline string not empty")


# ---------------------------------------------------------------------------
# 16. Nested tables via dotted keys + standard tables
# ---------------------------------------------------------------------------
def test_nested_tables_via_dotted() raises:
    var doc = parse_string(
        """
[server]
host = "localhost"

[server.database]
name = "books_of_yuhao"
port = 1314
"""
    )
    var server = doc.get("server").as_table()
    assert_true(server["host"].as_string() == "localhost", "server.host")
    var db = server["database"].as_table()
    assert_true(
        db["name"].as_string() == "books_of_yuhao", "server.database.name"
    )
    assert_true(db["port"].as_int() == 1314, "server.database.port")


# ---------------------------------------------------------------------------
# 17. Duplicate key detection
# ---------------------------------------------------------------------------
def test_duplicate_key_detection() raises:
    var caught = False
    try:
        _ = parse_string(
            """
name = "first"
name = "second"
"""
        )
    except e:
        caught = True
    assert_true(caught, "duplicate key should raise")


# ---------------------------------------------------------------------------
# 18. Mixed features
# ---------------------------------------------------------------------------
def test_an_integer_that_does_not_fit() raises:
    try:
        _ = parse_string("a = 1\nb = 99999999999999999999\n")
        testing.assert_true(False, "the integer does not fit in an Int")
    except BaseError as e:
        testing.assert_true(e.kind == .overflow, e.message)
        testing.assert_true("at line 2, column 5" in e.message, e.message)


def test_mixed_features() raises:
    var doc = parse_string(
        """
title = "Mixed Test"

[database]
server = "192.168.1.1"
ports = [8001, 8001, 8002]
connection_max = 5000
enabled = true

[database.credentials]
username = "admin"
password = "secret"

[[servers]]
name = "alpha"
ip = "10.0.0.1"
role = "frontend"

[[servers]]
name = "beta"
ip = "10.0.0.2"
role = "backend"
"""
    )
    assert_true(doc.get("title").as_string() == "Mixed Test", "mixed title")

    var db = doc.get("database").as_table()
    assert_true(db["server"].as_string() == "192.168.1.1", "mixed db server")
    assert_true(db["connection_max"].as_int() == 5000, "mixed db conn_max")

    var cred = db["credentials"].as_table()
    assert_true(cred["username"].as_string() == "admin", "mixed db cred user")

    var servers = doc.get_array_of_tables("servers")
    assert_true(len(servers) == 2, "mixed servers len")
    assert_true(servers[0]["name"].as_string() == "alpha", "mixed server[0]")
    assert_true(servers[1]["role"].as_string() == "backend", "mixed server[1]")


# ---------------------------------------------------------------------------
# 19. The repository's own pixi.toml
# ---------------------------------------------------------------------------
def test_our_pixi_toml() raises:
    var doc = parse_file("pixi.toml")
    var ws = doc.get_table("workspace")
    assert_true(len(ws) > 0, "pixi.toml workspace table non-empty")
    assert_true(ws["name"].as_string() == "decimo", "pixi.toml name")
    var tasks = doc.get_table("tasks")
    assert_true(len(tasks) > 0, "pixi.toml tasks table non-empty")


# ---------------------------------------------------------------------------
# 20. The types of values
# ---------------------------------------------------------------------------
def test_value_types() raises:
    """Each type has its own value, name and alias in capital letters."""
    var types: List[TOMLValueType] = [
        .null,
        .string,
        .integer,
        .float,
        .boolean,
        .array,
        .table,
    ]
    var aliases: List[TOMLValueType] = [
        TOMLValueType.NULL,
        TOMLValueType.STRING,
        TOMLValueType.INTEGER,
        TOMLValueType.FLOAT,
        TOMLValueType.BOOLEAN,
        TOMLValueType.ARRAY,
        TOMLValueType.TABLE,
    ]
    var names: List[String] = [
        "NULL",
        "STRING",
        "INTEGER",
        "FLOAT",
        "BOOLEAN",
        "ARRAY",
        "TABLE",
    ]
    for i in range(len(types)):
        testing.assert_equal(types[i].to_string(), names[i])
        for j in range(len(types)):
            assert_true((types[i] == aliases[j]) == (i == j), names[i])

    var doc = parse_string(
        's = "x"\ni = 1\nf = 1.5\nb = true\na = [1]\n[t]\nx = 1\n'
    )
    var keys: List[String] = ["", "s", "i", "f", "b", "a", "t"]
    for i in range(1, len(keys)):
        testing.assert_equal(doc.get(keys[i]).type.to_string(), names[i])


# ---------------------------------------------------------------------------
def assert_true(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("ASSERTION FAILED: " + msg)
