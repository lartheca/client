# Xcode expands quoted $(inherited) as one preprocessor definition, so
# POD_CONFIGURATION_DEBUG=1 DEBUG=1 may be passed as a single macro.
# Only normalize the inherited token; retain actual flags and their order.
def normalize_macos_pod_definition_tokens(tokens)
  seen_inherited = false
  tokens.each_with_object([]) do |token, result|
    if token == '$(inherited)' || token == '"$(inherited)"'
      next if seen_inherited
      seen_inherited = true
      result << '$(inherited)'
    else
      result << token
    end
  end
end

def normalize_macos_pod_definition_value(value)
  seen_inherited = false
  value.gsub(/(?<!\S)(?:"\$\(inherited\)"|\$\(inherited\))(?=\s|$)/) do
    if seen_inherited
      ''
    else
      seen_inherited = true
      '$(inherited)'
    end
  end
end

def normalize_macos_pod_xcconfig(content)
  content.each_line.map do |line|
    if (match = line.match(/\A(GCC_PREPROCESSOR_DEFINITIONS(?:\[[^\]]+\])*\s*=\s*)([^\r\n]*)(\r?\n)?\z/))
      match[1] + normalize_macos_pod_definition_value(match[2]) + (match[3] || '')
    else
      line
    end
  end.join
end
