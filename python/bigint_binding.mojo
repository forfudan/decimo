# ===----------------------------------------------------------------------=== #
# decimo-python: the `BigInt` type
#
# The aim is Python's own `int`: the same operators, the same results, the same
# exceptions. When both operands are a `BigInt` or an `int`, the answer is
# computed here. Everything else -- a `float`, a `Fraction`, a zero divisor, a
# negative shift -- goes to a function in `decimo/_bigint.py`, which asks
# Python's `int`. That way the result and the error are those of `int` by
# construction, and only the paths that matter for speed are written twice.
#
# `decimo_module.mojo` imports this file, never the other way round. An
# expression with a `Decimal` returns `NotImplemented` here, and the slot of
# `Decimal` then computes it.
# ===----------------------------------------------------------------------=== #

from std.ffi import _Global, c_int
from std.python import Python, PythonObject
from std.python._cpython import (
    Py_ssize_t,
    PyObjectPtr,
    PyType_Slot,
    PyTypeObject,
    PyTypeObjectPtr,
    _fn_ptr_as_opaque,
)
from std.python.bindings import (
    PyMojoObject,
    PythonModuleBuilder,
    lookup_py_type_object,
    raise_python_exception,
)
from std.python.python_object import _unsafe_alloc_init

from decimo.bigint.bigint import BigInt
from decimo.bigint.factorization import factor
from decimo.bigint.number_theory import (
    gcd,
    jacobi,
    lcm,
    mod_inverse,
    mod_pow,
    sqrt_mod,
)
from decimo.bigint.primality import is_prime, next_prime, prev_prime


# ===----------------------------------------------------------------------=== #
# State
# ===----------------------------------------------------------------------=== #


struct _BigIntState(Defaultable, Movable):
    """The type object and the Python functions this file calls, found once."""

    var type: PyTypeObjectPtr
    var operate: PythonObject
    """`operate(name, left, right)`: an operator on operands that are not two
    integers, or that `int` answers with an exception."""
    var compare: PythonObject
    """`compare(operation, left, right)`: the same for a comparison."""
    var construct: PythonObject
    """`construct(*args, **kwargs)`: what `int(*args, **kwargs)` gives."""
    var to_hex: PythonObject
    """An `int` as hexadecimal text."""
    var int: PythonObject
    """`builtins.int`."""

    def __init__(out self):
        self.type = PyTypeObjectPtr()
        self.operate = PythonObject(None)
        self.compare = PythonObject(None)
        self.construct = PythonObject(None)
        self.to_hex = PythonObject(None)
        self.int = PythonObject(None)


def _new_bigint_state() -> _BigIntState:
    return _BigIntState()


comptime _BIGINT_STATE = _Global["decimo_python_bigint", _new_bigint_state]


@always_inline
def _state() raises -> Pointer[_BigIntState, MutUntrackedOrigin]:
    return _BIGINT_STATE.get_or_create_ptr()


@always_inline
def bigint_type_ptr() raises -> PyTypeObjectPtr:
    """The type object of `BigInt`, found once and kept."""
    ref cell = _state()[]
    if not cell.type:
        cell.type = lookup_py_type_object[BigInt]()._obj_ptr.bitcast[
            PyTypeObject
        ]()
    return cell.type


def set_bigint_hooks(
    operate: PythonObject,
    compare: PythonObject,
    construct: PythonObject,
    to_hex: PythonObject,
) raises -> PythonObject:
    """Hands over the Python functions. Called once by `decimo/_bigint.py`."""
    ref cell = _state()[]
    cell.operate = operate
    cell.compare = compare
    cell.construct = construct
    cell.to_hex = to_hex
    cell.int = Python.import_module("builtins").int
    return PythonObject(None)


# ===----------------------------------------------------------------------=== #
# Conversion
# ===----------------------------------------------------------------------=== #


