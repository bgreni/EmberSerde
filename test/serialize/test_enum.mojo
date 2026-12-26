from std.utils import Variant
from std.testing import assert_equal, TestSuite
from std.testing import assert_raises
from _debug_format import debug_string
from _json_format import to_json
from _proto_format import to_proto, wire
from _token_format import to_tokens
from _xml_format import to_xml
from emberserde.error import SerErrorKind
from emberserde.field import Rename
from emberserde.struct_modifiers import RenameAll


@fieldwise_init
struct Point(Copyable, Movable):
    var x: Int
    var y: Int


@fieldwise_init
struct Holder(Copyable, Movable):
    var tag: Variant[Int64, String]


# The tag is the arm's canonical type name from `reflect[T].name()`, so a scalar
# renders as `SIMD[DType.int64, 1]`, not the `Int64` alias.
def test_variant_int_arm() raises:
    var v = Variant[Int64, String](Int64(5))
    assert_equal(debug_string(v), "SIMD[DType.int64, 1](5)")


def test_variant_string_arm() raises:
    var v = Variant[Int64, String](String("hi"))
    assert_equal(debug_string(v), 'String("hi")')


# A struct-level `Rename` replaces the canonical type name as the tag, making
# it a stable wire identifier (module moves and stdlib respellings can't
# change it).
@__annotation(Rename("named"))
@fieldwise_init
struct Named(Copyable, Movable):
    var n: Int


def test_variant_arm_name_overrides_tag() raises:
    var v = Variant[Int64, Named](Named(3))
    assert_equal(debug_string(v), "named(test_enum.Named { n: 3 })")


# A struct arm: the enum tag and the struct's own name both appear (both
# module-qualified), which is redundant but round-trips cleanly.
def test_variant_struct_arm() raises:
    var v = Variant[Int64, Point](Point(1, 2))
    assert_equal(
        debug_string(v),
        "test_enum.Point(test_enum.Point { x: 1, y: 2 })",
    )


def test_struct_with_variant_field() raises:
    assert_equal(
        debug_string(Holder(Variant[Int64, String](Int64(5)))),
        "test_enum.Holder { tag: SIMD[DType.int64, 1](5) }",
    )


# The non-self-describing token format writes the arm *index* (not the name)
# followed by the payload.
def test_variant_tokens_first_arm() raises:
    var toks = to_tokens(Variant[Int64, String](Int64(5)))
    assert_equal(len(toks), 2)
    assert_equal(toks[0], "0")
    assert_equal(toks[1], "5")


def test_variant_tokens_second_arm() raises:
    var toks = to_tokens(Variant[Int64, String](String("hi")))
    assert_equal(len(toks), 2)
    assert_equal(toks[0], "1")
    assert_equal(toks[1], "hi")


enum Color:
    case red
    case green
    case blue


@__annotation(RenameAll(.ScreamingSnakeCase))
enum HttpError:
    case not_found
    case bad_gateway


union Shape:
    case empty()
    case circle(Float64)
    case rect(Int, Int)
    case square(Int, Int)
    case named(String, List[String])


@fieldwise_init
struct Paint(Movable):
    var color: Color
    var alt: List[Color]


def test_native_enum_is_its_case_name() raises:
    assert_equal(to_json(Color.green), '"green"')
    assert_equal(debug_string(Color.green), "green")


def test_native_enum_tokens_are_the_index() raises:
    assert_equal(to_tokens(Color.blue), ["2"])


def test_native_enum_nested() raises:
    var p = Paint(Color.blue, [Color.red, Color.green])
    assert_equal(to_json(p), '{"color":"blue","alt":["red","green"]}')


def test_native_enum_map_key() raises:
    var d: Dict[Color, Int] = {Color.red: 1}
    assert_equal(to_json(d), '{"red":1}')


def test_native_enum_rename_all() raises:
    assert_equal(to_json(HttpError.not_found), '"NOT_FOUND"')


# The zero case is proto3's implicit default and isn't written.
def test_native_enum_proto_varint() raises:
    var p = Paint(Color.blue, [Color.red, Color.green])
    assert_equal(to_proto(p), wire("08 02 12 02 00 01"))
    assert_equal(to_proto(Paint(Color.red, [])), List[UInt8]())


# Reachable only through unsafe code or an open enum, but it must not be
# written as some declared case.
def test_native_enum_undeclared_value_raises() raises:
    var c = Color.red
    Pointer(to=c).unsafe_bitcast[UInt8]()[] = 200
    try:
        _ = to_json(c)
    except e:
        assert_equal(e.kind, SerErrorKind.InvalidValue)
        return
    raise Error("expected an error")


def test_native_union() raises:
    assert_equal(to_json(Shape.empty()), '"empty"')
    assert_equal(to_json(Shape.circle(1.5)), '{"circle":1.5}')
    assert_equal(to_json(Shape.rect(1, 2)), '{"rect":[1,2]}')
    assert_equal(to_json(Shape.square(1, 2)), '{"square":[1,2]}')
    assert_equal(to_json(Shape.named("a", ["b"])), '{"named":["a",["b"]]}')
    assert_equal(debug_string(Shape.empty()), "empty")
    assert_equal(debug_string(Shape.circle(1.5)), "circle(1.5)")
    assert_equal(to_tokens(Shape.circle(1.5)), ["1", "1.5"])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
