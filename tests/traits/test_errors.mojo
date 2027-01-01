"""
Tests for the error type and its kinds.

An `Error` holds only text, so the kind of an error that went through a function
with a plain `raises` is read back from that text. These tests check that what
is read is what was raised, and that no other text is taken for an error of
Decimo.
"""

from std.sys import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from decimo import BaseError, BInt, Decimal, Decimal128, ErrorKind, Numeric
from decimo.errors import (
    IndexError,
    KeyError,
    OverflowError,
    RuntimeError,
    TypeError,
    ValueError,
    ZeroDivisionError,
)


def _check(error: BaseError, kind: ErrorKind, name: String) raises:
    """The kind, the name in the text, and the way through an `Error`."""
    assert_true(error.kind == kind, name)
    assert_true(name in String(error), name)
    var back = BaseError(Error(error))
    assert_true(back.kind == kind, name + " read back")
    assert_equal(back.message, error.message)
    assert_equal(back.file(), error.file())
    assert_equal(back.line(), error.line())
    assert_equal(back.function(), error.function())
    assert_equal(String(back), String(error))


def _check_parts(error: BaseError) raises:
    """Every function that builds an error passes on all it is given."""
    assert_equal(error.message, "m")
    assert_equal(error.function(), "f()")
    assert_equal(error.previous_error().value(), "cause")


def test_every_function_keeps_its_arguments() raises:
    var cause = Error("cause")
    _check_parts(ValueError("m", function="f()", previous_error=cause))
    _check_parts(OverflowError("m", function="f()", previous_error=cause))
    _check_parts(ZeroDivisionError("m", function="f()", previous_error=cause))
    _check_parts(IndexError("m", function="f()", previous_error=cause))
    _check_parts(KeyError("m", function="f()", previous_error=cause))
    _check_parts(TypeError("m", function="f()", previous_error=cause))
    _check_parts(RuntimeError("m", function="f()", previous_error=cause))


def test_an_error_built_by_hand_keeps_its_kind() raises:
    _check(BaseError(.value, "m"), .value, "ValueError")
    _check(BaseError(.index, "m", function="f()"), .index, "IndexError")


def test_every_kind_survives_a_plain_raises() raises:
    _check(ValueError("m", function="f()"), .value, "ValueError")
    _check(OverflowError("m", function="f()"), .overflow, "OverflowError")
    _check(ZeroDivisionError("m"), .zero_division, "ZeroDivisionError")
    _check(IndexError("m", function="f()"), .index, "IndexError")
    _check(KeyError("m", function="f()"), .key, "KeyError")
    _check(TypeError("m", function="f()"), .type, "TypeError")
    _check(RuntimeError("m"), .runtime, "RuntimeError")


def test_the_place_is_the_line_of_the_raise() raises:
    var first = ValueError("m")
    var second = ValueError("m")
    assert_equal(second.line(), first.line() + 1)
    assert_true(first.file().startswith("./tests/"))
    assert_equal(first.function(), "")
    assert_equal(ValueError("m", function="f()").function(), "f()")


def test_awkward_messages_are_read_back() raises:
    var traceback = (
        'Traceback (most recent call last):\n  File "x", line 1, in f'
    )
    var messages: List[String] = [
        "",
        "  spaces  ",
        "two\nlines",
        "a: b: c",
        "ends with a line\n",
        "é 中文 🙂",
        traceback + "\nKeyError: inner",
        "colours \x1b[31mred\x1b[0m",
        "half an escape \x1b[2J",
        String(KeyError("inner", function="g()")),
    ]
    for message in messages:
        _check(ValueError(message, function="f()"), .value, "ValueError")
        _check(ValueError(message), .value, "ValueError")
    _check(ValueError("m", function="f\nKeyError: x"), .value, "ValueError")
    _check(
        ValueError("m", function="f\x1b[0m\n\x1b[1m\x1b[31m"),
        .value,
        "ValueError",
    )


