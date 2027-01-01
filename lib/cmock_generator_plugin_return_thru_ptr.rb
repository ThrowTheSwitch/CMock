# =========================================================================
#   CMock - Automatic Mock Generation for C
#   ThrowTheSwitch.org
#   Copyright (c) 2007-26 Mike Karlesky, Mark VanderVoord, & Greg Williams
#   SPDX-License-Identifier: MIT
# =========================================================================

class CMockGeneratorPluginReturnThruPtr
  attr_reader :priority
  attr_accessor :utils

  def initialize(config, utils)
    @utils        = utils
    @priority     = 9
    @config       = config
    @debug_output = @config.debug_output
    plugins       = @config.plugins
    @ignore_used  = plugins.include?(:ignore) || plugins.include?(:ignore_stateless)
  end

  def ptr_to_const(arg_type)
    # replace last "*" with " const*"
    arg_type.gsub(/(.*)\*/, '\1 const*')
  end

  def instance_typedefs(function)
    lines = ''
    function[:args].each do |arg|
      next unless @utils.ptr_or_str?(arg[:type]) && !(arg[:const?])

      lines << "  char ReturnThruPtr_#{arg[:name]}_Used;\n"
      lines << "  #{ptr_to_const(arg[:type])} ReturnThruPtr_#{arg[:name]}_Val;\n"
      lines << "  size_t ReturnThruPtr_#{arg[:name]}_Size;\n"
    end
    lines
  end

  def void_pointer?(type)
    # returns true if the provided type is a void, or is supposed to be treated as void
    if type.casecmp?('void')
      true
    else
      @config.respond_to?(:treat_as_void) ? @config.treat_as_void.include?(type) : false
    end
  end

  def mock_function_declarations(function)
    lines = ''
    function[:args].each do |arg|
      next unless @utils.ptr_or_str?(arg[:type]) && !(arg[:const?])

      # For pointer-to-array args (e.g. char (*buf)[N]), the normalized arg[:type] is char* so the
      # usual sizeof(char) gives the wrong size. Use sizeof(*(arg)) instead — this dereferences the
      # pointer-to-array type and captures the full array size, working for both fixed-size and VLA
      # dimensions without requiring the VLA size variable to be in scope at the call site.
      # A cast to the const-pointer type is also required because char(*)[N] is not implicitly
      # convertible to char const* in C.
      ptr_expr = arg[:ptr_to_array?] ? "(#{ptr_to_const(arg[:type])})(#{arg[:name]})" : arg[:name]
      lines << "#define #{function[:name]}_ReturnThruPtr_#{arg[:name]}(#{arg[:name]})"
      # If the pointer type actually contains an asterisk, we can do sizeof the type (super safe), otherwise
      # we need to do a sizeof the dereferenced pointer (which could be a problem if give the wrong size
      # however if its a void pointer we are given then we have to use the provided parameter name because sizeof(void) is UB.
      lines << if arg[:ptr_to_array?]
                 " #{function[:name]}_CMockReturnMemThruPtr_#{arg[:name]}(__LINE__, #{ptr_expr}, sizeof(*(#{arg[:name]})))\n"
               elsif (arg[:type][-1] == '*') && (void_pointer?(arg[:type][0..-2]) == false)
                 " #{function[:name]}_CMockReturnMemThruPtr_#{arg[:name]}(__LINE__, #{arg[:name]}, sizeof(#{arg[:type][0..-2]}))\n"
               else
                 " #{function[:name]}_CMockReturnMemThruPtr_#{arg[:name]}(__LINE__, #{arg[:name]}, sizeof(*#{arg[:name]}))\n"
               end
      lines << "#define #{function[:name]}_ReturnArrayThruPtr_#{arg[:name]}(#{arg[:name]}, cmock_len)"
      array_elem_size = if arg[:ptr_to_array?]
                          "sizeof(*(#{arg[:name]}))"
                        elsif arg[:array_dims] && (arg[:type][-1] == '*') && !void_pointer?(arg[:type][0..-2])
                          "sizeof(#{arg[:type][0..-2]})"
                        else
                          "sizeof(*#{arg[:name]})"
                        end
      lines << " #{function[:name]}_CMockReturnMemThruPtr_#{arg[:name]}(__LINE__, #{ptr_expr}, (cmock_len * #{array_elem_size}))\n"
      lines << "#define #{function[:name]}_ReturnMemThruPtr_#{arg[:name]}(#{arg[:name]}, cmock_size)"
      lines << " #{function[:name]}_CMockReturnMemThruPtr_#{arg[:name]}(__LINE__, #{ptr_expr}, (cmock_size))\n"
      lines << "void #{function[:name]}_CMockReturnMemThruPtr_#{arg[:name]}(UNITY_LINE_TYPE cmock_line, #{ptr_to_const(arg[:type])} #{arg[:name]}, size_t cmock_size);\n"
    end
    lines
  end

  def as_void_ptr(arg, arg_name)
    # volatile pointers use CMOCK_DEVOLATILE_PTR to avoid -Wcast-qual
    arg[:volatile?] ? "CMOCK_DEVOLATILE_PTR(#{arg_name})" : "(void*)#{arg_name}"
  end

  def mock_precheck_return_thru_ptr(function)
    return '' unless @ignore_used

    lines = []
    function[:args].each do |arg|
      arg_name = arg[:name]
      next unless @utils.ptr_or_str?(arg[:type]) && !(arg[:const?])

      lines << "  if (Mock.#{function[:name]}_IgnoreBool && cmock_call_instance != NULL &&\n"
      lines << "      cmock_call_instance->ReturnThruPtr_#{arg_name}_Used)\n"
      lines << "  {\n"
      lines << "    UNITY_TEST_ASSERT_NOT_NULL(#{arg_name}, cmock_line, CMockStringPtrIsNULL);\n" unless @utils.nonnull_arg?(arg)
      lines << "    CMOCK_MEMCPY(#{as_void_ptr(arg, arg_name)}, (const void*)cmock_call_instance->ReturnThruPtr_#{arg_name}_Val,\n"
      lines << "      cmock_call_instance->ReturnThruPtr_#{arg_name}_Size);\n"
      lines << "  }\n"
    end
    lines
  end

  def mock_interfaces(function)
    lines = []
    func_name = function[:name]
    function[:args].each do |arg|
      arg_name = arg[:name]
      next unless @utils.ptr_or_str?(arg[:type]) && !(arg[:const?])

      lines << "void #{func_name}_CMockReturnMemThruPtr_#{arg_name}(UNITY_LINE_TYPE cmock_line, #{ptr_to_const(arg[:type])} #{arg_name}, size_t cmock_size)\n"
      lines << "{\n"
      lines << "  TEST_MESSAGE(\"CMock: #{func_name}_ReturnThruPtr_#{arg_name} called\");\n" if @debug_output
      lines << "  CMOCK_#{func_name}_CALL_INSTANCE* cmock_call_instance = " \
               "(CMOCK_#{func_name}_CALL_INSTANCE*)CMock_Guts_GetAddressFor(CMock_Guts_MemEndOfChain(Mock.#{func_name}_CallInstance));\n"
      if @ignore_used
        lines << "  if (Mock.#{func_name}_IgnoreBool &&\n"
        lines << "      (cmock_call_instance == NULL || cmock_call_instance->ReturnThruPtr_#{arg_name}_Used))\n"
        lines << "  {\n"
        lines << "    CMOCK_MEM_INDEX_TYPE cmock_guts_index = CMock_Guts_MemNew(sizeof(CMOCK_#{func_name}_CALL_INSTANCE));\n"
        lines << "    CMOCK_#{func_name}_CALL_INSTANCE* new_instance = (CMOCK_#{func_name}_CALL_INSTANCE*)CMock_Guts_GetAddressFor(cmock_guts_index);\n"
        lines << "    UNITY_TEST_ASSERT_NOT_NULL(new_instance, cmock_line, CMockStringOutOfMemory);\n"
        lines << "    memset(new_instance, 0, sizeof(*new_instance));\n"
        lines << "    new_instance->LineNumber = cmock_line;\n"
        unless function[:return][:void?]
          lines << "    if (cmock_call_instance != NULL)\n"
          lines << "      new_instance->ReturnVal = cmock_call_instance->ReturnVal;\n"
        end
        lines << "    Mock.#{func_name}_CallInstance = CMock_Guts_MemChain(Mock.#{func_name}_CallInstance, cmock_guts_index);\n"
        lines << "    cmock_call_instance = new_instance;\n"
        lines << "  }\n"
      end
      lines << "  UNITY_TEST_ASSERT_NOT_NULL(cmock_call_instance, cmock_line, CMockStringPtrPreExp);\n"
      lines << "  cmock_call_instance->ReturnThruPtr_#{arg_name}_Used = 1;\n"
      lines << "  cmock_call_instance->ReturnThruPtr_#{arg_name}_Val = #{arg_name};\n"
      lines << "  cmock_call_instance->ReturnThruPtr_#{arg_name}_Size = cmock_size;\n"
      lines << "}\n\n"
    end
    lines
  end

  def mock_implementation(function)
    lines = []
    function[:args].each do |arg|
      arg_name = arg[:name]
      next unless @utils.ptr_or_str?(arg[:type]) && !(arg[:const?])

      lines << "  if (cmock_call_instance->ReturnThruPtr_#{arg_name}_Used)\n"
      lines << "  {\n"
      lines << "    UNITY_TEST_ASSERT_NOT_NULL(#{arg_name}, cmock_line, CMockStringPtrIsNULL);\n" unless @utils.nonnull_arg?(arg)
      lines << "    CMOCK_MEMCPY(#{as_void_ptr(arg, arg_name)}, (const void*)cmock_call_instance->ReturnThruPtr_#{arg_name}_Val,\n"
      lines << "      cmock_call_instance->ReturnThruPtr_#{arg_name}_Size);\n"
      lines << "  }\n"
    end
    lines
  end
end
