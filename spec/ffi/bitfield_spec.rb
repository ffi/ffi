#
# This file is part of ruby-ffi.
# For licensing, see LICENSE.SPECS
#

require File.expand_path(File.join(File.dirname(__FILE__), "spec_helper"))

module BitfieldSpecs
  extend FFI::Library
  ffi_lib TestLibrary::PATH

  Level = enum(:level, [:low, 0, :middle, 1, :high, 3])

  # The same as the structs in fixtures/BitfieldTest.c
  class Simple < FFI::Struct
    layout :a, :uint, { bits: 3 },
           :b, :int, { bits: 5 },
           :c, :uint, { bits: 24 }
  end

  class Between < FFI::Struct
    layout :a, :char,
           :b, :uint, { bits: 7 },
           :c, :uint, { bits: 9 },
           :d, :char,
           :e, :int
  end

  class Overflow < FFI::Struct
    layout :a, :uint, { bits: 20 },
           :b, :uint, { bits: 20 },
           :c, :uchar, { bits: 5 },
           :d, :uchar, { bits: 5 }
  end

  class Types < FFI::Struct
    layout :a, :uchar, { bits: 3 },
           :b, :ushort, { bits: 9 },
           :c, :uint, { bits: 2 },
           :d, :long_long, { bits: 40 },
           :e, :ulong_long, { bits: 64 }
  end

  class Long < FFI::Struct
    layout :a, :char,
           :b, :long, { bits: 9 },
           :c, :ulong, { bits: 20 },
           :d, :pointer
  end

  class Unnamed < FFI::Struct
    layout :a, :uint, { bits: 3 },
           nil, :uint, { bits: 6 },
           :b, :uint, { bits: 4 },
           nil, :uint, { bits: 0 },
           :c, :uint, { bits: 2 }
  end

  class UnnamedAlignment < FFI::Struct
    layout :a, :char,
           nil, :int, { bits: 5 },
           :b, :char,
           nil, :short, { bits: 0 },
           :c, :char
  end

  class Converted < FFI::Struct
    layout :a, :bool, { bits: 1 },
           :b, Level, { bits: 3 },
           :c, :bool, { bits: 1 },
           :d, :int
  end

  class Packed < FFI::Struct
    packed
    layout :a, :char,
           :b, :uint, { bits: 12 },
           :c, :uint, { bits: 25 },
           :d, :char
  end

  class PackedWide < FFI::Struct
    packed
    layout :a, :uchar, { bits: 4 },
           :b, :ulong_long, { bits: 64 }
  end

  class PackedTwo < FFI::Struct
    packed 2
    layout :a, :char,
           :b, :uint, { bits: 12 },
           :c, :uint, { bits: 25 },
           :d, :char
  end

  class Union < FFI::Union
    layout :a, :uint,
           :b, :uint, { bits: 5 },
           :c, :int, { bits: 11 },
           :d, :uchar, { bits: 3 }
  end

  class UnionAlignment < FFI::Union
    layout :a, :uchar,
           :b, :uint, { bits: 7 },
           nil, :int, { bits: 20 }
  end

  STRUCTS = {
    bits_simple: Simple,
    bits_between: Between,
    bits_overflow: Overflow,
    bits_types: Types,
    bits_long: Long,
    bits_unnamed: Unnamed,
    bits_unnamed_alignment: UnnamedAlignment,
    bits_converted: Converted,
    bits_packed: Packed,
    bits_packed_wide: PackedWide,
    bits_packed_two: PackedTwo,
    bits_union: Union,
    bits_union_alignment: UnionAlignment
  }
  # The C library is compiled with GCC, even for mswin and JRuby. GCC does not use the
  # rules of MSVC for unions.
  STRUCTS.delete(:bits_union_alignment) if RbConfig::CONFIG["host_os"] =~ /mswin/
  STRUCTS.freeze

  STRUCTS.each_key do |name|
    attach_function :"bitfield_#{name}_size", [], :int
    attach_function :"bitfield_#{name}_alignment", [], :int
    attach_function :"bitfield_#{name}_set", [:pointer, :int, :long_long], :void
    attach_function :"bitfield_#{name}_get", [:pointer, :int], :long_long
  end
end

