from std.utils import Variant
from std.testing import assert_equal, assert_true, assert_raises, TestSuite
from std.ffi import _Global
from std.memory import OwnedPointer
from _csv_format import from_csv
from _debug_format import from_debug
from _json_format import from_json
from _proto_format import ProtoOneof, from_proto, wire
from _token_format import from_tokens
from _toml_format import from_toml
from _xml_format import XmlAttr, XmlMixed, XmlText, from_xml
from emberserde import (
    Deserializable,
    Deserializer,
    DerErrorKind,
    DeserializationError,
    RenameAll,
    Validate,
)
from emberserde.field import Rename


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


def _is[T: Writable](got: T, expected: StringSpan) raises:
    assert_equal(String(got), String(expected))


def test_native_enum_case() raises:
    _is(from_debug[Color]('"darkBlue"'), "Color.dark_blue")
    _is(from_json[Color]('"darkBlue"'), "Color.dark_blue")
    _is(from_xml[Color]("<c>darkBlue</c>"), "Color.dark_blue")
    _is(from_tokens[Color](["1"]), "Color.dark_blue")
    _is(from_proto[Color](wire("01")), "Color.dark_blue")
    _is(
        from_proto[List[Color]](wire("0a 02 00 01")),
        "[Color.red, Color.dark_blue]",
    )


@fieldwise_init
struct Swatch(Copyable, Writable):
    var color: Color
    var n: Int


# Neither format has any code for enums: a case is a string.
def test_native_enum_as_a_string() raises:
    _is(
        from_csv[List[Swatch]]("color,n\ndarkBlue,1\n"),
        "[Swatch(color=Color.dark_blue, n=1)]",
    )
    _is(
        from_toml[Swatch]('color = "darkBlue"\nn = 1\n'),
        "Swatch(color=Color.dark_blue, n=1)",
    )
    with assert_raises(contains="unknown variant: blue"):
        _ = from_toml[Swatch]('color = "blue"\nn = 1\n')


def test_union_case_without_payload() raises:
    _is(from_debug[Shape]("empty(())"), "Shape.empty()")
    _is(from_json[Shape]('{"empty":[]}'), "Shape.empty()")
    _is(from_xml[Shape]('<s variant="empty"/>'), "Shape.empty()")
    _is(from_tokens[Shape](["0"]), "Shape.empty()")
    _is(from_proto[Shape](wire("0a 00")), "Shape.empty()")


def test_union_case_with_one_element() raises:
    _is(from_debug[Shape]("circle(1.5)"), "Shape.circle(1.5)")
    _is(from_json[Shape]('{"circle":1.5}'), "Shape.circle(1.5)")
    _is(from_xml[Shape]('<s variant="circle">1.5</s>'), "Shape.circle(1.5)")
    _is(from_tokens[Shape](["1", "1.5"]), "Shape.circle(1.5)")
    _is(
        from_proto[Shape](wire("11 00 00 00 00 00 00 f8 3f")),
        "Shape.circle(1.5)",
    )
    _is(from_json[Shape]('{"tint":"red"}'), "Shape.tint(Color.red)")
    _is(from_xml[Shape]('<s variant="tint">red</s>'), "Shape.tint(Color.red)")
    _is(from_proto[Shape](wire("28 01")), "Shape.tint(Color.dark_blue)")


def test_union_case_with_several_elements() raises:
    _is(from_debug[Shape]('rect((3, "x"))'), "Shape.rect(3, x)")
    _is(from_json[Shape]('{"rect":[3,"x"]}'), "Shape.rect(3, x)")
    _is(
        from_xml[Shape]('<s variant="rect"><item>3</item><item>x</item></s>'),
        "Shape.rect(3, x)",
    )
    _is(from_tokens[Shape](["2", "3", "x"]), "Shape.rect(3, x)")
    _is(from_proto[Shape](wire("1a 05 08 03 12 01 78")), "Shape.rect(3, x)")
    _is(
        from_json[Shape]('{"pins":[{"n":1},{"n":2}]}'),
        "Shape.pins(Pin(n=1), Pin(n=2))",
    )


def _error[T: Deinitable](var json: String) -> String:
    try:
        _ = from_json[T](json^)
    except e:
        return String(e)
    return "accepted"


