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

# The fundamentals tools fall back through EDGAR, Alpaca, Alpha Vantage and
# FMP when Yahoo fails. Without these keys every one of them refuses before
# reaching the network; a test that needs one sets it for itself.
%w[SEC_USER_AGENT APCA_API_KEY_ID APCA_API_SECRET_KEY AV_API_KEY ALPHAVANTAGE_API_KEY FMP_API_KEY].each { ENV.delete(it) }

# Finviz needs no key, so it is shut off outright; a test that wants it stubs
# the tool's finviz_quote.
module NoFinvizInTests
  def fetch_html(*, **) = raise("Finviz is not reachable from tests")
end
SQA::Finviz.singleton_class.prepend(NoFinvizInTests)

# WallStreetZen likewise; a test that wants it stubs the tool's zen_page and zen_analyst.
module NoWallStreetZenInTests
  def fetch(*, **) = raise("WallStreetZen is not reachable from tests")
end
SQA::WallStreetZen.singleton_class.prepend(NoWallStreetZenInTests)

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
