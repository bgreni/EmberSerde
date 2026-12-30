# Mojo's `enum` and `union` declarations as data-model enums. Everything the
# framework knows about them is here, because `std.builtin._enum`, which the
# compiler declares their members against, is private and unstable: a
# compiler change to it should touch no other file.

from std.builtin._enum import (
    EnumLike,
    __Enum,
    __TupleLike,
    __Union,
)
from std.builtin.rebind import downcast, rebind_var
from std.builtin.variadics import ParameterList, TypeList
from std.collections.string.string_span import get_static_string

from emberserde.error import DeserializationError, DerErrorKind
from emberserde.field_meta import _all_unique, _eq_static, apply_rename_all


# Whether `T` is declared with `enum` or `union`. `Optional`, which is only
# `EnumLike`, is not.
comptime is_native_enum[T: AnyType] = conforms_to(T, __Enum) or conforms_to(
    T, __Union
)

# Each case's payload, a `Tuple` of its elements, by case index.
comptime _Payloads[T: AnyType] = TypeList[
    Trait=AnyType, downcast[T, EnumLike]._enum_case_types
]()

# How many cases `T` declares.
comptime case_count[T: AnyType] = _Payloads[T].length

comptime _Elements[T: AnyType, i: Int] = TypeList[
    Trait=AnyType, downcast[_Payloads[T][i], __TupleLike].__element_types
]()

# How many payload elements case `i` of `T` has.
comptime case_arity[T: AnyType, i: Int] = _Elements[T, i].length

# What stands for case `i`'s payload on the wire: its only element, else the
# `Tuple` of all of them (`Tuple[]` for a case without a payload).
comptime CaseValue[T: AnyType, i: Int]: AnyType = _Elements[T, i][0] if (
    case_arity[T, i] == 1
) else _Payloads[T][i]


# Whether `T` is declared with `enum`, so that no case has a payload and a
# text format writes one as its name alone (`serialize_unit_variant`). A
# `union` is tagged like a `Variant` whatever its cases hold.
comptime is_plain_enum[T: AnyType] = conforms_to(T, __Enum)


# The wire names of `T`'s cases, in declaration order: the declared name,
# under the type's `RenameAll`.
def case_names[T: AnyType]() -> List[String]:
    comptime declared = ParameterList[downcast[T, EnumLike]._enum_case_names]()
    var names = List[String]()
    comptime for i in range(declared.length):
        names.append(apply_rename_all[T, StringLiteral[declared[i]]()]())
    return names^


# `case_names`, or a failed build when two cases share one.
def checked_case_names[T: AnyType]() -> List[String]:
    comptime assert _all_unique(
        case_names[T]()
    ), "two cases resolve to the same wire name (check rename_all)"
    return case_names[T]()


@no_inline
def _unknown_variant(name: StringSpan) -> DeserializationError:
    return DeserializationError(
        String(t"unknown variant: {name}"), DerErrorKind.UnknownVariant
    )


# How a self-describing format turns a wire tag into the index
# `variant_index` must return, given `begin_enum`'s parameters. Takes a slice
# so a tag can be resolved straight out of the input buffer. Raising here
# keeps the offending tag in the error; a `Variant`'s is reported by the
# framework, which sees only the -1.
def resolve_variant[
    T: AnyType, names: List[String]
](tag: StringSpan) raises DeserializationError -> Int:
    comptime for i in range(len(names)):
        if _eq_static[get_static_string[names[i]]()](tag):
            return i
    comptime if is_native_enum[T]:
        raise _unknown_variant(tag)
    else:
        return -1


# The index of `v`'s active case.
@always_inline
def active_case[T: AnyType](v: T) -> Int:
    comptime assert conforms_to(T, EnumLike), "active_case takes a native enum"
    return v._get_enum_discriminant()


# The payload of case `i`, which must be active.
@always_inline
def unsafe_case_value[
    T: AnyType, i: Int
](ref v: T) -> ref[origin_of(v)._subtree] CaseValue[T, i]:
    comptime assert conforms_to(T, EnumLike), "a native enum"
    ref payload = v._unsafe_get_enum_payload[i]()
    comptime if case_arity[T, i] == 1:
        return rebind[CaseValue[T, i]](
            rebind[downcast[_Payloads[T][i], __TupleLike]](payload)[0]
        )
    else:
        return rebind[CaseValue[T, i]](payload)


@always_inline
def make_unit_case[T: AnyType, i: Int]() -> T:
    comptime assert conforms_to(T, __Enum), "a union's case is `make_case`'s"
    return T.__enum_init[i]()


@always_inline
def make_case[T: AnyType, i: Int](var value: CaseValue[T, i], out result: T):
    comptime assert conforms_to(T, __Union), "an enum's case has no payload"
    comptime assert conforms_to(
        CaseValue[T, i], Movable
    ), "union payloads must be Movable"
    comptime if case_arity[T, i] == 1:
        result = T.__enum_init[i](
            rebind_var[downcast[CaseValue[T, i], Movable]](value^)
        )
    else:
        # `__enum_init` takes the elements as a pack, which a tuple cannot be
        # turned into, so this is its body with the payload moved in whole.
        __mlir_op.`lit.ownership.mark_initialized`(
            __get_mvalue_as_litref(result)
        )
        ref storage = result.__get_enum_storage()
        ref tag = storage._discriminant()
        tag = type_of(tag)(from_int=i)
        storage.payload_ptr[i]().unsafe_bitcast[CaseValue[T, i]]().unsafe_write(
            value^
        )
