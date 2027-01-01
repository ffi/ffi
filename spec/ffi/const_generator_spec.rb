#
# This file is part of ruby-ffi.
# For licensing, see LICENSE.SPECS
#
require 'ffi'
require 'ffi/tools/const_generator'

module ConstGeneratorLocale
  extend FFI::Library
  ffi_lib FFI::Library::LIBC
  attach_function :setlocale, [:int, :string], :string
end

RSpec.describe FFI::ConstGenerator do
  around do |example|
    category = case FFI::Platform::OS
               when 'windows', 'darwin' then 2
               when 'freebsd', 'netbsd', 'openbsd', 'dragonflybsd' then 1
               else 0
               end
    previous_locale = ConstGeneratorLocale.setlocale(category, nil)
    previous_env = ENV['LC_ALL']
    ENV['LC_ALL'] = 'C.UTF-8'
    locale = ConstGeneratorLocale.setlocale(category, '')
    skip 'requires a UTF-8 C locale' unless locale&.match?(/utf-?8/i)
    example.run
  ensure
    ConstGeneratorLocale.setlocale(category, previous_locale)
    if previous_env
      ENV['LC_ALL'] = previous_env
    else
      ENV.delete('LC_ALL')
    end
  end

  it 'calculates wide string constants without changing numeric formats' do
    Tempfile.open(['ffi-unicode-constants', '.h']) do |header|
      header.write <<-HEADER
#include <wchar.h>
#define FFI_TEST_WIDE L"┌┐└┘─│"
#define FFI_TEST_INTEGER 42
#define FFI_TEST_DECIMAL 1.25
      HEADER
      header.flush

      generator = described_class.new('locale_test')
      generator.include header.path
      generator.const('FFI_TEST_WIDE', '%ls')
      generator.const('FFI_TEST_INTEGER', '%d')
      generator.const('FFI_TEST_DECIMAL', '%f')
      generator.calculate

      expect(generator['FFI_TEST_WIDE']).to eq('┌┐└┘─│')
      expect(generator['FFI_TEST_INTEGER']).to eq('42')
      expect(generator['FFI_TEST_DECIMAL']).to eq('1.250000')
    end
  end
end
