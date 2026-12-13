# frozen_string_literal: true

require "simplecov"
SimpleCov.start do
  add_filter "/test/"
  add_group "Tools", "lib/sqa/advisor/tools"
  add_group "Core", "lib/sqa/advisor"
end

require "minitest/autorun"
require "minitest/mock"
require "fileutils"
require "tmpdir"
require_relative "../lib/sqa/advisor"

# The price tools read and write SQA's market store, which resolves through
# SQA.config.data_dir -- and SQA_DATA_DIR commonly points at a real sqa.db.
# Point the whole suite at a throwaway directory so no test can touch it,
# and turn off the store's upstream refresh so none reaches the network.
SQA_ADVISOR_TEST_DATA_DIR = Dir.mktmpdir("sqa-advisor-test-data")
SQA.config.data_dir    = SQA_ADVISOR_TEST_DATA_DIR
SQA.config.lazy_update = true
SQA::Store.reset!

Minitest.after_run do
  SQA::Store.reset!
  FileUtils.remove_entry(SQA_ADVISOR_TEST_DATA_DIR) if File.directory?(SQA_ADVISOR_TEST_DATA_DIR)
end