@always_inline
def bigint_of(object: PyObjectPtr) -> Pointer[BigInt, MutUntrackedOrigin]:
    """The value inside a `BigInt` object, without touching its reference
    count. Only call this after checking the type."""
    ref mojo_object = object.bitcast[PyMojoObject[BigInt]]().value()[]
    return Pointer(to=mojo_object.mojo_value).unsafe_origin_cast[
        MutUntrackedOrigin
    ]()


@always_inline
def new_bigint(var value: BigInt) raises -> PythonObject:
    """Wraps a result."""
    return _unsafe_alloc_init(bigint_type_ptr(), value^)


def int_to_bigint(object: PyObjectPtr) raises -> BigInt:
    """The value of a Python `int` of any size.

    A wide one goes through hexadecimal text. Decimal text takes quadratic time
    in CPython, and past 4300 digits CPython refuses to write it.

    Args:
        object: The `int`, or an instance of a subclass.

    Returns:
        The same number.
    """
    ref cpython = Python().cpython()
    var word = cpython.PyLong_AsSsize_t(object)
    if word != -1 or not cpython.PyErr_Occurred():
        return BigInt(Int(word))
    cpython.PyErr_Clear()
    var text = _state()[].to_hex(PythonObject(from_borrowed=object))
    var borrowed = cpython.PyUnicode_AsUTF8AndSize(text._obj_ptr)
    return BigInt.from_string(borrowed.value(), base=16)


def bigint_to_int(value: BigInt) raises -> PythonObject:
    """The Python `int` of the same value, of any size."""
    if value.bit_length() < 64:
        ref cpython = Python().cpython()
        return PythonObject(from_owned=cpython.PyLong_FromSsize_t(Int(value)))
    return _state()[].int(PythonObject(value.to_hex_string()), PythonObject(16))


@always_inline
def is_bigint(object: PyObjectPtr) raises -> Bool:
    """Whether an object is a `BigInt`."""
    return Python().cpython().Py_TYPE(object) == bigint_type_ptr()


def _operand(object: PyObjectPtr) raises -> Optional[BigInt]:
    """The value of a `BigInt` or an `int`, or `None` for anything else.

    An instance of a subclass of `int`, such as an `IntFlag`, is something
    else: it may have operators of its own, and Python's `int` asks them.
    """
    if is_bigint(object):
        return bigint_of(object)[].copy()
    var int_type = _state()[].int._obj_ptr.bitcast[PyTypeObject]()
    if Python().cpython().Py_TYPE(object) == int_type:
        return int_to_bigint(object)
    return None


def _argument(object: PythonObject) raises -> BigInt:
    """The argument of a function, which `_bigint.py` has made a `BigInt`."""
    if not is_bigint(object._obj_ptr):
        raise Error("the argument is not a BigInt")
    return bigint_of(object._obj_ptr)[].copy()


# ===----------------------------------------------------------------------=== #
# Operators
# ===----------------------------------------------------------------------=== #


def _ask_python(
    function: PythonObject,
    name: PythonObject,
    left: PyObjectPtr,
    right: PyObjectPtr,
) raises -> PyObjectPtr:
    """Calls one of the functions of `_bigint.py`.

    The pointer is returned as CPython gives it: a null one means the exception
    is already set, and a slot returns exactly that.
    """
    ref cpython = Python().cpython()
    var arguments = Python.tuple(
        name,
        PythonObject(from_borrowed=left),
        PythonObject(from_borrowed=right),
    )
    return cpython.PyObject_CallObject(function._obj_ptr, arguments._obj_ptr)