def test_a_cause_is_kept() raises:
    var inner = ZeroDivisionError("inner", function="f()")
    var outer = ValueError("outer", function="g()", previous_error=inner)
    _check(outer, .value, "ValueError")
    assert_equal(outer.previous_error().value(), String(inner))
    assert_equal(
        BaseError(Error(outer)).previous_error().value(), String(inner)
    )
    assert_false(Bool(inner.previous_error()))
    # A plain `Error` may be the cause as well.
    var other = ValueError("outer", previous_error=Error("own"))
    assert_equal(other.previous_error().value(), "own")
    _check(other, .value, "ValueError")


def test_other_text_is_not_an_error_of_decimo() raises:
    var error = String(ValueError("m", function="f()"))
    var texts: List[String] = [
        "",
        "own",
        "ValueError: own",
        (
            'Traceback (most recent call last):\n  File "a.py", line 1, in'
            " f\nValueError: m"
        ),
        "while loading: " + error,
        error + "more",
        error.replace("ValueError", "OtherError"),
        error.replace("line \x1b[32m", "line \x1b[32mx"),
    ]
    for text in texts:
        var read = BaseError(Error(text))
        assert_true(read.kind == .other, text)
        assert_equal(read.message, text)
        assert_equal(String(read), text)
        assert_equal(read.file(), "")
        assert_equal(read.line(), 0)


def test_an_error_is_as_small_as_a_plain_one() raises:
    """A larger one slows down every call that succeeds."""
    assert_true(size_of[BaseError]() <= size_of[Error]())


def _raise_through_a_plain_function() raises:
    _ = Decimal(1) / Decimal(0)


def _square_root(x: Decimal) raises BaseError -> Decimal:
    return x.sqrt()


def _reciprocal[T: Numeric](x: T) raises T.Failure -> T:
    return T.one() / x


def _price(prices: Dict[String, String]) raises BaseError -> Decimal:
    return Decimal(prices["coffee"])


def _contents(path: String) raises BaseError -> String:
    var file = open(path, "r")
    return file.read()


def _call(f: def(Decimal) thin raises -> Decimal, x: Decimal) raises -> Decimal:
    return f(x)


def _kinds_without_a_conversion() -> List[ErrorKind]:
    """The clauses have no type, so this compiles only with typed errors."""
    var kinds = List[ErrorKind]()
    try:
        _ = _square_root(Decimal(-1))
    except e:
        kinds.append(e.kind)
    try:
        _ = _reciprocal(Decimal(0))
    except e:
        kinds.append(e.kind)
    return kinds^


def test_a_typed_function_keeps_the_kind() raises:
    var kinds = _kinds_without_a_conversion()
    assert_equal(len(kinds), 2)
    assert_true(kinds[0] == .value)
    assert_true(kinds[1] == .zero_division)


def test_errors_of_the_standard_library() raises:
    var prices: Dict[String, String] = {"tea": "2.50"}
    try:
        _ = _price(prices)
        assert_true(False, "Dict")
    except BaseError as e:
        assert_true(e.kind == .key, e.message)
        assert_true(e.file().endswith("test_errors.mojo"), e.file())
    try:
        _ = prices["coffee"]
        assert_true(False, "Dict")
    except BaseError as e:
        assert_true(e.kind == .key, e.message)
    try:
        _ = _contents("no/such/file")
        assert_true(False, "open")
    except BaseError as e:
        assert_true(e.kind == .other, e.message)
        assert_true("no/such/file" in e.message, e.message)


def _wrapped_lookup(prices: Dict[String, String]) raises BaseError:
    try:
        _ = prices["coffee"]
    except e:
        raise ValueError("no price", previous_error=e)


def _wrapped_open() raises BaseError:
    try:
        _ = open("no/such/file", "r")
    except e:
        raise ValueError("no file", previous_error=e)


def _from_scalar() -> Optional[ErrorKind]:
    try:
        _ = Decimal128(UInt128(2) ** 100)
    except e:
        return e.kind
    return None