def test_unknown_case() raises:
    assert_equal(
        _error[Color]('"blue"'), "unknown variant: blue (UnknownVariant)"
    )
    assert_equal(
        _error[Shape]('{"square":1}'),
        "unknown variant: square (UnknownVariant)",
    )
    assert_equal(
        _error[Canvas]('{"color":"red","shapes":[{"empty":[]},{"square":1}]}'),
        "at .shapes[1]: unknown variant: square (UnknownVariant)",
    )
    # An index off a wire without names is range checked, whatever its size.
    for tag in ["2", "-1", "256", "9223372036854775807"]:
        with assert_raises(contains="unknown variant index: "):
            _ = from_tokens[Color]([tag])
    for hex in ["02", "80 02", "ff ff ff ff ff ff ff ff ff 01"]:
        with assert_raises(contains="unknown variant index: "):
            _ = from_proto[Color](wire(hex))
    for json in ['{"red":[]}', '{"red":null}', "null"]:
        assert_true(_error[Color](json) != "accepted", json)
    with assert_raises(contains="unknown variant: blue"):
        _ = from_debug[Color]('"blue"')
    with assert_raises(contains="unknown variant: blue"):
        _ = from_xml[Color]("<c>blue</c>")


def test_payload_mismatch() raises:
    for json in [
        '"circle"',
        '{"circle":null}',
        '"empty"',
        '{"empty":1}',
        '{"empty":null}',
        '{"rect":3}',
        '{"rect":[3]}',
        '{"rect":[3,"x",4]}',
        '{"circle":1.5,"empty":[]}',
        "{}",
        "null",
    ]:
        assert_true(_error[Shape](json) != "accepted", json)
    with assert_raises():
        _ = from_debug[Shape]("circle")
    with assert_raises():
        _ = from_debug[Shape]("empty(1)")
    with assert_raises():
        _ = from_xml[Shape]("<s>empty</s>")
    with assert_raises():
        _ = from_xml[Shape]('<s variant="empty"><x/></s>')
    with assert_raises():
        _ = from_tokens[Shape](["2", "3"])


def test_error_path_inside_a_payload() raises:
    assert_equal(
        _error[Canvas]('{"shapes":[{"pins":[{"n":1},{"n":true}]}]}'),
        "at .shapes[0][1].n: expected a number (TypeMismatch)",
    )


struct Canvas(Defaultable, Movable, Writable):
    var color: Color
    var shapes: List[Shape]
    var by_color: Dict[Color, Int]
    var last: Optional[Color]

    def __init__(out self):
        self.color = .red
        self.shapes = []
        self.by_color = {}
        self.last = None


def test_native_enum_fields() raises:
    # In declaration order, which `JsonStructDe` predicts, and out of it.
    for json in [
        (
            '{"color":"darkBlue","shapes":[{"empty":[]},{"circle":2}],'
            '"by_color":{"red":1,"darkBlue":2},"last":"red"}'
        ),
        (
            '{"last":"red","by_color":{"red":1,"darkBlue":2},'
            '"shapes":[{"empty":[]},{"circle":2}],"color":"darkBlue"}'
        ),
    ]:
        _is(
            from_json[Canvas](json),
            (
                "Canvas(color=Color.dark_blue, shapes=[Shape.empty(),"
                " Shape.circle(2.0)], by_color={Color.red: 1,"
                " Color.dark_blue: 2}, last=Color.red)"
            ),
        )


# How many `Counted`s are alive.
def _zero() -> Int:
    return 0


comptime _LIVE = _Global["EMBERSERDE_TEST_COUNTED", _zero]


struct Counted(Deserializable, Movable):
    var text: String

    def __init__(out self, var text: String) raises:
        self.text = text^
        _LIVE.get_or_create_ptr()[] += 1

    def __deinit__(deinit self):
        try:
            _LIVE.get_or_create_ptr()[] -= 1
        except:
            pass

    @staticmethod
    def deserialize(
        mut d: Some[Deserializer],
    ) raises DeserializationError -> Self:
        var text = d.expect_string()
        try:
            return Self(text^)
        except e:
            raise DeserializationError(String(e), DerErrorKind.Custom)


union Counting:
    case one(Counted)
    case three(Counted, Counted, Int)


def test_payload_elements_are_destroyed_once() raises:
    ref live = _LIVE.get_or_create_ptr()[]
    for json in [
        '{"one":"a","x":1}',
        '{"three":[1]}',
        '{"three":["a",1]}',
        '{"three":["a","b",true]}',
        '{"three":["a","b"]}',
        '{"three":["a","b",3,4]}',
        '{"three":["a","b",3]',
    ]:
        assert_true(_error[Counting](json) != "accepted", json)
        assert_equal(live, 0, json)
    var v = from_json[Counting]('{"three":["a","b",3]}')
    assert_equal(live, 2)
    match v:
        case .three(ref a, ref b, n):
            assert_equal(a.text + b.text, "ab")
            assert_equal(n, 3)
        case _:
            raise Error("wrong case")
    _ = v^
    assert_equal(live, 0)


