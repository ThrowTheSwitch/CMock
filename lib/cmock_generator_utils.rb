# =========================================================================
#   CMock - Automatic Mock Generation for C
#   ThrowTheSwitch.org
#   Copyright (c) 2007-26 Mike Karlesky, Mark VanderVoord, & Greg Williams
#   SPDX-License-Identifier: MIT
# =========================================================================

class CMockGeneratorUtils
  attr_accessor :config, :helpers, :ordered, :ptr_handling, :arrays, :cexception

  def initialize(config, helpers = {})
    @config = config
    @ptr_handling = @config.when_ptr
    @ordered      = @config.enforce_strict_ordering
    @arrays       = @config.plugins.include? :array
    @cexception   = @config.plugins.include? :cexception
    @expect_any   = @config.plugins.include? :expect_any_args
    @return_thru_ptr = @config.plugins.include? :return_thru_ptr
    @ignore_arg = @config.plugins.include? :ignore_arg
    @ignore = @config.plugins.include? :ignore
    @ignore_stateless = @config.plugins.include? :ignore_stateless
    @treat_as = @config.treat_as
    @treat_as_void = (['void'] + (@config.respond_to?(:treat_as_void) ? @config.treat_as_void : [])).uniq
    @helpers = helpers
  end

  def self.arg_type_with_const(arg)
    # Restore any "const" or "volatile" that was removed in header parsing
    type = if arg[:type].include?('*')
             arg[:const_ptr?] ? "#{arg[:type]} const" : arg[:type]
           else
             arg[:const?] ? "const #{arg[:type]}" : arg[:type]
           end
    arg[:volatile?] ? "volatile #{type}" : type
  end

  def arg_type_with_const(arg)
    self.class.arg_type_with_const(arg)
  end

  def self.arg_declaration(arg)
    if arg[:ptr_to_array?] && arg[:array_dims]
      base_type = arg_type_with_const(arg).sub(/\*$/, '').strip
      dims_str = arg[:array_dims].map { |d| "[#{d}]" }.join
      "#{base_type} (*#{arg[:name]})#{dims_str}"
    elsif arg[:array_dims] && arg[:array_dims].length > 1
      # Multi-dimensional array (e.g. int matrix[13][4]): must preserve trailing
      # dimensions so the parameter type decays correctly (int (*)[4], not int*).
      base_type = arg_type_with_const(arg).sub(/\*$/, '').strip
      dims_str = arg[:array_dims].map { |d| "[#{d}]" }.join
      "#{base_type} #{arg[:name]}#{dims_str}"
    else
      # Plain param or 1D array param: arg[:type] is already the pointer type
      # (parser converts T name[N] -> T*), so arg_type_with_const gives T*.
      "#{arg_type_with_const(arg)} #{arg[:name]}"
    end
  end

  def arg_declaration(arg)
    self.class.arg_declaration(arg)
  end

  def code_verify_an_arg_expectation(function, arg)
    if @arrays
      case @ptr_handling
      when :smart        then code_verify_an_arg_expectation_with_smart_arrays(function, arg)
      when :compare_data then code_verify_an_arg_expectation_with_normal_arrays(function, arg)
      when :compare_ptr  then raise "ERROR: the array plugin doesn't enjoy working with :compare_ptr only.  Disable one option."
      end
    else
      code_verify_an_arg_expectation_with_no_arrays(function, arg)
    end
  end

  def code_add_base_expectation(func_name, global_ordering_supported = true)
    lines =  "  CMOCK_MEM_INDEX_TYPE cmock_guts_index = CMock_Guts_MemNew(sizeof(CMOCK_#{func_name}_CALL_INSTANCE));\n"
    lines << "  CMOCK_#{func_name}_CALL_INSTANCE* cmock_call_instance = (CMOCK_#{func_name}_CALL_INSTANCE*)CMock_Guts_GetAddressFor(cmock_guts_index);\n"
    lines << "  UNITY_TEST_ASSERT_NOT_NULL(cmock_call_instance, cmock_line, CMockStringOutOfMemory);\n"
    lines << "  memset(cmock_call_instance, 0, sizeof(*cmock_call_instance));\n"
    lines << "  Mock.#{func_name}_CallInstance = CMock_Guts_MemChain(Mock.#{func_name}_CallInstance, cmock_guts_index);\n"
    lines << "  Mock.#{func_name}_IgnoreBool = (char)0;\n" if @ignore || @ignore_stateless
    lines << "  cmock_call_instance->LineNumber = cmock_line;\n"
    lines << "  cmock_call_instance->CallOrder = ++GlobalExpectCount;\n" if @ordered && global_ordering_supported
    lines << "  cmock_call_instance->ExceptionToThrow = CEXCEPTION_NONE;\n" if @cexception
    lines << "  cmock_call_instance->ExpectAnyArgsBool = (char)0;\n" if @expect_any
    lines
  end

  def code_add_an_arg_expectation(arg, depth = 1)
    lines =  code_assign_argument_quickly("cmock_call_instance->Expected_#{arg[:name]}", arg)
    lines << "  cmock_call_instance->Expected_#{arg[:name]}_Depth = #{depth};\n" if @arrays && depth.instance_of?(String)
    lines << "  cmock_call_instance->IgnoreArg_#{arg[:name]} = 0;\n" if @ignore_arg
    lines << "  cmock_call_instance->ReturnThruPtr_#{arg[:name]}_Used = 0;\n" if @return_thru_ptr && ptr_or_str?(arg[:type]) && !(arg[:const?])
    lines
  end

  def code_assign_argument_quickly(dest, arg)
    if arg[:ptr?] || @treat_as.include?(arg[:type])
      # For volatile pointer args, cast through CMOCK_MEM_PTR_AS_INT (a pointer-sized
      # integer) to avoid -Wdiscarded-qualifiers when storing in a non-volatile Expected_
      # struct field.
      cast = if arg[:volatile?]
               "(#{arg[:type]})(CMOCK_MEM_PTR_AS_INT)"
             elsif arg[:array_dims]
               "(#{arg[:type]})"
             else
               ''
             end
      "  #{dest} = #{cast}#{arg[:name]};\n"
    else
      assert_expr = "sizeof(#{arg[:name]}) == sizeof(#{arg[:type]}) ? 1 : -1"
      comment = "/* add #{arg[:type]} to :treat_as_array if this causes an error */"
      "  memcpy((void*)(&#{dest}), (const void*)(&#{arg[:name]}),\n" \
        "         sizeof(#{arg[:type]}[#{assert_expr}])); #{comment}\n"
    end
  end

  def code_add_argument_loader(function)
    if function[:args_string] != 'void'
      if @arrays
        args_string = function[:args].map do |m|
          if (m[:ptr?] || m[:string?]) && m[:array_size_order] == :before
            arg_declaration(m)
          elsif m[:ptr?] || m[:string?]
            "#{arg_declaration(m)}, int #{m[:name]}_Depth"
          else
            arg_declaration(m)
          end
        end.join(', ')
        body = function[:args].inject('') do |all, arg|
          depth = if (arg[:ptr?] || arg[:string?]) && arg[:array_size_order] == :before
                    arg[:array_size_name]
                  elsif arg[:ptr?] || arg[:string?]
                    "#{arg[:name]}_Depth"
                  else
                    1
                  end
          all + code_add_an_arg_expectation(arg, depth)
        end
        "void CMockExpectParameters_#{function[:name]}(CMOCK_#{function[:name]}_CALL_INSTANCE* cmock_call_instance, #{args_string});\n" \
          "void CMockExpectParameters_#{function[:name]}(CMOCK_#{function[:name]}_CALL_INSTANCE* cmock_call_instance, #{args_string})\n{\n" \
          "#{body}" \
          "}\n\n"
      else
        "void CMockExpectParameters_#{function[:name]}(CMOCK_#{function[:name]}_CALL_INSTANCE* cmock_call_instance, #{function[:args_string]});\n" \
          "void CMockExpectParameters_#{function[:name]}(CMOCK_#{function[:name]}_CALL_INSTANCE* cmock_call_instance, #{function[:args_string]})\n{\n" \
          "#{function[:args].inject('') { |all, arg| all + code_add_an_arg_expectation(arg) }}" \
          "}\n\n"
      end
    else
      ''
    end
  end

  def code_call_argument_loader(function)
    if function[:args_string] != 'void'
      args = function[:args].map do |m|
        if @arrays && (m[:ptr?] || m[:string?]) && m[:array_size_order] == :after
          "#{m[:name]}, #{m[:array_size_name]}"
        elsif @arrays && (m[:ptr?] || m[:string?]) && m[:array_size_order] == :before
          m[:name]
        elsif @arrays && m[:ptr?]
          "#{m[:name]}, 1"
        elsif @arrays && m[:string?]
          "#{m[:name]}, 0"
        elsif @arrays && m[:array_size?]
          m[:name]
        else
          m[:name]
        end
      end
      "  CMockExpectParameters_#{function[:name]}(cmock_call_instance, #{args.join(', ')});\n"
    else
      ''
    end
  end

  def ptr_or_str?(arg_type)
    (arg_type.include?('*') ||
            @treat_as.fetch(arg_type, '').include?('*'))
  end

  def nonnull_arg?(arg)
    # [static N] in array dims guarantees the pointer is nonnull (C99 6.7.6.3p7)
    arg[:array_dims]&.any? { |d| d =~ /\bstatic\b/ } || false
  end

  # private ######################

  # Returns the C expression for the actual arg when passed to Unity assertion macros.
  # Unity macros cast actuals to UNITY_INTERNAL_PTR (const void*), which drops volatile.
  # For volatile pointer args, CMOCK_DEVOLATILE_PTR routes through a pointer-sized integer
  # to avoid -Wcast-qual.
  def actual_arg_expr(arg, pre, arg_name)
    if arg[:volatile?] && pre.empty?
      "CMOCK_DEVOLATILE_PTR(#{arg_name})"
    else
      "#{pre}#{arg_name}"
    end
  end

  def lookup_expect_type(_function, arg)
    c_type     = arg[:type]
    arg_name   = arg[:name]
    expected   = "cmock_call_instance->Expected_#{arg_name}"
    ignore     = "cmock_call_instance->IgnoreArg_#{arg_name}"
    # Pointer-to-array args (e.g., char (*buf)[N]) always compare by memory contents
    return [c_type, arg_name, expected, ignore, 'UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY', ''] if arg[:ptr_to_array?]

    # Restrict affects declaration compatibility, not the comparison helper.
    # Keep it in c_type for emitted declarations, but classify the pointer as before.
    comparison_type = c_type.gsub(/\s*\brestrict\b/, '').strip.gsub(/\s+\*/, '*')
    unity_func = if (arg[:ptr?]) && ((comparison_type =~ /\*\*/) || (@ptr_handling == :compare_ptr))
                   ['UNITY_TEST_ASSERT_EQUAL_PTR', '']
                 elsif arg[:ptr?] && !@arrays && void_pointer_type?(comparison_type)
                   # void* cannot be safely dereferenced; without the array plugin there's no way
                   # to specify depth, so fall back to comparing the pointer value itself
                   ['UNITY_TEST_ASSERT_EQUAL_PTR', '']
                 elsif arg[:ptr?] && @arrays && void_pointer_type?(comparison_type)
                   # With the array plugin, treat_as_void aliases not in treat_as would fall back to
                   # MEMORY_ARRAY with sizeof(void), which is illegal. Use HEX8_ARRAY (byte comparison)
                   # to match what literal void* gets from the default treat_as entry.
                   ['UNITY_TEST_ASSERT_EQUAL_HEX8_ARRAY', '']
                 else
                   @helpers.nil? || @helpers[:unity_helper].nil? ? ['UNITY_TEST_ASSERT_EQUAL', ''] : @helpers[:unity_helper].get_helper(comparison_type)
                 end
    [c_type, arg_name, expected, ignore, unity_func[0], unity_func[1]]
  end

  def void_pointer_type?(c_type)
    base = c_type.gsub(/\bconst\b/, '').gsub(/\s+/, '')
    return false unless base.end_with?('*')

    @treat_as_void.include?(base.chomp('*'))
  end

  def ptr_to_array_elem_size(arg, c_type)
    # For pointer-to-array args (e.g., char (*buf)[10]), the element size is sizeof(base_type[dims])
    if arg[:ptr_to_array?] && arg[:array_dims]
      base_type = c_type.gsub(/\*+$/, '').strip
      "sizeof(#{base_type}#{arg[:array_dims].map { |d| "[#{d}]" }.join})"
    else
      "sizeof(#{c_type.sub('*', '')})"
    end
  end

  def code_verify_an_arg_expectation_with_no_arrays(function, arg)
    c_type, arg_name, expected, ignore, unity_func, pre = lookup_expect_type(function, arg)
    actual_arg = actual_arg_expr(arg, pre, arg_name)
    elem_size = ptr_to_array_elem_size(arg, c_type)
    lines = ''
    lines << "  if (!#{ignore})\n" if @ignore_arg
    lines << "  {\n"
    lines << "    UNITY_SET_DETAILS(CMockString_#{function[:name]},CMockString_#{arg_name});\n"
    case unity_func
    when 'UNITY_TEST_ASSERT_EQUAL_MEMORY'
      c_type_local = c_type.gsub(/\*$/, '')
      lines << "    UNITY_TEST_ASSERT_EQUAL_MEMORY(#{pre}#{expected}, #{actual_arg}, sizeof(#{c_type_local}), cmock_line, CMockStringMismatch);\n"
    when 'UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY'
      if pre == '&' || nonnull_arg?(arg)
        lines << "    UNITY_TEST_ASSERT_EQUAL_MEMORY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, cmock_line, CMockStringMismatch);\n"
      else
        lines << "    if (#{pre}#{expected} == NULL)\n"
        lines << "      { UNITY_TEST_ASSERT_NULL(#{actual_arg}, cmock_line, CMockStringExpNULL); }\n"
        lines << "    else\n"
        lines << "      { UNITY_TEST_ASSERT_EQUAL_MEMORY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, cmock_line, CMockStringMismatch); }\n"
      end
    when /_ARRAY/
      if pre == '&' || nonnull_arg?(arg)
        lines << "    #{unity_func}(#{pre}#{expected}, #{actual_arg}, 1, cmock_line, CMockStringMismatch);\n"
      else
        lines << "    if (#{pre}#{expected} == NULL)\n"
        lines << "      { UNITY_TEST_ASSERT_NULL(#{actual_arg}, cmock_line, CMockStringExpNULL); }\n"
        lines << "    else\n"
        lines << "      { #{unity_func}(#{pre}#{expected}, #{actual_arg}, 1, cmock_line, CMockStringMismatch); }\n"
      end
    else
      lines << "    #{unity_func}(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch);\n"
    end
    lines << "  }\n"
    lines
  end

  def code_verify_an_arg_expectation_with_normal_arrays(function, arg)
    c_type, arg_name, expected, ignore, unity_func, pre = lookup_expect_type(function, arg)
    actual_arg = actual_arg_expr(arg, pre, arg_name)
    depth_name = if arg[:ptr_to_array?] && arg[:array_size_name]
                   1
                 elsif arg[:ptr?] || arg[:string?]
                   "cmock_call_instance->Expected_#{arg_name}_Depth"
                 else
                   1
                 end
    elem_size = ptr_to_array_elem_size(arg, c_type)
    lines = ''
    lines << "  if (!#{ignore})\n" if @ignore_arg
    lines << "  {\n"
    lines << "    UNITY_SET_DETAILS(CMockString_#{function[:name]},CMockString_#{arg_name});\n"
    case unity_func
    when 'UNITY_TEST_ASSERT_EQUAL_MEMORY'
      c_type_local = c_type.gsub(/\*$/, '')
      lines << "    UNITY_TEST_ASSERT_EQUAL_MEMORY(#{pre}#{expected}, #{actual_arg}, sizeof(#{c_type_local}), cmock_line, CMockStringMismatch);\n"
    when 'UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY'
      if pre == '&'
        lines << "    UNITY_TEST_ASSERT_EQUAL_MEMORY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, cmock_line, CMockStringMismatch);\n"
      elsif nonnull_arg?(arg)
        lines << "    UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, #{depth_name}, cmock_line, CMockStringMismatch);\n"
      else
        lines << "    if (#{pre}#{expected} == NULL)\n"
        lines << "      { UNITY_TEST_ASSERT_NULL(#{actual_arg}, cmock_line, CMockStringExpNULL); }\n"
        lines << "    else\n"
        lines << "      { UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, #{depth_name}, cmock_line, CMockStringMismatch); }\n"
      end
    when /_ARRAY/
      if pre == '&' || nonnull_arg?(arg)
        lines << "    #{unity_func}(#{pre}#{expected}, #{actual_arg}, #{depth_name}, cmock_line, CMockStringMismatch);\n"
      else
        lines << "    if (#{pre}#{expected} == NULL)\n"
        lines << "      { UNITY_TEST_ASSERT_NULL(#{actual_arg}, cmock_line, CMockStringExpNULL); }\n"
        lines << "    else\n"
        lines << "      { #{unity_func}(#{pre}#{expected}, #{actual_arg}, #{depth_name}, cmock_line, CMockStringMismatch); }\n"
      end
    else
      if arg[:string?]
        lines << "    if (#{depth_name} == 0)\n"
        lines << "      { #{unity_func}(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch); }\n"
        lines << "    else\n"
        lines << "      { UNITY_TEST_ASSERT_EQUAL_MEMORY((const void*)(#{pre}#{expected}), (const void*)(#{actual_arg}), (UNITY_UINT32)(#{depth_name}), cmock_line, CMockStringMismatch); }\n"
      else
        lines << "    #{unity_func}(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch);\n"
      end
    end
    lines << "  }\n"
    lines
  end

  def code_verify_an_arg_expectation_with_smart_arrays(function, arg)
    c_type, arg_name, expected, ignore, unity_func, pre = lookup_expect_type(function, arg)
    actual_arg = actual_arg_expr(arg, pre, arg_name)
    depth_name = if arg[:ptr_to_array?] && arg[:array_size_name]
                   1
                 elsif arg[:ptr?] || arg[:string?]
                   "cmock_call_instance->Expected_#{arg_name}_Depth"
                 else
                   1
                 end
    elem_size = ptr_to_array_elem_size(arg, c_type)
    lines = ''
    lines << "  if (!#{ignore})\n" if @ignore_arg
    lines << "  {\n"
    lines << "    UNITY_SET_DETAILS(CMockString_#{function[:name]},CMockString_#{arg_name});\n"
    case unity_func
    when 'UNITY_TEST_ASSERT_EQUAL_MEMORY'
      c_type_local = c_type.gsub(/\*$/, '')
      lines << "    UNITY_TEST_ASSERT_EQUAL_MEMORY(#{pre}#{expected}, #{actual_arg}, sizeof(#{c_type_local}), cmock_line, CMockStringMismatch);\n"
    when 'UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY'
      if pre == '&'
        lines << "    UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, #{depth_name}, cmock_line, CMockStringMismatch);\n"
      elsif nonnull_arg?(arg)
        if depth_name != 1
          lines << "    if (#{depth_name} == 0)\n"
          lines << "      { UNITY_TEST_ASSERT_EQUAL_PTR(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch); }\n"
          lines << "    else\n"
          lines << "      { UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, #{depth_name}, cmock_line, CMockStringMismatch); }\n"
        else
          lines << "    UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, #{depth_name}, cmock_line, CMockStringMismatch);\n"
        end
      else
        lines << "    if (#{pre}#{expected} == NULL)\n"
        lines << "      { UNITY_TEST_ASSERT_NULL(#{actual_arg}, cmock_line, CMockStringExpNULL); }\n"
        lines << (depth_name != 1 ? "    else if (#{depth_name} == 0)\n      { UNITY_TEST_ASSERT_EQUAL_PTR(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch); }\n" : '')
        lines << "    else\n"
        lines << "      { UNITY_TEST_ASSERT_EQUAL_MEMORY_ARRAY(#{pre}#{expected}, #{actual_arg}, #{elem_size}, #{depth_name}, cmock_line, CMockStringMismatch); }\n"
      end
    when /_ARRAY/
      if pre == '&'
        lines << "    #{unity_func}(#{pre}#{expected}, #{actual_arg}, #{depth_name}, cmock_line, CMockStringMismatch);\n"
      elsif nonnull_arg?(arg)
        if depth_name != 1
          lines << "    if (#{depth_name} == 0)\n"
          lines << "      { UNITY_TEST_ASSERT_EQUAL_PTR(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch); }\n"
          lines << "    else\n"
          lines << "      { #{unity_func}(#{pre}#{expected}, #{actual_arg}, #{depth_name}, cmock_line, CMockStringMismatch); }\n"
        else
          lines << "    #{unity_func}(#{pre}#{expected}, #{actual_arg}, #{depth_name}, cmock_line, CMockStringMismatch);\n"
        end
      else
        lines << "    if (#{pre}#{expected} == NULL)\n"
        lines << "      { UNITY_TEST_ASSERT_NULL(#{actual_arg}, cmock_line, CMockStringExpNULL); }\n"
        lines << (depth_name != 1 ? "    else if (#{depth_name} == 0)\n      { UNITY_TEST_ASSERT_EQUAL_PTR(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch); }\n" : '')
        lines << "    else\n"
        lines << "      { #{unity_func}(#{pre}#{expected}, #{actual_arg}, #{depth_name}, cmock_line, CMockStringMismatch); }\n"
      end
    else
      if arg[:string?]
        lines << "    if (#{depth_name} == 0)\n"
        lines << "      { #{unity_func}(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch); }\n"
        lines << "    else\n"
        lines << "      { UNITY_TEST_ASSERT_EQUAL_MEMORY((const void*)(#{pre}#{expected}), (const void*)(#{actual_arg}), (UNITY_UINT32)(#{depth_name}), cmock_line, CMockStringMismatch); }\n"
      else
        lines << "    #{unity_func}(#{pre}#{expected}, #{actual_arg}, cmock_line, CMockStringMismatch);\n"
      end
    end
    lines << "  }\n"
    lines
  end
end
