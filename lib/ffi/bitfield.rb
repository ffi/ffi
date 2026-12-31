#
# Copyright (C) 2026 Ruby FFI project contributors
#
# This file is part of ruby-ffi.
#
# All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions are met:
#
# * Redistributions of source code must retain the above copyright notice, this
#   list of conditions and the following disclaimer.
# * Redistributions in binary form must reproduce the above copyright notice
#   this list of conditions and the following disclaimer in the documentation
#   and/or other materials provided with the distribution.
# * Neither the name of the Ruby FFI project nor the names of its contributors
#   may be used to endorse or promote products derived from this software
#   without specific prior written permission.
#
# THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
# AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
# DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE
# FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
# DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
# SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
# CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
# OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
# OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
#


module FFI

  class StructLayout

    # A {Field} that only uses some of the bits of an integer or boolean. As with
    # other fields, enums are a {Mapped} field that uses this one.
    #
    # The offsets of bitfields are in bits, counted from the start of the struct.
    # Bit 0 is the lowest bit of the first byte on little-endian platforms and
    # the highest bit of the first byte on big-endian ones, as in C.
    #
    # Memory is accessed in bytes, so the offset is split into bytes and bits. For
    # example, a field of 5 bits at bit offset 14:
    #
    #   bit_offset / 8                  = 1  first byte that contains a part of the field
    #   bit_offset % 8                  = 6  bits of that byte that come before the field
    #   (bit_offset % 8 + bits + 7) / 8 = 2  bytes that contain a part of the field,
    #                                        where + 7 rounds up to whole bytes
    class Bitfield < Field

      SIGNED_TYPES = [Type::INT8, Type::INT16, Type::INT32, Type::INT64, Type::LONG].freeze
      TYPES = (SIGNED_TYPES + [Type::UINT8, Type::UINT16, Type::UINT32, Type::UINT64, Type::ULONG, Type::BOOL]).freeze

      # @return [Integer]
      # Offset in bits
      attr_reader :bit_offset

      # @return [Integer]
      # Number of bits
      attr_reader :bits

      # @param [String, Symbol] name
      # @param [Type] type
      # @param [Integer] bit_offset
      # @param [Integer] bits
      # @param [Boolean] signed
      def initialize(name, type, bit_offset, bits, signed: SIGNED_TYPES.include?(type))
        @bit_offset = bit_offset
        @bits = bits
        @signed = signed
        super(name, bit_offset / 8, type)
      end

      # @return [Integer]
      # Get the number of bytes that contain a part of the field.
      def size
        (@bit_offset % 8 + @bits + 7) / 8
      end

      # @param [AbstractMemory] ptr pointer on a {Struct}
      # @return [Object]
      # Get the value of the field from memory pointed by +ptr+.
      def get(ptr)
        value = read(ptr) >> shift & mask

        # Negative numbers are stored as two's complement: the highest bit is set and
        # the value is 2**bits too high. For example, -3 in 5 bits is 0b11101 = 29 = 32 - 3
        negative = @signed && value[@bits - 1] == 1
        value -= 2**@bits if negative

        type == Type::BOOL ? value != 0 : value
      end

      # @param [AbstractMemory] ptr pointer on a {Struct}
      # @param value
      # @return [nil]
      # Set +value+ into memory pointed by +ptr+. Bits that do not fit are dropped, like in C.
      def put(ptr, value)
        value = value ? 1 : 0 if type == Type::BOOL

        # The bytes can contain parts of other fields, so only replace the bits of this one
        other_bits = read(ptr) & ~(mask << shift)
        field_bits = (Integer(value) & mask) << shift
        write(ptr, other_bits | field_bits)
        nil
      end

      private

      # As many ones as the field has bits, for example 0b11111 for 5 bits
      def mask
        (1 << @bits) - 1
      end

      # shift is the number of bits below the field in the integer that read returns
      if Platform::BYTE_ORDER == Platform::BIG_ENDIAN
        def shift
          size * 8 - @bit_offset % 8 - @bits
        end

        def significant_first(bytes)
          bytes
        end
      else
        def shift
          @bit_offset % 8
        end

        def significant_first(bytes)
          bytes.reverse
        end
      end

      # Read the bytes that contain the field as one integer.
      #
      # Reading an integer of the field's type instead, such as 4 bytes for a :uint,
      # does not work in packed structs with GCC and Clang:
      # * A struct with only a :uint of 3 bits has a size of 1 byte, so that would
      #   read 3 bytes past its end.
      # * A :uint64 of 64 bits that comes after a field of 4 bits is spread over 9 bytes,
      #   which is more than any integer type has.
      def read(ptr)
        significant_first(ptr.get_array_of_uint8(offset, size)).inject(0) { |value, byte| value << 8 | byte }
      end

      def write(ptr, value)
        bytes = ::Array.new(size) { |index| value >> (size - 1 - index) * 8 & 0xff }
        ptr.put_array_of_uint8(offset, significant_first(bytes))
      end
    end
  end

  # The layout of a struct with bitfields.
  #
  # libffi needs to know what a struct contains to pass it by value, but it has no
  # type for bitfields. So {#fields}, which is what libffi gets, has unsigned integers
  # of 8 to 64 bits for the bytes that contain the bitfields. For example:
  #
  #   layout :mode,  :uint, { bits: 3 },
  #          :level, :int,  { bits: 5 },
  #          :count, :uint, { bits: 24 }
  #
  # is a single 32-bit integer to libffi. {#members} and {#[]} have the bitfields
  # themselves: +mode+, +level+ and +count+.
  class BitfieldStructLayout < StructLayout

    # @param [Array<StructLayout::Field>] fields fields for libffi
    # @param [Integer] size
    # @param [Integer] alignment
    # @param [Array<StructLayout::Field>] members fields and bitfields that can be accessed
    def initialize(fields, size, alignment, members)
      initialize_members(fields, members)
      # This freezes the layout
      super(fields, size, alignment)
    end

    if RUBY_ENGINE == "jruby"
      # JRuby creates layouts without calling initialize
      def self.new(fields, size, alignment, members)
        layout = super(fields, size, alignment)
        layout.send(:initialize_members, fields, members)
        layout
      end
    end

    # @return [Array<Symbol>]
    # Get the names of the fields and bitfields.
    def members
      @member_names.dup
    end

    # @param [Symbol] name
    # @return [StructLayout::Field, nil]
    # Get a field or bitfield.
    def [](name)
      @member_fields[name]
    end

    # (see StructLayout#bitfield)
    def bitfield(name)
      @bitfields[name]
    end

    private

    def initialize_members(fields, members)
      @member_names = members.map(&:name).freeze
      @member_fields = members.map { |field| [field.name, field] }.to_h.freeze
      @bitfields = (members - fields).map { |field| [field.name, field] }.to_h.freeze
    end
  end

  # Decides where bitfields go in a struct or union.
  #
  # The C standard leaves this to the compiler, so there are two sets of rules: one
  # for GCC and Clang and one for MSVC. They are not taken from the source code of the
  # compilers, but were checked by comparing the size, alignment and offsets of
  # thousands of random structs and unions with what GCC, Clang and MSVC do.
  #
  # The only known difference is that MSVC can make a packed union larger if it has a
  # zero-width bitfield.
  # @api private
  class BitfieldPlacer
    # @return [Integer]
    # Size of the struct so far, in bytes
    attr_reader :size

    # @return [Integer]
    # Alignment the bitfields require
    attr_reader :alignment

    # Some Rubies for MinGW are built with Clang, for example those for ARM
    GCC_ON_WINDOWS = !!(RbConfig::CONFIG["host_os"] =~ /mingw|cygwin|msys/) &&
                     RbConfig::CONFIG.values_at("CC", "CC_VERSION_MESSAGE").grep(/clang/).empty?
    # Apple does not follow the ABI of ARM for bitfields
    ARM_ABI = !!(Platform::ARCH =~ /\A(arm|aarch64)/) && !Platform.mac?
    private_constant :GCC_ON_WINDOWS, :ARM_ABI

    # @param [Boolean] union
    # @param [Integer, nil] packed
    def initialize(union:, packed:)
      @union = union
      @packed = packed

      # On Windows, Clang uses the rules of MSVC and GCC does so for structs but not for unions
      @msvc = GCC_ON_WINDOWS ? !union : Platform.windows?
      # Whether GCC and Clang align the struct for bitfields without a name or without bits
      @align_unnamed = GCC_ON_WINDOWS || ARM_ABI
      @align_zero_width = ARM_ABI && !GCC_ON_WINDOWS

      @alignment = 1
      continue_at(0)
    end

    # @param [Integer] size end of the last normal field
    # Continue after a normal field.
    def continue_at(size)
      @size = size
      @next_bit = size * 8
      @unit_size = nil # Size of the integer MSVC is filling
      @free_bits = 0   # Bits left in it
    end

    # @param [Integer] type_size
    # @param [Integer] type_alignment
    # @param [Integer] bits
    # @param [Boolean] named
    # @return [Integer] offset in bits
    # Place a bitfield.
    def place(type_size, type_alignment, bits, named: true)
      @msvc ? place_msvc(type_size, type_alignment, bits) : place_gcc(type_size, type_alignment, bits, named)
    end

    private

    # Use the next free bit, unless the field would then cross a boundary of its
    # type. Packed structs ignore those boundaries.
    def place_gcc(type_size, type_alignment, bits, named)
      offset = @union ? 0 : @next_bit
      if bits == 0 || (!@packed && offset % (type_alignment * 8) + bits > type_size * 8)
        offset = align(offset, type_alignment * 8)
      end

      @next_bit = offset + bits
      @size = [@size, (@next_bit + 7) / 8].max
      if named || (bits == 0 ? @align_zero_width : @align_unnamed)
        # Packing does not apply to zero-width bitfields
        @alignment = [@alignment, bits == 0 ? type_alignment : packed(type_alignment)].max
      end
      offset
    end

    # Allocate a whole integer and fill it with the bitfields that follow, for as
    # long as they fit and their types have the same size.
    def place_msvc(type_size, type_alignment, bits)
      # A zero-width bitfield only means something after another bitfield
      return @size * 8 if bits == 0 && @unit_size.nil?

      if bits > 0 && !@union && @unit_size == type_size && bits <= @free_bits
        offset = @size * 8 - @free_bits
        @free_bits -= bits
        return offset
      end

      # Bitfields do not affect the alignment of a union
      @alignment = [@alignment, packed(type_alignment)].max unless @union
      start = @union ? 0 : align(@size, packed(type_alignment))
      if bits == 0
        continue_at(@union ? @size : start)
      else
        @size = [@size, start + type_size].max
        @unit_size = type_size
        @free_bits = type_size * 8 - bits
      end
      start * 8
    end

    def packed(alignment)
      @packed ? [@packed, alignment].min : alignment
    end

    def align(offset, alignment)
      (offset + alignment - 1) / alignment * alignment
    end
  end
end
