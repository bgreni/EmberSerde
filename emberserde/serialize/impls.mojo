import emberserde.serialize
from std.collections import Set, Deque, LinkedList, Counter
from std.collections.string import Codepoint
from std.complex import ComplexSIMD
from std.memory import OwnedPointer, ArcPointer
from std.reflection import reflect
from std.utils import Variant
from emberserde.serialize import Serializable, Serializer
from emberserde.error import SerializationError, SerErrorKind
from emberserde.native_enum import (
    active_case,
    case_count,
    checked_case_names,
    is_native_enum,
    is_plain_enum,
    unsafe_case_value,
)
from emberserde.struct_modifiers import arm_tag


__extension Bool(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        s.serialize_bool(self)


__extension String(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        s.serialize_string(self)


__extension SIMD(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        comptime if Self.length == 1:
            # See the matching branch in `deserialize/impls.mojo`: a
            # boolean-dtype scalar must emit a boolean, not a stringified
            # number (`serialize_number` would render it as `True`).
            comptime if Self.dtype == DType.bool:
                s.serialize_bool(Bool(rebind[Scalar[DType.bool]](self)))
            else:
                s.serialize_number(rebind[Scalar[Self.dtype]](self))
        else:
            var tup = s.begin_tuple[Self.length]()
            for i in range(Self.length):
                tup.serialize_element(self[i])
            tup.end()


__extension IntLiteral(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        s.serialize_number(Int64(Int(self)))


__extension FloatLiteral(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        s.serialize_number(Float64(self))


__extension Optional(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        if self:
            s.serialize_some(self.value())
        else:
            s.serialize_none()


# Externally tagged: the active arm's tag is its `Rename` (or its type name
# as the fallback), the arm's value the payload. `Self.Ts` (the variant's
# arm-type pack) is what makes this work — `reflect` can't enumerate variant
# arms, but the pack can.
__extension Variant(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        comptime for i in range(Self.Ts.length):
            comptime AT = Self.Ts[i]
            if self.isa[AT]():
                var st = s.begin_enum[Self, arm_tag[AT]()](UInt32(i))
                st.serialize_payload(self.unsafe_get[AT]())
                st.end()
                return


__extension Codepoint(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        s.serialize_number(self.to_u32())


__extension ComplexSIMD(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        comptime if Self.length == 1:
            var tup = s.begin_tuple[2]()
            tup.serialize_element(self.re)
            tup.serialize_element(self.im)
            tup.end()
        else:
            var tup = s.begin_tuple[Self.length]()
            for i in range(Self.length):
                tup.serialize_element(Tuple(self.re[i], self.im[i]))
            tup.end()


__extension List(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        # Index, don't go through `serialize_seq`: the generic iterator
        # hands back an owned element per step, which blocks inlining
        # (~30% on citm reflection serialize).
        var st = s.begin_seq(len(self))
        for i in range(len(self)):
            st.serialize_element(self[i])
        st.end()


__extension Dict(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        var m = s.begin_map(len(self))
        for entry in self.items():
            m.serialize_key(entry.key)
            m.serialize_value(entry.value)
        m.end()


__extension Set(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        var st = s.begin_seq(len(self))
        for element in self:
            st.serialize_element(element)
        st.end()


__extension Deque(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        var st = s.begin_seq(len(self))
        for i in range(len(self)):
            st.serialize_element(self[i])
        st.end()


__extension LinkedList(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        var st = s.begin_seq(len(self))
        for element in self:
            st.serialize_element(element)
        st.end()


__extension Counter(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        var m = s.begin_map(len(self))
        for entry in self.items():
            m.serialize_key(entry.key)
            m.serialize_value(entry.value)
        m.end()


__extension Array(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        var tup = s.begin_tuple[Self.length]()
        for i in range(Self.length):
            tup.serialize_element(self[i])
        tup.end()


__extension Tuple(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        comptime length = Self.__len__()
        var seq = s.begin_tuple[length]()
        comptime for i in range(length):
            seq.serialize_element(self[i])
        seq.end()


__extension OwnedPointer(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        emberserde.serialize.serialize(self[], s)


# Transparent, so identity does not survive the wire: a pointee shared by N
# `ArcPointer`s is written N times and reads back as N separate allocations,
# and a reference cycle recurses until the stack overflows.
__extension ArcPointer(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        emberserde.serialize.serialize(self[], s)


__extension Pointer(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        comptime assert (
            Self.address_space == AddressSpace.generic
        ), "Cannot serialize pointer with non-generic address space"
        comptime GenericPtr = Pointer[
            Self.T, Self.origin, address_space=AddressSpace.generic
        ]
        emberserde.serialize.serialize(rebind[GenericPtr](self)[], s)


# `StringSpan` is only a comptime alias for `StringSpan` now, and `__extension`
# needs the underlying struct. Covers `StaticString` too, which is just
# `StringSpan[ImmStaticOrigin]`.
# Non-owning view: serialize-only, same precedent as `Pointer`.
__extension StringSpan(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        s.serialize_string(self)


# Non-owning view: serialize-only. A `Span[Byte]` routes through the byte hook
# (`serialize_bytes`); any other element type rides the wire as a seq.
__extension Span(Serializable):
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        comptime assert (
            Self.address_space == AddressSpace.generic
        ), "Cannot serialize span with non-generic address space"
        # Canonical-name equality stands in for the removed `_type_is_eq`
        # intrinsic; the `rebind` below still hard-checks it.
        comptime if reflect[Self.T].name() == reflect[Byte].name():
            s.serialize_bytes(rebind[Span[Byte, Self.origin]](self))
        else:
            # Rebind to the concrete `Span[T, origin]` struct -- that's what
            # makes `rs[i]` indexing below type-check.
            var rs = rebind[Span[Self.T, Self.origin]](self)
            var st = s.begin_seq(len(rs))
            for i in range(len(rs)):
                st.serialize_element(rs[i])
            st.end()


# A type declared with `enum` or `union`, tagged like a `Variant` but by case
# name.
def _serialize_native_enum[
    T: AnyType, //
](value: T, mut s: Some[Serializer]) raises SerializationError:
    comptime names = checked_case_names[T]()
    var active = active_case(value)
    comptime for i in range(case_count[T]):
        if active == i:
            comptime if is_plain_enum[T]:
                s.serialize_unit_variant[T, names[i]](UInt32(i))
            else:
                var st = s.begin_enum[T, names[i]](UInt32(i))
                st.serialize_payload(unsafe_case_value[T, i](value))
                st.end()
            return
    # Only an open enum (`_enum_is_exhaustive = False`) gets here.
    raise SerializationError(
        String(t"enum value {active} is not a declared case"),
        SerErrorKind.InvalidValue,
    )


# The dispatch lives here, after the extensions, not in `__init__`: an
# `__extension` conformance is only kept when its declaring module gets loaded,
# and when emberserde is reached solely through another precompiled package
# nothing loads this module unless the dispatch itself is in it -- the gate
# then silently misses every stdlib type (modular/modular#7179).
def serialize[
    T: AnyType, //
](value: T, mut s: Some[Serializer]) raises SerializationError:
    comptime if conforms_to(T, Serializable):
        value.serialize(s)
    elif is_native_enum[T]:
        _serialize_native_enum(value, s)
    else:
        s.serialize_struct(value)
