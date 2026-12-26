from std.utils import Variant
from std.testing import assert_equal, assert_true, assert_raises, TestSuite
from _debug_format import from_debug
from _json_format import from_json
from _proto_format import from_proto, wire
from _token_format import from_tokens
from emberserde.error import DerErrorKind
from emberserde.field import Rename
from emberserde.struct_modifiers import RenameAll


@fieldwise_init
struct Point(Copyable, Defaultable, Movable):
    var x: Int
    var y: Int

    def __init__(out self):
        self.x = 0
        self.y = 0


# Hand-written wire literals (not serializer output): the arm tag is the
# canonical type name, so a scalar arm is tagged `SIMD[DType.int64, 1]`.
def test_variant_int_arm() raises:
    var r = from_debug[Variant[Int64, String]]("SIMD[DType.int64, 1](5)")
    assert_true(r.isa[Int64]())
    assert_equal(r.unsafe_get[Int64](), Int64(5))


def test_variant_string_arm() raises:
    var r = from_debug[Variant[Int64, String]]('String("hi")')
    assert_true(r.isa[String]())
    assert_equal(r.unsafe_get[String](), String("hi"))


def test_variant_struct_arm() raises:
    var r = from_debug[Variant[Int64, Point]](
        "test_enum.Point(test_enum.Point { x: 1, y: 2 })"
    )
    assert_true(r.isa[Point]())
    assert_equal(r.unsafe_get[Point]().x, 1)
    assert_equal(r.unsafe_get[Point]().y, 2)


def test_unknown_variant_raises() raises:
    with assert_raises():
        _ = from_debug[Variant[Int64, String]]("Bogus(1)")


@__annotation(Rename("named"))
@fieldwise_init
struct Named(Copyable, Defaultable, Movable):
    var n: Int

    def __init__(out self):
        self.n = 0


def test_variant_arm_name_binds_tag() raises:
    # The struct-level `Rename` is the tag; the canonical type name no longer
    # matches.
    var r = from_debug[Variant[Int64, Named]]("named(N { n: 3 })")
    assert_true(r.isa[Named]())
    assert_equal(r.unsafe_get[Named]().n, 3)
    with assert_raises():
        _ = from_debug[Variant[Int64, Named]]("test_enum.Named(N { n: 3 })")


# Non-self-describing wire: hand-written `[index, payload]` token lists.
def test_variant_tokens_first_arm() raises:
    var r = from_tokens[Variant[Int64, String]](["0", "5"])
    assert_true(r.isa[Int64]())
    assert_equal(r.unsafe_get[Int64](), Int64(5))


def test_variant_tokens_second_arm() raises:
    var r = from_tokens[Variant[Int64, String]](["1", "hi"])
    assert_true(r.isa[String]())
    assert_equal(r.unsafe_get[String](), String("hi"))


def test_error_path_enum_payload_adds_no_segment() raises:
    var path = String("unset")
    try:
        _ = from_debug[Variant[Int64, Point]](
            "test_enum.Point(test_enum.Point { x: 1, y: oops })"
        )
    except e:
        path = e.path
    assert_equal(path, ".y")


enum Color(Writable):
    case red
    case green
    case blue


@__annotation(RenameAll(.ScreamingSnakeCase))
enum HttpError(Writable):
    case not_found
    case bad_gateway


union Shape(Writable):
    case empty()
    case circle(Float64)
    case rect(Int, Int)
    case square(Int, Int)
    case named(String, List[String])


struct Paint(Defaultable, Movable):
    var color: Color
    var alt: List[Color]

    def __init__(out self):
        self.color = .red
        self.alt = []


def _kind_of[T: Deinitable](var wire: String) raises -> DerErrorKind:
    try:
        _ = from_json[T](wire^)
    except e:
        return e.kind
    raise Error("expected an error")


def test_native_enum_by_name() raises:
    assert_equal(from_json[Color]('"green"'), Color.green)
    assert_equal(from_debug[Color]("blue"), Color.blue)


def test_native_enum_by_index() raises:
    assert_equal(from_tokens[Color](["2"]), Color.blue)


# The struct fallback used to accept this and build a `Color` that is none of
# its cases.
def test_native_enum_rejects_its_storage_field() raises:
    with assert_raises():
        _ = from_json[Color]('{"__enum_storage":200}')
    with assert_raises():
        _ = from_json[Color]('{"__enum_storage":1}')


def test_native_enum_unknown_case_raises() raises:
    assert_equal(_kind_of[Color]('"pink"'), DerErrorKind.UnknownVariant)
    with assert_raises(contains="unknown variant index: 200"):
        _ = from_tokens[Color](["200"])


def test_native_enum_nested() raises:
    var p = from_json[Paint]('{"color":"blue","alt":["red","green"]}')
    assert_equal(p.color, Color.blue)
    assert_equal(p.alt, [Color.red, Color.green])
    var d = from_debug[Paint]("Paint { color: green, alt: [blue, red] }")
    assert_equal(d.color, Color.green)
    assert_equal(d.alt, [Color.blue, Color.red])


def test_native_enum_map_key() raises:
    var d = from_json[Dict[Color, Int]]('{"red":1,"blue":3}')
    assert_equal(len(d), 2)
    assert_equal(d[Color.blue], 3)


def test_native_enum_rename_all() raises:
    assert_equal(from_json[HttpError]('"BAD_GATEWAY"'), HttpError.bad_gateway)
    assert_equal(
        _kind_of[HttpError]('"bad_gateway"'), DerErrorKind.UnknownVariant
    )


def test_native_enum_proto_varint() raises:
    var p = from_proto[Paint](wire("08 02 12 02 00 01"))
    assert_equal(p.color, Color.blue)
    assert_equal(p.alt, [Color.red, Color.green])
    assert_equal(from_proto[Paint](wire("")).color, Color.red)
    with assert_raises(contains="unknown variant index: 9"):
        _ = from_proto[Paint](wire("08 09"))


def test_native_union() raises:
    assert_equal(String(from_json[Shape]('"empty"')), "Shape.empty()")
    assert_equal(
        String(from_json[Shape]('{"circle":2.5}')), "Shape.circle(2.5)"
    )
    assert_equal(String(from_json[Shape]('{"rect":[1,2]}')), "Shape.rect(1, 2)")
    assert_equal(
        String(from_json[Shape]('{"square":[1,2]}')), "Shape.square(1, 2)"
    )
    assert_equal(String(from_debug[Shape]("empty")), "Shape.empty()")
    assert_equal(String(from_debug[Shape]("circle(2.5)")), "Shape.circle(2.5)")
    assert_equal(String(from_tokens[Shape](["1", "2.5"])), "Shape.circle(2.5)")


def test_native_union_heap_payload() raises:
    var s = from_json[Shape]('{"named":["a",["b","c"]]}')
    assert_equal(String(s), "Shape.named(a, [b, c])")


def test_native_union_payload_mismatch_raises() raises:
    assert_equal(_kind_of[Shape]('"circle"'), DerErrorKind.TypeMismatch)
    assert_equal(_kind_of[Shape]('{"empty":1}'), DerErrorKind.TypeMismatch)
    assert_equal(_kind_of[Shape]('{"blob":1}'), DerErrorKind.UnknownVariant)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