union Tree(Writable):
    case leaf(Int)
    case node(OwnedPointer[Self], OwnedPointer[Self])


def test_recursive_union() raises:
    var t = from_json[Tree](
        '{"node":[{"leaf":1},{"node":[{"leaf":2},{"leaf":3}]}]}'
    )
    match t:
        case .node(ref left, _):
            _is(left[], "Tree.leaf(1)")
        case _:
            raise Error("wrong case")


union Reply[T: Movable & Deinitable & Writable](Writable):
    case ok(Self.T)
    case failed(Int, String)


def test_generic_union() raises:
    match from_json[Reply[Color]]('{"ok":"red"}'):
        case .ok(c):
            assert_true(c == .red)
        case _:
            raise Error("wrong case")
    match from_json[Reply[Color]]('{"failed":[4,"gone"]}'):
        case .failed(code, ref why):
            assert_equal(code, 4)
            assert_equal(why, "gone")
        case _:
            raise Error("wrong case")


enum Odd(Writable):
    case `x-1`
    case `a"b`


def test_backquoted_case_names() raises:
    _is(from_json[Odd]('"x-1"'), "Odd.x-1")
    _is(from_json[Odd]('"a\\"b"'), 'Odd.a"b')


@__annotation(Validate(_even))
union Checked(Writable):
    case n(Int)


def _even(c: Checked) -> Bool:
    match c:
        case .n(n):
            return n % 2 == 0


def test_type_level_check_runs() raises:
    _is(from_json[Checked]('{"n":2}'), "Checked.n(2)")
    assert_true("InvalidValue" in _error[Checked]('{"n":3}'))


def test_native_enum_as_variant_arm() raises:
    var r = from_json[Variant[Int64, Color]]('{"test_enum.Color":"darkBlue"}')
    _is(r.unsafe_get[Color](), "Color.dark_blue")


enum Level(Deserializable, Hashable, Writable):
    case low
    case high

    @staticmethod
    def deserialize(
        mut d: Some[Deserializer],
    ) raises DeserializationError -> Self:
        return .high if d.expect_number[DType.int64]() > 15 else .low


def test_own_conformance_wins() raises:
    _is(from_json[Level]("20"), "Level.high")
    _is(from_json[Dict[Level, Int]]('{"20":1}'), "{Level.high: 1}")


@fieldwise_init
struct Page(Movable, Writable):
    @__annotation(XmlAttr())
    var color: Color

    @__annotation(XmlText())
    var body: Color


def test_native_enum_as_xml_attribute_and_text() raises:
    _is(
        from_xml[Page]('<Page color="darkBlue">red</Page>'),
        "Page(color=Color.dark_blue, body=Color.red)",
    )


struct Prose(Defaultable, Movable, Writable):
    @__annotation(XmlMixed())
    var parts: List[Inline]

    def __init__(out self):
        self.parts = []


union Inline(Copyable, Writable):
    case `#text`(String)
    case br()
    case b(String)


def test_union_as_xml_mixed_content() raises:
    _is(
        from_xml[Prose]("<Prose>a<br/><b>c</b></Prose>"),
        "Prose(parts=[Inline.#text(a), Inline.br(), Inline.b(c)])",
    )


struct Drawing(Defaultable, Movable, Writable):
    var color: Color

    @__annotation(ProtoOneof[4, 9, 10, 11, 12]())
    var shape: Shape

    def __init__(out self):
        self.color = .red
        self.shape = .empty()


def test_union_as_proto_oneof() raises:
    _is(
        from_proto[Drawing](wire("08 01 60 00")),
        "Drawing(color=Color.dark_blue, shape=Shape.tint(Color.red))",
    )
    # Protobuf's own rules: an absent enum is its zero, and the last oneof
    # member on the wire wins, the ones before it still being checked.
    _is(
        from_proto[Drawing](wire("22 00 60 01")),
        "Drawing(color=Color.red, shape=Shape.tint(Color.dark_blue))",
    )
    with assert_raises():
        _ = from_proto[Drawing](wire("60 05 22 00"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
