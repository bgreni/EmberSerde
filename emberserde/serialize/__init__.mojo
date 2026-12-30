from emberserde.utils import unimplemented, Base
from std.builtin.rebind import downcast
from std.reflection import (
    reflect,
)

from .impls import *
from .impls import serialize
from emberserde.error import SerializationError, SerErrorKind
from emberserde.field import SerializeTransformer
from emberserde.field_meta import (
    field_annotations,
    static_wire_name,
    wire_field_names,
    is_skipped,
    has_unique_wire_names,
)


# How many `SerializeTransformer` annotations field `i` carries.
def _serialize_with_count[T: AnyType, i: Int]() -> Int:
    comptime Ts = type_of(field_annotations[T, i]).Ts
    var n = 0
    comptime for j in range(Ts.length):
        comptime if conforms_to(Ts[j], SerializeTransformer):
            n += 1
    return n


# `a.apply(value)` with its untyped `Error` turned into `InvalidValue`. Its
# own function because one `try` cannot mix typed and untyped raises.
def _apply_serialize_with[
    A: SerializeTransformer
](a: A, value: A.Type) raises SerializationError -> A.Out:
    try:
        return a.apply(value)
    except e:
        raise SerializationError(String(e), SerErrorKind.InvalidValue)


# Writes field `i` of `v`: through its `SerializeWith` when it carries one,
# else as the field itself.
@always_inline
def _write_field[
    T: AnyType, i: Int
](mut state: Some[StructSerState], v: T) raises SerializationError:
    comptime n = _serialize_with_count[T, i]()
    comptime assert n <= 1, "a field may carry at most one SerializeWith"
    comptime if n == 1:
        comptime anns = field_annotations[T, i]
        comptime Ts = type_of(anns).Ts
        comptime for j in range(Ts.length):
            comptime if conforms_to(Ts[j], SerializeTransformer):
                comptime ST = downcast[Ts[j], SerializeTransformer]
                comptime a = rebind[ST](anns[j])
                state.serialize_field[T, i](
                    static_wire_name[T, i](),
                    _apply_serialize_with(
                        materialize[a](),
                        rebind[ST.Type](reflect[T].field_ref[i](v)),
                    ),
                )
    else:
        state.serialize_field[T, i](
            static_wire_name[T, i](), reflect[T].field_ref[i](v)
        )


trait Serializable:
    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        ...


trait SeqSerState(Deinitable):
    def serialize_element(mut self, v: Some[AnyType]) raises SerializationError:
        ...

    def end(mut self) raises SerializationError:
        ...


trait MapSerState(Deinitable):
    def serialize_key(mut self, k: Some[AnyType]) raises SerializationError:
        ...

    def serialize_value(mut self, v: Some[AnyType]) raises SerializationError:
        ...

    def end(mut self) raises SerializationError:
        ...


trait StructSerState(Deinitable):
    # `T` is the struct and `idx` the field's declaration index (position in
    # `reflect[T]`'s fields), so a format can read its own metadata off the
    # field — anything reflection can reach — without the framework knowing
    # that metadata exists. `field_name` is the resolved wire name. A slice:
    # the framework passes comptime-interned wire names, so taking owned
    # `String` would force an allocation per field per record.
    def serialize_field[
        T: AnyType, idx: Int
    ](
        mut self, field_name: StringSpan, v: Some[AnyType]
    ) raises SerializationError:
        ...

    def end(mut self) raises SerializationError:
        ...


# TODO: Perhaps the size of the tuple could be a parameter in the future.
trait TupleSerState(Deinitable):
    def serialize_element(mut self, v: Some[AnyType]) raises SerializationError:
        ...

    def end(mut self) raises SerializationError:
        ...


trait EnumSerState(Deinitable):
    # Called exactly once with the active arm's value. The payload's shape
    # (primitive/struct/tuple) falls out of normal serialization — no per-shape
    # methods are needed on the format.
    def serialize_payload(mut self, v: Some[AnyType]) raises SerializationError:
        ...

    def end(mut self) raises SerializationError:
        ...


