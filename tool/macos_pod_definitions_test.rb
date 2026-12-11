require 'minitest/autorun'
require_relative 'macos_pod_definitions'

class MacOSPodDefinitionsTest < Minitest::Test
  def test_inherited_tokens_are_not_grouped_or_duplicated
    assert_equal ['$(inherited)', 'COCOAPODS=1', 'GL_SILENCE_DEPRECATION'],
      normalize_macos_pod_definition_tokens(['$(inherited)', 'COCOAPODS=1', '"$(inherited)"', 'GL_SILENCE_DEPRECATION'])
  end

  def test_quoted_inheritance_is_unquoted
    assert_equal '$(inherited) DEBUG=1',
      normalize_macos_pod_definition_value('"$(inherited)" DEBUG=1')
  end

  def test_other_settings_are_unchanged
    input = "GCC_PREPROCESSOR_DEFINITIONS = \"$(inherited)\" DEBUG=1\nOTHER_SWIFT_FLAGS = \"$(inherited)\"\n"
    expected = "GCC_PREPROCESSOR_DEFINITIONS = $(inherited) DEBUG=1\nOTHER_SWIFT_FLAGS = \"$(inherited)\"\n"
    assert_equal expected, normalize_macos_pod_xcconfig(input)
    assert_equal expected, normalize_macos_pod_xcconfig(expected)
  end

  def test_quoted_macro_values_are_preserved
    input = '$(inherited) "LABEL=two words" DEBUG=1'
    assert_equal input, normalize_macos_pod_definition_value(input)
  end
end
