module RaffleService
  FIRST_DRAW = Time.utc(2026, 11, 25, 17, 0, 0)
  WEEKS = 4
  OPEN_WEEKS = [1, 2, 3, 4].freeze

  class EntryError < StandardError; end

  class << self
    def conn
      ActiveRecord::Base.connection
    end

    def draw_at(week)
      FIRST_DRAW + (week - 1).weeks
    end

    def open?(week)
      OPEN_WEEKS.include?(week) && Time.current < draw_at(week)
    end

    def state(user)
      uid = user.id.to_i
      tickets = conn.select_value("SELECT raffle_tickets FROM users WHERE id = #{uid}").to_i
      placed = conn.select_all("SELECT week, tickets FROM raffle_entries WHERE user_id = #{uid} AND tickets > 0")
        .to_h { |r| [r["week"].to_s, r["tickets"].to_i] }
      totals = conn.select_all("SELECT week, SUM(tickets) AS tickets, COUNT(*) AS people FROM raffle_entries WHERE tickets > 0 GROUP BY week")
        .to_h { |r| [r["week"].to_s, { tickets: r["tickets"].to_i, people: r["people"].to_i }] }
      { tickets: tickets, placed: placed, totals: totals, open_weeks: (1..WEEKS).select { |w| open?(w) } }
    end

    def drawn_weeks
      (1..WEEKS).select { |w| Time.current >= draw_at(w) }
    end

    def admin_summary(user_id)
      uid = user_id.to_i
      earned = conn.select_value("SELECT raffle_tickets FROM users WHERE id = #{uid}").to_i
      rows = conn.select_all("SELECT week, tickets FROM raffle_entries WHERE user_id = #{uid} AND tickets > 0").to_a
      drawn = drawn_weeks
      used = rows.select { |r| drawn.include?(r["week"].to_i) }.sum { |r| r["tickets"].to_i }
      placed = rows.reject { |r| drawn.include?(r["week"].to_i) }.sum { |r| r["tickets"].to_i }
      adjustments = conn.select_all(<<~SQL).to_a
        SELECT a.id, a.amount, a.reason, a.created_at, u.username AS given_by_username
        FROM raffle_ticket_adjustments a
        LEFT JOIN users u ON u.id = a.given_by
        WHERE a.user_id = #{uid}
        ORDER BY a.created_at DESC, a.id DESC
      SQL
      
      {
        earned: earned,
        used_past_weeks: used,
        placed_open_weeks: placed,
        current: earned - used,
        unplaced: earned - used - placed,
        adjustments: adjustments.map do |a|
          { id: a["id"].to_i, amount: a["amount"].to_i, reason: a["reason"], given_by: a["given_by_username"], created_at: a["created_at"] }
        end
      }
    end

    def admin_adjust(user_id, amount, reason, given_by)
      uid = user_id.to_i
      amount = Integer(amount.to_s, exception: false)
      reason = reason.to_s.strip
      raise EntryError, "Amount must be a non-zero whole number" if amount.nil? || amount.zero?
      raise EntryError, "Internal reason is required" if reason.length < 3
      raise EntryError, "Internal reason is too long (max 500 characters)" if reason.length > 500

      ActiveRecord::Base.transaction do
        earned = conn.select_value("SELECT raffle_tickets FROM users WHERE id = #{uid} FOR UPDATE")
        raise EntryError, "User not found" if earned.nil?
        placed = conn.select_value("SELECT COALESCE(SUM(tickets), 0) FROM raffle_entries WHERE user_id = #{uid}").to_i
        if earned.to_i + amount < placed
          raise EntryError, "Can't remove that many: #{placed} ticket(s) are already used or placed, so at most #{earned.to_i - placed} can be removed"
        end
        conn.execute("UPDATE users SET raffle_tickets = raffle_tickets + #{amount} WHERE id = #{uid}")
        conn.execute(<<~SQL)
          INSERT INTO raffle_ticket_adjustments (user_id, amount, reason, given_by, created_at)
          VALUES (#{uid}, #{amount}, #{conn.quote(reason)}, #{given_by.to_i}, NOW())
        SQL
      end
      admin_summary(uid)
    end

    def set(user, week, count)
      week = Integer(week.to_s, exception: false)
      count = Integer(count.to_s, exception: false)
      raise EntryError, "Unknown week" unless week && week.between?(1, WEEKS)
      raise EntryError, "Invalid ticket count" unless count && count >= 0
      raise EntryError, "That week is closed" unless open?(week)

      uid = user.id.to_i
      ActiveRecord::Base.transaction do
        tickets = conn.select_value("SELECT raffle_tickets FROM users WHERE id = #{uid} FOR UPDATE").to_i
        elsewhere = conn.select_value("SELECT COALESCE(SUM(tickets), 0) FROM raffle_entries WHERE user_id = #{uid} AND week <> #{week}").to_i
        raise EntryError, "You don't have enough tickets" if elsewhere + count > tickets
        conn.execute(<<~SQL)
          INSERT INTO raffle_entries (user_id, week, tickets, created_at, updated_at)
          VALUES (#{uid}, #{week}, #{count}, NOW(), NOW())
          ON CONFLICT (user_id, week) DO UPDATE SET tickets = EXCLUDED.tickets, updated_at = NOW()
        SQL
      end
      state(user)
    end
  end
end