describe "Struct bitfields" do
  # Values that use the first and the last bit of a field
  def values_for(field)
    return [FFI::Pointer.new(0x1234)] if field.type == FFI::Type::POINTER
    return [:low, :middle, :high] if field.type.is_a?(FFI::Type::Mapped)
    return [true, false] if field.type == FFI::Type::BOOL

    bits = field.respond_to?(:bits) ? field.bits : field.size * 8
    signed = [FFI::Type::INT8, FFI::Type::INT16, FFI::Type::INT32, FFI::Type::INT64, FFI::Type::LONG].include?(field.type)
    signed ? [1, -1, -(1 << (bits - 1)), (1 << (bits - 1)) - 1] : [1, 1 << (bits - 1), (1 << bits) - 1]
  end

  # What C is given for a value, and returns for it
  def c_value(value)
    case value
    when Symbol then BitfieldSpecs::Level[value]
    when FFI::Pointer then value.address
    when true then 1
    when false then 0
    else value > 0x7fffffffffffffff ? value - (1 << 64) : value
    end
  end

  BitfieldSpecs::STRUCTS.each do |name, struct_class|
    describe "in #{name}" do
      it "have the size and alignment of the C struct" do
        expect([struct_class.size, struct_class.alignment]).to eq(
          [BitfieldSpecs.send("bitfield_#{name}_size"), BitfieldSpecs.send("bitfield_#{name}_alignment")])
      end

      struct_class.members.each_with_index do |member, index|
        it "#{member} is read and written where C does" do
          values_for(struct_class.layout[member]).each do |value|
            from_c = struct_class.new
            BitfieldSpecs.send("bitfield_#{name}_set", from_c, index, c_value(value))
            expect(from_c[member]).to eq(value)

            from_ruby = struct_class.new
            from_ruby[member] = value
            expect(BitfieldSpecs.send("bitfield_#{name}_get", from_ruby, index)).to eq(c_value(value))
            expect(from_ruby.to_ptr.read_bytes(struct_class.size)).to eq(from_c.to_ptr.read_bytes(struct_class.size))
          end
        end
      end

      it "do not change the other members" do
        next if struct_class < FFI::Union

        struct = struct_class.new
        expected = struct_class.members.map { |member| values_for(struct_class.layout[member]).last }
        struct_class.members.zip(expected) { |member, value| struct[member] = value }
        expect(struct.values).to eq(expected)
      end
    end
  end

  let(:simple) { BitfieldSpecs::Simple.new }

  it "are members of the struct" do
    expect(BitfieldSpecs::Between.members).to eq([:a, :b, :c, :d, :e])
    expect(BitfieldSpecs::Between.offsets.map(&:first)).to eq([:a, :b, :c, :d, :e])
    expect(BitfieldSpecs::Simple.offset_of(:c)).to eq(1)
    expect(BitfieldSpecs::Unnamed.members).to eq([:a, :b, :c])
  end

  it "describe themselves" do
    field = BitfieldSpecs::Simple.layout[:b]
    expect(field).to be_a(FFI::StructLayout::Field)
    expect([field.name, field.type, field.offset, field.bit_offset, field.bits]).to eq([:b, FFI::Type::INT, 0, 3, 5])
  end

  it "drop bits that do not fit, like C" do
    simple[:a] = 0xff
    expect(simple.values).to eq([7, 0, 0])
  end

  it "cannot be set in a frozen struct" do
    simple.freeze
    expect { simple[:a] = 1 }.to raise_error(RuntimeError, /frozen/)
    expect(simple[:a]).to eq(0)
  end

  # TruffleRuby raises a NoMethodError, also for structs without bitfields
  it "raise an error for unknown members", skip: RUBY_ENGINE == "truffleruby" do
    expect { simple[:missing] }.to raise_error(ArgumentError)
    expect { simple[:missing] = 1 }.to raise_error(ArgumentError)
  end

  it "can be enums that just fit", skip: RUBY_ENGINE == "jruby" && "JRuby does not have Type::Mapped#converter" do
    positive = FFI::Enum.new([:zero, 0, :three, 3])
    negative = FFI::Enum.new([:minus, -1, :none, 0, :plus, 1])
    struct = Class.new(FFI::Struct) { layout :a, positive, { bits: 2 }, :b, negative, { bits: 2 } }.new
    struct[:a] = :three
    struct[:b] = :minus
    expect(struct.values).to eq([:three, :minus])
  end

  it "work in nested structs and arrays" do
    outer = Class.new(FFI::Struct) do
      layout :tag, :char, :simple, BitfieldSpecs::Simple, :list, [BitfieldSpecs::Simple, 2]
    end.new
    outer[:simple][:b] = -4
    outer[:list][1][:c] = 99
    expect([outer[:simple][:b], outer[:list][0][:c], outer[:list][1][:c]]).to eq([-4, 0, 99])
  end

  it "can be placed explicitly" do
    struct = Class.new(FFI::Struct) do
      layout :a, :int, 0, :b, :uint8, { bits: 3, bit_offset: 40 }
    end.new
    struct[:b] = 7
    expect(struct.size).to eq(8)
    expect(struct.to_ptr.read_array_of_uint8(8).map { |byte| byte.zero? }).to eq([true] * 5 + [false] + [true] * 2)
  end

  it "can be redefined as normal members by a subclass" do
    subclass = Class.new(BitfieldSpecs::Simple) { layout :a, :int }
    struct = subclass.new
    struct[:a] = 0x12345678
    expect(struct[:a]).to eq(0x12345678)
  end

  it "can be added with StructLayoutBuilder" do
    builder = FFI::StructLayoutBuilder.new
    builder.add_bitfield(:a, FFI::Type::UINT, bits: 3).add_bitfield(nil, FFI::Type::UINT, bits: 2)
    builder.add_bitfield(:b, FFI::Type::UINT, bits: 5)
    layout = builder.build
    expect(layout.members).to eq([:a, :b])
    expect(layout[:b].bit_offset).to eq(5)
  end

  it "do not affect other structs" do
    plain = Class.new(FFI::Struct) { layout :a, :int }
    expect(plain.layout).to be_an_instance_of(FFI::StructLayout)
    expect(plain.ancestors).not_to include(FFI::Struct::BitfieldAccess)
  end

  it "need a type that they fit in" do
    expect { Class.new(FFI::Struct) { layout :a, :uchar, { bits: 9 } } }.to raise_error(ArgumentError)
    expect { Class.new(FFI::Struct) { layout :a, :uchar, { bits: -1 } } }.to raise_error(ArgumentError)
    expect { Class.new(FFI::Struct) { layout :a, :bool, { bits: 2 } } }.to raise_error(ArgumentError)
    expect { Class.new(FFI::Struct) { layout :a, :uchar, { bits: 0 } } }.to raise_error(ArgumentError)
    expect { Class.new(FFI::Struct) { layout :a, :float, { bits: 3 } } }.to raise_error(TypeError)
    expect { Class.new(FFI::Struct) { layout :a, :pointer, { bits: 3 } } }.to raise_error(TypeError)
    expect { Class.new(FFI::Struct) { layout :a, :uint, { bit: 3 } } }.to raise_error(ArgumentError)
  end

  it "need a subclass of Struct", skip: RUBY_ENGINE == "jruby" && "JRuby does not support a layout as argument of Struct.new" do
    expect { FFI::Struct.new(nil, :a, :uint, { bits: 3 }) }.to raise_error(ArgumentError)
    expect(FFI::Struct.ancestors).not_to include(FFI::Struct::BitfieldAccess)
  end

  it "work in a Ractor", :ractor do
    Ractor.make_shareable(BitfieldSpecs::Simple.layout)
    result = Ractor.new do
      struct = BitfieldSpecs::Simple.new
      struct[:b] = -3
      struct[:b]
    end.value
    expect(result).to eq(-3)
  end