trait Serializer:
    comptime MapType: MapSerState
    comptime SeqType: SeqSerState
    comptime StructType: StructSerState
    comptime TupleType: TupleSerState
    comptime EnumType: EnumSerState

    def serialize_bool(mut self, v: Bool) raises SerializationError:
        unimplemented["serialize_bool"]()

    def serialize_number[
        dt: DType, //
    ](mut self, v: Scalar[dt]) raises SerializationError:
        unimplemented["serialize_number"]()

    # A slice (not owned `String`) so borrowed sources — `StringSpan`,
    # `StaticString`, comptime names — reach the format without allocating.
    def serialize_string(mut self, v: StringSpan) raises SerializationError:
        unimplemented["serialize_string"]()

    def serialize_none(mut self) raises SerializationError:
        unimplemented["serialize_none"]()

    # A present `Optional` routes through here so the format gets a hook to
    # emit a presence marker before the payload. Self-describing formats
    # (JSON-like) can keep this transparent default; non-self-describing
    # formats (bincode-like) MUST override it to tag the payload, otherwise
    # `Some(v)` and a bare `v` are byte-identical on the wire and
    # `expect_optional` cannot decode unambiguously.
    def serialize_some(mut self, v: Some[AnyType]) raises SerializationError:
        serialize(v, self)

    def serialize_bytes(mut self, v: Span[Byte, _]) raises SerializationError:
        unimplemented["serialize_bytes"]()

    # `size_hint` is the element count when the caller knows it up front.
    # Self-describing formats may ignore it; binary formats that must write a
    # length prefix should raise if it is absent.
    def begin_seq(
        mut self, size_hint: Optional[Int] = None
    ) raises SerializationError -> Self.SeqType:
        ...

    def begin_map(
        mut self, size_hint: Optional[Int] = None
    ) raises SerializationError -> Self.MapType:
        ...

    # The type itself rather than its name — mirroring the deserialize side —
    # so a format that needs the shape before the first value (a header row,
    # field numbers, a column schema) can reflect on it. `field_count` is the
    # number of fields that will actually be emitted, which `Skip` can make
    # smaller than `T`'s own.
    def begin_struct[
        T: AnyType
    ](mut self, field_count: Int) raises SerializationError -> Self.StructType:
        ...

    def begin_tuple[
        field_count: Int
    ](mut self) raises SerializationError -> Self.TupleType:
        ...

    # Externally-tagged sum type: a `Variant`, or a native `union`. `T` is the
    # enum type; `variant` is the active arm's tag (a struct-level `Rename`,
    # or its canonical type name as the fallback; a native case's name);
    # `idx` is the arm's position (the discriminant a binary format
    # would write). Self-describing formats key on `variant`; non-self-
    # describing formats key on `idx`. `idx` is the stable default for real
    # formats — a fallback name tag embeds module paths and stdlib spellings,
    # so it is best treated as debug/diagnostic unless every arm carries a
    # `Rename`.
    def begin_enum[
        T: AnyType, variant: String
    ](mut self, idx: UInt32) raises SerializationError -> Self.EnumType:
        ...

    # A case of a native `enum`; `variant` and `idx` are as in `begin_enum`.
    # The default writes an empty tuple as the payload, which is nothing at
    # all where tuples are not framed. A format that overrides it reads its
    # form back in `begin_enum` (see `is_plain_enum`) and
    # `EnumDerState.expect_unit`. A text format should, before anyone stores
    # its output: the default form is an odd one for a name.
    def serialize_unit_variant[
        T: AnyType, variant: String
    ](mut self, idx: UInt32) raises SerializationError:
        var st = self.begin_enum[T, variant](idx)
        st.serialize_payload(Tuple())
        st.end()

    # FRAMEWORK DRIVER, not a format hook: this default body (and
    # `serialize_struct`'s) is the framework's logic riding on the trait for
    # dispatch. A format that overrides it silently opts out of framework
    # semantics (size hints here; skip/rename/wire-name handling in
    # `serialize_struct`) — override the `begin_*`/state hooks instead.
    def serialize_seq[
        Seq: Iterable
    ](mut self, v: Seq) raises SerializationError:
        # TODO: Switch to nice for loop syntax when it works

        # var st = self.begin_seq(size_hint)
        # for ref element in v:
        #     st.serialize_element(element)

        # st.end()

        # The assert doubles as conformance evidence so `element` can be
        # implicitly dropped after the borrow below.
        comptime assert conforms_to(
            Seq.IteratorType[origin_of(v)].Element, Base
        ), (
            "Cannot serialize sequence with non-movable or non-implicitly"
            " deletable element type"
        )

        var size_hint: Optional[Int]
        comptime if conforms_to(Seq, Sized):
            size_hint = len(v)
        else:
            size_hint = None

        var st = self.begin_seq(size_hint)
        var it = v.__iter__()
        while True:
            var element: type_of(it).Element
            try:
                element = it.__next__()
            except e:
                break
            st.serialize_element(element)
        st.end()

    def serialize_struct[T: AnyType](mut self, v: T) raises SerializationError:
        comptime r = reflect[T]
        comptime assert r.is_struct(), "Cannot serialize MLIR type"
        comptime assert has_unique_wire_names[T](), (
            "two fields resolve to the same wire name (check renames and"
            " rename_all)"
        )

        comptime field_count = r.field_count()

        # Annotated fields may rename themselves or drop out entirely
        # (`Skip`), so the emitted count can be smaller than the struct's.
        comptime visible = len(wire_field_names[T]())

        var state = self.begin_struct[T](visible)

        comptime for i in range(field_count):
            comptime if not is_skipped[T, i]():
                _write_field[T, i](state, v)

        state.end()
