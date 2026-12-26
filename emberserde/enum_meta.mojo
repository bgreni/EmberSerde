from std.builtin._enum import EnumLike, __Enum, __Union
from std.builtin.variadics import ParameterList

from .struct_modifiers import (
    RenameAll,
    apply_rename_policy,
    count_struct_annotations,
    struct_annotations,
)


# Whether `T` is a native `enum`: named cases, no payloads. Tests the trait
# only the compiler synthesizes, not `EnumLike`, which `Bool`, `Optional` and
# other hand-written stdlib types conform to as well.
def is_enum[T: AnyType]() -> Bool:
    return conforms_to(T, __Enum)


# Whether `T` is a native `union`: named cases, each with its own payload.
def is_union[T: AnyType]() -> Bool:
    return conforms_to(T, __Union)


# The tags `T`'s cases ride the wire under, in declaration order: the case
# names, reshaped by a `RenameAll` on the type. There is no per-case `Rename`
# because Mojo rejects annotations on a `case`.
def case_tags[T: EnumLike]() -> List[String]:
    comptime assert (
        count_struct_annotations[T, RenameAll]() <= 1
    ), "an enum may carry at most one RenameAll"
    comptime names = ParameterList[T._enum_case_names]()
    comptime anns = struct_annotations[T]
    comptime Ts = type_of(anns).Ts
    var tags = List[String]()
    comptime for i in range(names.length):
        comptime declared: StaticString = StringLiteral[names[i]]()
        var tag = String(declared)
        comptime for j in range(Ts.length):
            comptime if Ts[j] == RenameAll:
                comptime policy = rebind[RenameAll](anns[j]).policy
                tag = apply_rename_policy[policy](declared)
        tags.append(tag^)
    return tags^


# `RenameAll` can fold two case names into one tag, which would silently read
# the later case back as the earlier one.
def has_unique_case_tags[T: EnumLike]() -> Bool:
    var tags = case_tags[T]()
    for i in range(len(tags)):
        for j in range(i + 1, len(tags)):
            if tags[i] == tags[j]:
                return False
    return True