def _binary[
    operation: def(BigInt, BigInt) thin raises -> BigInt,
    name: StaticString,
    is_division: Bool = False,
](left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """The body of the operators whose result is an integer.

    Parameters:
        operation: What to do with two integers.
        name: The function in Python's `operator` for all other operands.
        is_division: Whether a zero on the right is an error.
    """
    try:
        if is_bigint(left) and is_bigint(right):
            ref x = bigint_of(left)[]
            ref y = bigint_of(right)[]
            comptime if is_division:
                if y.is_zero():
                    return _ask_python(
                        _state()[].operate, PythonObject(name), left, right
                    )
            return new_bigint(operation(x, y)).steal_data()

        var x = _operand(left)
        var y = _operand(right)
        if not x or not y or (is_division and y.value().is_zero()):
            return _ask_python(
                _state()[].operate, PythonObject(name), left, right
            )
        return new_bigint(operation(x.value(), y.value())).steal_data()
    except e:
        return raise_python_exception(e)


def _do_add(x: BigInt, y: BigInt) raises -> BigInt:
    return x + y


def _do_subtract(x: BigInt, y: BigInt) raises -> BigInt:
    return x - y


def _do_multiply(x: BigInt, y: BigInt) raises -> BigInt:
    return x * y


def _do_floor_divide(x: BigInt, y: BigInt) raises -> BigInt:
    return x // y


def _do_remainder(x: BigInt, y: BigInt) raises -> BigInt:
    return x % y


def _do_and(x: BigInt, y: BigInt) raises -> BigInt:
    return x & y


def _do_or(x: BigInt, y: BigInt) raises -> BigInt:
    return x | y


def _do_xor(x: BigInt, y: BigInt) raises -> BigInt:
    return x ^ y


def slot_add(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_add`."""
    return _binary[_do_add, "add"](left, right)


def slot_subtract(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_subtract`."""
    return _binary[_do_subtract, "sub"](left, right)


def slot_multiply(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_multiply`."""
    return _binary[_do_multiply, "mul"](left, right)


def slot_floor_divide(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_floor_divide`."""
    return _binary[_do_floor_divide, "floordiv", True](left, right)


def slot_remainder(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_remainder`."""
    return _binary[_do_remainder, "mod", True](left, right)


def slot_and(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_and`."""
    return _binary[_do_and, "and_"](left, right)


def slot_or(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_or`."""
    return _binary[_do_or, "or_"](left, right)


def slot_xor(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_xor`."""
    return _binary[_do_xor, "xor"](left, right)


def slot_true_divide(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_true_divide`. The `float` that `int` gives."""
    try:
        return _ask_python(
            _state()[].operate, PythonObject("truediv"), left, right
        )
    except e:
        return raise_python_exception(e)


def slot_divmod(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_divmod`."""
    try:
        var x = _operand(left)
        var y = _operand(right)
        if not x or not y or y.value().is_zero():
            return _ask_python(
                _state()[].operate, PythonObject("divmod"), left, right
            )
        var pair = x.value().__divmod__(y.value())
        return Python.tuple(
            new_bigint(pair[0].copy()), new_bigint(pair[1].copy())
        ).steal_data()
    except e:
        return raise_python_exception(e)


comptime _MOST_BITS = 1 << 38
"""Beyond this many bits a result is left to `int`, which raises a
`MemoryError` or an `OverflowError` where the allocation here would end the
process."""


def _shift[
    is_left: Bool
](left: PyObjectPtr, right: PyObjectPtr) raises -> PyObjectPtr:
    """The body of the two shifts."""
    var x = _operand(left)
    var y = _operand(right)
    if Bool(x) and Bool(y) and not y.value().is_negative():
        ref value = x.value()
        ref count = y.value()
        comptime if is_left:
            if value.is_zero():
                return new_bigint(BigInt(0)).steal_data()
            if count.bit_length() < 39:
                return new_bigint(value << Int(count)).steal_data()
        else:
            # A shift past the last bit leaves 0 or -1.
            var bits = value.bit_length()
            var places = bits if count > bits else Int(count)
            return new_bigint(value >> places).steal_data()
    var name = PythonObject("lshift" if is_left else "rshift")
    return _ask_python(_state()[].operate, name, left, right)


def slot_lshift(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_lshift`."""
    try:
        return _shift[True](left, right)
    except e:
        return raise_python_exception(e)


def slot_rshift(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_rshift`."""
    try:
        return _shift[False](left, right)
    except e:
        return raise_python_exception(e)


def slot_power(
    left: PyObjectPtr, right: PyObjectPtr, modulus: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_power`: `**`, and `pow()` with two or three arguments."""
    try:
        var x = _operand(left)
        var y = _operand(right)
        var wrapped_modulus = PythonObject(from_borrowed=modulus)
        if wrapped_modulus is PythonObject(None):
            if Bool(x) and Bool(y) and not y.value().is_negative():
                ref base = x.value()
                ref exponent = y.value()
                if exponent.is_zero() or base.is_one():
                    return new_bigint(BigInt(1)).steal_data()
                if base.is_zero():
                    return new_bigint(BigInt(0)).steal_data()
                if base.bit_length() == 1:
                    # -1: the exponent can be of any size.
                    var is_even = (exponent & BigInt(1)).is_zero()
                    return new_bigint(BigInt(1 if is_even else -1)).steal_data()
                # `power()` takes exponents below 10^9.
                if (
                    exponent.bit_length() < 30
                    and Int(exponent) < 1_000_000_000
                    and Int(exponent) <= _MOST_BITS // base.bit_length()
                ):
                    return new_bigint(base.power(Int(exponent))).steal_data()
            return _ask_python(
                _state()[].operate, PythonObject("pow"), left, right
            )

        var m = _operand(modulus)
        if (
            Bool(x)
            and Bool(y)
            and Bool(m)
            and m.value().is_positive()
            and not y.value().is_negative()
        ):
            return new_bigint(
                mod_pow(x.value(), y.value(), m.value())
            ).steal_data()
        ref cpython = Python().cpython()
        var arguments = Python.tuple(
            PythonObject("pow"),
            PythonObject(from_borrowed=left),
            PythonObject(from_borrowed=right),
            wrapped_modulus,
        )
        return cpython.PyObject_CallObject(
            _state()[].operate._obj_ptr, arguments._obj_ptr
        )
    except e:
        return raise_python_exception(e)


def slot_negative(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_negative`."""
    try:
        return new_bigint(-bigint_of(py_self)[]).steal_data()
    except e:
        return raise_python_exception(e)


def slot_positive(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_positive`."""
    try:
        return new_bigint(bigint_of(py_self)[].copy()).steal_data()
    except e:
        return raise_python_exception(e)


def slot_absolute(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_absolute`."""
    try:
        return new_bigint(abs(bigint_of(py_self)[])).steal_data()
    except e:
        return raise_python_exception(e)


def slot_invert(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_invert`."""
    try:
        return new_bigint(~bigint_of(py_self)[]).steal_data()
    except e:
        return raise_python_exception(e)


def slot_bool(py_self: PyObjectPtr) abi("C") -> c_int:
    """`nb_bool`."""
    return c_int(0 if bigint_of(py_self)[].is_zero() else 1)


def slot_int(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_int` and `nb_index`."""
    try:
        return bigint_to_int(bigint_of(py_self)[]).steal_data()
    except e:
        return raise_python_exception(e)


def slot_float(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_float`. `int` rounds it, or raises if it is too large."""
    try:
        var value = bigint_to_int(bigint_of(py_self)[])
        return Python().cpython().PyNumber_Float(value._obj_ptr)
    except e:
        return raise_python_exception(e)


def slot_str(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`tp_str`."""
    try:
        return PythonObject(bigint_of(py_self)[].to_string()).steal_data()
    except e:
        return raise_python_exception(e)


def slot_hash(py_self: PyObjectPtr) abi("C") -> Py_ssize_t:
    """`tp_hash`: the hash of the `int` of the same value.

    CPython takes the magnitude modulo `2^61 - 1`, and `2^64` is 8 there.
    """
    ref value = bigint_of(py_self)[]
    var modulus = UInt128((1 << 61) - 1)
    var residue = UInt128(0)
    for i in range(len(value.words) - 1, -1, -1):
        residue = (residue * 8 + UInt128(value.words[i])) % modulus
    var result = Int(residue)
    if value.sign:
        result = -result
    # -1 is reserved by CPython to mean "an error happened".
    return Py_ssize_t(-2 if result == -1 else result)


def slot_richcompare(
    left: PyObjectPtr, right: PyObjectPtr, operation: c_int
) abi("C") -> PyObjectPtr:
    """`tp_richcompare`: all six comparisons."""
    try:
        var order: Int8
        if is_bigint(left) and is_bigint(right):
            order = bigint_of(left)[].compare(bigint_of(right)[])
        else:
            var x = _operand(left)
            var y = _operand(right)
            if not x or not y:
                return _ask_python(
                    _state()[].compare,
                    PythonObject(Int(operation)),
                    left,
                    right,
                )
            order = x.value().compare(y.value())
        # The order of CPython's `Py_LT`, `Py_LE`, `Py_EQ`, `Py_NE`, `Py_GT`
        # and `Py_GE`.
        var which = Int(operation)
        var answer: Bool
        if which == 0:
            answer = order < 0
        elif which == 1:
            answer = order <= 0
        elif which == 2:
            answer = order == 0
        elif which == 3:
            answer = order != 0
        elif which == 4:
            answer = order > 0
        else:
            answer = order >= 0
        return PythonObject(answer).steal_data()
    except e:
        return raise_python_exception(e)


# ===----------------------------------------------------------------------=== #
# Construction
# ===----------------------------------------------------------------------=== #


def slot_new(
    type: PyObjectPtr, arguments: PyObjectPtr, keywords: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`tp_new`: `BigInt()`, `BigInt(x)` and `BigInt(text, base)`.

    One `int`, `BigInt` or text of digits is read here. The rest is left to
    `construct()`, which gives the `int` or raises what `int()` raises.
    """
    try:
        ref cpython = Python().cpython()
        if not keywords:
            var wrapped = PythonObject(from_borrowed=arguments)
            if len(wrapped) == 1:
                var argument = wrapped[0]
                var value = _operand(argument._obj_ptr)
                if value:
                    return new_bigint(value.take()).steal_data()
                var text = cpython.PyUnicode_AsUTF8AndSize(argument._obj_ptr)
                if text:
                    try:
                        return new_bigint(
                            BigInt.from_string(text.value(), base=10)
                        ).steal_data()
                    except:
                        pass
                else:
                    cpython.PyErr_Clear()
        var result = cpython.PyObject_Call(
            _state()[].construct._obj_ptr, arguments, keywords
        )
        if not result:
            return result
        var owned = PythonObject(from_owned=result)
        var value = _operand(owned._obj_ptr)
        return new_bigint(value.take()).steal_data()
    except e:
        return raise_python_exception(e)


def slot_init(
    py_self: PyObjectPtr, arguments: PyObjectPtr, keywords: PyObjectPtr
) abi("C") -> c_int:
    """`tp_init`: nothing is left to do after `tp_new`."""
    return c_int(0)


# ===----------------------------------------------------------------------=== #
# Functions. `decimo/_bigint.py` checks the arguments, turns them into
# `BigInt` objects, and has the docstrings.
# ===----------------------------------------------------------------------=== #


def bigint_from_text(
    text: PythonObject, base: PythonObject
) raises -> PythonObject:
    """The number written in a base, or `None` if it does not read."""
    ref cpython = Python().cpython()
    var borrowed = cpython.PyUnicode_AsUTF8AndSize(text._obj_ptr)
    if not borrowed:
        # Half of a surrogate pair, which UTF-8 cannot write.
        cpython.PyErr_Clear()
        return PythonObject(None)
    try:
        return new_bigint(
            BigInt.from_string(borrowed.value(), base=Int(py=base))
        )
    except:
        return PythonObject(None)


def bigint_repr(py_self: PythonObject) raises -> PythonObject:
    """`BigInt(123)`."""
    return PythonObject(
        "BigInt(" + bigint_of(py_self._obj_ptr)[].to_string() + ")"
    )


def bigint_bit_length(py_self: PythonObject) raises -> PythonObject:
    """The number of bits of the magnitude."""
    return PythonObject(bigint_of(py_self._obj_ptr)[].bit_length())


def bigint_bit_count(py_self: PythonObject) raises -> PythonObject:
    """The number of ones in the magnitude."""
    return PythonObject(bigint_of(py_self._obj_ptr)[].bit_count())


def bigint_isqrt(x: PythonObject) raises -> PythonObject:
    """The integer square root."""
    return new_bigint(_argument(x).isqrt())


def bigint_factorial(x: PythonObject) raises -> PythonObject:
    """The factorial."""
    return new_bigint(_argument(x).factorial())


def bigint_gcd(x: PythonObject, y: PythonObject) raises -> PythonObject:
    """The greatest common divisor."""
    return new_bigint(gcd(_argument(x), _argument(y)))


def bigint_lcm(x: PythonObject, y: PythonObject) raises -> PythonObject:
    """The least common multiple."""
    return new_bigint(lcm(_argument(x), _argument(y)))


def bigint_is_prime(x: PythonObject) raises -> PythonObject:
    """Whether it is prime."""
    return PythonObject(is_prime(_argument(x)))


def bigint_next_prime(x: PythonObject) raises -> PythonObject:
    """The smallest prime above."""
    return new_bigint(next_prime(_argument(x)))


def bigint_prev_prime(x: PythonObject) raises -> PythonObject:
    """The largest prime below."""
    return new_bigint(prev_prime(_argument(x)))


def bigint_jacobi(x: PythonObject, y: PythonObject) raises -> PythonObject:
    """The Jacobi symbol."""
    return PythonObject(jacobi(_argument(x), _argument(y)))


def bigint_mod_inverse(x: PythonObject, m: PythonObject) raises -> PythonObject:
    """The inverse modulo `m`."""
    return new_bigint(mod_inverse(_argument(x), _argument(m)))


def bigint_sqrt_mod(x: PythonObject, p: PythonObject) raises -> PythonObject:
    """A square root modulo a prime, or `None`."""
    var root = sqrt_mod(_argument(x), _argument(p))
    if not root:
        return PythonObject(None)
    return new_bigint(root.take())


def bigint_factor(x: PythonObject, budget: PythonObject) raises -> PythonObject:
    """The primes, their powers and what is left, as three parts."""
    var result = factor(_argument(x), Int(py=budget))
    var primes = Python.list()
    var powers = Python.list()
    for i in range(len(result.primes)):
        primes.append(new_bigint(result.primes[i].copy()))
        powers.append(PythonObject(result.powers[i]))
    return Python.tuple(primes, powers, new_bigint(result.cofactor.copy()))


def bigint_random_bits(bits: PythonObject) raises -> PythonObject:
    """A random number of at most this many bits."""
    return new_bigint(BigInt.random_bits(Int(py=bits)))


def bigint_random_below(bound: PythonObject) raises -> PythonObject:
    """A random number below a bound."""
    return new_bigint(BigInt.random_below(_argument(bound)))


# ===----------------------------------------------------------------------=== #
# Registration
# ===----------------------------------------------------------------------=== #

# The numbers of the slots, from CPython's `typeslots.h`.
comptime _NB_ABSOLUTE = 6
comptime _NB_ADD = 7
comptime _NB_AND = 8
comptime _NB_BOOL = 9
comptime _NB_DIVMOD = 10
comptime _NB_FLOAT = 11
comptime _NB_FLOOR_DIVIDE = 12
comptime _NB_INDEX = 13
comptime _NB_INT = 26
comptime _NB_INVERT = 27
comptime _NB_LSHIFT = 28
comptime _NB_MULTIPLY = 29
comptime _NB_NEGATIVE = 30
comptime _NB_OR = 31
comptime _NB_POSITIVE = 32
comptime _NB_POWER = 33
comptime _NB_REMAINDER = 34
comptime _NB_RSHIFT = 35
comptime _NB_SUBTRACT = 36
comptime _NB_TRUE_DIVIDE = 37
comptime _NB_XOR = 38
comptime _TP_HASH = 59
comptime _TP_INIT = 60
comptime _TP_NEW = 65
comptime _TP_RICHCOMPARE = 67
comptime _TP_STR = 70


def register_bigint(mut m: PythonModuleBuilder) raises:
    """Adds the type and its functions to the module.

    Args:
        m: The module being built.
    """
    m.def_function[set_bigint_hooks]("_set_bigint_hooks")
    m.def_function[bigint_from_text]("_bigint_from_text")
    m.def_function[bigint_isqrt]("_bigint_isqrt")
    m.def_function[bigint_factorial]("_bigint_factorial")
    m.def_function[bigint_gcd]("_bigint_gcd")
    m.def_function[bigint_lcm]("_bigint_lcm")
    m.def_function[bigint_is_prime]("_bigint_is_prime")
    m.def_function[bigint_next_prime]("_bigint_next_prime")
    m.def_function[bigint_prev_prime]("_bigint_prev_prime")
    m.def_function[bigint_jacobi]("_bigint_jacobi")
    m.def_function[bigint_mod_inverse]("_bigint_mod_inverse")
    m.def_function[bigint_sqrt_mod]("_bigint_sqrt_mod")
    m.def_function[bigint_factor]("_bigint_factor")
    m.def_function[bigint_random_bits]("_bigint_random_bits")
    m.def_function[bigint_random_below]("_bigint_random_below")

    ref builder = m.add_type[BigInt]("BigInt")
    builder._insert_slot(
        PyType_Slot(c_int(_NB_ABSOLUTE), _fn_ptr_as_opaque(slot_absolute))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_ADD), _fn_ptr_as_opaque(slot_add))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_AND), _fn_ptr_as_opaque(slot_and))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_BOOL), _fn_ptr_as_opaque(slot_bool))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_DIVMOD), _fn_ptr_as_opaque(slot_divmod))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_FLOAT), _fn_ptr_as_opaque(slot_float))
    )
    builder._insert_slot(
        PyType_Slot(
            c_int(_NB_FLOOR_DIVIDE), _fn_ptr_as_opaque(slot_floor_divide)
        )
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_INDEX), _fn_ptr_as_opaque(slot_int))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_INT), _fn_ptr_as_opaque(slot_int))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_INVERT), _fn_ptr_as_opaque(slot_invert))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_LSHIFT), _fn_ptr_as_opaque(slot_lshift))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_MULTIPLY), _fn_ptr_as_opaque(slot_multiply))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_NEGATIVE), _fn_ptr_as_opaque(slot_negative))
    )
    builder._insert_slot(PyType_Slot(c_int(_NB_OR), _fn_ptr_as_opaque(slot_or)))
    builder._insert_slot(
        PyType_Slot(c_int(_NB_POSITIVE), _fn_ptr_as_opaque(slot_positive))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_POWER), _fn_ptr_as_opaque(slot_power))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_REMAINDER), _fn_ptr_as_opaque(slot_remainder))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_RSHIFT), _fn_ptr_as_opaque(slot_rshift))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_SUBTRACT), _fn_ptr_as_opaque(slot_subtract))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_TRUE_DIVIDE), _fn_ptr_as_opaque(slot_true_divide))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_NB_XOR), _fn_ptr_as_opaque(slot_xor))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_TP_HASH), _fn_ptr_as_opaque(slot_hash))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_TP_INIT), _fn_ptr_as_opaque(slot_init))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_TP_NEW), _fn_ptr_as_opaque(slot_new))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_TP_RICHCOMPARE), _fn_ptr_as_opaque(slot_richcompare))
    )
    builder._insert_slot(
        PyType_Slot(c_int(_TP_STR), _fn_ptr_as_opaque(slot_str))
    )
    _ = (
        builder.def_method[bigint_repr]("_repr")
        .def_method[bigint_bit_length]("_bit_length")
        .def_method[bigint_bit_count]("_bit_count")
    )
