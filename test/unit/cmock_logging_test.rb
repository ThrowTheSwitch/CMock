# =========================================================================
#   CMock - Automatic Mock Generation for C
#   ThrowTheSwitch.org
#   Copyright (c) 2007-26 Mike Karlesky, Mark VanderVoord, & Greg Williams
#   SPDX-License-Identifier: MIT
# =========================================================================

require File.expand_path(File.dirname(__FILE__)) + "/../test_helper"
require File.expand_path(File.dirname(__FILE__)) + '/../../lib/cmock_logging'
require File.expand_path(File.dirname(__FILE__)) + '/../../lib/cmock_config'
require File.expand_path(File.dirname(__FILE__)) + '/../../lib/cmock_header_parser'

describe CMockLogging, "Verify CMockLogging Module" do

  before do
    @logged = []
    @logger = ->(level, message) { @logged << [level, message] }
  end

  it "prints a message with its label when the verbosity allows its level" do
    assert_output("WARNING: careful\n") { CMockLogging.log(nil, 1, :warning, "careful") }
    assert_output("ERROR: broken\n")    { CMockLogging.log(nil, 0, :error, "broken") }
    assert_output("Creating mock for foo...\n") { CMockLogging.log(nil, 2, :info, "Creating mock for foo...") }
    assert_output("verbose detail\n")   { CMockLogging.log(nil, 3, :debug, "verbose detail") }
  end

  it "prints nothing when the verbosity is below the message's level" do
    assert_output("") { CMockLogging.log(nil, 0, :warning, "careful") }
    assert_output("") { CMockLogging.log(nil, 1, :info, "Creating mock for foo...") }
    assert_output("") { CMockLogging.log(nil, 2, :debug, "verbose detail") }
  end

  it "prints at a stricter verbosity when one is asked for" do
    assert_output("")                   { CMockLogging.log(nil, 1, :warning, "chatty", :verbosity => 2) }
    assert_output("WARNING: chatty\n")  { CMockLogging.log(nil, 2, :warning, "chatty", :verbosity => 2) }
  end

  it "hands every message to a logger, with its level and no label, whatever the verbosity" do
    assert_output("") do
      CMockLogging.log(@logger, 0, :warning, "careful")
      CMockLogging.log(@logger, 0, :info, "Creating mock for foo...")
      CMockLogging.log(@logger, 0, :warning, "chatty", :verbosity => 2)
    end
    assert_equal([[:warning, "careful"], [:info, "Creating mock for foo..."], [:warning, "chatty"]], @logged)
  end

  it "has no logger by default" do
    assert_nil(CMockConfig::CMOCK_DEFAULT_OPTIONS[:logger])
    assert_nil(CMockConfig.new.logger)
  end

  it "logs through the configuration's logger" do
    config = CMockConfig.new(:logger => @logger, :verbosity => 0)
    assert_output("") { config.log(:info, "Creating mock for foo...") }
    assert_equal([[:info, "Creating mock for foo..."]], @logged)
  end

  it "warns of a list option that isn't a list through the logger" do
    assert_output("") { CMockConfig.new(:logger => @logger, :plugins => :ignore) }
    assert_equal([[:warning, ":plugins should be an array."]], @logged)
  end

  it "still prints that warning, labeled, with no logger" do
    assert_output("WARNING: :plugins should be an array.\n") { CMockConfig.new(:plugins => :ignore) }
  end

  it "warns of a header with no prototypes through the logger" do
    parser = CMockHeaderParser.new(CMockConfig.new(:logger => @logger, :when_no_prototypes => :warn))
    assert_output("") { parser.parse("board", "#define BOARD 1\n") }
    assert_equal([[:warning, "No function prototypes found by CMock in board"]], @logged)
  end

  it "still prints that warning, labeled, with no logger" do
    parser = CMockHeaderParser.new(CMockConfig.new(:when_no_prototypes => :warn, :verbosity => 1))
    assert_output("WARNING: No function prototypes found by CMock in board\n") { parser.parse("board", "#define BOARD 1\n") }
  end
end
