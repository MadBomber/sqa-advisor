# frozen_string_literal: true

require "fileutils"
require "tmpdir"

module SQA
  module Advisor
    module Tools
      # Where the charting tools (PriceChart, PriceDashboard) save their files.
      module ChartFiles
        # Where charts are saved: SQA_ADVISOR_CHART_DIR, else a temp directory.
        #
        # @param env [#fetch]
        # @return [String]
        def chart_dir(env = ENV)
          env.fetch("SQA_ADVISOR_CHART_DIR") { File.join(Dir.tmpdir, "sqa-advisor-charts") }
        end

        # A fresh, timestamped path in {#chart_dir}, which is created if missing.
        #
        # @param symbol [String]
        # @param range [String]
        # @param extension [String] without the dot, e.g. "png"
        # @param now [Time]
        # @return [String] e.g. ".../ibm-6mo-20261211-093000.png"
        def chart_file(symbol, range, extension, now = Time.now)
          dir = File.expand_path(chart_dir)
          FileUtils.mkdir_p(dir)
          File.join(dir, "#{symbol.downcase}-#{range}-#{now.strftime('%Y%m%d-%H%M%S')}.#{extension}")
        end
      end
    end
  end
end
