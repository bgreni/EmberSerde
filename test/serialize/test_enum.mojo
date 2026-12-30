from std.utils import Variant
from std.testing import assert_equal, assert_false, assert_raises, TestSuite
from _csv_format import to_csv
from _debug_format import debug_string
from _json_format import to_json
from _proto_format import ProtoOneof, to_proto, wire
from _token_format import to_tokens
from _toml_format import to_toml
from _xml_format import XmlAttr, XmlMixed, XmlText, to_xml
from emberserde import RenameAll, Serializable, Serializer
from emberserde.error import SerializationError
from emberserde.field import Rename
from emberserde.native_enum import _all_unique, case_names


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


@__annotation(RenameAll(.CamelCase))
enum Color(Equatable, Hashable, Writable):
    case red
    case dark_blue


# A payload type without a default.
@fieldwise_init
struct Pin(Copyable, Writable):
    var n: Int


union Shape(Copyable, Writable):
    case empty()
    case circle(Float64)
    case rect(Int, String)
    case pins(Pin, Pin)
    case tint(Color)


def test_native_enum_case() raises:
    var c = Color.dark_blue
    assert_equal(debug_string(c), '"darkBlue"')
    assert_equal(to_json(c), '"darkBlue"')
    assert_equal(to_xml(c), "<value>darkBlue</value>")
    assert_equal(to_tokens(c), ["1"])
    # A protobuf enum: the packed or bare varint of its index.
    assert_equal(to_proto(c), wire("01"))
    var l: List[Color] = [.red, .dark_blue]
    assert_equal(to_proto(l), wire("0a 02 00 01"))


def test_union_case_without_payload() raises:
    var s = Shape.empty()
    assert_equal(debug_string(s), "empty(())")
    assert_equal(to_json(s), '{"empty":[]}')
    assert_equal(to_xml(s), '<value variant="empty"></value>')
    assert_equal(to_tokens(s), ["0"])
    assert_equal(to_proto(s), wire("0a 00"))


def test_union_case_with_one_element() raises:
    var s = Shape.circle(1.5)
    assert_equal(debug_string(s), "circle(1.5)")
    assert_equal(to_json(s), '{"circle":1.5}')
    assert_equal(to_xml(s), '<value variant="circle">1.5</value>')
    assert_equal(to_tokens(s), ["1", "1.5"])
    assert_equal(to_proto(s), wire("11 00 00 00 00 00 00 f8 3f"))


def test_union_case_with_several_elements() raises:
    var s = Shape.rect(3, "x")
    assert_equal(debug_string(s), 'rect((3, "x"))')
    assert_equal(to_json(s), '{"rect":[3,"x"]}')
    assert_equal(
        to_xml(s), '<value variant="rect"><item>3</item><item>x</item></value>'
    )
    assert_equal(to_tokens(s), ["2", "3", "x"])
    assert_equal(to_proto(s), wire("1a 05 08 03 12 01 78"))


def test_enum_inside_a_union() raises:
    var s = Shape.tint(.dark_blue)
    assert_equal(to_json(s), '{"tint":"darkBlue"}')
    assert_equal(to_xml(s), '<value variant="tint">darkBlue</value>')
    assert_equal(to_proto(s), wire("28 01"))


@fieldwise_init
struct Swatch(Copyable):
    var color: Color
    var n: Int


# Neither format has any code for enums: a case is a string.
def test_native_enum_as_a_string() raises:
    var s = Swatch(.dark_blue, 1)
    var rows: List[Swatch] = [s.copy()]
    assert_equal(to_csv(rows), "color,n\ndarkBlue,1\n")
    assert_equal(to_toml(s), 'color = "darkBlue"\nn = 1\n')


def test_native_enum_as_map_key() raises:
    var m: Dict[Color, Int] = {Color.red: 1, Color.dark_blue: 2}
    assert_equal(debug_string(m), '{"red": 1, "darkBlue": 2}')
    assert_equal(to_json(m), '{"red":1,"darkBlue":2}')


# The tag is the case's declared name whatever characters it is made of, so
# a backquoted one spells a wire name the policies cannot.
enum Odd:
    case `x-1`
    case `a"b`


def test_backquoted_case_names() raises:
    assert_equal(to_json(Odd.`x-1`), '"x-1"')
    assert_equal(to_json(Odd.`a"b`), '"a\\"b"')


@__annotation(RenameAll(.CamelCase))
enum Colliding:
    case foo_bar
    case fooBar


def test_colliding_case_names_are_found() raises:
    # What `checked_case_names` fails the build on.
    assert_false(_all_unique(case_names[Colliding]()))


def test_native_enum_as_variant_arm() raises:
    assert_equal(
        to_json(Variant[Int64, Color](Color.red)), '{"test_enum.Color":"red"}'
    )
    assert_equal(to_json(Variant[Int64, Named2](Named2.on)), '{"switch":"on"}')


@__annotation(Rename("switch"))
enum Named2:
    case on
    case off


# A type's own conformance is used in place of its cases.
enum Level(Serializable):
    case low
    case high

    def serialize(self, mut s: Some[Serializer]) raises SerializationError:
        s.serialize_number(Int64(10 if self == .low else 20))


def test_own_conformance_wins() raises:
    assert_equal(to_json(Level.high), "20")


@fieldwise_init
struct Page:
    @__annotation(XmlAttr())
    var color: Color

    @__annotation(XmlText())
    var body: Color


def test_native_enum_as_xml_attribute_and_text() raises:
    assert_equal(
        to_xml(Page(.dark_blue, .red)),
        '<Page color="darkBlue">red</Page>',
    )


@fieldwise_init
struct Prose(Movable):
    @__annotation(XmlMixed())
    var parts: List[Inline]


union Inline(Copyable):
    case `#text`(String)
    case br()
    case b(String)


def test_union_as_xml_mixed_content() raises:
    assert_equal(
        to_xml(Prose([.`#text`("a"), .br(), .b("c")])),
        "<Prose>a<br></br><b>c</b></Prose>",
    )


@fieldwise_init
struct Drawing(Movable):
    var color: Color

    @__annotation(ProtoOneof[4, 9, 10, 11, 12]())
    var shape: Shape


def test_union_as_proto_oneof() raises:
    # An enum's first case is its zero, which is not written.
    assert_equal(
        to_proto(Drawing(.dark_blue, .tint(.red))), wire("08 01 60 00")
    )
    assert_equal(to_proto(Drawing(.red, .empty())), wire("22 00"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
