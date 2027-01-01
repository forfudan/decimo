# ===----------------------------------------------------------------------=== #
# decimo-python
# Mojo bindings for Python, exposing the BigDecimal type as `decimo.Decimal`.
#
# The aim is a drop-in replacement for `decimal.Decimal`: the same names, the
# same coercion rules, the same results. Anything this module cannot yet do,
# it should refuse rather than answer differently.
#
# I followed the official guide for writing a Mojo module for Python:
# https://docs.modular.com/mojo/manual/python/mojo-from-python
#
# Two things about the cost of a call from Python (measured 20260826, add of
# two 9-digit values, in nanoseconds):
#
#   call into Mojo and back        25
#   two `downcast_value_ptr`       44
#   the BigDecimal addition        47
#   wrapping the result            28
#
# The type check was the surprise: it cost as much as the addition. CPython
# already guarantees that `py_self` is an instance of the bound type before it
# ever reaches us, so `py_self` uses `unchecked_downcast_value_ptr`. The right
# operand is not guaranteed, so it is compared against the type of `py_self`
# first, which is about half the price of the checked downcast, and anything
# that is not a decimal goes down the conversion path instead.
# ===----------------------------------------------------------------------=== #

from std.ffi import _Global, c_int
from std.os import abort
from std.python import Python, PythonObject
from std.python._cpython import (
    Py_ssize_t,
    PyObject,
    PyObjectPtr,
    PyType_Slot,
    PyTypeObject,
    PyTypeObjectPtr,
    _fn_ptr_as_opaque,
)
from std.python.bindings import (
    ExceptionType,
    PyMojoObject,
    PythonModuleBuilder,
    _set_python_error,
    lookup_py_type_object,
    raise_python_exception,
)
from std.python.python_object import (
    _unsafe_alloc,
    _unsafe_alloc_init,
    _unsafe_init,
)

from bigint_binding import (
    bigint_of,
    bigint_to_int,
    int_to_bigint,
    is_bigint,
    register_bigint,
)
import decimal_docstrings as docs

from decimo import BigDecimal, RoundingMode
import decimo.bigdecimal.comparison as bigdecimal_comparison
import decimo.bigdecimal.spec as bigdecimal_spec
from decimo.bigint.bigint import BigInt
from decimo.biguint.biguint import BigUInt
from decimo.decimal128.decimal128 import Decimal128
import decimo.decimal128.trigonometric as decimal128_trigonometric
from decimo.errors import BaseError, OverflowError, TypeError, ValueError
import decimo.ieee754 as ieee754
from decimo.str import MAX_SCALE, plain_number, shortened


# ===----------------------------------------------------------------------=== #
# The context
#
# `decimal` keeps its precision in a context object, one for each thread and
# task, and every operator reads it. The objects are Python's: `Context` is a
# class in `decimo/__init__.py`, and a `contextvars.ContextVar` there holds the
# current one. Python then keeps threads and tasks apart, as it does for
# `decimal`.
#
# The two things an operation needs, the precision and the rounding mode, are
# not Python attributes. They are in a `ContextSettings`, a Mojo value inside a
# small Python object that each `Context` owns. `settings()` asks the
# `ContextVar` for the current `Context`, and when it is the same object as last
# time, which it nearly always is, the settings are one pointer away. That costs
# 3 to 5 ns more than one precision for the whole process did.
#
# What is kept from one call to the next is in a `_Global`: Mojo has no global
# variables, and `std.ffi._Global` hands out a pointer to one heap cell that
# outlives every call.
# ===----------------------------------------------------------------------=== #


struct ContextSettings(Defaultable, ImplicitlyCopyable, Movable, Writable):
    """What an operation reads from a context."""

    var precision: Int
    """The working precision, in significant digits."""
    var rounding: RoundingMode
    """The rounding mode, applied wherever an operation rounds."""

    def __init__(out self):
        """The settings of a new context."""
        self.precision = 28
        self.rounding = RoundingMode.ROUND_HALF_EVEN

    def write_to(self, mut writer: Some[Writer]):
        """Writes the two settings."""
        writer.write(
            "prec=", self.precision, ", rounding=", rounding_name(self.rounding)
        )


comptime _ContextVarGet = def(
    PyObjectPtr, PyObjectPtr, Pointer[PyObjectPtr, MutUntrackedOrigin]
) thin abi("C") -> c_int
"""The type of CPython's `PyContextVar_Get`."""


struct _State(Defaultable, Movable):
    """Everything an operation needs, in one cell.

    Reaching a `_Global` costs about 14 ns, because the runtime hashes its
    name. So everything lives here and one read serves all of it.

    `decimal_type` is the `PyTypeObject*` that a result is allocated against.
    The bindings will find it for you, but `lookup_py_type_object` re-reads
    its own global and then looks the type up in a dictionary keyed by the
    Mojo type's fully qualified *name* -- a string hash, per result. The
    pointer never changes once the module is imported, so it is found once and
    kept.
    """

    var context_var: PythonObject
    """The `ContextVar` that holds the current `Context`."""
    var context_var_get: Optional[_ContextVarGet]
    """`PyContextVar_Get`, looked up once: the bindings do not have it."""
    var first_context: PythonObject
    """A Python function that gives a thread without a context its own."""
    var found_context: PyObjectPtr
    """Where `PyContextVar_Get` writes its answer."""
    var last_context: PyObjectPtr
    """The `Context` that the last operation used. The cell owns a reference,
    so that no other object can have the same address."""
    var last_settings: PythonObject
    """The settings object of `last_context`."""
    var decimal_type: PyTypeObjectPtr
    var decimal128_type: PyTypeObjectPtr
    """The fixed-width type, found the same way and kept for the same
    reason."""
    var float_function: PythonObject
    """`builtins.float`, kept because `float(x)` has to hand CPython the text
    -- Mojo's own parser refuses a long one -- and importing `builtins` for it
    on every call was most of what the conversion cost."""
    var free_list: Array[PyObjectPtr, FREE_LIST_SIZE]
    """Decimal objects that have been released and can be filled in again."""
    var free_count: Int

    def __init__(out self):
        self.context_var = PythonObject(None)
        self.context_var_get = None
        self.first_context = PythonObject(None)
        self.found_context = PyObjectPtr()
        self.last_context = PyObjectPtr()
        self.last_settings = PythonObject(None)
        self.decimal_type = PyTypeObjectPtr()
        self.decimal128_type = PyTypeObjectPtr()
        self.float_function = PythonObject(None)
        self.free_list = Array[PyObjectPtr, FREE_LIST_SIZE](uninitialized=True)
        self.free_count = 0


comptime FREE_LIST_SIZE = 64
"""How many spent decimal objects to keep for reuse.

Every operation that returns a decimal allocates one `PyObject` and, a moment
later, some other decimal is released. CPython's own `_decimal` keeps a free
list for exactly this reason. Sixty-four is what CPython uses, and it is
enough: an expression only ever holds a handful of temporaries at once.
"""


def _new_state() -> _State:
    return _State()


comptime _STATE = _Global["decimo_python_state", _new_state]


@always_inline
def state() raises -> Pointer[_State, MutUntrackedOrigin]:
    """The module's mutable state. One runtime lookup."""
    return _STATE.get_or_create_ptr()


@always_inline
def decimal_type_ptr(mut cell: _State) raises -> PyTypeObjectPtr:
    """The type object results are allocated against, found once and kept."""
    if not cell.decimal_type:
        cell.decimal_type = lookup_py_type_object[
            BigDecimal
        ]()._obj_ptr.bitcast[PyTypeObject]()
    return cell.decimal_type


@always_inline
def decimal128_type_ptr(mut cell: _State) raises -> PyTypeObjectPtr:
    """The fixed-width type object, found once and kept."""
    if not cell.decimal128_type:
        cell.decimal128_type = lookup_py_type_object[
            Decimal128
        ]()._obj_ptr.bitcast[PyTypeObject]()
    return cell.decimal128_type


@always_inline
def new_decimal128(
    mut cell: _State, var value: Decimal128
) raises -> PythonObject:
    """Wrap a fixed-width result.

    No free list here. A `Decimal128` is sixteen bytes inside the object and
    owns nothing, so releasing one is `tp_dealloc` and nothing else; the
    arbitrary-precision type keeps a list because its coefficient is a heap
    allocation that the reuse also saves.
    """
    return _unsafe_alloc_init(decimal128_type_ptr(cell), value)


@always_inline
def _value128_of(obj: PyObjectPtr) -> Pointer[Decimal128, MutUntrackedOrigin]:
    """The `Decimal128` inside an object of that type, without touching its
    reference count. Only call this after checking the type."""
    ref mojo_object = obj.bitcast[PyMojoObject[Decimal128]]().value()[]
    return Pointer(to=mojo_object.mojo_value).unsafe_origin_cast[
        MutUntrackedOrigin
    ]()


@always_inline
def new_decimal(mut cell: _State, var value: BigDecimal) raises -> PythonObject:
    """Wrap a result, reusing a spent object when there is one.

    The allocator was about 9 ns of a 40 ns operation, and every operation
    that makes a decimal is usually releasing one at about the same time. So
    `decimal_dealloc()` keeps the memory instead of returning it and this
    takes it back: the header is already the right type and the right size,
    and all that is needed is to put the reference count back to one.
    """
    if cell.free_count > 0:
        cell.free_count -= 1
        var reused = cell.free_list[cell.free_count]
        # The object reached `tp_dealloc` with a count of zero. Nothing else
        # refers to it, and its type pointer was never cleared.
        reused.bitcast[PyObject]().value()[].object_ref_count = 1
        _unsafe_init(reused, value^)
        return PythonObject(from_owned=reused)

    return _unsafe_alloc_init(decimal_type_ptr(cell), value^)


def decimal_dealloc(py_self: PyObjectPtr) abi("C"):
    """`tp_dealloc`: keep the memory rather than hand it back.

    Replaces the wrapper the bindings install, which frees immediately. The
    Mojo value is destroyed either way; the difference is whether the
    `PyObject` around it goes back to the allocator or onto the free list.
    """
    try:
        ref self = py_self.bitcast[PyMojoObject[BigDecimal]]().value()[]
        if self.is_initialized:
            Pointer(to=self.mojo_value).unsafe_deinit_pointee()
            self.is_initialized = False

        ref cell = state()[]
        if cell.free_count < FREE_LIST_SIZE:
            cell.free_list[cell.free_count] = py_self
            cell.free_count += 1
            return
    except:
        pass

    ref cpython = Python().cpython()
    cpython.PyObject_Free(py_self.bitcast[NoneType]())


@always_inline
def settings(mut cell: _State) raises -> ContextSettings:
    """The precision and the rounding mode of the current context.

    A copy and not a reference, because an operation can run Python code, such
    as the `__index__` of an argument, and that code can change the context.
    """
    if not cell.context_var_get:
        raise Error("the context of decimo is not set up")
    var status = cell.context_var_get.value()(
        cell.context_var._obj_ptr,
        PyObjectPtr(),
        Pointer(to=cell.found_context).unsafe_origin_cast[MutUntrackedOrigin](),
    )
    var context = cell.found_context
    if context and context == cell.last_context:
        # CPython gave a new reference, and the cell has one already.
        Python().cpython().Py_DecRef(context)
        return _settings_in(cell.last_settings)[]
    return _settings_of_another(cell, Int(status), context)


@no_inline
def _settings_of_another(
    mut cell: _State, status: Int, found: PyObjectPtr
) raises -> ContextSettings:
    """Goes on from `settings()` when the context is not the last one, and
    remembers the new one.

    Args:
        cell: The state of the module.
        status: What `PyContextVar_Get` returned.
        found: The context, as a new reference, or null if there is none yet.
    """
    if status != 0:
        raise Python().cpython().get_error()
    var context: PythonObject
    if found:
        context = PythonObject(from_owned=found)
    else:
        context = cell.first_context()
    var object = context._settings
    var result = object.downcast_value_ptr[ContextSettings]()[]
    var previous = cell.last_context
    cell.last_context = context^.steal_data()
    cell.last_settings = object^
    # Last, because it can run Python code, which can come back here.
    if previous:
        Python().cpython().Py_DecRef(previous)
    return result


def settings_from(
    mut cell: _State, context: PyObjectPtr
) raises -> ContextSettings:
    """The settings of a `context=` argument, or the current ones if it is null
    or `None`.

    Raises:
        TypeError: If the argument is not a `Context` of decimo.
    """
    if not context:
        return settings(cell)
    var given = PythonObject(from_borrowed=context)
    if given is PythonObject(None):
        return settings(cell)
    try:
        return given._settings.downcast_value_ptr[ContextSettings]()[]
    except:
        raise TypeError("the context must be a decimo.Context")


@always_inline
def precision() raises -> Int:
    """The precision of the current context, in significant digits."""
    return settings(state()[]).precision


def set_context_hooks(
    context_var: PythonObject, first_context: PythonObject
) raises -> PythonObject:
    """Hands over the `ContextVar` and the function that gives a thread its
    first context. Called by `decimo/__init__.py` when it is imported.

    Returns the `ContextVar` to use. That is the one of the first import, if the
    package is imported again or reloaded: there is one copy of this module, so
    all copies of the package have to share the variable that it reads.
    """
    ref cell = state()[]
    cell.first_context = first_context
    if cell.context_var_get:
        return cell.context_var
    var symbol = Python().cpython().lib.get_symbol[NoneType]("PyContextVar_Get")
    if not symbol:
        raise Error("this Python has no PyContextVar_Get")
    var address = symbol.value()
    cell.context_var_get = Pointer(to=address).unsafe_bitcast[
        _ContextVarGet
    ]()[]
    cell.context_var = context_var
    return context_var


@always_inline
def _settings_in(
    object: PythonObject,
) -> Pointer[ContextSettings, MutUntrackedOrigin]:
    """The value inside a settings object. Only for an object of that type."""
    ref mojo_object = object._obj_ptr.bitcast[
        PyMojoObject[ContextSettings]
    ]().value()[]
    return Pointer(to=mojo_object.mojo_value).unsafe_origin_cast[
        MutUntrackedOrigin
    ]()


def settings_get_precision(py_self: PythonObject) raises -> PythonObject:
    """Read the precision. Called by `Context.prec`."""
    return PythonObject(_settings_in(py_self)[].precision)


def settings_set_precision(
    py_self: PythonObject, value: PythonObject
) raises -> PythonObject:
    """Set the precision. Called by `Context.prec`, which checks the value."""
    _settings_in(py_self)[].precision = Int(py=value)
    return PythonObject(None)


def settings_get_rounding(py_self: PythonObject) raises -> PythonObject:
    """Read the rounding mode as `decimal`'s string. Called by
    `Context.rounding`."""
    return PythonObject(rounding_name(_settings_in(py_self)[].rounding))


def settings_set_rounding(
    py_self: PythonObject, value: PythonObject
) raises -> PythonObject:
    """Set the rounding mode from `decimal`'s string. Called by
    `Context.rounding`, which checks the value."""
    _settings_in(py_self)[].rounding = rounding_from(value)
    return PythonObject(None)


def module_pi() raises -> PythonObject:
    """`pi()`: the constant to the context precision.

    `decimal` has no pi at all -- its documentation gives a recipe to write
    one -- so this is decimo's own. The Mojo side computes it by Chudnovsky
    with binary splitting, so a thousand digits takes tens of microseconds.
    """
    ref cell = state()[]
    return new_decimal(cell, BigDecimal.pi(settings(cell).precision))


def module_e() raises -> PythonObject:
    """`e()`: the constant to the context precision."""
    ref cell = state()[]
    return new_decimal(cell, BigDecimal.e(settings(cell).precision))


def rounding_name(mode: RoundingMode) -> String:
    """The `decimal` constant name of a rounding mode."""
    if mode == RoundingMode.ROUND_HALF_EVEN:
        return "ROUND_HALF_EVEN"
    if mode == RoundingMode.ROUND_HALF_UP:
        return "ROUND_HALF_UP"
    if mode == RoundingMode.ROUND_HALF_DOWN:
        return "ROUND_HALF_DOWN"
    if mode == RoundingMode.ROUND_DOWN:
        return "ROUND_DOWN"
    if mode == RoundingMode.ROUND_UP:
        return "ROUND_UP"
    if mode == RoundingMode.ROUND_CEILING:
        return "ROUND_CEILING"
    return "ROUND_FLOOR"


