# frozen_string_literal: true

require "httparty"
require "net/http"
require "uri"
require "json"
require "shellwords"
require "tempfile"

module SQA
  module Advisor
    module Tools
      module YahooFinance
        BROWSER_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " \
                     "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

        BASE_HEADERS = {
          "User-Agent" => BROWSER_UA,
          "Accept" => "application/json, text/plain, */*",
          "Accept-Language" => "en-US,en;q=0.9",
          "Referer" => "https://finance.yahoo.com",
          "Origin" => "https://finance.yahoo.com"
        }.freeze

        COOKIE_TTL = 1_800  # 30 minutes

        # Value formats for #fields, each applied to a value that is not nil.
        # :large and :date are applied to nil too, and give "N/A" for it.
        FORMATS = {
          round_2: ->(value) { value.round(2) },
          round_4: ->(value) { value.round(4) },
          percent: ->(value) { "#{(value.to_f * 100).round(2)}%" }, # a ratio: 0.0123 => "1.23%"
          points: ->(value) { "#{value.to_f.round(2)}%" }           # already in percent: 1.23 => "1.23%"
        }.freeze

        # Module-level cookie/crumb cache shared across all tool instances
        @cookie    = nil
        @crumb     = nil
        @auth_at   = nil
        @mutex     = Mutex.new

        # Seconds Yahoo is left alone after it answers "Too Many Requests".
        RATE_LIMIT_COOLDOWN = 120

        @blocked_until = nil

        class << self
          attr_accessor :cookie, :crumb, :auth_at, :blocked_until
          attr_reader   :mutex

          # Records a rate-limit answer; calls fail fast until the cooldown ends.
          def rate_limited!(now = Time.now)
            self.blocked_until = now + RATE_LIMIT_COOLDOWN
          end

          # @raise [RuntimeError] while a rate-limit cooldown is running
          def check_rate_limit!(now = Time.now)
            wait = blocked_until && (blocked_until - now)
            return unless wait&.positive?

            raise "Yahoo Finance is rate-limiting requests (Too Many Requests); not retrying for #{wait.ceil}s"
          end
        end

        def cookie_and_crumb
          # Manual override: set YF_COOKIE and YF_CRUMB env vars to bypass acquisition
          # (useful during IP-level rate limits or when using an existing browser session).
          return [ENV["YF_COOKIE"], ENV["YF_CRUMB"]] if ENV["YF_COOKIE"] && ENV["YF_CRUMB"]

          YahooFinance.mutex.synchronize do
            stale = YahooFinance.auth_at.nil? || Time.now.to_i - YahooFinance.auth_at > COOKIE_TTL
            if stale
              c, cr = acquire_cookie_and_crumb
              YahooFinance.cookie  = c
              YahooFinance.crumb   = cr
              YahooFinance.auth_at = Time.now.to_i
            end
            [YahooFinance.cookie, YahooFinance.crumb]
          end
        end

        def quote_summary(symbol, modules)
          mods    = Array(modules).join(",")
          encoded = URI.encode_uri_component(symbol)
          YahooFinance.check_rate_limit!
          cookie, crumb = cookie_and_crumb

          response = HTTParty.get(
            "https://query2.finance.yahoo.com/v10/finance/quoteSummary/#{encoded}",
            query: { modules: mods, formatted: "false", crumb: crumb },
            headers: BASE_HEADERS.merge("Cookie" => cookie),
            timeout: 15
          )

          if [401, 403].include?(response.code)
            YahooFinance.auth_at = nil  # invalidate cache, retry once
            cookie, crumb = cookie_and_crumb
            response = HTTParty.get(
              "https://query2.finance.yahoo.com/v10/finance/quoteSummary/#{encoded}",
              query: { modules: mods, formatted: "false", crumb: crumb },
              headers: BASE_HEADERS.merge("Cookie" => cookie),
              timeout: 15
            )
          end

          status = response.code
          if status == 429
            YahooFinance.rate_limited!
            raise "HTTP 429 Too Many Requests from Yahoo Finance"
          end
          raise "HTTP #{status} from Yahoo Finance" unless response.success?

          body = JSON.parse(response.body)
          err  = body.dig("quoteSummary", "error")
          raise err["description"] if err

          result = body.dig("quoteSummary", "result", 0)
          raise "No data returned for symbol '#{symbol}'" unless result

          result
        end

        def search_news(symbol, count: 10)
          YahooFinance.check_rate_limit!
          cookie, crumb = cookie_and_crumb

          response = HTTParty.get(
            "https://query2.finance.yahoo.com/v1/finance/search",
            query: { q: symbol, newsCount: count, enableFuzzyQuery: false, lang: "en-US", crumb: crumb },
            headers: BASE_HEADERS.merge("Cookie" => cookie),
            timeout: 10
          )
          return [] unless response.success?

          JSON.parse(response.body)["news"] || []
        end

        # Handles both {raw: n, fmt: "..."} and plain numeric values
        def raw_value(obj, key)
          return nil unless obj.is_a?(Hash)

          val = obj[key]
          return nil if val.nil?

          val.is_a?(Hash) ? (val["raw"] || val["fmt"]) : val
        end

        # Picks fields out of one Yahoo quoteSummary module, formats them, and
        # drops the ones that come out nil.
        #
        # @param obj [Hash, nil] e.g. data["financialData"]
        # @param table [Hash{Symbol => String, Array(String, Symbol)}] output key =>
        #   Yahoo key, or [Yahoo key, format] with a FORMATS key, :large or :date
        # @return [Hash]
        def fields(obj, table)
          table.to_h { |out, (key, format)| [out, format_field(raw_value(obj, key), format)] }.compact
        end

        # @param value [Object, nil] a raw Yahoo value
        # @param format [Symbol, nil] nil keeps the value as it is
        # @return [Object, nil]
        def format_field(value, format)
          case format
          when nil   then value
          when :large then format_large_number(value)
          when :date then epoch_to_date(value)
          else value && FORMATS.fetch(format).call(value)
          end
        end

        def format_large_number(num)
          return "N/A" if num.nil?

          num = num.to_f
          if num.abs >= 1_000_000_000_000
            format("%.2fT", num / 1_000_000_000_000)
          elsif num.abs >= 1_000_000_000
            format("%.2fB", num / 1_000_000_000)
          elsif num.abs >= 1_000_000
            format("%.2fM", num / 1_000_000)
          elsif num.abs >= 1_000
            format("%.2fK", num / 1_000)
          else
            num.round(2).to_s
          end
        end

        def epoch_to_date(timestamp)
          return "N/A" if timestamp.nil? || timestamp.to_i.zero?

          Time.at(timestamp.to_i).utc.strftime("%Y-%m-%d")
        rescue StandardError
          "N/A"
        end

        private

        # Uses curl (always available on macOS) to handle the Yahoo Finance cookie/crumb
        # auth flow reliably. curl's native cookie jar handles redirects and SameSite
        # attributes that pure Net::HTTP misses under rate-limited conditions.
        def acquire_cookie_and_crumb
          cookie_file = Tempfile.new("sqa_yf_")
          cookie_path = cookie_file.path
          cookie_file.close

          `curl -s -L \
            -c #{cookie_path.shellescape} \
            -H #{"User-Agent: #{BROWSER_UA}".shellescape} \
            -H "Accept: text/html" \
            -H "Accept-Language: en-US,en;q=0.9" \
            "https://finance.yahoo.com/" \
            -o /dev/null 2>&1`

          crumb = `curl -s \
            -b #{cookie_path.shellescape} \
            -H #{"User-Agent: #{BROWSER_UA}".shellescape} \
            -H "Accept: text/plain" \
            -H "Accept-Language: en-US,en;q=0.9" \
            -H "Referer: https://finance.yahoo.com" \
            "https://query2.finance.yahoo.com/v1/test/getcrumb" 2>&1`.strip

          YahooFinance.rate_limited! if crumb.include?("Too Many")
          raise "Failed to obtain Yahoo Finance crumb: #{crumb}" \
            if crumb.empty? || crumb.include?("Too Many") || crumb.include?("error") || crumb.length > 60

          lines      = File.readlines(cookie_path).reject { |l| l.start_with?("#") || l.strip.empty? }
          cookie_str = lines.filter_map do |line|
            parts = line.chomp.split("\t")
            next if parts.length < 7

            "#{parts[5]}=#{parts[6]}"
          end.join("; ")

          raise "No cookies obtained from Yahoo Finance" if cookie_str.empty?

          [cookie_str, crumb]
        ensure
          begin
            File.delete(cookie_path)
          rescue StandardError
            nil
          end
        end
      end
    end
  end
end
