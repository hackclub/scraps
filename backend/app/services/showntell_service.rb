class ShowntellService
  class EntryError < StandardError; end

  MAX_VOTES = 3
  ELIGIBLE_SQL = "status IN ('shipped','waiting_for_review','pending_admin_approval') AND (deleted = 0 OR deleted IS NULL)".freeze

  class << self
    def state(user)
      uid = user.id.to_i
      entry = conn.select_one("SELECT project_id FROM showntell_entries WHERE user_id = #{uid}")
      decided = !entry.nil?
      eligible = decided ? [] : eligible_projects(uid)
      {
        decided: decided,
        participating: decided && !entry["project_id"].nil?,
        project_id: entry && entry["project_id"]&.to_i,
        eligible_projects: eligible,
        max_votes: MAX_VOTES,
        entries: decided || eligible.empty? ? entries(uid) : []
      }
    end

    def decide(user, participate, project_id)
      uid = user.id.to_i
      pid = nil
      if participate
        pid = Integer(project_id, exception: false)
        raise EntryError, "Pick a project" unless pid
        owned = conn.select_value("SELECT 1 FROM projects WHERE id = #{pid} AND user_id = #{uid} AND #{ELIGIBLE_SQL}")
        raise EntryError, "That project can't be entered" unless owned
      end

      inserted = conn.select_value(<<~SQL)
        INSERT INTO showntell_entries (user_id, project_id, created_at, updated_at)
        VALUES (#{uid}, #{pid || 'NULL'}, NOW(), NOW())
        ON CONFLICT (user_id) DO NOTHING
        RETURNING id
      SQL
      raise EntryError, "You already made your choice" unless inserted
      state(user)
    end

    def vote(user, project_id)
      uid = user.id.to_i
      pid = Integer(project_id, exception: false)
      raise EntryError, "Pick a project" unless pid

      ActiveRecord::Base.transaction do
        conn.select_value("SELECT id FROM users WHERE id = #{uid} FOR UPDATE")
        owner = conn.select_value(<<~SQL)
          SELECT p.user_id FROM showntell_entries e
          JOIN projects p ON p.id = e.project_id
          WHERE p.id = #{pid} AND (p.deleted = 0 OR p.deleted IS NULL)
        SQL
        raise EntryError, "That project isn't in show n tell" unless owner
        raise EntryError, "You can't vote for your own project" if owner.to_i == uid

        used = conn.select_values(<<~SQL).map(&:to_i)
          SELECT v.project_id FROM showntell_votes v
          JOIN showntell_entries e ON e.project_id = v.project_id
          JOIN projects p ON p.id = v.project_id
          WHERE v.user_id = #{uid} AND (p.deleted = 0 OR p.deleted IS NULL)
        SQL
        unless used.include?(pid)
          raise EntryError, "You've used all #{MAX_VOTES} votes" if used.size >= MAX_VOTES
          conn.execute(<<~SQL)
            INSERT INTO showntell_votes (user_id, project_id, created_at, updated_at)
            VALUES (#{uid}, #{pid}, NOW(), NOW())
            ON CONFLICT (user_id, project_id) DO NOTHING
          SQL
        end
      end
      state(user)
    end

    private

    def conn
      ActiveRecord::Base.connection
    end

    def eligible_projects(uid)
      conn.select_all(
        "SELECT id, name, image, status, hours, hours_override FROM projects WHERE user_id = #{uid} AND #{ELIGIBLE_SQL} ORDER BY updated_at DESC"
      ).map do |p|
        {
          id: p["id"].to_i,
          name: p["name"],
          image: p["image"],
          status: p["status"] == "shipped" ? "shipped" : "under_review",
          hours: (p["hours_override"] || p["hours"]).to_f
        }
      end
    end

    def entries(uid)
      conn.select_all(<<~SQL).map do |p|
        SELECT p.id, p.name, p.description, p.image, p.github_url, p.playable_url, p.hours, p.hours_override, p.user_id, u.username, u.avatar,
               COALESCE(v.votes, 0) AS votes, COALESCE(v.voted, FALSE) AS voted
        FROM showntell_entries e
        JOIN projects p ON p.id = e.project_id
        LEFT JOIN users u ON u.id = p.user_id
        LEFT JOIN (
          SELECT project_id, COUNT(*) AS votes, BOOL_OR(user_id = #{uid}) AS voted
          FROM showntell_votes GROUP BY project_id
        ) v ON v.project_id = p.id
        WHERE (p.deleted = 0 OR p.deleted IS NULL)
        ORDER BY COALESCE(v.votes, 0) DESC, e.created_at ASC, p.id ASC
      SQL
        {
          id: p["id"].to_i,
          name: p["name"],
          description: p["description"].to_s,
          image: p["image"],
          github_url: p["github_url"],
          playable_url: p["playable_url"],
          hours: (p["hours_override"] || p["hours"]).to_f,
          user_id: p["user_id"].to_i,
          username: p["username"],
          avatar: p["avatar"],
          votes: p["votes"].to_i,
          voted: p["voted"] == true
        }
      end
    end
  end
end
