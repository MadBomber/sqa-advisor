# frozen_string_literal: true

require "test_helper"

class TestStoreRefresh < Minitest::Test
  # Stands in for the store connection, remembering whether it was closed.
  class FakeStore
    attr_reader :closed

    def close = @closed = true
  end

  # Stands in for SQA::Refresh: built with market:, runs, tallies.
  class FakeRefresh
    class << self
      attr_accessor :built, :error, :gate
    end

    def initialize(market:) = self.class.built << market

    def run
      self.class.gate&.pop
      raise self.class.error if self.class.error

      %i[updated current]
    end

    def tally(outcomes) = "#{outcomes.join(', ')}."
  end

  def setup
    @store = FakeStore.new
    FakeRefresh.built = []
    FakeRefresh.error = nil
    FakeRefresh.gate  = nil
    @ticks = [10.0, 14.25]
  end

  def refresh = SQA::Advisor::StoreRefresh.new(open_store: -> { @store }, refresher: FakeRefresh, clock: -> { @ticks.shift })

  def test_keys_need_both_of_alpacas
    assert SQA::Advisor::StoreRefresh.keys?("APCA_API_KEY_ID" => "id", "APCA_API_SECRET_KEY" => "secret")
    refute SQA::Advisor::StoreRefresh.keys?("APCA_API_KEY_ID" => "id")
    refute SQA::Advisor::StoreRefresh.keys?("APCA_API_KEY_ID" => "id", "APCA_API_SECRET_KEY" => " ")
  end

  def test_perform_refreshes_its_own_store_tallies_and_closes_it
    result = refresh.perform

    assert_equal [@store], FakeRefresh.built
    assert result.ok?
    assert_equal "Market store refreshed in 4.3 s: updated, current.", result.line
    assert @store.closed
  end

  def test_a_failed_refresh_keeps_the_error_and_still_closes_the_store
    FakeRefresh.error = SQA::ConfigurationError.new("Alpaca API key id not set")
    result = refresh.perform

    refute result.ok?
    assert_equal "Market store refresh failed: Alpaca API key id not set", result.line
    assert @store.closed
  end

  def test_a_store_that_will_not_open_is_a_failure_too
    failing = SQA::Advisor::StoreRefresh.new(open_store: -> { raise "no sqa.db" }, refresher: FakeRefresh,
                                             clock: -> { 0.0 })

    assert_equal "Market store refresh failed: no sqa.db", failing.perform.line
  end

  def test_start_runs_in_the_background_and_wait_returns_the_result
    FakeRefresh.gate = Queue.new
    job = refresh.start

    assert job.running?
    assert_nil job.report
    FakeRefresh.gate << :go

    assert job.wait(5).ok?
    refute job.running?
  end

  def test_start_twice_runs_once
    job = refresh
    job.start.start.wait(5)

    assert_equal 1, FakeRefresh.built.size
  end

  def test_report_gives_the_result_only_once
    job = refresh.start
    job.wait(5)

    assert job.report.ok?
    assert_nil job.report
  end

  def test_an_unstarted_refresh_has_nothing_to_wait_for_or_close
    job = refresh

    refute job.running?
    assert_nil job.wait(0)
    assert_nil job.close
  end

  def test_close_ends_a_refresh_still_going
    FakeRefresh.gate = Queue.new
    job = refresh.start
    job.close
    job.wait(5)

    refute job.running?
    assert_nil job.report
  end
  KEYS = { "APCA_API_KEY_ID" => "id", "APCA_API_SECRET_KEY" => "secret" }.freeze

  def test_for_gives_a_refresh_when_on_with_alpacas_keys
    job = SQA::Advisor::StoreRefresh.for({ refresh: true }, KEYS, open_store: -> { @store }, refresher: FakeRefresh)

    assert_instance_of SQA::Advisor::StoreRefresh, job
    assert_equal "refreshing in the background", job.state
  end

  def test_for_gives_off_with_its_reason
    assert_equal "not refreshed (--no-refresh)", SQA::Advisor::StoreRefresh.for({ refresh: false }, KEYS).state
    assert_equal "not refreshed (APCA_API_KEY_ID and APCA_API_SECRET_KEY not set)",
                 SQA::Advisor::StoreRefresh.for({ refresh: true }, {}).state
  end

  def test_off_does_nothing
    off = SQA::Advisor::StoreRefresh::Off.new(reason: "--no-refresh")

    assert_same off, off.start
    refute off.running?
    assert_nil off.wait(1)
    assert_nil off.report
    assert_nil off.close
  end

  def test_a_result_is_dim_when_it_ran_and_yellow_when_it_failed
    assert_equal :dim, refresh.perform.style
    FakeRefresh.error = RuntimeError.new("boom")
    @ticks = [0.0, 1.0]

    assert_equal :yellow, refresh.perform.style
  end
end