def test_errors_of_the_standard_library_as_a_cause() raises:
    try:
        _wrapped_lookup(Dict[String, String]())
        assert_true(False, "Dict")
    except e:
        var known = BaseError(e)
        assert_equal(known.message, "no price")
        assert_true("KeyError" in known.previous_error().value())
    try:
        _wrapped_open()
        assert_true(False, "open")
    except e:
        assert_true("no/such/file" in BaseError(e).previous_error().value())
    assert_true(_from_scalar().value() == .overflow)


def test_a_function_as_an_argument() raises:
    assert_equal(String(_call(lambda x: x.sqrt(), Decimal(16))), "4")
    try:
        _ = _call(lambda x: x.sqrt(), Decimal(-1))
        assert_true(False, "sqrt")
    except BaseError as e:
        assert_true(e.kind == .value, e.message)


def test_the_kinds_of_the_library() raises:
    try:
        _raise_through_a_plain_function()
    except BaseError as e:
        assert_true(e.kind == .zero_division)

    var kinds: List[ErrorKind] = []
    try:
        _ = Decimal("abc")
    except BaseError as e:
        kinds.append(e.kind)
    try:
        _ = Decimal("1E+2000000000000000000") * Decimal(
            "1E+2000000000000000000"
        )
    except BaseError as e:
        kinds.append(e.kind)
    try:
        _ = BInt(1) // BInt(0)
    except BaseError as e:
        kinds.append(e.kind)
        assert_true("See the above" not in e.message)
    try:
        _ = Int(Decimal("1E+30"))
    except BaseError as e:
        kinds.append(e.kind)
    for text in ["9223372036854775808", "-9223372036854775809"]:
        try:
            _ = Int(Decimal(text))
            assert_true(False, text)
        except BaseError as e:
            assert_true(e.kind == .overflow, text)
    assert_equal(Int(Decimal("9223372036854775807.9")), Int.max)
    assert_equal(Int(Decimal("-9223372036854775808.9")), Int.min)
    for places in [Int.max, Int.max - 1, 29]:
        try:
            _ = Decimal128("1.5").round(places)
            assert_true(False, String(places))
        except BaseError as e:
            assert_true(e.kind == .overflow, e.message)
    assert_true(Decimal128("1.5").round(Int.min).is_zero())
    for text in ["", "--1", "1e1e1", "1_", "1.2.3", "12x4"]:
        try:
            _ = Decimal128(text)
            assert_true(False, text)
        except BaseError as e:
            assert_true(e.kind == .value, text)
            assert_true(e.message.startswith('"' + text + '"'), e.message)
    try:
        _ = Decimal128.MAX().round(-1)
        assert_true(False, "MAX")
    except BaseError as e:
        assert_true(e.kind == .overflow, e.message)
    try:
        _ = Decimal128("0.5").round(29)
        assert_true(False, "29 places")
    except BaseError as e:
        assert_true(e.kind == .overflow, e.message)
    try:
        _ = BInt("12x4")
        assert_true(False, "12x4")
    except BaseError as e:
        assert_true('"12x4"' in e.message, e.message)
    try:
        _ = Decimal128("1E+100")
    except BaseError as e:
        kinds.append(e.kind)
    try:
        _ = Decimal(0).cot(precision=20)
    except BaseError as e:
        kinds.append(e.kind)
    try:
        _ = Decimal128(0).cot()
    except BaseError as e:
        kinds.append(e.kind)
    try:
        _ = BInt("1E+99999999999999999999")
    except BaseError as e:
        kinds.append(e.kind)
    var expected: List[ErrorKind] = [
        ErrorKind.value,
        ErrorKind.overflow,
        ErrorKind.zero_division,
        ErrorKind.overflow,
        ErrorKind.overflow,
        ErrorKind.zero_division,
        ErrorKind.zero_division,
        ErrorKind.overflow,
    ]
    assert_equal(len(kinds), len(expected))
    for i in range(len(expected)):
        assert_true(kinds[i] == expected[i], String(i))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