@always_inline
def round_to_context(var value: BigDecimal) raises -> BigDecimal:
    """Round a value to the context precision with the context rounding.

    What `+x` does, and what every operation does to its result.
    """
    var context = settings(state()[])
    value.round_to_precision_inplace(
        precision=context.precision,
        rounding_mode=context.rounding,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    return value^


# `decimal` applies the context mode to `**` and ignores it for `sqrt`, `exp`,
# `ln` and `log10`, which are always half to even; decimo follows it in both.
# Where a mode is applied it is decided rather than approximated: the library
# computes wider, checks whether the whole interval its own error allows
# rounds one way, and widens again if it does not. No fixed number of guard
# digits is added anywhere.


# ===----------------------------------------------------------------------=== #
# Decimal128, the fixed-width type
#
# `Decimal` is arbitrary precision and is what a program reaching for
# `decimal.Decimal` wants. `Decimal128` is the other one: 96 bits of
# coefficient and a scale from 0 to 28, the layout .NET's `System.Decimal` and
# Rust's `rust_decimal` use, in sixteen bytes that own nothing. Its results
# never allocate and its text is five times cheaper to produce.
#
# The two are separate types on purpose. Mixing them in an expression converts
# through the wider one, which is what `Decimal(x) + Decimal128(y)` does, and
# the conversion each way is a method rather than something that happens
# quietly in an operator.
# ===----------------------------------------------------------------------=== #


def constructor_argument(
    args: PythonObject, kwargs: PythonObject, name: String
) raises -> Optional[PythonObject]:
    """The one argument of `Decimal()` or `Decimal128()`, by position or as
    `value=`, or `None` if there is none.

    `context=` is accepted and not used, because nothing is rounded here. With
    `separator=` or `decimal_point=`, the text comes back in the plain form.
    """
    var separator = String("")
    var decimal_point = String(".")
    var is_declared = False
    var given = len(args)
    var value = Optional[PythonObject](None)
    if given:
        value = args[0]
    if kwargs._obj_ptr:
        for key in kwargs:
            var word = String(key)
            if word == "value":
                given += 1
                value = kwargs[key]
            elif word == "separator":
                separator = _one_character(kwargs[key], word)
                is_declared = True
            elif word == "decimal_point":
                decimal_point = _one_character(kwargs[key], word)
                is_declared = True
            elif word != "context":
                raise Error(name + "() has no argument named '" + word + "'")
    if given > 1:
        raise Error(
            name + "() takes at most 1 argument (" + String(given) + " given)"
        )
    if is_declared and value:
        value = plain_text(value.value(), separator, decimal_point)
    return value^


def _one_character(value: PythonObject, name: String) raises -> String:
    """The text given for `separator=` or `decimal_point=`."""
    var builtins = Python.import_module("builtins")
    if not builtins.isinstance(value, builtins.str):
        raise Error("`" + name + "` has to be text")
    return text_of(value)


def plain_text(
    text: PythonObject, separator: String, decimal_point: String
) raises -> PythonObject:
    """A `str` with a number, without separators and with a decimal point."""
    var builtins = Python.import_module("builtins")
    if not builtins.isinstance(text, builtins.str):
        raise Error("`separator` and `decimal_point` are only for text")
    try:
        return PythonObject(
            plain_number(_stripped(text), separator, decimal_point)
        )
    except e:
        raise Error(_one_line(BaseError(e).message))


def plain_integer_text(
    text: PythonObject, separator: PythonObject
) raises -> PythonObject:
    """`plain_text()` for `BigInt`, which reads no decimal point."""
    var mark = _one_character(separator, "separator")
    return plain_text(text, mark, "," if mark == "." else ".")


def bigint_to_decimal128(value: BigInt) raises -> Decimal128:
    """An integer as a `Decimal128`, which holds up to 96 bits."""
    if value.bit_length() > 96:
        raise OverflowError(
            message="the integer is too large for a Decimal128",
            function="bigint_to_decimal128()",
        )
    return Decimal128.from_string(value.to_string())


def decimal128_py_init(
    out self: Decimal128, args: PythonObject, kwargs: PythonObject
) raises:
    """Construct a `Decimal128` from a string, an integer, a float, or
    another decimal.

    Usage from Python:
        Decimal128("3.14")
        Decimal128(42)
        Decimal128(3.14)        # 3.14, not the exact binary value
        Decimal128(Decimal("3.14"))
        Decimal128()            # zero
    """
    try:
        self = _decimal128_from_arguments(args, kwargs)
    except e:
        # The caller shows the text of the error, so it has to be one line.
        raise Error(_one_line(BaseError(e).message))


def _one_line(message: String) -> String:
    """A message without line ends, which a text in it may have. Python would
    stop at a zero byte."""
    return String(" ").join(message.replace("\0", "\\x00").splitlines())


def _decimal128_from_arguments(
    args: PythonObject, kwargs: PythonObject
) raises -> Decimal128:
    """The value that `decimal128_py_init()` stores."""
    var given = constructor_argument(args, kwargs, "Decimal128")
    if not given:
        return Decimal128.ZERO()

    ref cpython = Python().cpython()
    var argument = given.take()

    if cpython.PyLong_Check(argument._obj_ptr):
        var value = cpython.PyLong_AsSsize_t(argument._obj_ptr)
        if value != -1:
            return Decimal128.from_int(Int(value))
        if not cpython.PyErr_Occurred():
            return Decimal128.from_int(-1)
        cpython.PyErr_Clear()
        return bigint_to_decimal128(int_to_bigint(argument._obj_ptr))

    if cpython.PyFloat_Check(argument._obj_ptr):
        return Decimal128.from_float(
            Float64(cpython.PyFloat_AsDouble(argument._obj_ptr))
        )

    ref cell = state()[]
    if cpython.Py_TYPE(argument._obj_ptr) == decimal128_type_ptr(cell):
        return _value128_of(argument._obj_ptr)[]
    if cpython.Py_TYPE(argument._obj_ptr) == decimal_type_ptr(cell):
        return Decimal128(String(_value_of(argument._obj_ptr)[]))
    if is_bigint(argument._obj_ptr):
        return bigint_to_decimal128(bigint_of(argument._obj_ptr)[])

    var borrowed = cpython.PyUnicode_AsUTF8AndSize(argument._obj_ptr)
    if borrowed:
        try:
            return Decimal128.from_string(borrowed.value())
        except:
            pass
        # As for `Decimal`: whitespace around the number is allowed.
        return Decimal128.from_string(_stripped(argument))

    raise Error(
        "Decimal128() argument must be a string, a number, or a decimal"
    )


@always_inline
def _coerce128(object: PyObjectPtr) raises -> Decimal128:
    """The other operand of an expression, as a `Decimal128`.

    Integers, floats and text are accepted. A `Decimal` is refused here on
    purpose: the wider type is the one that loses nothing, so the caller
    turns the refusal into `NotImplemented` and the expression settles in
    `Decimal` through the reflected operator.

    Whatever is refused, CPython's error indicator is left clear. A failed
    `PyUnicode_AsUTF8AndSize` sets one, and a slot that returned
    `NotImplemented` with an error still pending had it surface later
    attached to whatever ran next: `Decimal128(1) + Decimal(2)` raised
    `OverflowError: bad argument type for built-in operation`.
    """
    ref cpython = Python().cpython()
    if cpython.PyLong_Check(object):
        var value = cpython.PyLong_AsSsize_t(object)
        if value != -1 or not cpython.PyErr_Occurred():
            return Decimal128.from_int(Int(value))
        cpython.PyErr_Clear()
        return bigint_to_decimal128(int_to_bigint(object))
    if cpython.PyFloat_Check(object):
        return Decimal128.from_float(Float64(cpython.PyFloat_AsDouble(object)))
    if is_bigint(object):
        return bigint_to_decimal128(bigint_of(object)[])
    var borrowed = cpython.PyUnicode_AsUTF8AndSize(object)
    if borrowed:
        return Decimal128.from_string(borrowed.value())
    cpython.PyErr_Clear()
    raise Error("operand is not a number")


def _binary_slot_128[
    operation: def(Decimal128, Decimal128) thin raises -> Decimal128,
    is_division: Bool = False,
](left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """The shared body of every fixed-width arithmetic slot."""
    try:
        ref cell = state()[]
        ref cpython = Python().cpython()
        var ours = decimal128_type_ptr(cell)
        var left_is_ours = cpython.Py_TYPE(left) == ours
        var right_is_ours = cpython.Py_TYPE(right) == ours

        var result: Decimal128
        if left_is_ours and right_is_ours:
            result = operation(_value128_of(left)[], _value128_of(right)[])
        elif left_is_ours:
            var converted: Decimal128
            try:
                converted = _coerce128(right)
            except:
                return _not_implemented_ptr()
            result = operation(_value128_of(left)[], converted)
        elif right_is_ours:
            var converted: Decimal128
            try:
                converted = _coerce128(left)
            except:
                return _not_implemented_ptr()
            result = operation(converted, _value128_of(right)[])
        else:
            return _not_implemented_ptr()

        return new_decimal128(cell, result).steal_data()
    except e:
        return set_library_error(
            e, ExceptionType("PyExc_OverflowError"), is_division
        )


def _do_add_128(x: Decimal128, y: Decimal128) raises -> Decimal128:
    return x + y


def _do_subtract_128(x: Decimal128, y: Decimal128) raises -> Decimal128:
    return x - y


def _do_multiply_128(x: Decimal128, y: Decimal128) raises -> Decimal128:
    return x * y


def _do_divide_128(x: Decimal128, y: Decimal128) raises -> Decimal128:
    return x / y


def slot128_add(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_add`."""
    return _binary_slot_128[_do_add_128](left, right)


def slot128_subtract(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_subtract`."""
    return _binary_slot_128[_do_subtract_128](left, right)


def slot128_multiply(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_multiply`."""
    return _binary_slot_128[_do_multiply_128](left, right)


def slot128_true_divide(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_true_divide`. Division by zero is a `ZeroDivisionError`."""
    return _binary_slot_128[_do_divide_128, is_division=True](left, right)


def slot128_richcompare(
    left: PyObjectPtr, right: PyObjectPtr, operation: c_int
) abi("C") -> PyObjectPtr:
    """`tp_richcompare`: all six comparisons, one C function."""
    try:
        ref cell = state()[]
        ref cpython = Python().cpython()
        var ours = decimal128_type_ptr(cell)

        var first: Decimal128
        var second: Decimal128
        if cpython.Py_TYPE(left) == ours:
            first = _value128_of(left)[]
            if cpython.Py_TYPE(right) == ours:
                second = _value128_of(right)[]
            else:
                try:
                    second = _coerce128(right)
                except:
                    return _not_implemented_ptr()
        elif cpython.Py_TYPE(right) == ours:
            second = _value128_of(right)[]
            try:
                first = _coerce128(left)
            except:
                return _not_implemented_ptr()
        else:
            return _not_implemented_ptr()

        var order: Int
        if first < second:
            order = -1
        elif first > second:
            order = 1
        else:
            order = 0

        var answer: Bool
        var which = Int(operation)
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
        return set_library_error(e, ExceptionType("PyExc_Exception"))


def decimal128_to_string(py_self: PythonObject) raises -> PythonObject:
    """`str(x)`."""
    return PythonObject(
        String(py_self.unchecked_downcast_value_ptr[Decimal128]()[])
    )


def decimal128_to_repr(py_self: PythonObject) raises -> PythonObject:
    """`repr(x)`, which reads back as the same value."""
    return PythonObject(
        String(
            "Decimal128('",
            String(py_self.unchecked_downcast_value_ptr[Decimal128]()[]),
            "')",
        )
    )


def decimal128_to_int(py_self: PythonObject) raises -> PythonObject:
    """`int(x)`, truncated toward zero."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    return integer_of(BigDecimal(String(value)))


def decimal128_to_float(py_self: PythonObject) raises -> PythonObject:
    """`float(x)`."""
    return PythonObject(
        Float64(py_self.unchecked_downcast_value_ptr[Decimal128]()[])
    )


def decimal128_bool(py_self: PythonObject) raises -> PythonObject:
    """`bool(x)`, which is False only for zero."""
    return PythonObject(
        not py_self.unchecked_downcast_value_ptr[Decimal128]()[].is_zero()
    )


def decimal128_neg(py_self: PythonObject) raises -> PythonObject:
    """`-x`."""
    return new_decimal128(
        state()[], -py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    )


def decimal128_pos(py_self: PythonObject) raises -> PythonObject:
    """`+x`."""
    return new_decimal128(
        state()[], py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    )


def decimal128_abs(py_self: PythonObject) raises -> PythonObject:
    """`abs(x)`."""
    return new_decimal128(
        state()[], abs(py_self.unchecked_downcast_value_ptr[Decimal128]()[])
    )


def _decimal128_unary[
    operation: def(Decimal128) thin raises -> Decimal128,
    name: StaticString,
](py_self: PythonObject) raises -> PythonObject:
    """The shared body of the one-argument mathematical methods."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var result: Decimal128
    try:
        result = operation(value)
    except e:
        return method_failed(e, String(name, " is not defined for this value"))
    return new_decimal128(state()[], result)


def _d128_sqrt(x: Decimal128) raises -> Decimal128:
    return x.sqrt()


def _d128_exp(x: Decimal128) raises -> Decimal128:
    return x.exp()


def _d128_ln(x: Decimal128) raises -> Decimal128:
    return x.ln()


def _d128_log10(x: Decimal128) raises -> Decimal128:
    return x.log10()


def _d128_sin(x: Decimal128) raises -> Decimal128:
    return x.sin()


def _d128_cos(x: Decimal128) raises -> Decimal128:
    return x.cos()


def _d128_tan(x: Decimal128) raises -> Decimal128:
    return x.tan()


def decimal128_sqrt(py_self: PythonObject) raises -> PythonObject:
    """The square root, correctly rounded."""
    return _decimal128_unary[_d128_sqrt, "sqrt"](py_self)


def decimal128_exp(py_self: PythonObject) raises -> PythonObject:
    """`e` raised to this power, correctly rounded."""
    return _decimal128_unary[_d128_exp, "exp"](py_self)


def decimal128_ln(py_self: PythonObject) raises -> PythonObject:
    """The natural logarithm, correctly rounded."""
    return _decimal128_unary[_d128_ln, "ln"](py_self)


def decimal128_log10(py_self: PythonObject) raises -> PythonObject:
    """The base-10 logarithm, correctly rounded."""
    return _decimal128_unary[_d128_log10, "log10"](py_self)


def decimal128_sin(py_self: PythonObject) raises -> PythonObject:
    """The sine of this angle in radians, correctly rounded."""
    return _decimal128_unary[_d128_sin, "sin"](py_self)


def decimal128_cos(py_self: PythonObject) raises -> PythonObject:
    """The cosine of this angle in radians, correctly rounded."""
    return _decimal128_unary[_d128_cos, "cos"](py_self)


def decimal128_tan(py_self: PythonObject) raises -> PythonObject:
    """The tangent of this angle in radians, correctly rounded."""
    return _decimal128_unary[_d128_tan, "tan"](py_self)


def _d128_cot(x: Decimal128) raises -> Decimal128:
    return x.cot()


def _d128_sec(x: Decimal128) raises -> Decimal128:
    return x.sec()


def _d128_csc(x: Decimal128) raises -> Decimal128:
    return x.csc()


def _d128_cbrt(x: Decimal128) raises -> Decimal128:
    return x.cbrt()


def _d128_normalize(x: Decimal128) raises -> Decimal128:
    return x.normalize()


def decimal128_cot(py_self: PythonObject) raises -> PythonObject:
    """The cotangent of this angle in radians, correctly rounded."""
    return _decimal128_unary[_d128_cot, "cot"](py_self)


def decimal128_sec(py_self: PythonObject) raises -> PythonObject:
    """The secant of this angle in radians, correctly rounded."""
    return _decimal128_unary[_d128_sec, "sec"](py_self)


def decimal128_csc(py_self: PythonObject) raises -> PythonObject:
    """The cosecant of this angle in radians, correctly rounded."""
    return _decimal128_unary[_d128_csc, "csc"](py_self)


def decimal128_cbrt(py_self: PythonObject) raises -> PythonObject:
    """The cube root, correctly rounded. Negative values have one."""
    return _decimal128_unary[_d128_cbrt, "cbrt"](py_self)


def decimal128_normalize(py_self: PythonObject) raises -> PythonObject:
    """The value with its trailing zeros removed."""
    return _decimal128_unary[_d128_normalize, "normalize"](py_self)


def decimal128_root(
    py_self: PythonObject, degree: PythonObject
) raises -> PythonObject:
    """The n-th root, correctly rounded."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var result: Decimal128
    try:
        result = value.root(_whole_number(degree))
    except e:
        return method_failed(e, "the root is not defined for this value")
    return new_decimal128(state()[], result)


def decimal128_log(
    py_self: PythonObject, base: PythonObject
) raises -> PythonObject:
    """The logarithm to an arbitrary base, correctly rounded."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var result: Decimal128
    try:
        result = value.log(_operand128(base))
    except e:
        return method_failed(e, "the logarithm is not defined for these values")
    return new_decimal128(state()[], result)


def decimal128_fma(
    py_self: PythonObject, other: PythonObject, addend: PythonObject
) raises -> PythonObject:
    """`self * other + addend`, rounded once rather than twice."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    return new_decimal128(
        state()[], value.fma(_operand128(other), _operand128(addend))
    )


def decimal128_max(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """The larger of the two."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    return new_decimal128(state()[], value.max(_operand128(other)))


def decimal128_min(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """The smaller of the two."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    return new_decimal128(state()[], value.min(_operand128(other)))


def decimal128_same_quantum(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Whether the two have the same exponent."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    return PythonObject(value.same_quantum(_operand128(other)))


def decimal128_adjusted(py_self: PythonObject) raises -> PythonObject:
    """The exponent of the leading digit."""
    return PythonObject(
        py_self.unchecked_downcast_value_ptr[Decimal128]()[].adjusted()
    )


def decimal128_is_zero(py_self: PythonObject) raises -> PythonObject:
    """Whether the value is zero."""
    return PythonObject(
        py_self.unchecked_downcast_value_ptr[Decimal128]()[].is_zero()
    )


def decimal128_is_signed(py_self: PythonObject) raises -> PythonObject:
    """Whether the sign bit is set, which includes negative zero."""
    return PythonObject(
        py_self.unchecked_downcast_value_ptr[Decimal128]()[].is_signed()
    )


def decimal128_is_integer(py_self: PythonObject) raises -> PythonObject:
    """Whether the value has nothing after the point."""
    return PythonObject(
        py_self.unchecked_downcast_value_ptr[Decimal128]()[].is_integer()
    )


def decimal128_to_eng_string(py_self: PythonObject) raises -> PythonObject:
    """The value in engineering notation, where the exponent is a multiple
    of three."""
    return PythonObject(
        py_self.unchecked_downcast_value_ptr[Decimal128]()[].to_eng_string()
    )


def decimal128_rdivmod(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """`divmod(b, a)`, when the left operand is not one of ours."""
    ref cell = state()[]
    var right = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var left = _operand128(other)
    if right.is_zero():
        return raise_as["PyExc_ZeroDivisionError"]("division by zero")
    return Python.tuple(
        new_decimal128(cell, left // right), new_decimal128(cell, left % right)
    )


def decimal128_rpower(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """`b ** a`, when the left operand is not one of ours."""
    ref cell = state()[]
    var exponent = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    return new_decimal128(cell, _operand128(other).power(exponent))


def decimal128_maximum() raises -> PythonObject:
    """The largest value the type holds."""
    return new_decimal128(state()[], Decimal128.MAX())


def decimal128_minimum() raises -> PythonObject:
    """The most negative value the type holds."""
    return new_decimal128(state()[], Decimal128.MIN())


def decimal128_quantize(
    py_self: PythonObject, exponent: PythonObject
) raises -> PythonObject:
    """Round to the scale of another value, as `decimal.quantize` does.

    The rounding mode is the context's, which is what `Decimal` follows too.
    """
    ref cell = state()[]
    ref cpython = Python().cpython()
    var target: Decimal128
    if cpython.Py_TYPE(exponent._obj_ptr) == decimal128_type_ptr(cell):
        target = _value128_of(exponent._obj_ptr)[]
    else:
        target = _operand128(exponent)
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var result: Decimal128
    try:
        result = value.quantize(target, settings(cell).rounding)
    except:
        # `Decimal` and `decimal` call this InvalidOperation as well.
        return raise_as["PyExc_ValueError"](
            "quantize result has too many digits for Decimal128"
        )
    return new_decimal128(cell, result)


def decimal128_round(
    py_self: PythonObject, places: PythonObject
) raises -> PythonObject:
    """Round to a number of decimal places, under the context's mode.

    `round(x)` and `round(x, n)` reach this through `__round__` in Python,
    which is where the no-argument form's `int` result is put together.
    """
    ref cell = state()[]
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    return new_decimal128(
        cell, value.round(_index(places), settings(cell).rounding)
    )


def decimal128_floordiv(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """`a // b`, truncated toward zero as `decimal` does it."""
    ref cell = state()[]
    var left = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var right = _operand128(other)
    if right.is_zero():
        return raise_as["PyExc_ZeroDivisionError"]("division by zero")
    return new_decimal128(cell, left // right)


def decimal128_rfloordiv(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """`b // a`, when the left operand is not one of ours."""
    ref cell = state()[]
    var right = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var left = _operand128(other)
    if right.is_zero():
        return raise_as["PyExc_ZeroDivisionError"]("division by zero")
    return new_decimal128(cell, left // right)


def decimal128_mod(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """`a % b`, whose sign follows the dividend."""
    ref cell = state()[]
    var left = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var right = _operand128(other)
    if right.is_zero():
        return raise_as["PyExc_ZeroDivisionError"]("division by zero")
    return new_decimal128(cell, left % right)


def decimal128_rmod(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """`b % a`, when the left operand is not one of ours."""
    ref cell = state()[]
    var right = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var left = _operand128(other)
    if right.is_zero():
        return raise_as["PyExc_ZeroDivisionError"]("division by zero")
    return new_decimal128(cell, left % right)


def decimal128_divmod(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """`divmod(a, b)`."""
    ref cell = state()[]
    var left = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var right = _operand128(other)
    if right.is_zero():
        return raise_as["PyExc_ZeroDivisionError"]("division by zero")
    return Python.tuple(
        new_decimal128(cell, left // right), new_decimal128(cell, left % right)
    )


def decimal128_power(
    py_self: PythonObject, exponent: PythonObject
) raises -> PythonObject:
    """`a ** b`."""
    ref cell = state()[]
    ref cpython = Python().cpython()
    var base = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    if cpython.PyLong_Check(exponent._obj_ptr):
        var whole = cpython.PyLong_AsSsize_t(exponent._obj_ptr)
        if whole != -1 or not cpython.PyErr_Occurred():
            return new_decimal128(cell, base.power(Int(whole)))
        cpython.PyErr_Clear()
    return new_decimal128(cell, base.power(_operand128(exponent)))


@always_inline
def _operand128(object: PythonObject) raises -> Decimal128:
    """The other operand of a method, as a `Decimal128`."""
    ref cpython = Python().cpython()
    if cpython.Py_TYPE(object._obj_ptr) == decimal128_type_ptr(state()[]):
        return _value128_of(object._obj_ptr)[]
    try:
        return _coerce128(object._obj_ptr)
    except e:
        raise _wrong_type(e, object, "Decimal128")


def decimal128_to_ieee754_hex(py_self: PythonObject) raises -> PythonObject:
    """The IEEE 754 decimal128 pattern as 32 hexadecimal characters.

    The bytes themselves are assembled in Python, where `bytes.fromhex` and
    a reversal are one line each; what has to happen here is the encoding.
    """
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    var bits = value.to_ieee754()
    comptime digits = "0123456789abcdef"
    var out = String("")
    for index in range(32):
        var nibble = Int((bits >> UInt128(4 * (31 - index))) & UInt128(0xF))
        out += digits[byte=nibble]
    return PythonObject(out)


def decimal128_from_ieee754_hex(
    py_self: PythonObject, text: PythonObject
) raises -> PythonObject:
    """Reads 32 hexadecimal characters back into a value."""
    var characters = text_of(text)
    if characters.byte_length() != 32:
        raise Error("a decimal128 is sixteen bytes")
    var bits = UInt128(0)
    for index in range(32):
        var character = Int(characters.as_bytes()[index])
        var nibble: Int
        if character >= 48 and character <= 57:
            nibble = character - 48
        elif character >= 97 and character <= 102:
            nibble = character - 87
        elif character >= 65 and character <= 70:
            nibble = character - 55
        else:
            raise Error("not a hexadecimal digit")
        bits = (bits << UInt128(4)) | UInt128(nibble)
    return new_decimal128(state()[], Decimal128.from_ieee754(bits))


def decimal128_to_decimal(py_self: PythonObject) raises -> PythonObject:
    """The same number as a `Decimal`, which loses nothing."""
    var value = py_self.unchecked_downcast_value_ptr[Decimal128]()[]
    return new_decimal(state()[], BigDecimal(String(value)))


# ===----------------------------------------------------------------------=== #
# PyInit entry point
#
# The dunder names are registered next to the plain ones. Registering them is
# not enough to make `a + b` work: a type built from a spec keeps `__add__` in
# its dictionary but leaves the `nb_add` slot empty, so Python still reports an
# unsupported operand. `decimo/__init__.py` assigns each dunder back onto the
# type at import time, which is what fills the slot. See the comment there.
# ===----------------------------------------------------------------------=== #


@export
def PyInit__decimo() abi("C") -> PythonObject:
    try:
        var m = PythonModuleBuilder("_decimo")

        m.def_function[set_context_hooks]("_set_context_hooks")
        _ = (
            m.add_type[ContextSettings]("_ContextSettings")
            .def_init_defaultable[ContextSettings]()
            .def_method[settings_get_precision]("precision")
            .def_method[settings_set_precision]("set_precision")
            .def_method[settings_get_rounding]("rounding")
            .def_method[reported[settings_set_rounding]]("set_rounding")
        )
        m.def_function[decimal128_maximum]("decimal128_max_value")
        m.def_function[decimal128_minimum]("decimal128_min_value")
        m.def_function[plain_integer_text]("_plain_integer_text")
        m.def_function[module_pi]("pi")
        m.def_function[module_e]("e")

        ref decimal_builder = m.add_type[BigDecimal]("Decimal")

        # `+`, `-`, `*` and `/` are real C slots rather than dictionary
        # entries. See the note above `slot_add` for why that is worth doing.
        decimal_builder._insert_slot(
            PyType_Slot(c_int(Py_nb_add), _fn_ptr_as_opaque(slot_add))
        )
        decimal_builder._insert_slot(
            PyType_Slot(c_int(Py_nb_power), _fn_ptr_as_opaque(slot_power))
        )
        decimal_builder._insert_slot(
            PyType_Slot(c_int(Py_tp_hash), _fn_ptr_as_opaque(slot_hash))
        )
        decimal_builder._insert_slot(
            PyType_Slot(c_int(Py_tp_str), _fn_ptr_as_opaque(slot_str))
        )
        decimal_builder._insert_slot(
            PyType_Slot(c_int(Py_nb_subtract), _fn_ptr_as_opaque(slot_subtract))
        )
        decimal_builder._insert_slot(
            PyType_Slot(c_int(Py_nb_multiply), _fn_ptr_as_opaque(slot_multiply))
        )
        decimal_builder._insert_slot(
            PyType_Slot(
                c_int(Py_nb_true_divide), _fn_ptr_as_opaque(slot_true_divide)
            )
        )
        decimal_builder._insert_slot(
            PyType_Slot(
                c_int(Py_tp_richcompare), _fn_ptr_as_opaque(slot_richcompare)
            )
        )
        decimal_builder._insert_slot(
            PyType_Slot(
                c_int(Py_tp_dealloc), _fn_ptr_as_opaque(decimal_dealloc)
            )
        )

        _ = (
            decimal_builder.def_py_init[bigdecimal_py_init]()
            # --- text ---------------------------------------------------
            .def_method[bigdecimal_to_string](
                "to_string", docs.DECIMAL_TO_STRING
            )
            .def_method[bigdecimal_to_repr]("to_repr", docs.DECIMAL_TO_REPR)
            .def_method[bigdecimal_to_eng_string](
                "to_eng_string", docs.DECIMAL_TO_ENG_STRING
            )
            .def_method[bigdecimal_to_string]("__str__")
            # --- arithmetic ---------------------------------------------
            .def_method[bigdecimal_floordiv]("__floordiv__")
            .def_method[bigdecimal_rfloordiv]("__rfloordiv__")
            .def_method[bigdecimal_mod]("__mod__")
            .def_method[bigdecimal_rmod]("__rmod__")
            .def_method[bigdecimal_divmod]("__divmod__")
            .def_method[bigdecimal_rdivmod]("__rdivmod__")
            .def_method[bigdecimal_neg]("__neg__")
            .def_method[bigdecimal_pos]("__pos__")
            .def_method[bigdecimal_abs]("__abs__")
            .def_method[bigdecimal_bool]("__bool__")
            # --- conversion ---------------------------------------------
            .def_method[reported[bigdecimal_int]]("__int__")
            .def_method[reported[bigdecimal_float]]("__float__")
            .def_method[reported[bigdecimal_trunc]]("__trunc__")
            .def_method[reported[bigdecimal_floor]]("__floor__")
            .def_method[reported[bigdecimal_ceil]]("__ceil__")
            .def_method[bigdecimal_components]("_components")
            # Methods with an optional argument. `def_py_method` would put
            # them on `METH_VARARGS`, which packs a tuple for every call --
            # measured at 44 ns, most of what `quantize` costs.
            #
            # Each needs its docstring. Without one, the binding gives CPython
            # a bad pointer, and reading `__doc__` crashes the interpreter.
            # The first line is what `inspect.signature` shows.
            .def_py_c_method[static_method=False](
                method_quantize,
                "quantize",
                docs.DECIMAL_QUANTIZE,
            )
            .def_py_c_method[static_method=False](
                method_sqrt,
                "sqrt",
                docs.DECIMAL_SQRT,
            )
            .def_py_c_method[static_method=False](
                method_exp,
                "exp",
                docs.DECIMAL_EXP,
            )
            .def_py_c_method[static_method=False](
                method_ln,
                "ln",
                docs.DECIMAL_LN,
            )
            .def_py_c_method[static_method=False](
                method_log10,
                "log10",
                docs.DECIMAL_LOG10,
            )
            # --- the mathematics `decimal` does not have ----------------
            .def_py_c_method[static_method=False](
                method_sin,
                "sin",
                docs.DECIMAL_SIN,
            )
            .def_py_c_method[static_method=False](
                method_cos,
                "cos",
                docs.DECIMAL_COS,
            )
            .def_py_c_method[static_method=False](
                method_tan,
                "tan",
                docs.DECIMAL_TAN,
            )
            .def_py_c_method[static_method=False](
                method_arctan,
                "arctan",
                docs.DECIMAL_ARCTAN,
            )
            .def_py_c_method[static_method=False](
                method_arcsin,
                "arcsin",
                docs.DECIMAL_ARCSIN,
            )
            .def_py_c_method[static_method=False](
                method_arccos,
                "arccos",
                docs.DECIMAL_ARCCOS,
            )
            .def_py_c_method[static_method=False](
                method_expm1,
                "expm1",
                docs.DECIMAL_EXPM1,
            )
            .def_py_c_method[static_method=False](
                method_log1p,
                "log1p",
                docs.DECIMAL_LOG1P,
            )
            .def_py_c_method[static_method=False](
                method_sinh,
                "sinh",
                docs.DECIMAL_SINH,
            )
            .def_py_c_method[static_method=False](
                method_cosh,
                "cosh",
                docs.DECIMAL_COSH,
            )
            .def_py_c_method[static_method=False](
                method_tanh,
                "tanh",
                docs.DECIMAL_TANH,
            )
            .def_py_c_method[static_method=False](
                method_arcsinh,
                "arcsinh",
                docs.DECIMAL_ARCSINH,
            )
            .def_py_c_method[static_method=False](
                method_arccosh,
                "arccosh",
                docs.DECIMAL_ARCCOSH,
            )
            .def_py_c_method[static_method=False](
                method_arctanh,
                "arctanh",
                docs.DECIMAL_ARCTANH,
            )
            .def_py_c_method[static_method=False](
                method_gamma,
                "gamma",
                docs.DECIMAL_GAMMA,
            )
            .def_py_c_method[static_method=False](
                method_lgamma,
                "lgamma",
                docs.DECIMAL_LGAMMA,
            )
            .def_py_c_method[static_method=False](
                method_digamma,
                "digamma",
                docs.DECIMAL_DIGAMMA,
            )
            .def_py_c_method[static_method=False](
                method_beta,
                "beta",
                docs.DECIMAL_BETA,
            )
            .def_py_c_method[static_method=False](
                method_erf,
                "erf",
                docs.DECIMAL_ERF,
            )
            .def_py_c_method[static_method=False](
                method_erfc,
                "erfc",
                docs.DECIMAL_ERFC,
            )
            .def_py_c_method[static_method=False](
                method_zeta,
                "zeta",
                docs.DECIMAL_ZETA,
            )
            .def_py_c_method[static_method=False](
                method_arctan2,
                "arctan2",
                docs.DECIMAL_ARCTAN2,
            )
            .def_py_c_method[static_method=False](
                method_hypot,
                "hypot",
                docs.DECIMAL_HYPOT,
            )
            .def_py_c_method[static_method=False](
                method_to_integral,
                "to_integral_value",
                docs.DECIMAL_TO_INTEGRAL_VALUE,
            )
            .def_py_c_method[static_method=False](
                method_to_integral,
                "to_integral",
                docs.DECIMAL_TO_INTEGRAL,
            )
            .def_py_c_method[static_method=False](
                fastcall_round,
                "__round__",
                (
                    "__round__($self, ndigits=None, /)\n--\n\nThe nearest"
                    " `int`, or the value rounded to `ndigits` places."
                ),
            )
            # --- comparison ---------------------------------------------
            .def_method[reported[bigdecimal_compare]](
                "compare", docs.DECIMAL_COMPARE
            )
            .def_method[reported[bigdecimal_max]]("max", docs.DECIMAL_MAX)
            .def_method[reported[bigdecimal_min]]("min", docs.DECIMAL_MIN)
            # --- the `decimal.Decimal` method surface -------------------
            .def_method[reported[bigdecimal_fma]]("fma", docs.DECIMAL_FMA)
            .def_method[reported[bigdecimal_normalize]](
                "normalize", docs.DECIMAL_NORMALIZE
            )
            .def_method[bigdecimal_adjusted]("adjusted", docs.DECIMAL_ADJUSTED)
            .def_method[bigdecimal_scaleb]("scaleb", docs.DECIMAL_SCALEB)
            .def_method[bigdecimal_copy_abs]("copy_abs", docs.DECIMAL_COPY_ABS)
            .def_method[bigdecimal_copy_negate](
                "copy_negate", docs.DECIMAL_COPY_NEGATE
            )
            .def_method[reported[bigdecimal_copy_sign]](
                "copy_sign", docs.DECIMAL_COPY_SIGN
            )
            .def_method[reported[bigdecimal_same_quantum]](
                "same_quantum", docs.DECIMAL_SAME_QUANTUM
            )
            .def_method[bigdecimal_is_zero]("is_zero", docs.DECIMAL_IS_ZERO)
            .def_method[bigdecimal_is_signed](
                "is_signed", docs.DECIMAL_IS_SIGNED
            )
            .def_method[bigdecimal_is_finite](
                "is_finite", docs.DECIMAL_IS_FINITE
            )
            .def_method[bigdecimal_is_nan]("is_nan", docs.DECIMAL_IS_NAN)
            .def_method[bigdecimal_is_infinite](
                "is_infinite", docs.DECIMAL_IS_INFINITE
            )
            .def_method[bigdecimal_is_canonical](
                "is_canonical", docs.DECIMAL_IS_CANONICAL
            )
            .def_method[bigdecimal_canonical](
                "canonical", docs.DECIMAL_CANONICAL
            )
            .def_method[bigdecimal_conjugate](
                "conjugate", docs.DECIMAL_CONJUGATE
            )
            .def_method[bigdecimal_radix]("radix", docs.DECIMAL_RADIX)
            .def_method[bigdecimal_copy]("copy", docs.DECIMAL_COPY)
            # --- digits, neighbours and the total order -----------------
            .def_method[reported[bigdecimal_remainder_near]](
                "remainder_near", docs.DECIMAL_REMAINDER_NEAR
            )
            .def_method[reported[bigdecimal_next_plus]](
                "next_plus", docs.DECIMAL_NEXT_PLUS
            )
            .def_method[reported[bigdecimal_next_minus]](
                "next_minus", docs.DECIMAL_NEXT_MINUS
            )
            .def_method[reported[bigdecimal_next_toward]](
                "next_toward", docs.DECIMAL_NEXT_TOWARD
            )
            .def_method[reported[bigdecimal_shift]]("shift", docs.DECIMAL_SHIFT)
            .def_method[reported[bigdecimal_rotate]](
                "rotate", docs.DECIMAL_ROTATE
            )
            .def_method[reported[bigdecimal_logical_and]](
                "logical_and", docs.DECIMAL_LOGICAL_AND
            )
            .def_method[reported[bigdecimal_logical_or]](
                "logical_or", docs.DECIMAL_LOGICAL_OR
            )
            .def_method[reported[bigdecimal_logical_xor]](
                "logical_xor", docs.DECIMAL_LOGICAL_XOR
            )
            .def_method[bigdecimal_logical_invert](
                "logical_invert", docs.DECIMAL_LOGICAL_INVERT
            )
            .def_method[reported[bigdecimal_logb]]("logb", docs.DECIMAL_LOGB)
            .def_method[reported[bigdecimal_compare_total]](
                "compare_total", docs.DECIMAL_COMPARE_TOTAL
            )
            .def_method[reported[bigdecimal_compare_total_mag]](
                "compare_total_mag", docs.DECIMAL_COMPARE_TOTAL_MAG
            )
            .def_method[reported[bigdecimal_compare]](
                "compare_signal", docs.DECIMAL_COMPARE_SIGNAL
            )
            .def_method[reported[bigdecimal_max_mag]](
                "max_mag", docs.DECIMAL_MAX_MAG
            )
            .def_method[reported[bigdecimal_min_mag]](
                "min_mag", docs.DECIMAL_MIN_MAG
            )
            .def_method[bigdecimal_number_class](
                "number_class", docs.DECIMAL_NUMBER_CLASS
            )
            .def_method[bigdecimal_is_qnan]("is_qnan", docs.DECIMAL_IS_QNAN)
            .def_method[bigdecimal_is_snan]("is_snan", docs.DECIMAL_IS_SNAN)
            .def_py_c_method[static_method=False](
                method_to_integral,
                "to_integral_exact",
                docs.DECIMAL_TO_INTEGRAL_EXACT,
            )
        )
        # --- the fixed-width type -----------------------------------
        ref decimal128_builder = m.add_type[Decimal128]("Decimal128")

        decimal128_builder._insert_slot(
            PyType_Slot(c_int(Py_nb_add), _fn_ptr_as_opaque(slot128_add))
        )
        decimal128_builder._insert_slot(
            PyType_Slot(
                c_int(Py_nb_subtract), _fn_ptr_as_opaque(slot128_subtract)
            )
        )
        decimal128_builder._insert_slot(
            PyType_Slot(
                c_int(Py_nb_multiply), _fn_ptr_as_opaque(slot128_multiply)
            )
        )
        decimal128_builder._insert_slot(
            PyType_Slot(
                c_int(Py_nb_true_divide),
                _fn_ptr_as_opaque(slot128_true_divide),
            )
        )
        decimal128_builder._insert_slot(
            PyType_Slot(c_int(Py_tp_hash), _fn_ptr_as_opaque(slot128_hash))
        )
        decimal128_builder._insert_slot(
            PyType_Slot(c_int(Py_tp_str), _fn_ptr_as_opaque(slot128_str))
        )
        decimal128_builder._insert_slot(
            PyType_Slot(
                c_int(Py_tp_richcompare),
                _fn_ptr_as_opaque(slot128_richcompare),
            )
        )

        _ = (
            decimal128_builder.def_py_init[decimal128_py_init]()
            .def_method[decimal128_to_string]("__str__")
            .def_method[decimal128_to_string](
                "to_string", docs.DECIMAL128_TO_STRING
            )
            .def_method[decimal128_to_repr]("__repr__")
            .def_method[decimal128_to_repr]("to_repr", docs.DECIMAL128_TO_REPR)
            .def_method[reported[decimal128_to_int]]("__int__")
            .def_method[decimal128_to_float]("__float__")
            .def_method[decimal128_bool]("__bool__")
            .def_method[decimal128_neg]("__neg__")
            .def_method[decimal128_pos]("__pos__")
            .def_method[decimal128_abs]("__abs__")
            .def_method[decimal128_sqrt]("sqrt", docs.DECIMAL128_SQRT)
            .def_method[decimal128_exp]("exp", docs.DECIMAL128_EXP)
            .def_method[decimal128_ln]("ln", docs.DECIMAL128_LN)
            .def_method[decimal128_log10]("log10", docs.DECIMAL128_LOG10)
            .def_method[decimal128_sin]("sin", docs.DECIMAL128_SIN)
            .def_method[decimal128_cos]("cos", docs.DECIMAL128_COS)
            .def_method[decimal128_tan]("tan", docs.DECIMAL128_TAN)
            .def_method[reported[decimal128_quantize]](
                "quantize", docs.DECIMAL128_QUANTIZE
            )
            .def_method[reported[decimal128_floordiv]]("__floordiv__")
            .def_method[reported[decimal128_rfloordiv]]("__rfloordiv__")
            .def_method[reported[decimal128_mod]]("__mod__")
            .def_method[reported[decimal128_rmod]]("__rmod__")
            .def_method[reported[decimal128_divmod]]("__divmod__")
            .def_method[reported[decimal128_power]]("__pow__")
            .def_method[reported[decimal128_round]]("_round")
            .def_method[decimal128_to_ieee754_hex]("_to_ieee754_hex")
            .def_method[reported[decimal128_from_ieee754_hex]](
                "_from_ieee754_hex"
            )
            .def_method[reported[decimal128_to_decimal]](
                "to_decimal", docs.DECIMAL128_TO_DECIMAL
            )
            .def_method[decimal128_cot]("cot", docs.DECIMAL128_COT)
            .def_method[decimal128_sec]("sec", docs.DECIMAL128_SEC)
            .def_method[decimal128_csc]("csc", docs.DECIMAL128_CSC)
            .def_method[decimal128_cbrt]("cbrt", docs.DECIMAL128_CBRT)
            .def_method[reported[decimal128_normalize]](
                "normalize", docs.DECIMAL128_NORMALIZE
            )
            .def_method[decimal128_root]("root", docs.DECIMAL128_ROOT)
            .def_method[decimal128_log]("log", docs.DECIMAL128_LOG)
            .def_method[reported[decimal128_fma]]("fma", docs.DECIMAL128_FMA)
            .def_method[reported[decimal128_max]]("max", docs.DECIMAL128_MAX)
            .def_method[reported[decimal128_min]]("min", docs.DECIMAL128_MIN)
            .def_method[reported[decimal128_same_quantum]](
                "same_quantum", docs.DECIMAL128_SAME_QUANTUM
            )
            .def_method[decimal128_adjusted](
                "adjusted", docs.DECIMAL128_ADJUSTED
            )
            .def_method[decimal128_is_zero]("is_zero", docs.DECIMAL128_IS_ZERO)
            .def_method[decimal128_is_signed](
                "is_signed", docs.DECIMAL128_IS_SIGNED
            )
            .def_method[decimal128_is_integer](
                "is_integer", docs.DECIMAL128_IS_INTEGER
            )
            .def_method[reported[decimal128_rdivmod]]("__rdivmod__")
            .def_method[reported[decimal128_rpower]]("__rpow__")
        )

        # --- the integer type ---------------------------------------
        register_bigint(m)

        return m.finalize()
    except e:
        abort(String("error creating _decimo Python module: ", e))


# ===----------------------------------------------------------------------=== #
# Helper functions
# ===----------------------------------------------------------------------=== #


@always_inline
def is_same_type(a: PythonObject, b: PythonObject) raises -> Bool:
    """Whether two objects have the very same Python type.

    `Python.type()` calls `PyObject_Type`, which takes a new reference and
    wraps it in a `PythonObject` that has to be released again. Doing that
    twice per operation cost more than the addition underneath it. The type of
    an object is a plain field of its header, so read the field and compare the
    pointers: no refcount, no allocation, no call into CPython at all.
    """
    ref cpython = Python().cpython()
    return cpython.Py_TYPE(a._obj_ptr) == cpython.Py_TYPE(b._obj_ptr)


def raise_as[
    exception: StaticString
](message: StaticString) raises -> PythonObject:
    """Fail with a particular Python exception type.

    The binding wrapper turns any Mojo `Error` that escapes into a plain
    `Exception`, which is no use to a caller writing
    `except ZeroDivisionError`. So set the error indicator here and hand
    CPython a null pointer, which is exactly what a failing C function does.
    The wrapper only overwrites the indicator when an error escapes, and here
    none does.

    The message is written out rather than taken from the Mojo error, whose
    text is a whole traceback with terminal colours in it.
    """
    _set_python_error(Error(message), ExceptionType(exception))
    return PythonObject(from_owned=PyObjectPtr())


def set_library_error(
    error: Error, otherwise: ExceptionType, is_division: Bool = False
) -> PyObjectPtr:
    """Fail with the Python exception that fits an error of the library.

    Args:
        error: What the library raised.
        otherwise: The exception for an error without a kind of its own.
        is_division: Whether to say "division by zero", as Python does.

    Returns:
        A null pointer, which is what a failing C function returns.
    """
    var known = BaseError(error)
    var message = known.message
    var exception = otherwise
    if known.kind == .zero_division:
        exception = ExceptionType("PyExc_ZeroDivisionError")
        if is_division:
            message = "division by zero"
    elif known.kind == .overflow:
        exception = ExceptionType("PyExc_OverflowError")
    elif known.kind == .value:
        exception = ExceptionType("PyExc_ValueError")
    elif known.kind == .type:
        exception = ExceptionType("PyExc_TypeError")
    elif known.kind == .index:
        exception = ExceptionType("PyExc_IndexError")
    elif known.kind == .key:
        exception = ExceptionType("PyExc_KeyError")
    elif known.kind == .runtime:
        exception = ExceptionType("PyExc_RuntimeError")
    return raise_python_exception(Error(_one_line(message)), exception)


def failed(error: Error) -> PythonObject:
    """What a method returns when the library raises, if no kind fits."""
    return PythonObject(
        from_owned=set_library_error(error, ExceptionType("PyExc_Exception"))
    )


def reported[
    method: def(PythonObject) thin raises -> PythonObject
](py_self: PythonObject) raises -> PythonObject:
    """`method`, with its errors turned into Python's."""
    try:
        return method(py_self)
    except e:
        return failed(e)


def reported[
    method: def(PythonObject, PythonObject) thin raises -> PythonObject
](py_self: PythonObject, other: PythonObject) raises -> PythonObject:
    """`method`, with its errors turned into Python's."""
    try:
        return method(py_self, other)
    except e:
        return failed(e)


def reported[
    method: def(
        PythonObject, PythonObject, PythonObject
    ) thin raises -> PythonObject
](
    py_self: PythonObject, other: PythonObject, third: PythonObject
) raises -> PythonObject:
    """`method`, with its errors turned into Python's."""
    try:
        return method(py_self, other, third)
    except e:
        return failed(e)


def function_failed(error: Error, message: String) -> PyObjectPtr:
    """Fail with `message` if the argument is outside the domain, or with the
    error itself if it says something else, such as a result out of range."""
    var kind = BaseError(error).kind
    if kind == .zero_division:
        # A pole, such as `cot(0)`.
        return raise_python_exception(
            Error(message), ExceptionType("PyExc_ZeroDivisionError")
        )
    if kind == .overflow or kind == .runtime or kind == .type:
        return set_library_error(error, ExceptionType("PyExc_ValueError"))
    return raise_python_exception(
        Error(message), ExceptionType("PyExc_ValueError")
    )


def method_failed(error: Error, message: String) -> PythonObject:
    """`function_failed()` for a method that returns a `PythonObject`."""
    return PythonObject(from_owned=function_failed(error, message))


def division_failed(error: Error) -> PythonObject:
    """What `//`, `%` and `divmod()` return when the library raises."""
    return PythonObject(
        from_owned=set_library_error(
            error, ExceptionType("PyExc_ValueError"), is_division=True
        )
    )


def not_implemented() raises -> PythonObject:
    """Python's `NotImplemented`, so an unsupported operand reads as a normal
    `TypeError` from the operator rather than a parse error from deep inside
    decimo. Only ever reached on the slow path, so the lookup does not matter.
    """
    return Python.import_module("builtins").NotImplemented


def convert_big_int(other: PythonObject) raises -> BigDecimal:
    """An `int` too wide for a machine word, or a `BigInt`."""
    if is_bigint(other._obj_ptr):
        return BigDecimal(bigint_of(other._obj_ptr)[])
    if Python().cpython().PyLong_Check(other._obj_ptr):
        return BigDecimal(int_to_bigint(other._obj_ptr))
    raise Error("no implicit conversion from this type")


def text_of(object: PythonObject) raises -> String:
    """`str(object)`, which raises where `String(object)` ends the process.

    That happens when `__str__` itself raises, as that of an `int` of more than
    4300 digits does, and when the text has half of a surrogate pair, which
    UTF-8 cannot write.
    """
    ref cpython = Python().cpython()
    var text = cpython.PyObject_Str(object._obj_ptr)
    if not text:
        cpython.PyErr_Clear()
        raise Error("the argument has no text form")
    var owned = PythonObject(from_owned=text)
    var borrowed = cpython.PyUnicode_AsUTF8AndSize(owned._obj_ptr)
    if not borrowed:
        cpython.PyErr_Clear()
        raise Error("the argument has characters that cannot be read")
    return String(borrowed.value())


def _stripped(text: PythonObject) raises -> String:
    """A `str` without the whitespace around it, whatever a subclass does."""
    return text_of(Python.import_module("builtins").str.strip(text))


def _shown_text(text: PythonObject) raises -> String:
    """A `str` for a message, on one line and in quotation marks."""
    return text_of(Python.import_module("builtins").repr(text))


def integer_of(truncated: BigDecimal) raises -> PythonObject:
    """The Python `int` of a decimal without a fraction, of any size."""
    var value = BigInt.from_biguint(truncated.coefficient)
    if value.is_zero():
        return bigint_to_int(value)
    if truncated.scale < 0:
        try:
            value *= BigInt(10).power(-truncated.scale)
        except:
            return raise_as["PyExc_OverflowError"](
                "the number is too large for an int"
            )
    elif truncated.scale > 0:
        value = value // BigInt(10).power(truncated.scale)
    if truncated.sign:
        value = -value
    return bigint_to_int(value)


def convert_operand(other: PythonObject) raises -> BigDecimal:
    """Convert the right operand of an arithmetic operator, or refuse.

    `decimal.Decimal` allows exactly one implicit conversion in arithmetic,
    from `int`. A `float` is refused on purpose -- mixing binary and decimal
    fractions silently is the mistake the type exists to prevent -- and so is
    a `str`. The caller turns the refusal into `NotImplemented`, which is what
    makes the operator raise an ordinary `TypeError`.

    Recognising the `int` is a pointer comparison against CPython's `int` type,
    and reading it is one call. It used to build a throwaway Python `0` just to
    ask what type it was, then format the operand as text and parse the text
    back -- which is why `d + 2` cost twice what `d + d` did.
    """
    ref cpython = Python().cpython()
    if cpython.PyLong_Check(other._obj_ptr):
        var value = cpython.PyLong_AsSsize_t(other._obj_ptr)
        # Anything wider than a machine word comes back as -1 with the error
        # indicator set. -1 is also a perfectly good integer, so the indicator
        # has to be consulted -- but only for that one value, and asking costs
        # a call into CPython.
        if value != -1:
            return BigDecimal.from_integral_scalar(Int64(value))
        if not cpython.PyErr_Occurred():
            return BigDecimal.from_integral_scalar(Int64(-1))
        cpython.PyErr_Clear()
    ref cell = state()[]
    if cpython.Py_TYPE(other._obj_ptr) == decimal128_type_ptr(cell):
        # The fixed-width type on the other side of the operator. Widening
        # loses nothing -- 29 digits and a scale of 28 both fit -- so a mixed
        # expression settles in `Decimal`, which is where the reflected
        # operator sends it.
        return BigDecimal(String(_value128_of(other._obj_ptr)[]))
    return convert_big_int(other)


def from_python_float(other: PythonObject) raises -> BigDecimal:
    """Read a Python float exactly, the way `decimal.Decimal(float)` does.

    What that produces is the number the float really is: `Decimal(0.1)` is
    the 55-digit value, not `0.1`.
    """
    ref cpython = Python().cpython()
    if cpython.PyFloat_Check(other._obj_ptr):
        return BigDecimal.from_float_scalar(
            Float64(cpython.PyFloat_AsDouble(other._obj_ptr))
        )
    # Something that merely looks like a float. `repr()` of a float is by
    # definition the shortest string that reads back as the same double, so the
    # text detour loses nothing.
    return BigDecimal.from_float_scalar(Float64(text_of(other)))


def convert_comparand(other: PythonObject) raises -> BigDecimal:
    """Convert the right operand of a comparison, or refuse.

    Comparison is looser than arithmetic, again following `decimal.Decimal`:
    a `float` compares fine, because comparing is not the operation that
    quietly loses the distinction.

    The float is converted exactly, so `Decimal("0.1") == 0.1` is False --
    the float is not one tenth, and saying so is the whole point of a decimal
    type.
    """
    ref cpython = Python().cpython()
    if cpython.PyFloat_CheckExact(other._obj_ptr):
        return BigDecimal.from_float_scalar(
            Float64(cpython.PyFloat_AsDouble(other._obj_ptr))
        )
    if cpython.PyFloat_Check(other._obj_ptr):
        return from_python_float(other)
    return convert_operand(other)


def _wrong_type(
    error: Error, value: PythonObject, type_name: String
) raises -> BaseError:
    """The error for an operand of a named method that cannot be read.

    An operand of the wrong type gets the `TypeError` of `decimal`. Any other
    error, such as an `int` that is too large, stays as it is.
    """
    var known = BaseError(error)
    if known.kind != .other:
        return known^
    var name = text_of(Python.import_module("builtins").type(value).__name__)
    return TypeError(t"conversion from {name} to {type_name} is not supported")


def _whole_number(value: PythonObject) raises -> Int:
    """`int(value)`, for an argument that counts digits."""
    try:
        return Int(py=value)
    except:
        pass
    var number: PythonObject
    try:
        number = Python.import_module("builtins").int(value)
    except:
        raise TypeError("an integer is required")
    return _index(number)


def _index(value: PythonObject) raises -> Int:
    """An argument that has to be an integer already."""
    try:
        return Int(py=value)
    except:
        if Python().cpython().PyLong_Check(value._obj_ptr):
            raise ValueError("the integer is too large")
        raise TypeError("an integer is required")


def as_decimal(
    py_self: PythonObject, py_value: PythonObject
) raises -> BigDecimal:
    """The operand of a named method, which is a decimal or an int.

    Named methods (`quantize`, `compare`, `fma`, ...) accept the same operands
    as the operators do, but they raise rather than returning `NotImplemented`,
    because there is no reflected form for Python to fall back to. `py_self` is
    only there to name the type: comparing against it is how the fast path
    recognises another decimal without a checked downcast.
    """
    if is_same_type(py_value, py_self):
        return py_value.unchecked_downcast_value_ptr[BigDecimal]()[].copy()
    return _converted(py_value)


def _converted(value: PythonObject) raises -> BigDecimal:
    """`convert_operand()` for a named method, with the `TypeError`."""
    try:
        return convert_operand(value)
    except e:
        raise _wrong_type(e, value, "Decimal")


def rounding_from(py_mode: PythonObject) raises -> RoundingMode:
    """Turn `decimal`'s rounding-mode string into a `RoundingMode`.

    `None` means the context's current mode, as in `decimal`.
    """
    if py_mode is PythonObject(None):
        return settings(state()[]).rounding
    var name: String
    try:
        name = text_of(py_mode)
    except:
        raise TypeError("the rounding mode must be a str")
    if name == "ROUND_HALF_EVEN":
        return RoundingMode.ROUND_HALF_EVEN
    if name == "ROUND_HALF_UP":
        return RoundingMode.ROUND_HALF_UP
    if name == "ROUND_HALF_DOWN":
        return RoundingMode.ROUND_HALF_DOWN
    if name == "ROUND_DOWN":
        return RoundingMode.ROUND_DOWN
    if name == "ROUND_UP":
        return RoundingMode.ROUND_UP
    if name == "ROUND_CEILING":
        return RoundingMode.ROUND_CEILING
    if name == "ROUND_FLOOR":
        return RoundingMode.ROUND_FLOOR
    raise TypeError(t"unknown rounding mode: {shortened(name)}")


@always_inline
def arg_or_none(args: PythonObject, index: Int) raises -> PythonObject:
    """The positional argument at `index`, or `None` if it was not given."""
    if len(args) > index:
        return args[index]
    return PythonObject(None)


# ===----------------------------------------------------------------------=== #
# Construction and text
# ===----------------------------------------------------------------------=== #


def _from_components(components: PythonObject) raises -> BigDecimal:
    """Build a decimal from `(sign, digits, exponent)`, as `as_tuple()` gives.

    Args:
        components: The three-part tuple or list.

    Returns:
        The value it describes.

    Raises:
        Error: If it is not three parts, if a digit is not a digit, or if the
            exponent is one of `decimal`'s special strings -- `"F"`, `"n"`,
            `"N"` -- which stand for infinity and the NaNs that decimo does
            not have.
    """
    if len(components) != 3:
        raise Error(
            "a decimal built from a tuple needs three parts: sign, digits and"
            " exponent"
        )
    var exponent = components[2]
    var builtins = Python.import_module("builtins")
    if builtins.isinstance(exponent, builtins.str):
        raise Error(
            "decimo has no infinities or NaNs, and those are what an exponent"
            " of 'F', 'n' or 'N' asks for"
        )

    var text = String("")
    var digits = components[1]
    for digit in digits:
        var value = Int(py=digit)
        if value < 0 or value > 9:
            raise Error("a digit of a decimal must be between 0 and 9")
        text += String(value)
    if text == "":
        text = "0"

    var places = Int(py=exponent)
    if places < -MAX_SCALE or places > MAX_SCALE:
        raise Error("the exponent of a decimal is out of range")
    var result = BigDecimal(
        BigUInt.from_string(text), -places, Int(py=components[0]) != 0
    )
    return result^


def bigdecimal_py_init(
    out self: BigDecimal, args: PythonObject, kwargs: PythonObject
) raises:
    """Construct a BigDecimal from a single argument (string, int, or float).

    Usage from Python:
        Decimal("3.14")
        Decimal("1.234,56", separator=".", decimal_point=",")
        Decimal(42)
        Decimal(3.14)          # read exactly, like decimal.Decimal
        Decimal((0, (1, 2), -1))  # sign, digits, exponent -- as_tuple()'s form
        Decimal()              # zero
    """
    var given = constructor_argument(args, kwargs, "Decimal")
    if not given:
        self = BigDecimal.zero()
        return
    # A float is read exactly, like `decimal.Decimal(float)`. Everything else
    # -- str, int, another Decimal -- goes through its string form.
    ref cpython = Python().cpython()
    var argument = given.take()

    # An `int` without the text detour. `Decimal(n)` inside a loop is how
    # every series in `python/benchmarks/workload.py` is written, and
    # formatting the integer and parsing it back was most of what it cost.
    # `PyLong_Check` rather than `CheckExact`, so `Decimal(True)` is
    # `Decimal("1")` as it is in `decimal`. Formatting the operand as text and
    # parsing it back gave "True", which parsed as nothing at all.
    if cpython.PyLong_Check(argument._obj_ptr):
        var value = cpython.PyLong_AsSsize_t(argument._obj_ptr)
        if value != -1:
            self = BigDecimal.from_integral_scalar(Int64(value))
            return
        if not cpython.PyErr_Occurred():
            self = BigDecimal.from_integral_scalar(Int64(-1))
            return
        cpython.PyErr_Clear()
        self = BigDecimal(int_to_bigint(argument._obj_ptr))
        return

    if cpython.PyFloat_Check(argument._obj_ptr):
        try:
            self = from_python_float(argument)
            return
        except e:
            # The caller shows the text of the error, so it has to be one line.
            raise Error(BaseError(e).message)

    # `Decimal(x)` where `x` is already one. Through the text and back it cost
    # 348 ns against `decimal`'s 41; the value is right there to copy. The
    # check sits here rather than at the top so that `Decimal(n)` for an int,
    # which every series in the benchmarks writes in a loop, does not pay the
    # global lookup for the type pointer.
    if cpython.Py_TYPE(argument._obj_ptr) == decimal_type_ptr(state()[]):
        self = argument.unchecked_downcast_value_ptr[BigDecimal]()[].copy()
        return

    if is_bigint(argument._obj_ptr):
        self = BigDecimal(bigint_of(argument._obj_ptr)[])
        return

    # A `str` is parsed out of CPython's own buffer. `String(argument)` would
    # allocate a Mojo string and copy the text into it first, which for
    # `Decimal("10000.00")` was a third of the call.
    var borrowed = cpython.PyUnicode_AsUTF8AndSize(argument._obj_ptr)
    if borrowed:
        try:
            self = BigDecimal(borrowed.value())
            return
        except:
            pass
        # `int()` and `float()` allow whitespace around the number, such as
        # the end of a line. Only text that did not parse pays for this.
        try:
            self = BigDecimal(_stripped(argument))
            return
        except e:
            var message = BaseError(e).message
            if "`separator=" in message:
                # A comma or a space: say what to do about it.
                raise Error(_one_line(message))
            raise Error(
                "could not parse as a decimal: " + _shown_text(argument)
            )
    # Not a string. Whatever it is, its `__str__` may still be a number.
    cpython.PyErr_Clear()

    # The Mojo error carries a whole traceback with terminal colours in it,
    # which is not what a Python programmer should see from a constructor.
    try:
        self = BigDecimal(text_of(argument))
    except:
        # `as_tuple()`'s own form, so that the round trip closes: sign, the
        # digits one by one, and the exponent. Asked here, where the parse
        # has already given up, rather than before it: `Decimal("10000.00")`
        # is the hottest constructor there is and must not pay for a check
        # that a tuple argument can pay for itself.
        var builtins = Python.import_module("builtins")
        if builtins.isinstance(
            argument, Python.tuple(builtins.tuple, builtins.list)
        ):
            self = _from_components(argument)
            return
        var shown: String
        try:
            shown = text_of(argument)
        except:
            shown = "the argument has no text form"
        raise Error(String("could not parse as a decimal: ", shown))


def bigdecimal_to_string(py_self: PythonObject) raises -> PythonObject:
    """Return the decimal as a plain string, e.g. '3.14'.

    Through `to_string()` rather than `String(value)`: the first builds the
    text in one buffer it then owns, the second goes through a writer and
    copies it again.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return PythonObject(self_ptr[].to_string())


def bigdecimal_to_repr(py_self: PythonObject) raises -> PythonObject:
    """Return the repr string: `Decimal('3.14')`.

    Single quotes, because that is what `decimal.Decimal` prints and a repr
    turns up in doctests, logs and error messages where the difference shows.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return PythonObject("Decimal('" + String(self_ptr[]) + "')")


def bigdecimal_to_eng_string(py_self: PythonObject) raises -> PythonObject:
    """Return the value in engineering notation."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return PythonObject(self_ptr[].to_eng_string())


def bigdecimal_components(py_self: PythonObject) raises -> PythonObject:
    """Return `(sign, coefficient_digits, exponent)` as plain Python values.

    The building block for everything `decimo/__init__.py` does in Python:
    `as_tuple()`, `as_integer_ratio()` and `__hash__` are all a few lines once
    they have the three parts. The coefficient comes back as a string rather
    than a tuple of digits because Python turns it into an `int` in one step,
    which is what two of those three want.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var parts = self_ptr[].as_tuple()
    var text = String(capacity_bytes=len(parts[1]) + 1)
    for digit in parts[1]:
        text += String(digit)
    return Python.tuple(
        PythonObject(parts[0]), PythonObject(text), PythonObject(parts[2])
    )


# ===----------------------------------------------------------------------=== #
# Arithmetic
#
# Each of these takes the same shape: trust `self`, and take the fast path for
# `other` only when it is the same type. The reflected forms are only ever
# reached when the left operand is not a decimal, so they always convert.
#
# `+`, `-`, `*`, `/`, `**`, `%` and the remainder from `divmod` round to the
# context precision, which is what `decimal` does. `//` and the quotient from
# `divmod` do not: they are exact by definition, and where `decimal` raises
# InvalidOperation because that exact quotient has more digits than the
# context allows, decimo returns it.
# ===----------------------------------------------------------------------=== #


def bigdecimal_add(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self + other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    ref cell = state()[]
    var digits = settings(cell).precision
    var result: BigDecimal
    if is_same_type(other, py_self):
        result = self_ptr[].add(
            other.unchecked_downcast_value_ptr[BigDecimal]()[], digits
        )
    else:
        var converted: BigDecimal
        try:
            converted = convert_operand(other)
        except:
            return not_implemented()
        result = self_ptr[].add(converted, digits)
    return new_decimal(cell, result^)


def bigdecimal_radd(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return other + self."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    try:
        converted = convert_operand(other)
    except:
        return not_implemented()
    var result = converted.add(self_ptr[], precision())
    return new_decimal(state()[], result^)


def bigdecimal_sub(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self - other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    ref cell = state()[]
    var digits = settings(cell).precision
    var result: BigDecimal
    if is_same_type(other, py_self):
        result = self_ptr[].subtract(
            other.unchecked_downcast_value_ptr[BigDecimal]()[], digits
        )
    else:
        var converted: BigDecimal
        try:
            converted = convert_operand(other)
        except:
            return not_implemented()
        result = self_ptr[].subtract(converted, digits)
    return new_decimal(cell, result^)


def bigdecimal_rsub(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return other - self."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    try:
        converted = convert_operand(other)
    except:
        return not_implemented()
    var result = converted.subtract(self_ptr[], precision())
    return new_decimal(state()[], result^)


def bigdecimal_mul(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self * other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    ref cell = state()[]
    var digits = settings(cell).precision
    var result: BigDecimal
    if is_same_type(other, py_self):
        result = self_ptr[].multiply(
            other.unchecked_downcast_value_ptr[BigDecimal]()[], digits
        )
    else:
        var converted: BigDecimal
        try:
            converted = convert_operand(other)
        except:
            return not_implemented()
        result = self_ptr[].multiply(converted, digits)
    return new_decimal(cell, result^)


def bigdecimal_rmul(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return other * self."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    try:
        converted = convert_operand(other)
    except:
        return not_implemented()
    var result = converted.multiply(self_ptr[], precision())
    return new_decimal(state()[], result^)


def bigdecimal_div(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self / other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    ref cell = state()[]
    var digits = settings(cell).precision
    var result: BigDecimal
    if is_same_type(other, py_self):
        try:
            result = self_ptr[].true_divide(
                other.unchecked_downcast_value_ptr[BigDecimal]()[], digits
            )
        except e:
            return division_failed(e)
    else:
        var converted: BigDecimal
        try:
            converted = convert_operand(other)
        except:
            return not_implemented()
        try:
            result = self_ptr[].true_divide(converted, digits)
        except e:
            return division_failed(e)
    return new_decimal(cell, result^)


def bigdecimal_rdiv(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return other / self."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    try:
        converted = convert_operand(other)
    except:
        return not_implemented()
    var result: BigDecimal
    try:
        result = converted.true_divide(self_ptr[], precision())
    except e:
        return division_failed(e)
    return new_decimal(state()[], result^)


def bigdecimal_floordiv(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self // other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    if is_same_type(other, py_self):
        converted = other.unchecked_downcast_value_ptr[BigDecimal]()[].copy()
    else:
        try:
            converted = convert_operand(other)
        except:
            return not_implemented()
    var result: BigDecimal
    try:
        result = self_ptr[] // converted
    except e:
        return division_failed(e)
    return new_decimal(state()[], result^)


def bigdecimal_rfloordiv(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return other // self."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    try:
        converted = convert_operand(other)
    except:
        return not_implemented()
    var result: BigDecimal
    try:
        result = converted // self_ptr[]
    except e:
        return division_failed(e)
    return new_decimal(state()[], result^)


def bigdecimal_mod(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self % other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    if is_same_type(other, py_self):
        converted = other.unchecked_downcast_value_ptr[BigDecimal]()[].copy()
    else:
        try:
            converted = convert_operand(other)
        except:
            return not_implemented()
    var result: BigDecimal
    try:
        result = round_to_context(self_ptr[] % converted)
    except e:
        return division_failed(e)
    return new_decimal(state()[], result^)


def bigdecimal_rmod(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return other % self."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    try:
        converted = convert_operand(other)
    except:
        return not_implemented()
    var result: BigDecimal
    try:
        result = round_to_context(converted % self_ptr[])
    except e:
        return division_failed(e)
    return new_decimal(state()[], result^)


def bigdecimal_divmod(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return divmod(self, other)."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    if is_same_type(other, py_self):
        converted = other.unchecked_downcast_value_ptr[BigDecimal]()[].copy()
    else:
        try:
            converted = convert_operand(other)
        except:
            return not_implemented()
    var pair: Tuple[BigDecimal, BigDecimal]
    try:
        pair = self_ptr[].__divmod__(converted)
    except e:
        return division_failed(e)
    ref cell = state()[]
    return Python.tuple(
        new_decimal(cell, pair[0].copy()),
        new_decimal(cell, round_to_context(pair[1].copy())),
    )


def bigdecimal_rdivmod(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return divmod(other, self)."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    try:
        converted = convert_operand(other)
    except:
        return not_implemented()
    var pair: Tuple[BigDecimal, BigDecimal]
    try:
        pair = converted.__divmod__(self_ptr[])
    except e:
        return division_failed(e)
    ref cell = state()[]
    return Python.tuple(
        new_decimal(cell, pair[0].copy()),
        new_decimal(cell, round_to_context(pair[1].copy())),
    )


def _power(
    py_self: PythonObject,
    other: PythonObject,
    modulus: PythonObject,
    reflected: Bool,
) raises -> PythonObject:
    """The shared body of `__pow__` and `__rpow__`.

    Args:
        py_self: The decimal the method was called on.
        other: The other operand.
        modulus: The third argument of `pow()`, or `None`.
        reflected: Whether `other` is the base rather than the exponent.

    Returns:
        The power, rounded to the context, or the modular power when a
        modulus is given.

    Raises:
        Error: If the operands cannot be converted, or if a modular power is
            asked for with something other than whole numbers.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted: BigDecimal
    if is_same_type(other, py_self):
        converted = other.unchecked_downcast_value_ptr[BigDecimal]()[].copy()
    else:
        try:
            converted = convert_operand(other)
        except:
            return not_implemented()
    var base = converted.copy() if reflected else self_ptr[].copy()
    var exponent = self_ptr[].copy() if reflected else converted.copy()
    if modulus is not PythonObject(None):
        var divisor: BigDecimal
        if is_same_type(modulus, py_self):
            divisor = modulus.unchecked_downcast_value_ptr[
                BigDecimal
            ]()[].copy()
        else:
            try:
                divisor = convert_operand(modulus)
            except:
                return not_implemented()
        return new_decimal(state()[], _modular_power(base, exponent, divisor))
    var result = _power_to_context(base, exponent)
    return new_decimal(state()[], result^)


def _modular_power(
    base: BigDecimal, exponent: BigDecimal, modulus: BigDecimal
) raises -> BigDecimal:
    """`pow(base, exponent, modulus)`, the three-argument form.

    Args:
        base: The base. It must be a whole number.
        exponent: The exponent. It must be a whole number, and not negative.
        modulus: The modulus. It must be a whole number, and not zero.

    Returns:
        `base ** exponent % modulus`, computed by repeated squaring rather than
        by raising the base first. As with `%`, the result has the sign of the
        power, and the sign of the modulus does not matter.

    Raises:
        Error: If any of the three is not a whole number, if the exponent is
            negative or has too many digits, if the modulus is zero, or for
            zero to the power zero. `decimal` refuses all of those too.
    """
    if (
        not base.is_integer()
        or not exponent.is_integer()
        or not modulus.is_integer()
    ):
        raise Error("pow() with three arguments needs whole numbers")
    if exponent.is_negative() and not exponent.is_zero():
        raise Error("pow() with three arguments needs a non-negative exponent")
    if modulus.is_zero():
        raise Error("pow() with three arguments needs a non-zero modulus")
    if base.is_zero() and exponent.is_zero():
        raise Error("zero to the power zero is undefined")
    if base.is_zero():
        return BigDecimal.zero()
    if exponent.is_zero():
        return BigDecimal.one() % modulus
    # An exponent written as `1E+1000000000` would never finish, and a modulus
    # like that would not fit in memory.
    if exponent.scale < -MAX_POWER_ZEROS or modulus.scale < -MAX_POWER_ZEROS:
        raise Error("pow() with three arguments has too large an argument")
    var divisor = BigInt.from_string(abs(modulus).to_string(force_plain=True))
    # The zeros at the end of the exponent stay out of it: `b ** (e * 10)` is
    # `(b ** e) ** 10`.
    var zeros = max(0, -exponent.scale)
    var digits = BigDecimal(
        exponent.coefficient.copy(), max(0, exponent.scale), False
    )
    var power = BigInt.from_string(digits.to_string(force_plain=True))
    var result = BigInt.from_string(
        (abs(base) % abs(modulus)).to_string(force_plain=True)
    ).mod_pow(power, divisor)
    var ten = BigInt(10)
    for _ in range(zeros):
        result = result.mod_pow(ten, divisor)
    if base.is_negative() and zeros == 0 and power.words[0] & 1:
        result = -result
    return BigDecimal(result.to_string())


comptime MAX_POWER_ZEROS = 1_000_000
"""The most zeros at the end of `b` or `m` in `pow(a, b, m)`."""


def _power_to_context(
    base: BigDecimal, exponent: BigDecimal
) raises -> BigDecimal:
    """`base ** exponent` at the context precision and rounding.

    The context mode is applied by the library, which decides it rather than
    approximating with guard digits.
    """
    var context = settings(state()[])
    return base.power(context.precision, context.rounding, exponent=exponent)


def bigdecimal_neg(py_self: PythonObject) raises -> PythonObject:
    """Return -self, rounded to the context precision.

    Unary minus is an operation like any other in `decimal`, so it rounds.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = round_to_context(-(self_ptr[]))
    return new_decimal(state()[], result^)


def bigdecimal_pos(py_self: PythonObject) raises -> PythonObject:
    """Return +self, rounded to the context precision.

    This is not a no-op, and programs lean on that: `+value` is the usual way
    to bring a value computed at a wider working precision back to the one the
    context asks for. `decimal` behaves the same way.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = round_to_context(self_ptr[].copy())
    return new_decimal(state()[], result^)


def bigdecimal_abs(py_self: PythonObject) raises -> PythonObject:
    """Return abs(self), rounded to the context like `decimal`.

    `copy_abs()` is the one that does not round.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = round_to_context(abs(self_ptr[]))
    return new_decimal(state()[], result^)


def bigdecimal_bool(py_self: PythonObject) raises -> PythonObject:
    """Return whether self is non-zero."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return PythonObject(not self_ptr[].is_zero())


def bigdecimal_copy(py_self: PythonObject) raises -> PythonObject:
    """Return a copy of self. Backs `copy.copy()` and `copy.deepcopy()`."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = self_ptr[].copy()
    return new_decimal(state()[], result^)


# ===----------------------------------------------------------------------=== #
# Conversion to the built-in numeric types
# ===----------------------------------------------------------------------=== #


@always_inline
def float_builtin() raises -> PythonObject:
    """`builtins.float`, looked up once."""
    ref cell = state()[]
    if cell.float_function is PythonObject(None):
        cell.float_function = Python.import_module("builtins").float
    return cell.float_function


def bigdecimal_int(py_self: PythonObject) raises -> PythonObject:
    """Return int(self), truncating towards zero.

    Not through `BigDecimal.__int__`, which gives a 64-bit `Int` and so cannot
    carry a value with more than nineteen digits.
    Python's `int` has no such limit, and neither does `decimal`.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var truncated = self_ptr[].truncate()

    # Eighteen digits fit in a machine word, and nearly every value is that
    # small: `PyLong_FromSsize_t` then costs nothing, where the text detour
    # cost 250 ns. A negative scale is left to the slow path rather than
    # multiplied out here -- `Decimal("1E+3")` is a thousand, not a one.
    if truncated.scale == 0 and truncated.coefficient.number_of_digits() <= 18:
        var word = Int(truncated.coefficient.to_string())
        if truncated.sign:
            word = -word
        ref cpython = Python().cpython()
        return PythonObject(from_owned=cpython.PyLong_FromSsize_t(word))

    return integer_of(truncated)


def bigdecimal_float(py_self: PythonObject) raises -> PythonObject:
    """Return float(self).

    Also built from the text: `float(str)` in CPython is correctly rounded, and
    it accepts any number of digits, where `BigDecimal.__float__` currently
    does not.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return float_builtin()(PythonObject(String(self_ptr[])))


def bigdecimal_trunc(py_self: PythonObject) raises -> PythonObject:
    """Return math.trunc(self): the integer part, towards zero."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var truncated = self_ptr[].truncate()
    return integer_of(truncated)


def bigdecimal_floor(py_self: PythonObject) raises -> PythonObject:
    """Return math.floor(self)."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var value = self_ptr[].__floor__()
    return integer_of(value)


def bigdecimal_ceil(py_self: PythonObject) raises -> PythonObject:
    """Return math.ceil(self)."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var value = self_ptr[].__ceil__()
    return integer_of(value)


def bigdecimal_round(
    mut py_self: PythonObject, mut args: PythonObject
) raises -> PythonObject:
    """Return round(self) or round(self, ndigits).

    With no argument Python expects an `int` back, and with one it expects the
    same type as the input -- which is what `decimal` does too.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if len(args) == 0 or args[0] is PythonObject(None):
        var value = self_ptr[].round(0, RoundingMode.ROUND_HALF_EVEN)
        return integer_of(value)
    var result = self_ptr[].round(Int(py=args[0]), RoundingMode.ROUND_HALF_EVEN)
    return new_decimal(state()[], result^)


# ===----------------------------------------------------------------------=== #
# Comparison
# ===----------------------------------------------------------------------=== #


def bigdecimal_eq(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self == other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if is_same_type(other, py_self):
        return PythonObject(
            self_ptr[] == other.unchecked_downcast_value_ptr[BigDecimal]()[]
        )
    var converted: BigDecimal
    try:
        converted = convert_comparand(other)
    except:
        return not_implemented()
    return PythonObject(self_ptr[] == converted)


def bigdecimal_ne(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self != other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if is_same_type(other, py_self):
        return PythonObject(
            self_ptr[] != other.unchecked_downcast_value_ptr[BigDecimal]()[]
        )
    var converted: BigDecimal
    try:
        converted = convert_comparand(other)
    except:
        return not_implemented()
    return PythonObject(self_ptr[] != converted)


def bigdecimal_lt(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self < other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if is_same_type(other, py_self):
        return PythonObject(
            self_ptr[] < other.unchecked_downcast_value_ptr[BigDecimal]()[]
        )
    var converted: BigDecimal
    try:
        converted = convert_comparand(other)
    except:
        return not_implemented()
    return PythonObject(self_ptr[] < converted)


def bigdecimal_le(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self <= other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if is_same_type(other, py_self):
        return PythonObject(
            self_ptr[] <= other.unchecked_downcast_value_ptr[BigDecimal]()[]
        )
    var converted: BigDecimal
    try:
        converted = convert_comparand(other)
    except:
        return not_implemented()
    return PythonObject(self_ptr[] <= converted)


def bigdecimal_gt(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self > other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if is_same_type(other, py_self):
        return PythonObject(
            self_ptr[] > other.unchecked_downcast_value_ptr[BigDecimal]()[]
        )
    var converted: BigDecimal
    try:
        converted = convert_comparand(other)
    except:
        return not_implemented()
    return PythonObject(self_ptr[] > converted)


def bigdecimal_ge(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self >= other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if is_same_type(other, py_self):
        return PythonObject(
            self_ptr[] >= other.unchecked_downcast_value_ptr[BigDecimal]()[]
        )
    var converted: BigDecimal
    try:
        converted = convert_comparand(other)
    except:
        return not_implemented()
    return PythonObject(self_ptr[] >= converted)


def bigdecimal_compare(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return -1, 0 or 1 as a Decimal, like `decimal.Decimal.compare`."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var converted = as_decimal(py_self, other)
    var result = BigDecimal(Int(self_ptr[].compare(converted)))
    return new_decimal(state()[], result^)


def bigdecimal_max(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return the larger of self and other, rounded to the context."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = round_to_context(self_ptr[].max(as_decimal(py_self, other)))
    return new_decimal(state()[], result^)


def bigdecimal_min(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return the smaller of self and other, rounded to the context."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = round_to_context(self_ptr[].min(as_decimal(py_self, other)))
    return new_decimal(state()[], result^)


# ===----------------------------------------------------------------------=== #
# The rest of the `decimal.Decimal` method surface
#
# These use the current context. `decimal` gives most of them an optional
# trailing `context` argument, which they refuse here: `Context` has a method
# for each of them, such as `context.max(x, y)`.
# ===----------------------------------------------------------------------=== #


def bigdecimal_quantize(
    mut py_self: PythonObject, mut args: PythonObject
) raises -> PythonObject:
    """Return self rounded to the scale of `exp`."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if len(args) == 0:
        raise Error("quantize() takes at least 1 argument (0 given)")
    var template = as_decimal(py_self, args[0])
    var mode = rounding_from(arg_or_none(args, 1))
    var result = self_ptr[].quantize(template, mode)
    return new_decimal(state()[], result^)


def bigdecimal_sqrt(
    mut py_self: PythonObject, mut args: PythonObject
) raises -> PythonObject:
    """Return the square root of self, to the context precision."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result: BigDecimal
    try:
        result = self_ptr[].sqrt(precision())
    except:
        return raise_as["PyExc_ValueError"]("square root of a negative value")
    return new_decimal(state()[], result^)


def bigdecimal_exp(
    mut py_self: PythonObject, mut args: PythonObject
) raises -> PythonObject:
    """Return e ** self, to the context precision."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result: BigDecimal
    try:
        result = self_ptr[].exp(precision())
    except:
        return raise_as["PyExc_ValueError"]("exp() is undefined for this value")
    return new_decimal(state()[], result^)


def bigdecimal_ln(
    mut py_self: PythonObject, mut args: PythonObject
) raises -> PythonObject:
    """Return the natural logarithm of self, to the context precision."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result: BigDecimal
    try:
        result = self_ptr[].ln(precision())
    except:
        return raise_as["PyExc_ValueError"]("ln() needs a positive value")
    return new_decimal(state()[], result^)


def bigdecimal_log10(
    mut py_self: PythonObject, mut args: PythonObject
) raises -> PythonObject:
    """Return the base-10 logarithm of self, to the context precision."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result: BigDecimal
    try:
        result = self_ptr[].log10(precision())
    except:
        return raise_as["PyExc_ValueError"]("log10() needs a positive value")
    return new_decimal(state()[], result^)


def bigdecimal_to_integral(
    mut py_self: PythonObject, mut args: PythonObject
) raises -> PythonObject:
    """Return self rounded to an integer, as a Decimal."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var mode = rounding_from(arg_or_none(args, 0))
    var result = self_ptr[].round(0, mode)
    return new_decimal(state()[], result^)


def bigdecimal_fma(
    py_self: PythonObject, other: PythonObject, third: PythonObject
) raises -> PythonObject:
    """Return self * other + third, rounded once at the end.

    The product is exact, and the addition rounds to the context without
    writing out a sum of numbers that are far apart.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var factor = as_decimal(py_self, other)
    var addend = as_decimal(py_self, third)
    ref cell = state()[]
    try:
        var context = settings(cell)
        var result = (
            self_ptr[]
            .multiply(factor, precision=0)
            .add(addend, context.precision, context.rounding)
        )
        return new_decimal(cell, result^)
    except e:
        return PythonObject(
            from_owned=set_library_error(e, ExceptionType("PyExc_ValueError"))
        )


def bigdecimal_normalize(py_self: PythonObject) raises -> PythonObject:
    """Return self rounded to the context, then stripped of trailing zeros.

    That order is `decimal`'s: at precision 3 `Decimal("9.99999")` rounds to
    `10.0` and reduces to `1E+1`.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = round_to_context(self_ptr[].copy()).normalize()
    return new_decimal(state()[], result^)


def bigdecimal_adjusted(py_self: PythonObject) raises -> PythonObject:
    """Return the adjusted exponent: the exponent of the leading digit."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return PythonObject(self_ptr[].adjusted())


def bigdecimal_scaleb(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self * 10 ** other, by moving the exponent.

    Rounded to the context afterwards, as in `decimal`.
    """
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    try:
        var places = _whole_number(other)
        var result = round_to_context(self_ptr[].scaleb(places))
        return new_decimal(state()[], result^)
    except e:
        return PythonObject(
            from_owned=set_library_error(e, ExceptionType("PyExc_ValueError"))
        )


def bigdecimal_copy_abs(py_self: PythonObject) raises -> PythonObject:
    """Return self with the sign cleared, without rounding."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = self_ptr[].copy_abs()
    return new_decimal(state()[], result^)


def bigdecimal_copy_negate(py_self: PythonObject) raises -> PythonObject:
    """Return self with the sign flipped, without rounding."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = self_ptr[].copy_negate()
    return new_decimal(state()[], result^)


def bigdecimal_copy_sign(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self with the sign of other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = self_ptr[].copy_sign(as_decimal(py_self, other))
    return new_decimal(state()[], result^)


def bigdecimal_same_quantum(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return whether self and other have the same exponent."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return PythonObject(self_ptr[].same_quantum(as_decimal(py_self, other)))


def bigdecimal_is_zero(py_self: PythonObject) raises -> PythonObject:
    """Return whether self is zero."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return PythonObject(self_ptr[].is_zero())


def bigdecimal_is_signed(py_self: PythonObject) raises -> PythonObject:
    """Return whether the sign bit is set, negative zero included."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    return PythonObject(self_ptr[].is_negative())


def bigdecimal_is_finite(py_self: PythonObject) raises -> PythonObject:
    """Always True: decimo has no infinities or NaNs."""
    return PythonObject(True)


def bigdecimal_is_nan(py_self: PythonObject) raises -> PythonObject:
    """Always False: decimo has no NaNs."""
    return PythonObject(False)


def bigdecimal_is_infinite(py_self: PythonObject) raises -> PythonObject:
    """Always False: decimo has no infinities."""
    return PythonObject(False)


def bigdecimal_is_canonical(py_self: PythonObject) raises -> PythonObject:
    """Always True: every decimo value is in its canonical form."""
    return PythonObject(True)


def bigdecimal_canonical(py_self: PythonObject) raises -> PythonObject:
    """Return self, which is already canonical."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = self_ptr[].copy()
    return new_decimal(state()[], result^)


def bigdecimal_conjugate(py_self: PythonObject) raises -> PythonObject:
    """Return self. Present because `decimal` has it, for the numeric tower."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var result = self_ptr[].copy()
    return new_decimal(state()[], result^)


def bigdecimal_radix(py_self: PythonObject) raises -> PythonObject:
    """Return 10, the base this type works in."""
    var result = BigDecimal(10)
    return new_decimal(state()[], result^)


# ===----------------------------------------------------------------------=== #
# Operator slots
#
# `a + b` on a type built from a spec used to reach us the long way round:
# CPython's `nb_add` held `slot_nb_add`, which looks `__add__` up in the type
# dictionary and calls it as a Python method. Measured, that made the operator
# *more* expensive than calling the method directly -- 69.7 ns against
# 64.8 -- where for CPython's own `decimal` the operator is 18 ns *cheaper*
# than the method, because its `nb_add` is a plain C function pointer.
#
# So these are plain C function pointers, handed to `PyType_FromSpec` the way
# any C extension would. Nothing here writes into a type object; the slots go
# in the spec and CPython builds the type from them, which is also what gives
# us `__add__` in the dictionary for free.
#
# One consequence worth knowing: a binary slot is not one-sided. CPython calls
# `nb_add(v, w)` with the decimal on either side, which is why each of these
# begins by working out which operand is ours. That is also what makes
# `__radd__` unnecessary -- the reflected case is the same function.
#
# `nb_power` has to be a slot rather than a `__pow__` in the dictionary, and
# only a slot: a dunder there makes CPython put its own dispatcher in the
# slot, and before 3.14 that dispatcher refuses `pow(3, x, 7)` outright,
# since it will not look at the second operand's `__rpow__` for the
# three-argument form.
# ===----------------------------------------------------------------------=== #

comptime Py_nb_add = 7
comptime Py_nb_multiply = 29
comptime Py_nb_power = 33
comptime Py_tp_hash = 59
comptime Py_nb_subtract = 36
comptime Py_nb_true_divide = 37
comptime Py_tp_dealloc = 52
comptime Py_tp_richcompare = 67
comptime Py_tp_str = 70

comptime binaryfunc = def(PyObjectPtr, PyObjectPtr) thin abi("C") -> PyObjectPtr
comptime ternaryfunc = def(PyObjectPtr, PyObjectPtr, PyObjectPtr) thin abi(
    "C"
) -> PyObjectPtr
comptime hashfunc = def(PyObjectPtr) thin abi("C") -> Py_ssize_t
comptime reprfunc = def(PyObjectPtr) thin abi("C") -> PyObjectPtr
comptime richcmpfunc = def(PyObjectPtr, PyObjectPtr, c_int) thin abi(
    "C"
) -> PyObjectPtr

comptime Py_LT = 0
comptime Py_LE = 1
comptime Py_EQ = 2
comptime Py_NE = 3
comptime Py_GT = 4
comptime Py_GE = 5


@always_inline
def _value_of(obj: PyObjectPtr) -> Pointer[BigDecimal, MutUntrackedOrigin]:
    """The `BigDecimal` inside a decimal object, without touching its refcount.

    `PythonObject(from_borrowed=)` fetches the CPython handle and increments a
    reference count, and undoes both when it goes out of scope. For a slot that
    is four global fetches and four refcount operations per operation, to
    borrow something CPython already guarantees stays alive for the length of
    the call. So read the value where it lies: a `PyMojoObject` is the object
    header followed by the Mojo value.

    Only call this after checking the type.
    """
    ref mojo_object = obj.bitcast[PyMojoObject[BigDecimal]]().value()[]
    return Pointer(to=mojo_object.mojo_value).unsafe_origin_cast[
        MutUntrackedOrigin
    ]()


def _not_implemented_ptr() raises -> PyObjectPtr:
    """A new reference to `NotImplemented`, which a slot must return owned."""
    return not_implemented().steal_data()


def _binary_slot[
    operation: def(
        BigDecimal, BigDecimal, Int, RoundingMode
    ) thin raises -> BigDecimal,
    is_division: Bool = False,
](left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """The shared body of every arithmetic slot.

    Works out which side is the decimal, converts the other, and applies
    `operation` in the order the expression was written.

    Parameters:
        operation: What to do with the two values.
        is_division: Whether a failure means division by zero. The slot has to
            name the exception itself; letting the error escape would surface
            as a bare `Exception`, which no `except ZeroDivisionError` catches.
    """
    try:
        ref cell = state()[]
        ref cpython = Python().cpython()
        var ours = decimal_type_ptr(cell)
        var left_is_ours = cpython.Py_TYPE(left) == ours
        var right_is_ours = cpython.Py_TYPE(right) == ours
        var context = settings(cell)

        var result: BigDecimal
        if left_is_ours and right_is_ours:
            # The common case: no reference counting, no conversion.
            result = operation(
                _value_of(left)[],
                _value_of(right)[],
                context.precision,
                context.rounding,
            )
        elif left_is_ours:
            var converted: BigDecimal
            try:
                converted = convert_operand(PythonObject(from_borrowed=right))
            except:
                return _not_implemented_ptr()
            result = operation(
                _value_of(left)[],
                converted,
                context.precision,
                context.rounding,
            )
        elif right_is_ours:
            var converted: BigDecimal
            try:
                converted = convert_operand(PythonObject(from_borrowed=left))
            except:
                return _not_implemented_ptr()
            result = operation(
                converted,
                _value_of(right)[],
                context.precision,
                context.rounding,
            )
        else:
            return _not_implemented_ptr()

        return new_decimal(cell, result^).steal_data()
    except e:
        return set_library_error(
            e, ExceptionType("PyExc_Exception"), is_division
        )


def _do_add(
    x: BigDecimal, y: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return x.add(y, digits, mode)


def _do_subtract(
    x: BigDecimal, y: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return x.subtract(y, digits, mode)


def _do_multiply(
    x: BigDecimal, y: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return x.multiply(y, digits, mode)


def _do_divide(
    x: BigDecimal, y: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return x.true_divide(y, digits, mode)


comptime _TEN_INVERSE = UInt64(2075258708292324556)
"""The inverse of ten modulo `_HASH_MODULUS`, which is `10^(modulus - 2)`
because the modulus is prime. Written out because working it out costs sixty
squarings, and `hash()` of any value with a fractional part needs it.
"""

comptime _HASH_MODULUS = UInt64((1 << 61) - 1)
"""`sys.hash_info.modulus`: the prime CPython hashes every number against.

A number's hash has to agree with every other numeric type that compares
equal to it, so `hash(Decimal("2"))`, `hash(2)` and `hash(2.0)` are one
number. CPython gets that by hashing a rational modulo this prime, and
`decimal` follows the same recipe. 2^61 - 1 is the value on every 64-bit
build, which is the only kind decimo is built for.
"""


def _power_modulus(var base: UInt64, var exponent: UInt64) -> UInt64:
    """Returns `base ** exponent` modulo `_HASH_MODULUS`.

    Args:
        base: The base.
        exponent: The exponent, which is a decimal's own and so may be large.

    Returns:
        The modular power, by repeated squaring. The products are taken in
        `UInt128`, since two residues below 2^61 do not fit in 64 bits.
    """
    var modulus = UInt128(_HASH_MODULUS)
    var result = UInt64(1)
    base = UInt64(UInt128(base) % modulus)
    while exponent > 0:
        if exponent & 1:
            result = UInt64(UInt128(result) * UInt128(base) % modulus)
        base = UInt64(UInt128(base) * UInt128(base) % modulus)
        exponent >>= 1
    return result


def slot128_hash(py_self: PyObjectPtr) abi("C") -> Py_ssize_t:
    """`tp_hash`, agreeing with `int`, `float`, `decimal.Decimal` and
    `Decimal`.

    The coefficient is one `UInt128`, so its residue is one remainder rather
    than the loop over words the arbitrary-precision type needs.
    """
    ref value = _value128_of(py_self)[]
    var modulus = UInt128(_HASH_MODULUS)
    var residue = UInt64(value.coefficient() % modulus)

    # The value is `coefficient * 10^-scale`, so the scale is a division:
    # multiply by the inverse of ten instead.
    var factor = _power_modulus(_TEN_INVERSE, UInt64(value.scale()))
    var result = Int(UInt128(residue) * UInt128(factor) % modulus)
    if value.is_negative():
        result = -result
    # -1 is reserved by CPython to mean "an error happened".
    return Py_ssize_t(-2 if result == -1 else result)


def slot_str(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`tp_str`.

    A `__str__` in the dictionary reaches the same text, but through
    CPython's own dispatcher and an argument tuple. The slot is what `str(x)`
    and every f-string call directly.
    """
    try:
        return PythonObject(_value_of(py_self)[].to_string()).steal_data()
    except e:
        return set_library_error(e, ExceptionType("PyExc_Exception"))


def slot128_str(py_self: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`tp_str` for the fixed-width type."""
    try:
        return PythonObject(String(_value128_of(py_self)[])).steal_data()
    except e:
        return set_library_error(e, ExceptionType("PyExc_Exception"))


def slot_hash(py_self: PyObjectPtr) abi("C") -> Py_ssize_t:
    """`tp_hash`, agreeing with `int`, `float` and `decimal.Decimal`.

    Written here rather than in Python -- where it was a `pow()` over the
    digits as text -- because that cost 493 ns against `decimal`'s 27. The
    coefficient is reduced by Horner over its own words: one multiplication
    and one remainder per eighteen digits.
    """
    ref value = _value_of(py_self)[]
    var modulus = UInt128(_HASH_MODULUS)
    var residue = UInt64(0)
    ref words = value.coefficient.words
    for index in range(len(words) - 1, -1, -1):
        residue = UInt64(
            (UInt128(residue) * UInt128(BigUInt.BASE) + UInt128(words[index]))
            % modulus
        )

    # The value is `coefficient * 10^-scale`, so a positive scale is a
    # division: multiply by the inverse of ten instead, which is
    # `10^(modulus - 2)` because the modulus is prime.
    var factor: UInt64
    if value.scale <= 0:
        factor = _power_modulus(UInt64(10), UInt64(-value.scale))
    else:
        factor = _power_modulus(_TEN_INVERSE, UInt64(value.scale))

    var result = Int(UInt128(residue) * UInt128(factor) % modulus)
    if value.sign:
        result = -result
    # -1 is reserved by CPython to mean "an error happened".
    return Py_ssize_t(-2 if result == -1 else result)


def slot_power(
    left: PyObjectPtr, right: PyObjectPtr, modulus: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_power`, where `**` and the three-argument `pow()` both arrive.

    A method in the dictionary is not enough for `pow(3, x, 7)`: CPython does
    not consult `__rpow__` for the three-argument form -- its own comment in
    `slot_nb_power` says so -- and before 3.14 it does not reach `__pow__`
    either unless the type carries the real slot. `decimal` has one for the
    same reason.
    """
    try:
        ref cell = state()[]
        ref cpython = Python().cpython()
        var wrapped_modulus = PythonObject(from_borrowed=modulus)
        if cpython.Py_TYPE(left) == decimal_type_ptr(cell):
            return _power(
                PythonObject(from_borrowed=left),
                PythonObject(from_borrowed=right),
                wrapped_modulus,
                False,
            ).steal_data()
        if cpython.Py_TYPE(right) == decimal_type_ptr(cell):
            return _power(
                PythonObject(from_borrowed=right),
                PythonObject(from_borrowed=left),
                wrapped_modulus,
                True,
            ).steal_data()
        return not_implemented().steal_data()
    except e:
        # A modulus that is not a whole number, or a negative exponent:
        # `decimal` calls that InvalidOperation, which is ValueError here.
        return set_library_error(e, ExceptionType("PyExc_ValueError"))


def slot_add(left: PyObjectPtr, right: PyObjectPtr) abi("C") -> PyObjectPtr:
    """`nb_add`."""
    return _binary_slot[_do_add](left, right)


def slot_subtract(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_subtract`."""
    return _binary_slot[_do_subtract](left, right)


def slot_multiply(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_multiply`."""
    return _binary_slot[_do_multiply](left, right)


def slot_true_divide(
    left: PyObjectPtr, right: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`nb_true_divide`. Division by zero is a `ZeroDivisionError`."""
    return _binary_slot[_do_divide, is_division=True](left, right)


def slot_richcompare(
    left: PyObjectPtr, right: PyObjectPtr, operation: c_int
) abi("C") -> PyObjectPtr:
    """`tp_richcompare`: all six comparisons, one C function.

    Same reasoning as the arithmetic slots. Comparison is the cheapest thing
    the type does -- there is no result to allocate -- so the dispatch was
    most of its cost.

    A comparison accepts a `float` where arithmetic does not, because
    comparing is not the operation that quietly loses the distinction between
    a binary and a decimal fraction.
    """
    try:
        ref cpython = Python().cpython()
        # CPython always hands `tp_richcompare` the type that owns it as the
        # first argument -- `do_richcompare` calls `f(v, w, op)` for `v`'s slot
        # and `f(w, v, swapped)` for `w`'s. So `left` is ours, and two operands
        # of the same type are both ours. That settles the common case without
        # reading the module state at all: a comparison has no result to
        # allocate and no precision to apply, so the lookup was most of it.
        var left_type = cpython.Py_TYPE(left)
        var order: Int8
        if left_type == cpython.Py_TYPE(right):
            return _compare_answer(
                _value_of(left)[].compare(_value_of(right)[]), operation
            )

        ref cell = state()[]
        var ours = decimal_type_ptr(cell)
        var left_is_ours = left_type == ours
        var right_is_ours = cpython.Py_TYPE(right) == ours

        if left_is_ours:
            var converted: BigDecimal
            try:
                converted = convert_comparand(PythonObject(from_borrowed=right))
            except:
                return _not_implemented_ptr()
            order = _value_of(left)[].compare(converted)
        elif right_is_ours:
            var converted: BigDecimal
            try:
                converted = convert_comparand(PythonObject(from_borrowed=left))
            except:
                return _not_implemented_ptr()
            order = converted.compare(_value_of(right)[])
        else:
            return _not_implemented_ptr()

        return _compare_answer(order, operation)
    except e:
        return set_library_error(e, ExceptionType("PyExc_Exception"))


@always_inline
def _compare_answer(order: Int8, operation: c_int) raises -> PyObjectPtr:
    """Turn a three-way ordering into the answer the comparison asked for."""
    var answer: Bool
    if operation == Py_LT:
        answer = order < 0
    elif operation == Py_LE:
        answer = order <= 0
    elif operation == Py_EQ:
        answer = order == 0
    elif operation == Py_NE:
        answer = order != 0
    elif operation == Py_GT:
        answer = order > 0
    else:
        answer = order >= 0
    return PythonObject(answer).steal_data()


# ===----------------------------------------------------------------------=== #
# Methods with an optional argument
#
# `def_py_method` registers a method as `METH_VARARGS`, and CPython packs the
# arguments into a tuple before every such call. Measured on `quantize`, that
# tuple cost 44 ns of a 106 ns call -- and the same method on the fastcall
# path came out at 61 ns, against 61 for CPython's own.
#
# `def_method` uses fastcall but fixes the arity, which does not fit a method
# whose second argument is optional. So these are written against the
# vectorcall signature directly: CPython hands over a plain array of arguments
# and a count, and the count is what says whether the optional one is there.
#
# Most of these take a `context` argument, as in `decimal`, and use it in place
# of the current one. `settings_from()` reads it.
#
# The ones a program actually writes with a keyword -- `quantize(exp,
# rounding=ROUND_HALF_UP)` above all, which is how money code spells itself --
# cannot use fastcall at all, since the binding offers keywords only on the
# tuple-packing path. Reading the tuple with `PyTuple_GetItem` instead of
# through `PythonObject`, which boxes the index, keeps that to 10 ns:
# `quantize` measures 62 ns against 52 on fastcall and 65 for CPython's own,
# which buys the keyword at a price still under the library we replace.
# `__round__` and `__pow__` stay on fastcall: Python never passes them one.
# ===----------------------------------------------------------------------=== #


@always_inline
def _positional(
    args: PythonObject, count: Int, index: Int
) raises -> PythonObject:
    """The argument at `index`, or `None` when it was not given.

    Args:
        args: The positional arguments.
        count: How many there are, read once by the caller.
        index: Which one is wanted.

    Returns:
        The argument, or `None`.
    """
    if count > index:
        return args[index]
    return PythonObject(None)


@always_inline
def _keyword_argument(
    args: PythonObject,
    kwargs: PyObjectPtr,
    index: Int,
    name: StaticString,
    var taken: Int,
) raises -> Tuple[PythonObject, Int]:
    """The argument at `index` or under `name`, and how many keywords were used.

    Args:
        args: The positional arguments, as CPython packed them.
        kwargs: The keyword arguments, which is null when there are none.
        index: Where the argument sits when it is given positionally.
        name: What it is called when it is given by keyword.
        taken: How many keywords earlier arguments have consumed.

    Returns:
        The value and the running count of keywords consumed, so that the
        caller can tell whether any keyword was left over.

    Raises:
        Error: If the same argument is given both ways.
    """
    var positional = PythonObject(None)
    var given = Int(len(args)) > index
    if given:
        positional = args[index]
    if not kwargs:
        return (positional^, taken)

    var mapping = PythonObject(from_borrowed=kwargs)
    var found = PythonObject(name) in mapping
    if not found:
        return (positional^, taken)
    if given:
        raise Error("argument given both by position and by keyword")
    return (mapping[PythonObject(name)], taken + 1)


@always_inline
def _no_other_keywords(kwargs: PyObjectPtr, taken: Int) raises:
    """Refuse a keyword this method does not have, as `decimal` does.

    Args:
        kwargs: The keyword arguments, null when there are none.
        taken: How many of them the method recognized.

    Raises:
        Error: If any keyword was not recognized.
    """
    if not kwargs:
        return
    if Int(len(PythonObject(from_borrowed=kwargs))) != taken:
        raise Error("unexpected keyword argument")


@always_inline
def _at_most(count: Int, limit: Int) raises:
    """Refuse more positional arguments than the method has.

    Args:
        count: How many were given.
        limit: How many the method takes.

    Raises:
        Error: If there are too many.
    """
    if count > limit:
        raise Error(
            "function takes at most "
            + String(limit)
            + (" argument (" if limit == 1 else " arguments (")
            + String(count)
            + " given)"
        )


@always_inline
def _fastcall_argument(
    args: Pointer[PyObjectPtr, MutUntrackedOrigin],
    nargs: Py_ssize_t,
    index: Int,
) -> PythonObject:
    """The argument at `index`, or `None` when it was not given."""
    if Int(nargs) > index:
        return PythonObject(from_borrowed=args[unsafe_offset=index])
    return PythonObject(None)


def method_quantize(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`quantize(exp, rounding=None, context=None)`.

    The arguments are read off the tuple with `PyTuple_GetItem` rather than
    through `PythonObject`, which would box the index and hold a reference:
    this is the one method on this path that a loop calls a hundred times.
    """
    try:
        ref cell = state()[]
        ref cpython = Python().cpython()
        var given = PyObjectPtr()
        var rounding = PyObjectPtr()
        var given_context = PyObjectPtr()
        try:
            var count = Int(cpython.PyObject_Length(py_args))
            _at_most(count, 3)
            if count > 0:
                given = cpython.PyTuple_GetItem(py_args, 0)
            if not py_kwargs:
                # The common call, and the one worth keeping cheap.
                if count > 1:
                    rounding = cpython.PyTuple_GetItem(py_args, 1)
                if count > 2:
                    given_context = cpython.PyTuple_GetItem(py_args, 2)
            else:
                var args = PythonObject(from_borrowed=py_args)
                var taken = 0
                var named: PythonObject
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 0, "exp", taken
                )
                if taken > 0:
                    given = named._obj_ptr
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 1, "rounding", taken
                )
                if named is not PythonObject(None):
                    rounding = named._obj_ptr
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 2, "context", taken
                )
                if named is not PythonObject(None):
                    given_context = named._obj_ptr
                _no_other_keywords(py_kwargs, taken)
            if not given:
                raise Error("quantize() takes at least 1 argument (0 given)")
        except e:
            return _raise_type_error(e)

        # The template is nearly always another decimal, and reading it in
        # place keeps its reference count out of it.
        var template: BigDecimal
        if cpython.Py_TYPE(given) == decimal_type_ptr(cell):
            template = _value_of(given)[].copy()
        else:
            template = _converted(PythonObject(from_borrowed=given))

        var context = settings_from(cell, given_context)
        var mode = context.rounding
        if rounding:
            var named = PythonObject(from_borrowed=rounding)
            if named is not PythonObject(None):
                try:
                    _ = _mode_or_none(named)
                except:
                    return _raise_not_implemented(
                        "decimo does not implement ROUND_05UP"
                    )
                mode = rounding_from(named)

        if _needs_more_digits(
            _value_of(py_self)[], template.scale, context.precision
        ):
            return _raise_value_error(
                "quantize result has too many digits for current context"
            )
        var result = _value_of(py_self)[].quantize(template, mode)
        # `decimal` refuses a quantize whose result needs more digits than
        # the context allows: InvalidOperation, which is ValueError here.
        if result.coefficient.number_of_digits() > context.precision:
            return _raise_value_error(
                "quantize result has too many digits for current context"
            )
        return new_decimal(cell, result^).steal_data()
    except e:
        return set_library_error(e, ExceptionType("PyExc_Exception"))


def _method_to_precision[
    operation: def(BigDecimal, Int, RoundingMode) thin raises -> BigDecimal,
    message: StaticString,
](py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr) abi(
    "C"
) -> PyObjectPtr:
    """The shared body of `sqrt`, `exp`, `ln` and `log10`.

    Each takes an optional context and an optional rounding, and each can be
    handed a value outside its domain, which is a `ValueError` rather than a bare
    `Exception`.

    Half to even by default, whatever the context rounding says, which is
    what `decimal` does with these. `rounding=` is decimo's own way to ask
    for another one, and the answer under it is decided rather than
    approximated.
    """
    try:
        var rounding = PyObjectPtr()
        var given_context = PyObjectPtr()
        try:
            ref cpython = Python().cpython()
            var count = Int(cpython.PyObject_Length(py_args))
            _at_most(count, 2)
            if not py_kwargs:
                if count > 0:
                    given_context = cpython.PyTuple_GetItem(py_args, 0)
                if count > 1:
                    rounding = cpython.PyTuple_GetItem(py_args, 1)
            else:
                var args = PythonObject(from_borrowed=py_args)
                var taken = 0
                var named: PythonObject
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 0, "context", taken
                )
                if named is not PythonObject(None):
                    given_context = named._obj_ptr
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 1, "rounding", taken
                )
                _no_other_keywords(py_kwargs, taken)
                if named is not PythonObject(None):
                    rounding = named._obj_ptr
        except e:
            return _raise_type_error(e)

        var mode = RoundingMode.ROUND_HALF_EVEN
        if rounding:
            var named = PythonObject(from_borrowed=rounding)
            if named is not PythonObject(None):
                try:
                    _ = _mode_or_none(named)
                except:
                    return _raise_not_implemented(
                        "decimo does not implement ROUND_05UP"
                    )
                mode = rounding_from(named)

        ref cell = state()[]
        var context = settings_from(cell, given_context)
        var result: BigDecimal
        try:
            result = operation(_value_of(py_self)[], context.precision, mode)
        except e:
            return function_failed(e, message)
        return new_decimal(cell, result^).steal_data()
    except e:
        return set_library_error(e, ExceptionType("PyExc_Exception"))


def _raise_not_implemented(message: StaticString) raises -> PyObjectPtr:
    """Fail with `NotImplementedError`, for what decimo has chosen not to do."""
    return raise_python_exception(
        Error(message), ExceptionType("PyExc_NotImplementedError")
    )


def _mode_or_none(value: PythonObject) raises -> PythonObject:
    """Refuse ROUND_05UP by name, as the context setter does.

    Args:
        value: The rounding argument, which may be `None`.

    Returns:
        The value unchanged.

    Raises:
        Error: If it is ROUND_05UP, the one mode decimo does not implement.
    """
    var name: String
    try:
        name = text_of(value)
    except:
        # `rounding_from()` refuses it.
        return value
    if name == "ROUND_05UP":
        raise Error("decimo does not implement ROUND_05UP")
    return value


def _needs_more_digits(value: BigDecimal, scale: Int, digits: Int) -> Bool:
    """Whether `value` needs more than `digits` digits with this scale.

    Asked before the number is written out, as it can have billions of digits.
    Rounding can still add one, so the result is checked as well.
    """
    return not value.is_zero() and scale > digits - 1 - value.adjusted()


def _raise_type_error(error: Error) raises -> PyObjectPtr:
    """Fail with a `TypeError`, which is what a bad argument list is."""
    return raise_python_exception(
        Error(BaseError(error).message), ExceptionType("PyExc_TypeError")
    )


def _raise_value_error(message: StaticString) raises -> PyObjectPtr:
    """Fail with a `ValueError` carrying a message a caller can read."""
    return raise_python_exception(
        Error(message), ExceptionType("PyExc_ValueError")
    )


def _do_sqrt(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.sqrt(digits, mode)


def _do_exp(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.exp(digits, mode)


def _do_ln(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.ln(digits, mode)


def _do_log10(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.log10(digits, mode)


def method_sqrt(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`sqrt(context=None, rounding=None)`, to the context precision.

    `rounding` is decimo's own: `decimal.sqrt` takes no such argument and
    always rounds half to even, which is what this does when none is given.
    Under any other mode the answer is still exact -- a root is algebraic, so
    squaring the candidate back settles which side of the boundary the true
    value falls on -- where `exp`, `ln` and `log10` have to widen and check.
    """
    return _method_to_precision[_do_sqrt, "square root of a negative value"](
        py_self, py_args, py_kwargs
    )


def method_exp(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`exp(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_exp, "exp() is undefined for this value"](
        py_self, py_args, py_kwargs
    )


def method_ln(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`ln(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_ln, "ln() needs a positive value"](
        py_self, py_args, py_kwargs
    )


def method_log10(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`log10(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_log10, "log10() needs a positive value"](
        py_self, py_args, py_kwargs
    )


# --- The mathematics `decimal` does not have -------------------------------
#
# `decimal` offers `sqrt`, `exp`, `ln` and `log10` and stops there. The
# twenty-three below are decimo's own, and they are exposed exactly as those four
# are: the context precision, an optional `context` to use in place of the
# current one, and an optional `rounding` which is decimo's addition and
# defaults to half to even. Each answer is decided rather than approximated, because
# the methods underneath are the `_rounded` forms.
#
# `sin`, `cos`, `tan` and `arctan` are not new to the library -- only to
# Python, where `Decimal128` has had the first three all along while
# `Decimal` had none of them. Leaving them out while adding `arcsin` would
# have been the odd surface.


def _do_sin(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.sin(digits, mode)


def _do_cos(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.cos(digits, mode)


def _do_tan(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.tan(digits, mode)


def _do_arctan(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.arctan(digits, mode)


def _do_arcsin(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.arcsin(digits, mode)


def _do_arccos(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.arccos(digits, mode)


def _do_expm1(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.expm1(digits, mode)


def _do_log1p(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.log1p(digits, mode)


def _do_sinh(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.sinh(digits, mode)


def _do_cosh(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.cosh(digits, mode)


def _do_tanh(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.tanh(digits, mode)


def _do_arcsinh(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.arcsinh(digits, mode)


def _do_arccosh(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.arccosh(digits, mode)


def _do_arctanh(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.arctanh(digits, mode)


def _do_gamma(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.gamma(digits, mode)


def _do_lgamma(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.lgamma(digits, mode)


def _do_digamma(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.digamma(digits, mode)


def _do_erf(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.erf(digits, mode)


def _do_erfc(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.erfc(digits, mode)


def _do_zeta(
    value: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.zeta(digits, mode)


def method_sin(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`sin(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_sin, "sin() is undefined for this value"](
        py_self, py_args, py_kwargs
    )


def method_cos(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`cos(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_cos, "cos() is undefined for this value"](
        py_self, py_args, py_kwargs
    )


def method_tan(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`tan(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_tan, "tan() is undefined for this value"](
        py_self, py_args, py_kwargs
    )


def method_arctan(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`arctan(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_arctan, "arctan() is undefined for this value"
    ](py_self, py_args, py_kwargs)


def method_arcsin(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`arcsin(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_arcsin, "arcsin() needs a value between minus one and one"
    ](py_self, py_args, py_kwargs)


def method_arccos(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`arccos(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_arccos, "arccos() needs a value between minus one and one"
    ](py_self, py_args, py_kwargs)


def method_expm1(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`expm1(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_expm1, "expm1() is undefined for this value"
    ](py_self, py_args, py_kwargs)


def method_log1p(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`log1p(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_log1p, "log1p() needs a value above minus one"
    ](py_self, py_args, py_kwargs)


def method_sinh(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`sinh(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_sinh, "sinh() is undefined for this value"](
        py_self, py_args, py_kwargs
    )


def method_cosh(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`cosh(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_cosh, "cosh() is undefined for this value"](
        py_self, py_args, py_kwargs
    )


def method_tanh(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`tanh(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[_do_tanh, "tanh() is undefined for this value"](
        py_self, py_args, py_kwargs
    )


def method_arcsinh(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`arcsinh(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_arcsinh, "arcsinh() is undefined for this value"
    ](py_self, py_args, py_kwargs)


def method_arccosh(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`arccosh(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_arccosh, "arccosh() needs a value of at least one"
    ](py_self, py_args, py_kwargs)


def method_arctanh(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`arctanh(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_arctanh,
        "arctanh() needs a value strictly between minus one and one",
    ](py_self, py_args, py_kwargs)


def method_gamma(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`gamma(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_gamma,
        "gamma() needs a value that is not zero or a negative integer",
    ](py_self, py_args, py_kwargs)


def method_lgamma(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`lgamma(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_lgamma,
        "lgamma() needs a value that is not zero or a negative integer",
    ](py_self, py_args, py_kwargs)


def method_digamma(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`digamma(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_digamma,
        "digamma() needs a value that is not zero or a negative integer",
    ](py_self, py_args, py_kwargs)


def method_erf(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`erf(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_erf,
        "erf() needs a finite value",
    ](py_self, py_args, py_kwargs)


def method_erfc(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`erfc(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_erfc,
        "erfc() is undefined for this value",
    ](py_self, py_args, py_kwargs)


def method_zeta(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`zeta(context=None, rounding=None)`, to the context precision."""
    return _method_to_precision[
        _do_zeta,
        "zeta() needs a value other than one",
    ](py_self, py_args, py_kwargs)


def _method_pair_to_precision[
    operation: def(
        BigDecimal, BigDecimal, Int, RoundingMode
    ) thin raises -> BigDecimal,
    name: StaticString,
    message: StaticString,
](py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr) abi(
    "C"
) -> PyObjectPtr:
    """The shared body of `arctan2`, `hypot` and `beta`, which take a second value.

    The shape is `quantize`'s rather than `sqrt`'s, because the first
    argument is a value and not a context: `other` is required, with `context`
    and `rounding` after it. The second operand converts the way every other
    binary method's does, so an `int` works where a decimal does.
    """
    try:
        ref cell = state()[]
        ref cpython = Python().cpython()
        var given = PyObjectPtr()
        var rounding = PyObjectPtr()
        var given_context = PyObjectPtr()
        try:
            var count = Int(cpython.PyObject_Length(py_args))
            _at_most(count, 3)
            if count > 0:
                given = cpython.PyTuple_GetItem(py_args, 0)
            if not py_kwargs:
                if count > 1:
                    given_context = cpython.PyTuple_GetItem(py_args, 1)
                if count > 2:
                    rounding = cpython.PyTuple_GetItem(py_args, 2)
            else:
                var args = PythonObject(from_borrowed=py_args)
                var taken = 0
                var named: PythonObject
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 0, "other", taken
                )
                if taken > 0:
                    given = named._obj_ptr
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 1, "context", taken
                )
                if named is not PythonObject(None):
                    given_context = named._obj_ptr
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 2, "rounding", taken
                )
                _no_other_keywords(py_kwargs, taken)
                if named is not PythonObject(None):
                    rounding = named._obj_ptr
            if not given:
                raise Error(
                    String(name) + "() takes at least 1 argument (0 given)"
                )
        except e:
            return _raise_type_error(e)

        var other: BigDecimal
        try:
            if cpython.Py_TYPE(given) == decimal_type_ptr(cell):
                other = _value_of(given)[].copy()
            else:
                other = _converted(PythonObject(from_borrowed=given))
        except e:
            return set_library_error(e, ExceptionType("PyExc_TypeError"))

        var mode = RoundingMode.ROUND_HALF_EVEN
        if rounding:
            var named = PythonObject(from_borrowed=rounding)
            if named is not PythonObject(None):
                try:
                    _ = _mode_or_none(named)
                except:
                    return _raise_not_implemented(
                        "decimo does not implement ROUND_05UP"
                    )
                mode = rounding_from(named)

        var context = settings_from(cell, given_context)
        var result: BigDecimal
        try:
            result = operation(
                _value_of(py_self)[], other, context.precision, mode
            )
        except e:
            return function_failed(e, message)
        return new_decimal(cell, result^).steal_data()
    except e:
        return set_library_error(e, ExceptionType("PyExc_Exception"))


def _do_arctan2(
    value: BigDecimal, other: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.arctan2(digits, mode, other=other)


def _do_hypot(
    value: BigDecimal, other: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.hypot(digits, mode, other=other)


def _do_beta(
    value: BigDecimal, other: BigDecimal, digits: Int, mode: RoundingMode
) raises -> BigDecimal:
    return value.beta(digits, mode, other=other)


def method_arctan2(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`arctan2(other, context=None, rounding=None)`.

    `self` is the ordinate and `other` the abscissa, so the call reads in the
    order `atan2(y, x)` has everywhere else.
    """
    return _method_pair_to_precision[
        _do_arctan2, "arctan2", "arctan2() is undefined for this pair"
    ](py_self, py_args, py_kwargs)


def method_hypot(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`hypot(other, context=None, rounding=None)`, the other leg's length."""
    return _method_pair_to_precision[
        _do_hypot, "hypot", "hypot() is undefined for this pair"
    ](py_self, py_args, py_kwargs)


def method_beta(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`beta(other, context=None, rounding=None)`, to the context precision."""
    return _method_pair_to_precision[
        _do_beta,
        "beta",
        "beta() is undefined for this pair",
    ](py_self, py_args, py_kwargs)


def method_to_integral(
    py_self: PyObjectPtr, py_args: PyObjectPtr, py_kwargs: PyObjectPtr
) abi("C") -> PyObjectPtr:
    """`to_integral_value(rounding=None, context=None)`.

    The mode is that of `context` when `rounding` is `None`.
    """
    try:
        ref cpython = Python().cpython()
        var rounding = PyObjectPtr()
        var given_context = PyObjectPtr()
        try:
            var count = Int(cpython.PyObject_Length(py_args))
            _at_most(count, 2)
            if not py_kwargs:
                if count > 0:
                    rounding = cpython.PyTuple_GetItem(py_args, 0)
                if count > 1:
                    given_context = cpython.PyTuple_GetItem(py_args, 1)
            else:
                var args = PythonObject(from_borrowed=py_args)
                var taken = 0
                var named: PythonObject
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 0, "rounding", taken
                )
                if named is not PythonObject(None):
                    rounding = named._obj_ptr
                (named, taken) = _keyword_argument(
                    args, py_kwargs, 1, "context", taken
                )
                if named is not PythonObject(None):
                    given_context = named._obj_ptr
                _no_other_keywords(py_kwargs, taken)
        except e:
            return _raise_type_error(e)
        var mode = settings_from(state()[], given_context).rounding
        var given = PythonObject(
            from_borrowed=rounding
        ) if rounding else PythonObject(None)
        if given is not PythonObject(None):
            try:
                _ = _mode_or_none(given)
            except:
                return _raise_not_implemented(
                    "decimo does not implement ROUND_05UP"
                )
            mode = rounding_from(given)
        # A value with no fractional digits is returned as it is, exponent
        # and all: `decimal` gives `Decimal("1E+2")` back unchanged.
        ref value = _value_of(py_self)[]
        var result: BigDecimal
        if value.scale <= 0:
            result = value.copy()
        else:
            result = value.round(0, mode)
        return new_decimal(state()[], result^).steal_data()
    except e:
        return set_library_error(e, ExceptionType("PyExc_Exception"))


def fastcall_round(
    py_self: PyObjectPtr,
    args: Pointer[PyObjectPtr, MutUntrackedOrigin],
    nargs: Py_ssize_t,
) abi("C") -> PyObjectPtr:
    """`round(self)` and `round(self, ndigits)`.

    With no argument Python expects an `int` back, and with one it expects the
    same type as the input -- which is what `decimal` does too. `round(x)` is
    HALF_EVEN whatever the context says; `round(x, n)` is a `quantize` and
    follows the context rounding, as in `decimal`.
    """
    try:
        try:
            _at_most(Int(nargs), 1)
        except e:
            return _raise_type_error(e)
        var places = _fastcall_argument(args, nargs, 0)
        if places is PythonObject(None):
            var value = _value_of(py_self)[].round(
                0, RoundingMode.ROUND_HALF_EVEN
            )
            return integer_of(value).steal_data()
        ref cell = state()[]
        var context = settings(cell)
        var scale = _index(places)
        if _needs_more_digits(_value_of(py_self)[], scale, context.precision):
            return _raise_value_error(
                "quantize result has too many digits for current context"
            )
        var result = _value_of(py_self)[].round(scale, context.rounding)
        # `round(x, n)` is a quantize, with the same limit.
        if result.coefficient.number_of_digits() > context.precision:
            return _raise_value_error(
                "quantize result has too many digits for current context"
            )
        return new_decimal(cell, result^).steal_data()
    except e:
        return set_library_error(e, ExceptionType("PyExc_Exception"))


# ===----------------------------------------------------------------------=== #
# The rest of the specification's method surface
#
# Digit-wise logic, neighbours and `remainder_near` live in
# `decimo.bigdecimal.spec`, the total order in `decimo.bigdecimal.comparison`.
# The two things they need that decimo does not have -- `Emin`, and therefore
# `Etiny` and the word "subnormal" -- are added in the Python layer, where the
# rest of `decimal`'s context lives.
#
# Each of these catches what the library raises and sets the Python exception
# a `decimal` program expects: `InvalidOperation`, which decimo maps to
# `ValueError`, or `DivisionByZero`, which it maps to `ZeroDivisionError`.
# ===----------------------------------------------------------------------=== #


def bigdecimal_remainder_near(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self - other * n, with n the integer nearest self / other."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var divisor = as_decimal(py_self, other)
    if divisor.is_zero():
        # `decimal` calls this InvalidOperation rather than DivisionByZero:
        # the nearest multiple of zero is undefined, not infinite.
        return raise_as["PyExc_ValueError"](
            "remainder_near has no answer when the divisor is zero"
        )
    var result = round_to_context(
        bigdecimal_spec.remainder_near(self_ptr[], divisor)
    )
    return new_decimal(state()[], result^)


def bigdecimal_next_plus(py_self: PythonObject) raises -> PythonObject:
    """Return the smallest value larger than self at this precision.

    Zero is the Python layer's business: it has the `Emin` that says how
    small a step may be.
    """
    ref cell = state()[]
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if self_ptr[].is_zero():
        return raise_as["PyExc_ValueError"]("no value is next to zero")
    var result = bigdecimal_spec.next_plus(self_ptr[], settings(cell).precision)
    return new_decimal(cell, result^)


def bigdecimal_next_minus(py_self: PythonObject) raises -> PythonObject:
    """Return the largest value smaller than self at this precision."""
    ref cell = state()[]
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if self_ptr[].is_zero():
        return raise_as["PyExc_ValueError"]("no value is next to zero")
    var result = bigdecimal_spec.next_minus(
        self_ptr[], settings(cell).precision
    )
    return new_decimal(cell, result^)


def bigdecimal_next_toward(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return the value next to self in the direction of other."""
    ref cell = state()[]
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    var target = as_decimal(py_self, other)
    if self_ptr[].is_zero() and not (self_ptr[] == target):
        return raise_as["PyExc_ValueError"]("no value is next to zero")
    var result = bigdecimal_spec.next_toward(
        self_ptr[], target, settings(cell).precision
    )
    return new_decimal(cell, result^)


def bigdecimal_shift(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self with its coefficient shifted, zeros filling in."""
    var places = _whole_number(other)
    try:
        ref cell = state()[]
        var result = bigdecimal_spec.shift(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
            places,
            settings(cell).precision,
        )
        return new_decimal(cell, result^)
    except:
        return raise_as["PyExc_ValueError"](
            "the shift must be an integer no larger than the precision"
        )


def bigdecimal_rotate(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return self with its coefficient rotated."""
    var places = _whole_number(other)
    try:
        ref cell = state()[]
        var result = bigdecimal_spec.rotate(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
            places,
            settings(cell).precision,
        )
        return new_decimal(cell, result^)
    except:
        return raise_as["PyExc_ValueError"](
            "the rotation must be an integer no larger than the precision"
        )


comptime _NOT_LOGICAL: StaticString = (
    "a logical operand must be a non-negative integer written with the"
    " digits 0 and 1 and an exponent of zero"
)


def bigdecimal_logical_and(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return the digit-wise `and` of self and other."""
    var operand = as_decimal(py_self, other)
    try:
        ref cell = state()[]
        var result = bigdecimal_spec.logical_and(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
            operand,
            settings(cell).precision,
        )
        return new_decimal(cell, result^)
    except:
        return raise_as["PyExc_ValueError"](_NOT_LOGICAL)


def bigdecimal_logical_or(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return the digit-wise `or` of self and other."""
    var operand = as_decimal(py_self, other)
    try:
        ref cell = state()[]
        var result = bigdecimal_spec.logical_or(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
            operand,
            settings(cell).precision,
        )
        return new_decimal(cell, result^)
    except:
        return raise_as["PyExc_ValueError"](_NOT_LOGICAL)


def bigdecimal_logical_xor(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return the digit-wise `xor` of self and other."""
    var operand = as_decimal(py_self, other)
    try:
        ref cell = state()[]
        var result = bigdecimal_spec.logical_xor(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
            operand,
            settings(cell).precision,
        )
        return new_decimal(cell, result^)
    except:
        return raise_as["PyExc_ValueError"](_NOT_LOGICAL)


def bigdecimal_logical_invert(py_self: PythonObject) raises -> PythonObject:
    """Return the digit-wise inverse of self, in `prec` digits."""
    try:
        ref cell = state()[]
        var result = bigdecimal_spec.logical_invert(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
            settings(cell).precision,
        )
        return new_decimal(cell, result^)
    except:
        return raise_as["PyExc_ValueError"](_NOT_LOGICAL)


def bigdecimal_logb(py_self: PythonObject) raises -> PythonObject:
    """Return the exponent of the leading digit, as a Decimal."""
    var self_ptr = py_self.unchecked_downcast_value_ptr[BigDecimal]()
    if self_ptr[].is_zero():
        # `decimal` answers `-Infinity` and raises DivisionByZero with it.
        return raise_as["PyExc_ZeroDivisionError"](
            "logb(0) has no answer without an infinity to give"
        )
    var result = round_to_context(bigdecimal_spec.logb(self_ptr[]))
    return new_decimal(state()[], result^)


def bigdecimal_compare_total(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Compare self and other in the specification's total order."""
    var order = bigdecimal_comparison.compare_total(
        py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
        as_decimal(py_self, other),
    )
    return new_decimal(state()[], BigDecimal(Int(order)))


def bigdecimal_compare_total_mag(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Compare the magnitudes of self and other in the total order."""
    var order = bigdecimal_comparison.compare_total_absolute(
        py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
        as_decimal(py_self, other),
    )
    return new_decimal(state()[], BigDecimal(Int(order)))


def bigdecimal_max_mag(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return the operand with the larger magnitude."""
    var result = round_to_context(
        bigdecimal_spec.max_absolute(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
            as_decimal(py_self, other),
        )
    )
    return new_decimal(state()[], result^)


def bigdecimal_min_mag(
    py_self: PythonObject, other: PythonObject
) raises -> PythonObject:
    """Return the operand with the smaller magnitude."""
    var result = round_to_context(
        bigdecimal_spec.min_absolute(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[],
            as_decimal(py_self, other),
        )
    )
    return new_decimal(state()[], result^)


def bigdecimal_number_class(py_self: PythonObject) raises -> PythonObject:
    """Return what kind of number self is, as `decimal` names it.

    Never "Subnormal" here: that word needs an `Emin`, which the Python
    layer applies on top of this answer.
    """
    return PythonObject(
        bigdecimal_spec.number_class(
            py_self.unchecked_downcast_value_ptr[BigDecimal]()[]
        )
    )


def bigdecimal_is_qnan(py_self: PythonObject) raises -> PythonObject:
    """Always False: decimo has no NaNs."""
    return PythonObject(False)


def bigdecimal_is_snan(py_self: PythonObject) raises -> PythonObject:
    """Always False: decimo has no NaNs."""
    return PythonObject(False)
