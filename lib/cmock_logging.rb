# =========================================================================
#   CMock - Automatic Mock Generation for C
#   ThrowTheSwitch.org
#   Copyright (c) 2007-26 Mike Karlesky, Mark VanderVoord, & Greg Williams
#   SPDX-License-Identifier: MIT
# =========================================================================

# Where CMock's console messages go. By default each message prints, labeled, when
# :verbosity allows its level. A tool that runs CMock may pass a :logger instead: anything
# that responds to call(level, message). It receives every message with its level and no
# label, and decides itself what to show and how, so its own messages and CMock's stay in
# one order and one format.
module CMockLogging
  # Each level, and the :verbosity a message of that level needs to print
  LEVELS = { :error => 0, :warning => 1, :info => 2, :debug => 3 }.freeze

  LABELS = { :error => 'ERROR: ', :warning => 'WARNING: ' }.freeze

  # Logs a message of a level. A message that should print only at a stricter verbosity
  # than its level names it as `verbosity`, and a logger, which can't see that, gets the
  # level that verbosity names instead: never below the message's own, nor past :debug.
  def self.log(logger, current_verbosity, level, message, verbosity: LEVELS.fetch(level))
    return logger.call(logged_level(level, verbosity), message) unless logger.nil?

    puts "#{LABELS[level]}#{message}" unless current_verbosity < verbosity
  end

  def self.logged_level(level, verbosity)
    gate = [[verbosity, LEVELS.fetch(level)].max, LEVELS.values.max].min
    LEVELS.key(gate)
  end
end