end

# struct by value not yet supported on TruffleRuby
describe "Struct bitfields", "by value" do
  module BitfieldSpecs
    class Double < FFI::Struct
      layout :a, :double,
             :b, :uint, { bits: 5 },
             :c, :uint, { bits: 12 }
    end

    attach_function :bitfield_return_simple, [:uint, :int, :uint], Simple.by_value
    attach_function :bitfield_sum_simple, [Simple.by_value], :long_long
    attach_function :bitfield_sum_types, [Types.by_value], :long_long
    attach_function :bitfield_return_double, [:double, :uint, :uint], Double.by_value
    attach_function :bitfield_sum_double, [Double.by_value], :double
  end

  it "are returned" do
    expect(BitfieldSpecs.bitfield_return_simple(5, -7, 0xabcdef).values).to eq([5, -7, 0xabcdef])
    expect(BitfieldSpecs.bitfield_return_double(1.5, 17, 1234).values).to eq([1.5, 17, 1234])
  end

  it "are passed" do
    simple = BitfieldSpecs::Simple.new
    simple[:a], simple[:b], simple[:c] = 5, -7, 1000
    expect(BitfieldSpecs.bitfield_sum_simple(simple)).to eq(998)

    types = BitfieldSpecs::Types.new
    types[:a], types[:b], types[:c], types[:d], types[:e] = 1, 20, 3, 4000, 50000
    expect(BitfieldSpecs.bitfield_sum_types(types)).to eq(54024)

    double = BitfieldSpecs::Double.new
    double[:a], double[:b], double[:c] = 1.5, 17, 1234
    expect(BitfieldSpecs.bitfield_sum_double(double)).to eq(1252.5)
  end
end if RUBY_ENGINE != "truffleruby"
