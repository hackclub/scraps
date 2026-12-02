require "set"

module EmojiService
  CACHET_EMOJIS_URL = "https://cachet.dunkirk.sh/emojis"
  STANDARD_EMOJIS_URL = "https://cdn.jsdelivr.net/npm/emoji-datasource@15.1.2/emoji.json"
  STANDARD_IMG_BASE = "https://cdn.jsdelivr.net/npm/emoji-datasource-apple@15.1.2/img/apple/64/"
  REFRESH_SECONDS = 12 * 60 * 60
  RETRY_SECONDS = 10 * 60

  @urls = {}
  @names = []
  @standard = Set.new
  @loaded_at = 0
  @lock = Mutex.new
  @refreshing = false

  class << self
    def search(query, limit = 20)
      ensure_loaded
      q = query.to_s.downcase.delete(":")
      return [] if q.empty?

      urls = @urls
      exact = urls.key?(q) ? q : nil
      standard_prefix = []
      custom_prefix = []
      contains = []
      @names.each do |name|
        next if name == exact
        if name.start_with?(q)
          (@standard.include?(name) ? standard_prefix : custom_prefix) << name
        elsif contains.length < limit && name.include?(q)
          contains << name
        end
      end

      [exact, *standard_prefix, *custom_prefix, *contains]
        .compact
        .first(limit)
        .map { |name| { name: name, image_url: urls[name] } }
    end

    def lookup(names)
      ensure_loaded
      urls = @urls
      names.each_with_object({}) do |name, found|
        url = urls[name.to_s.downcase]
        found[name] = url if url
      end
    end

    def warm
      @lock.synchronize { refresh if @names.empty? }
    rescue StandardError => e
      Rails.logger.error("EmojiService warm failed: #{e.message}")
    end

    private

    def stale?
      Time.now.to_i - @loaded_at >= REFRESH_SECONDS
    end

    def ensure_loaded
      if @names.empty?
        @lock.synchronize { refresh if @names.empty? }
      elsif stale?
        refresh_in_background
      end
    rescue StandardError => e
      Rails.logger.error("EmojiService refresh failed: #{e.message}")
      raise if @names.empty?
    end

    def refresh_in_background
      @lock.synchronize do
        return if @refreshing || !stale?
        @refreshing = true
      end
      Thread.new do
        Rails.application.executor.wrap do
          @lock.synchronize { refresh }
        rescue StandardError => e
          @loaded_at = Time.now.to_i - REFRESH_SECONDS + RETRY_SECONDS
          Rails.logger.error("EmojiService background refresh failed: #{e.message}")
        ensure
          @refreshing = false
        end
      end
    end

    def refresh
      custom = fetch_json(CACHET_EMOJIS_URL)
      standard = fetch_json(STANDARD_EMOJIS_URL)

      next_urls = {}
      next_standard = Set.new
      standard.each do |e|
        url = -(STANDARD_IMG_BASE + e["image"].to_s)
        Array(e["short_names"]).each do |name|
          name = -name.to_s
          next_urls[name] = url
          next_standard << name
        end
      end
      standard = nil
      custom.each do |e|
        name = e["name"].to_s
        next if name.empty? || next_urls.key?(name)
        next_urls[-name] = e["imageUrl"].to_s.freeze
      end
      custom = nil

      next_urls.each_key do |name|
        url = next_urls[name]
        hops = 0
        while url.start_with?("alias:") && hops < 5
          url = next_urls[url.delete_prefix("alias:")].to_s
          hops += 1
        end
        next_urls[name] = url
      end
      next_urls.reject! { |_, url| url.empty? || url.start_with?("alias:") }

      @urls = next_urls
      @standard = next_standard
      @names = next_urls.keys.sort.freeze
      @loaded_at = Time.now.to_i
    end

    def fetch_json(url)
      resp = HTTParty.get(url, timeout: 15)
      raise "#{url} returned #{resp.code}" unless resp.success?
      data = JSON.parse(resp.body)
      raise "#{url} returned non-array" unless data.is_a?(Array)
      data
    end
  end
end
