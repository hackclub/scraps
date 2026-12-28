class AdminController < ApplicationController
  class GachaponError < StandardError; end

  before_action :authenticate_reviewer, only: %i[budget stats users show_user update_notes projects_index update_project_notes reviews show_review submit_review sync_hours]
  before_action :authenticate_admin, only: %i[update_role update_deadline_overrides user_bonuses delete_bonus orders orders_needs_info_count show_order update_order fulfill_orders update_order_notes update_order_later delete_order restore_order undo_order_preview undo_order reject_all_orders adjust_balance shop_items create_shop_item update_shop_item delete_shop_item gachapons create_gachapon update_gachapon delete_gachapon news_index create_news update_news delete_news compute_pricing compute_roll_costs unship_project user_timeline site_settings update_site_setting community_goal save_community_goal delete_community_goal login_allowlist login_allowlist_users add_login_allowlist delete_login_allowlist raffle_tickets adjust_raffle_tickets item_suggestions delete_item_suggestion fetch_user_address resync_user_orders]
  before_action :authenticate_creator, only: %i[delete_user]

  def site_settings
    render_json(SiteSetting.all_flags)
  end

  def update_site_setting
    key = params[:key].to_s
    return render_json({ error: "Unknown setting" }, status: :not_found) unless SiteSetting::KEYS.include?(key)

    SiteSetting.set!(key, ActiveModel::Type::Boolean.new.cast(params[:enabled]) ? true : false)
    render_json(SiteSetting.all_flags)
  end

  def community_goal
    render_json(CommunityGoalService.payload(include_hidden: true))
  end

  def save_community_goal
    CommunityGoalService.save!(
      reward: params[:reward],
      ends_at: params[:endsAt],
      target_hours: params[:targetHours],
      target_projects: params[:targetProjects]
    )
    render_json(CommunityGoalService.payload(include_hidden: true))
  rescue ArgumentError => e
    render_json({ error: e.message }, status: :unprocessable_entity)
  end

  def delete_community_goal
    CommunityGoal.delete_all
    render_json(CommunityGoalService.payload(include_hidden: true))
  end

  def stats
    conn = ActiveRecord::Base.connection

    users_count = conn.select_one("SELECT COUNT(*) AS cnt FROM users")["cnt"].to_i
    projects_count = conn.select_one("SELECT COUNT(*) AS cnt FROM projects WHERE (deleted = 0 OR deleted IS NULL)")["cnt"].to_i

    shipped = conn.select_all("SELECT id, user_id, hours, hours_override, hackatime_project, tier, tier_override FROM projects WHERE #{Project::COUNTS_AS_SHIPPED_SQL}").to_a
    pending = conn.select_all("SELECT id, user_id, hours, hours_override, hackatime_project FROM projects WHERE status = 'waiting_for_review'").to_a
    in_progress = conn.select_all("SELECT id, user_id, hours, hours_override, hackatime_project FROM projects WHERE status = 'in_progress' AND NOT (#{Project::COUNTS_AS_SHIPPED_SQL})").to_a

    def raw_hours(p)
      (p["hours_override"] || p["hours"]).to_f
    end

    total_hours = shipped.sum { |p| raw_hours(p) }.round(1)
    pending_hours = pending.sum { |p| raw_hours(p) }.round(1)
    in_progress_hours = in_progress.sum { |p| raw_hours(p) }.round(1)

    tier_breakdown = {}
    shipped.each do |p|
      t = (p["tier_override"] || p["tier"] || 1).to_i
      tier_breakdown[t] ||= { hours: 0.0, projects: 0 }
      tier_breakdown[t][:hours] += raw_hours(p)
      tier_breakdown[t][:projects] += 1
    end

    tier_cost_breakdown = tier_breakdown.map do |tier, data|
      mult = ScrapsService::TIER_MULTIPLIERS[tier] || 1.0
      { tier: tier, multiplier: mult, hours: (data[:hours] * 10).round / 10.0, projects: data[:projects] }
    end.sort_by { |t| t[:tier] }

    render_json({
      total_users: users_count,
      total_projects: projects_count,
      projects_in_review: pending.length,
      total_hours: total_hours,
      weighted_grants: (total_hours / 10.0 * 100).round / 100.0,
      pending_hours: pending_hours,
      pending_weighted_grants: (pending_hours / 10.0 * 100).round / 100.0,
      in_progress_hours: in_progress_hours,
      in_progress_weighted_grants: (in_progress_hours / 10.0 * 100).round / 100.0,
      economy: ScrapsService.economy(conn),
      tier_cost_breakdown: tier_cost_breakdown
    })
  end

  def users
    page = [params[:page].to_i, 1].max
    limit = [[params[:limit].to_i.nonzero? || 20, 100].min, 1].max
    offset = (page - 1) * limit
    search = params[:search].to_s.strip

    conn = ActiveRecord::Base.connection
    where = "1=1"
    if search.present?
      if search.match?(/\A\d+\z/)
        where = "(id = #{search.to_i} OR username ILIKE #{conn.quote('%' + search + '%')} OR email ILIKE #{conn.quote('%' + search + '%')} OR slack_id ILIKE #{conn.quote('%' + search + '%')})"
        order = "CASE WHEN id = #{search.to_i} THEN 0 ELSE 1 END, created_at DESC"
      else
        where = "(username ILIKE #{conn.quote('%' + search + '%')} OR email ILIKE #{conn.quote('%' + search + '%')} OR slack_id ILIKE #{conn.quote('%' + search + '%')})"
        order = "created_at DESC"
      end
    else
      order = "created_at DESC"
    end

    rows = conn.select_all("SELECT id, username, avatar, slack_id, email, role, internal_notes, created_at FROM users WHERE #{where} ORDER BY #{order} LIMIT #{limit} OFFSET #{offset}").to_a
    total = conn.select_one("SELECT COUNT(*) AS cnt FROM users WHERE #{where}")["cnt"].to_i

    is_admin_user = %w[admin creator].include?(current_user.role)

    data = rows.map do |u|
      bal = ScrapsService.get_user_scraps_balance(u["id"].to_i)[:balance]
      { id: u["id"].to_i, username: u["username"], avatar: u["avatar"], slack_id: u["slack_id"], email: is_admin_user ? u["email"] : nil, scraps: bal, role: u["role"], internal_notes: u["internal_notes"], created_at: u["created_at"] }
    end

    render_json({ data: data, pagination: { page: page, limit: limit, total: total, total_pages: (total.to_f / limit).ceil } })
  end

  def show_user
    target_id = params[:id].to_i
    conn = ActiveRecord::Base.connection
    target = conn.select_one("SELECT id, username, avatar, slack_id, email, role, internal_notes, allow_ship, allow_shop, created_at, first_name, legal_first_name, legal_last_name, phone, address_line1, address_line2, address_city, address_state, address_postal_code, address_country FROM users WHERE id = #{target_id}")
    return render_json({ error: "User not found" }, status: :not_found) unless target

    projects = conn.select_all("SELECT * FROM projects WHERE user_id = #{target_id} ORDER BY updated_at DESC").to_a
    
    payout_rolls = conn.select_all(<<~SQL).index_by { |r| r["project_id"].to_i }
      SELECT DISTINCT ON (project_id) project_id, base_scraps, roll_1, roll_2, final_multiplier, status
      FROM payout_rolls
      WHERE user_id = #{target_id} AND status <> 'cancelled'
      ORDER BY project_id, id DESC
    SQL
    projects.each do |p|
      r = payout_rolls[p["id"].to_i]
      next p["payout_roll"] = nil unless r
      base = r["base_scraps"].to_i
      final = r["final_multiplier"]&.to_f
      p["payout_roll"] = {
        status: r["status"],
        base_scraps: base,
        roll_1: r["roll_1"]&.to_f,
        roll_2: r["roll_2"]&.to_f,
        final_multiplier: final,
        delta: final ? (base * final).floor - base : nil
      }
    end
    
    stats = {
      total: projects.length,
      shipped: projects.count { |p| p["status"] == "shipped" },
      in_progress: projects.count { |p| p["status"] == "in_progress" },
      waiting_for_review: projects.count { |p| p["status"] == "waiting_for_review" },
      rejected: projects.count { |p| p["status"] == "permanently_rejected" },
      total_hours: projects.sum { |p| (p["hours_override"] || p["hours"]).to_f }
    }

    retained_cap_bonus = conn.select_value("SELECT retained_cap_bonus FROM users WHERE id = #{target_id}").to_i
    retained_ids = conn.select_all("SELECT shop_item_id FROM shop_retained_items WHERE user_id = #{target_id}").map { |r| r["shop_item_id"].to_i }
    retained_items = retained_ids.any? ? conn.select_all("SELECT id, name, image, count FROM shop_items WHERE id IN (#{retained_ids.join(',')})").to_a : []
    retained_shop = {
      cap: ShopController::RETAINED_ITEMS_CAP_BASE + retained_cap_bonus,
      used: retained_items.length,
      items: retained_items.map { |i| { id: i["id"].to_i, name: i["name"], image: i["image"], count: i["count"].to_i } }
    }

    all_orders = conn.select_all(<<~SQL).to_a
      SELECT so.id, so.quantity, so.total_price, so.status, so.order_type, so.size, so.created_at,
             so.is_fulfilled, si.name AS item_name, si.image AS item_image
      FROM shop_orders so
      LEFT JOIN shop_items si ON si.id = so.shop_item_id
      WHERE so.user_id = #{target_id}
      ORDER BY so.created_at DESC
    SQL

    balance = ScrapsService.get_user_scraps_balance(target_id)
    ht_suspected = false
    ht_banned = false
    ht_user_id = nil
    ht_trust = nil
    if target["email"].present?
      begin
        ht = HackatimeService.get_user(target["email"], target["slack_id"])
        if ht
          ht_user_id = ht[:user_id]
          ht_suspected = ht[:suspected] || false
          ht_banned = ht[:banned] || false
          ht_trust = hackatime_trust_level(ht)
        end
      rescue StandardError; end
    end
    ht_user_id ||= conn.select_value("SELECT hackatime_user_id FROM users WHERE id = #{target_id}")&.to_i

    is_admin_user = %w[admin creator].include?(current_user.role)
    render_json({
      user: {
        id: target["id"].to_i, username: target["username"], avatar: target["avatar"], slack_id: target["slack_id"],
        email: is_admin_user ? target["email"] : nil, scraps: balance[:balance], role: target["role"],
        internal_notes: target["internal_notes"], created_at: target["created_at"],
        allow_ship: target["allow_ship"], allow_shop: target["allow_shop"],
        legal_first_name: is_admin_user ? (target["legal_first_name"].presence || target["first_name"]) : nil,
        legal_last_name: is_admin_user ? target["legal_last_name"] : nil,
        phone: is_admin_user ? target["phone"] : nil,
        address_line1: is_admin_user ? target["address_line1"] : nil,
        address_line2: is_admin_user ? target["address_line2"] : nil,
        address_city: is_admin_user ? target["address_city"] : nil,
        address_state: is_admin_user ? target["address_state"] : nil,
        address_postal_code: is_admin_user ? target["address_postal_code"] : nil,
        address_country: is_admin_user ? target["address_country"] : nil
      },
      hackatime_suspected: ht_suspected,
      hackatime_banned: ht_banned,
      hackatime_trust_level: ht_trust,
      hackatime_user_id: ht_user_id,
      projects: projects,
      stats: stats,
      retained_shop: retained_shop,
      raffle: is_admin_user ? RaffleService.admin_summary(target_id) : nil,
      orders: (is_admin_user ? all_orders : []).map do |o|
        {
          id: o["id"].to_i, item_name: o["item_name"], item_image: o["item_image"],
          quantity: o["quantity"].to_i, total_price: o["total_price"].to_i, status: o["status"],
          order_type: o["order_type"], size: o["size"], created_at: o["created_at"],
          is_fulfilled: o["is_fulfilled"] == true || o["is_fulfilled"] == "t"
        }
      end
    })
  end

  def update_role
    role = params[:role].to_s
    return render_json({ error: "Invalid role" }, status: :bad_request) unless %w[member reviewer admin creator banned].include?(role)
    return render_json({ error: "Cannot change your own role" }, status: :bad_request) if current_user.id == params[:id].to_i

    conn = ActiveRecord::Base.connection
    target = conn.select_one("SELECT id, username, role, slack_id FROM users WHERE id = #{params[:id].to_i}")
    return render_json({ error: "Not Found" }, status: :not_found) unless target
    conn.execute("UPDATE users SET role = #{conn.quote(role)}, updated_at = NOW() WHERE id = #{target['id'].to_i}")

    if target["role"] != role
      SlackService.notify_role_change(
        token: ENV["SLACK_BOT_TOKEN"],
        target_id: target["id"].to_i,
        target_username: target["username"],
        target_slack_id: target["slack_id"],
        old_role: target["role"],
        new_role: role,
        changed_by_username: current_user.username,
        changed_by_slack_id: current_user.slack_id
      )
    end

    render_json({ success: true })
  end

  def update_deadline_overrides
    changes = %i[allow_ship allow_shop].each_with_object({}) do |column, memo|
      key = camelize_key(column.to_s)
      memo[column] = ActiveModel::Type::Boolean.new.cast(params[key]) == true if params.key?(key)
    end
    return render_json({ error: "Nothing to change" }, status: :bad_request) if changes.empty?

    target = User.find_by(id: params[:id].to_i)
    return render_json({ error: "Not Found" }, status: :not_found) unless target

    target.update!(changes)
    render_json({ allow_ship: target.allow_ship, allow_shop: target.allow_shop })
  end

  def update_notes
    notes = params[:internalNotes].to_s
    return render_json({ error: "Note is too long or it's malformed!" }, status: :bad_request) if notes.length > 2500

    conn = ActiveRecord::Base.connection
    updated = conn.select_one("UPDATE users SET internal_notes = #{conn.quote(notes)}, updated_at = NOW() WHERE id = #{params[:id].to_i} RETURNING id")
    return render_json({ error: "Not Found" }, status: :not_found) unless updated
    render_json({ success: true })
  end

  def projects_index
    page = [params[:page].to_i, 1].max
    limit = [[params[:limit].to_i.nonzero? || 20, 100].min, 1].max
    offset = (page - 1) * limit
    search = params[:search].to_s.strip
    status = params[:status].to_s.strip

    conn = ActiveRecord::Base.connection
    conditions = ["(p.deleted = 0 OR p.deleted IS NULL)"]
    if search.present?
      if search.match?(/\A\d+\z/)
        conditions << "(p.id = #{search.to_i} OR p.name ILIKE #{conn.quote('%' + search + '%')} OR u.username ILIKE #{conn.quote('%' + search + '%')})"
      else
        conditions << "(p.name ILIKE #{conn.quote('%' + search + '%')} OR u.username ILIKE #{conn.quote('%' + search + '%')})"
      end
    end
    conditions << "p.status = #{conn.quote(status)}" if status.present?
    where = conditions.join(" AND ")

    rows = conn.select_all(<<~SQL).to_a
      SELECT p.id, p.name, p.status, p.tier, p.tier_override, p.hours, p.hours_override,
             p.scraps_awarded, p.views, p.created_at, p.updated_at, p.user_id,
             u.username, u.avatar
      FROM projects p
      INNER JOIN users u ON u.id = p.user_id
      WHERE #{where}
      ORDER BY p.updated_at DESC
      LIMIT #{limit} OFFSET #{offset}
    SQL
    total = conn.select_one("SELECT COUNT(*) AS cnt FROM projects p INNER JOIN users u ON u.id = p.user_id WHERE #{where}")["cnt"].to_i

    data = rows.map do |p|
      {
        id: p["id"].to_i,
        name: p["name"],
        status: p["status"],
        tier: (p["tier_override"] || p["tier"]).to_i,
        hours: (p["hours_override"] || p["hours"]).to_f,
        scraps_awarded: p["scraps_awarded"].to_i,
        views: p["views"].to_i,
        created_at: p["created_at"],
        updated_at: p["updated_at"],
        user_id: p["user_id"].to_i,
        username: p["username"],
        avatar: p["avatar"]
      }
    end

    render_json({ data: data, pagination: { page: page, limit: limit, total: total, total_pages: (total.to_f / limit).ceil } })
  end

  def update_project_notes
    notes = params[:internalNotes].to_s
    return render_json({ error: "Note is too long or it's malformed!" }, status: :bad_request) if notes.length > 2500

    conn = ActiveRecord::Base.connection
    updated = conn.select_one("UPDATE projects SET internal_notes = #{conn.quote(notes)}, updated_at = NOW() WHERE id = #{params[:id].to_i} RETURNING id")
    return render_json({ error: "Not Found" }, status: :not_found) unless updated
    render_json({ success: true })
  end

  def fetch_user_address
    user = User.find_by(id: params[:id].to_i)
    return render_json({ error: "User not found" }, status: :not_found) unless user

    result = AccountAddressService.resync!(user)
    return render_json({ error: "Couldn't reach Hack Club Auth for this user. They need to log in again." }, status: :unprocessable_entity) if result == :reauth_required

    row = AccountAddressService.user_row(ActiveRecord::Base.connection, user.id)
    render_json({ address: AccountAddressService.shipping_hash(row), complete: !AccountAddressService.missing?(row) })
  end

  def resync_user_orders
    user = User.find_by(id: params[:id].to_i)
    return render_json({ error: "User not found" }, status: :not_found) unless user

    result = AccountAddressService.resync!(user)
    return render_json({ error: "Couldn't reach Hack Club Auth for this user. They need to log in again." }, status: :unprocessable_entity) if result == :reauth_required

    conn = ActiveRecord::Base.connection
    account = AccountAddressService.user_row(conn, user.id)
    return render_json({ error: "Their Hack Club Auth account is missing a name, address or phone." }, status: :unprocessable_entity) if AccountAddressService.missing?(account)

    address = conn.quote(AccountAddressService.shipping_json(account))
    phone = conn.quote(account["phone"])
    updated = conn.select_all(<<~SQL).to_a
      UPDATE shop_orders SET shipping_address = #{address}, phone = #{phone}, updated_at = NOW()
      WHERE user_id = #{user.id} AND is_fulfilled IS NOT TRUE
        AND status NOT IN ('cancelled', 'deleted', 'unclaimed')
        AND (shipping_address IS DISTINCT FROM #{address} OR phone IS DISTINCT FROM #{phone})
      RETURNING id
    SQL
    render_json({ updated: updated.size })
  end

  def user_bonuses
    rows = ActiveRecord::Base.connection.select_all(<<~SQL).to_a
      SELECT ub.id, ub.amount, ub.reason, ub.given_by, u.username AS given_by_username, ub.created_at
      FROM user_bonuses ub
      LEFT JOIN users u ON u.id = ub.given_by
      WHERE ub.user_id = #{params[:id].to_i}
      ORDER BY ub.created_at DESC
    SQL
    render_json(rows.map { |b| { id: b["id"].to_i, amount: b["amount"].to_i, reason: b["reason"], given_by: b["given_by"]&.to_i, given_by_username: b["given_by_username"], created_at: b["created_at"] } })
  end

  def delete_bonus
    bonus_id = params[:id].to_i
    conn = ActiveRecord::Base.connection
    bonus = conn.select_one("SELECT id FROM user_bonuses WHERE id = #{bonus_id}")
    return render_json({ error: "Bonus not found" }, status: :not_found) unless bonus
    conn.execute("DELETE FROM user_bonuses WHERE id = #{bonus_id}")
    render_json({ success: true })
  end

  def reviews
    page = [params[:page].to_i, 1].max
    limit = [[params[:limit].to_i.nonzero? || 20, 100].min, 1].max
    offset = (page - 1) * limit
    sort = params[:sort] == "newest" ? "updated_at DESC" : "updated_at ASC"

    conn = ActiveRecord::Base.connection
    rows = conn.select_all("SELECT * FROM projects WHERE status = 'waiting_for_review' ORDER BY #{sort} LIMIT #{limit} OFFSET #{offset}").to_a
    total = conn.select_one("SELECT COUNT(*) AS cnt FROM projects WHERE status = 'waiting_for_review'")["cnt"].to_i

    data = rows.map do |p|
      eff = EffectiveHoursService.compute_for_project(p)
      p.merge("effective_hours" => eff[:effective_hours], "deducted_hours" => eff[:deducted_hours])
    end

    render_json({ data: data, pagination: { page: page, limit: limit, total: total, total_pages: (total.to_f / limit).ceil } })
  end

  def show_review
    conn = ActiveRecord::Base.connection
    project = conn.select_one("SELECT * FROM projects WHERE id = #{params[:id].to_i}")
    return render_json({ error: "Project not found!" }, status: :not_found) unless project

    project_user = conn.select_one("SELECT id, username, email, slack_id, avatar, internal_notes FROM users WHERE id = #{project['user_id'].to_i}")
    reviews_rows = conn.select_all("SELECT * FROM reviews WHERE project_id = #{params[:id].to_i}").to_a

    reviewer_ids = reviews_rows.map { |r| r["reviewer_id"].to_i }.uniq
    reviewers = {}
    conn.select_all("SELECT id, username, avatar FROM users WHERE id IN (#{reviewer_ids.join(',')})").each { |u| reviewers[u["id"].to_i] = u } if reviewer_ids.any?

    ht_user_id = nil
    ht_suspected = false
    ht_banned = false
    ht_trust = nil
    if project_user&.dig("email")
      begin
        ht = HackatimeService.get_user(project_user["email"], project_user["slack_id"])
        if ht
          ht_user_id = ht[:user_id]
          ht_suspected = ht[:suspected] || false
          ht_banned = ht[:banned] || false
          ht_trust = hackatime_trust_level(ht)
        end
      rescue StandardError; end
    end
    ht_user_id ||= conn.select_value("SELECT hackatime_user_id FROM users WHERE id = #{project['user_id'].to_i}")&.to_i
    ht_user_id ||= HackatimeService.parse_hackatime_projects(project["hackatime_project"]).filter_map { |e| e[:hackatime_user_id] }.first

    ysws_dupes =search_unified_airtable(project["github_url"], project["playable_url"]) rescue []

    is_admin_user = %w[admin creator].include?(current_user.role)
    masked_project = (!is_admin_user && project["status"] == "pending_admin_approval") ? project.merge("status" => "waiting_for_review") : project
    # Show the bare Hackatime project name(s) in the review UI, not the stored "<id>:name" form.
    masked_project = masked_project.merge("hackatime_project" => HackatimeService.strip_hackatime_ids(masked_project["hackatime_project"]))
    visible_reviews = (!is_admin_user && project["status"] == "pending_admin_approval") ? reviews_rows.reject { |r| r["action"] == "approved" } : reviews_rows

    eff = EffectiveHoursService.compute_for_project(project)

    previous_ship = nil
    if project["scraps_awarded"].to_i > 0
      last_approved = reviews_rows.select { |r| r["action"] == "approved" }.max_by { |r| r["created_at"].to_s }
      approved_hours = (project["hours_override"] || project["hours"]).to_f
      logged_then = last_approved&.dig("logged_hours")&.to_f
      previous_ship = {
        approved_at: last_approved&.dig("created_at"),
        reviewer_name: last_approved && reviewers[last_approved["reviewer_id"].to_i]&.dig("username"),
        reviewer_score: last_approved&.dig("reviewer_score")&.to_f,
        feedback: last_approved&.dig("feedback_for_author"),
        internal_note: last_approved&.dig("internal_justification"),
        approved_hours: approved_hours,
        scraps_awarded: project["scraps_awarded"].to_i,
        logged_hours_then: logged_then,
        logged_hours_now: project["hours"].to_f,
        new_hours: logged_then ? (project["hours"].to_f - logged_then).round(2) : nil
      }
    end

    # Per-Hackatime-project hour breakdown for the project(s) attached to this submission.
    ht_breakdown = []
    if ht_user_id && project["hackatime_project"].present?
      begin
        target_names = HackatimeService.project_names(project["hackatime_project"])
        by_name = (HackatimeService.fetch_user_projects(ht_user_id) || [])
          .group_by { |p| HackatimeService.strip_entry_id(p["name"]) }
        ht_breakdown = target_names.map do |name|
          secs = (by_name[name] || []).sum { |p| p["total_duration"].to_f }
          categories = (by_name[name] || []).map { |p| HackatimeService.fetch_category_seconds(ht_user_id, p["name"]) }
          ai_secs = categories.any?(&:nil?) ? nil : categories.sum { |c| c.sum { |category, s| HackatimeService.ai_category?(category) ? s : 0 } }
          { name: name, hours: (secs / 3600.0 * 100).round / 100.0, found: by_name.key?(name),
            ai_hours: ai_secs && (ai_secs / 3600.0 * 100).round / 100.0 }
        end
      rescue StandardError
        ht_breakdown = []
      end
    end

    render_json({
      project: masked_project,
      hackatime_user_id: ht_user_id,
      hackatime_suspected: ht_suspected,
      hackatime_banned: ht_banned,
      hackatime_trust_level: ht_trust,
      hackatime_projects: ht_breakdown,
      project_internal_notes: project["internal_notes"],
      ysws_duplicates: ysws_dupes,
      user: project_user ? { id: project_user["id"].to_i, username: project_user["username"], email: is_admin_user ? project_user["email"] : nil, avatar: project_user["avatar"], internal_notes: project_user["internal_notes"] } : nil,
      reviews: visible_reviews.map { |r| r.merge("reviewer_name" => reviewers[r["reviewer_id"].to_i]&.dig("username"), "reviewer_avatar" => reviewers[r["reviewer_id"].to_i]&.dig("avatar")) },
      effective_hours: eff[:effective_hours],
      deducted_hours: eff[:deducted_hours],
      previous_ship: previous_ship
    })
  end

  def submit_review
    # NB: not params[:action] | Rails' routing reserves :action for the controller method name.
    action = params[:decision].presence.to_s
    feedback = params[:feedbackForAuthor].to_s.strip
    rejection_reason = params[:rejectionReason].to_s.strip
    # The reviewer-confirmed hours to grant on (the "hours to approve" field).
    approved_hours = params[:hoursOverride]&.to_f
    reviewer_score = params[:reviewerScore]&.to_f
    user_notes = params[:userInternalNotes]
    project_notes = params[:projectInternalNotes]
    reship_flag = params.key?(:isReship) ? ActiveModel::Type::Boolean.new.cast(params[:isReship]) : nil

    return render_json({ error: "Invalid action" }) unless %w[approved denied permanently_rejected].include?(action)
    return render_json({ error: "Feedback for author is required" }) if feedback.blank? && action != "permanently_rejected"
    return render_json({ error: "Reason shown to user is required for permanent rejection" }) if action == "permanently_rejected" && rejection_reason.blank?
    return render_json({ error: "Reviewer score is required (1-3)" }) if action == "approved" && (reviewer_score.nil? || reviewer_score < 1 || reviewer_score > 3)

    project_id = params[:id].to_i
    conn = ActiveRecord::Base.connection
    project = conn.select_one("SELECT * FROM projects WHERE id = #{project_id}")
    return render_json({ error: "Project not found" }, status: :not_found) unless project
    return render_json({ error: "Approved hours cannot be negative" }) if approved_hours && approved_hours < 0
    return render_json({ error: "Cannot review a deleted project" }) if project["deleted"].to_i == 1
    return render_json({ error: "Project is not marked for review" }) unless project["status"] == "waiting_for_review"

    allow_duplicate_code_url = ActiveModel::Type::Boolean.new.cast(params[:allowDuplicateCodeUrl])
    if action == "approved" && project["github_url"].present? && !allow_duplicate_code_url
      dupes = conn.select_all(<<~SQL).to_a
        SELECT p.id, p.name, u.username
        FROM projects p
        INNER JOIN users u ON u.id = p.user_id
        WHERE p.github_url = #{conn.quote(project['github_url'])}
          AND p.status = 'shipped'
          AND (p.deleted = 0 OR p.deleted IS NULL)
          AND p.user_id != #{project['user_id'].to_i}
        ORDER BY p.id
      SQL
      if dupes.any?
        return render_json({
          error: "A shipped project with this Code URL already exists (from another user).",
          duplicate_code_url: true,
          duplicate_projects: dupes.map { |d| { id: d["id"].to_i, name: d["name"], username: d["username"] } }
        })
      end
    end

    conn.execute(<<~SQL)
      INSERT INTO reviews (project_id, reviewer_id, action, feedback_for_author, internal_justification, reviewer_score, logged_hours, created_at)
      VALUES (#{project_id}, #{current_user.id}, #{conn.quote(action)}, #{conn.quote(feedback)}, #{conn.quote(params[:internalJustification].to_s.presence)}, #{action == "approved" ? reviewer_score : "NULL"}, #{project["hours"].to_f}, NOW())
    SQL

    can_ship = true
    new_status = case action
    when "approved" then "shipped"
    when "denied" then "in_progress"
    when "permanently_rejected" then "permanently_rejected"
    end

    set_parts = ["status = '#{new_status}'", "updated_at = NOW()"]
    set_parts << "is_reship = #{reship_flag ? 'true' : 'false'}" unless reship_flag.nil?

    grant_hours =
      if approved_hours
        approved_hours
      else
        EffectiveHoursService.compute_for_project(project)[:effective_hours]
      end
    set_parts << "hours_override = #{grant_hours}" if action == "approved" && approved_hours

    scraps_awarded = 0
    if action == "approved" && can_ship
      new_scraps = ScrapsService.calculate_scraps_from_score(grant_hours, reviewer_score)
      previously_shipped = conn.select_one("SELECT 1 FROM project_activity WHERE project_id = #{project_id} AND action = 'project_shipped' LIMIT 1")
      previous_scraps = previously_shipped ? [project["scraps_awarded"].to_i, project["scraps_paid_amount"].to_i].max : 0
      final_scraps = [new_scraps, previous_scraps].max
      scraps_awarded = final_scraps - previous_scraps
      set_parts << "scraps_awarded = #{final_scraps}"
      set_parts << "scraps_paid_at = NOW()"
      set_parts << "scraps_paid_amount = #{final_scraps}"
    end

    conn.execute("UPDATE projects SET #{set_parts.join(', ')} WHERE id = #{project_id}")

    if action == "approved" && can_ship
      previously_shipped = conn.select_one("SELECT 1 FROM project_activity WHERE project_id = #{project_id} AND action = 'project_shipped' LIMIT 1")
      if scraps_awarded > 0
        conn.execute("INSERT INTO project_activity (user_id, project_id, action, created_at) VALUES (#{project['user_id'].to_i}, #{project_id}, #{conn.quote(previously_shipped ? "earned #{scraps_awarded} additional scraps (update)" : "earned #{scraps_awarded} scraps")}, NOW())")
      end
      PayoutRollService.open_for_approval(conn, project_id: project_id, user_id: project["user_id"].to_i, base_scraps: scraps_awarded)
      conn.execute("INSERT INTO project_activity (user_id, project_id, action, created_at) VALUES (#{project['user_id'].to_i}, #{project_id}, '#{previously_shipped ? 'project_updated' : 'project_shipped'}', NOW())")
      AirtableSyncJob.perform_later(project_id) rescue nil
    end

    if user_notes.present? && user_notes.length <= 2500
      conn.execute("UPDATE users SET internal_notes = #{conn.quote(user_notes)}, updated_at = NOW() WHERE id = #{project['user_id'].to_i}")
    end

    unless project_notes.nil?
      pn = project_notes.to_s
      conn.execute("UPDATE projects SET internal_notes = #{conn.quote(pn)}, updated_at = NOW() WHERE id = #{project_id}") if pn.length <= 2500
    end

    if ENV["SLACK_BOT_TOKEN"].present?
      author = conn.select_one("SELECT slack_id FROM users WHERE id = #{project['user_id'].to_i}")
      if author&.dig("slack_id")
        admin_slack_ids = []
        if action == "permanently_rejected"
          admin_slack_ids = conn.select_all("SELECT slack_id FROM users WHERE role IN ('admin','creator')").map { |r| r["slack_id"] }.compact
        end
        SlackService.notify_project_review(
          user_slack_id: author["slack_id"],
          project_name: project["name"],
          project_id: project_id,
          action: action,
          feedback_for_author: action == "permanently_rejected" ? nil : feedback,
          rejection_reason: rejection_reason.presence,
          reviewer_slack_id: current_user.slack_id,
          admin_slack_ids: admin_slack_ids,
          scraps_awarded: scraps_awarded,
          frontend_url: ENV.fetch("FRONTEND_URL") { "http://localhost:5173" },
          token: ENV["SLACK_BOT_TOKEN"]
        ) rescue nil
      end
    end

    render_json({ success: true })
  end

  def orders_needs_info_count
    conn = ActiveRecord::Base.connection
    rows = conn.select_all(<<~SQL).to_a
      SELECT shipping_address FROM shop_orders
      WHERE order_type IN ('purchase', 'luck_win', 'referral_reward') AND is_fulfilled = false
        AND status NOT IN ('cancelled', 'deleted')
    SQL

    count = rows.count do |r|
      addr = r["shipping_address"] ? (JSON.parse(r["shipping_address"]) rescue nil) : nil
      addr.nil? || addr["firstName"].blank? || addr["lastName"].blank? ||
        addr["address1"].blank? || addr["phone"].blank?
    end

    render_json({ count: count })
  end

  def orders
    conn = ActiveRecord::Base.connection
    status_filter = params[:status].to_s.presence
    where = status_filter ? "WHERE so.status = #{conn.quote(status_filter)}" : ""

    rows = conn.select_all(<<~SQL).to_a
      SELECT so.id, so.quantity, so.price_per_item, so.total_price, so.status, so.order_type,
             so.notes, so.internal_notes, so.later_reason, so.user_note, so.tracking_number, so.is_fulfilled, so.shipping_address, so.phone, so.created_at, so.size,
             so.fulfilled_at, so.fulfilled_by_id, fu.username AS fulfilled_by_username,
             si.id AS item_id, si.name AS item_name, si.image AS item_image,
             u.id AS user_id, u.username, u.avatar AS user_avatar, u.slack_id, u.email AS user_email, u.hackatime_banned,
             u.first_name AS acct_first_name, u.legal_first_name AS acct_legal_first_name, u.legal_last_name AS acct_legal_last_name,
             u.phone AS acct_phone, u.address_line1 AS acct_address_line1, u.address_line2 AS acct_address_line2,
             u.address_city AS acct_address_city, u.address_state AS acct_address_state,
             u.address_postal_code AS acct_address_postal_code, u.address_country AS acct_address_country
      FROM shop_orders so
      INNER JOIN shop_items si ON si.id = so.shop_item_id
      INNER JOIN users u ON u.id = so.user_id
      LEFT JOIN users fu ON fu.id = so.fulfilled_by_id
      #{where}
      ORDER BY so.created_at DESC
    SQL
    rows = rows.reject { |r| r["status"] == "unclaimed" } unless status_filter == "unclaimed"

    render_json(rows.map { |r|
      { id: r["id"].to_i, quantity: r["quantity"].to_i, price_per_item: r["price_per_item"].to_i, total_price: r["total_price"].to_i, status: r["status"], order_type: r["order_type"], size: r["size"], notes: r["notes"], internal_notes: r["internal_notes"], later_reason: r["later_reason"], user_note: r["user_note"], tracking_number: r["tracking_number"], is_fulfilled: r["is_fulfilled"], fulfilled_at: r["fulfilled_at"], fulfilled_by_id: r["fulfilled_by_id"]&.to_i, fulfilled_by_username: r["fulfilled_by_username"], shipping_address: r["shipping_address"], phone: r["phone"], created_at: r["created_at"], item_id: r["item_id"].to_i, item_name: r["item_name"], item_image: r["item_image"], user_id: r["user_id"].to_i, username: r["username"], user_avatar: r["user_avatar"], slack_id: r["slack_id"], email: r["user_email"], hackatime_banned: r["hackatime_banned"],
        current_address: AccountAddressService.shipping_hash(r.select { |k, _| k.start_with?("acct_") }.transform_keys { |k| k.delete_prefix("acct_") }) }
    })
  end

  def show_order
    conn = ActiveRecord::Base.connection
    r = conn.select_one(<<~SQL)
      SELECT so.id, so.quantity, so.price_per_item, so.total_price, so.status, so.order_type,
             so.notes, so.internal_notes, so.later_reason, so.user_note, so.tracking_number, so.is_fulfilled, so.shipping_address, so.phone, so.created_at, so.size,
             so.fulfilled_at, so.fulfilled_by_id, fu.username AS fulfilled_by_username,
             si.id AS item_id, si.name AS item_name, si.image AS item_image,
             u.id AS user_id, u.username, u.avatar AS user_avatar, u.slack_id, u.email AS user_email, u.hackatime_banned
      FROM shop_orders so
      INNER JOIN shop_items si ON si.id = so.shop_item_id
      INNER JOIN users u ON u.id = so.user_id
      LEFT JOIN users fu ON fu.id = so.fulfilled_by_id
      WHERE so.id = #{params[:id].to_i}
    SQL
    return render_json({ error: "Not found" }, status: :not_found) unless r

    other_orders = conn.select_all(<<~SQL).to_a
      SELECT so.id, so.quantity, so.total_price, so.status, so.order_type, so.size, so.is_fulfilled,
             so.tracking_number, so.shipping_address, so.created_at, so.later_reason,
             si.name AS item_name, si.image AS item_image
      FROM shop_orders so
      INNER JOIN shop_items si ON si.id = so.shop_item_id
      WHERE so.user_id = #{r['user_id'].to_i} AND so.id <> #{r['id'].to_i}
        AND so.status NOT IN ('unclaimed', 'deleted')
      ORDER BY so.is_fulfilled ASC, so.created_at DESC
    SQL

    render_json({
      other_orders: other_orders.map { |o|
        { id: o["id"].to_i, quantity: o["quantity"].to_i, total_price: o["total_price"].to_i, status: o["status"], order_type: o["order_type"], size: o["size"], is_fulfilled: o["is_fulfilled"], tracking_number: o["tracking_number"], shipping_address: o["shipping_address"], created_at: o["created_at"], item_name: o["item_name"], item_image: o["item_image"], later_reason: o["later_reason"] }
      },
      id: r["id"].to_i, quantity: r["quantity"].to_i, price_per_item: r["price_per_item"].to_i, total_price: r["total_price"].to_i,
      status: r["status"], order_type: r["order_type"], size: r["size"], notes: r["notes"], internal_notes: r["internal_notes"], later_reason: r["later_reason"], user_note: r["user_note"],
      tracking_number: r["tracking_number"], is_fulfilled: r["is_fulfilled"], fulfilled_at: r["fulfilled_at"], fulfilled_by_id: r["fulfilled_by_id"]&.to_i, fulfilled_by_username: r["fulfilled_by_username"], shipping_address: r["shipping_address"], phone: r["phone"],
      created_at: r["created_at"], item_id: r["item_id"].to_i, item_name: r["item_name"], item_image: r["item_image"],
      user_id: r["user_id"].to_i, username: r["username"], user_avatar: r["user_avatar"], slack_id: r["slack_id"], email: r["user_email"], hackatime_banned: r["hackatime_banned"],
      current_address: AccountAddressService.shipping_hash(AccountAddressService.user_row(conn, r["user_id"]))
    })
  end

  def update_order_notes
    notes = params[:internalNotes].to_s
    return render_json({ error: "Note is too long or it's malformed!" }, status: :bad_request) if notes.length > 2500

    conn = ActiveRecord::Base.connection
    updated = conn.select_one("UPDATE shop_orders SET internal_notes = #{conn.quote(notes)}, updated_at = NOW() WHERE id = #{params[:id].to_i} RETURNING id")
    return render_json({ error: "Not Found" }, status: :not_found) unless updated
    render_json({ success: true })
  end

  def update_order_later
    reason = params[:reason].to_s.strip.presence
    return render_json({ error: "Reason is too long (max 500 characters)" }, status: :bad_request) if reason && reason.length > 500

    conn = ActiveRecord::Base.connection
    updated = conn.select_one(<<~SQL)
      UPDATE shop_orders SET later_reason = #{conn.quote(reason)}, updated_at = NOW()
      WHERE id = #{params[:id].to_i} AND is_fulfilled = false AND status NOT IN ('cancelled', 'deleted')
      RETURNING later_reason
    SQL
    return render_json({ error: "Order not found, or already fulfilled or cancelled" }, status: :unprocessable_entity) unless updated
    render_json({ later_reason: updated["later_reason"] })
  end

  def update_order
    order_id = params[:id].to_i
    order_status = params[:status].to_s.presence
    valid_statuses = %w[pending processing shipped delivered cancelled deleted]
    return render_json({ error: "Invalid status" }, status: :bad_request) if order_status && !valid_statuses.include?(order_status)

    conn = ActiveRecord::Base.connection
    current_order = conn.select_one("SELECT id, status, order_type, shop_item_id, quantity, size FROM shop_orders WHERE id = #{order_id}")
    return render_json({ error: "Not found" }, status: :not_found) unless current_order

    restocks = %w[purchase luck_win].include?(current_order["order_type"]) ||
      (current_order["order_type"] == "consolation" && current_order["status"] != "unclaimed")
    if order_status
      was_inactive = %w[cancelled deleted].include?(current_order["status"])
      will_be_inactive = %w[cancelled deleted].include?(order_status)
      qty = current_order["quantity"].to_i
      iid = current_order["shop_item_id"].to_i

      if !was_inactive && will_be_inactive
        conn.execute("UPDATE shop_items SET count = count + #{qty}, updated_at = NOW() WHERE id = #{iid}") if restocks
        ShopSizeService.adjust(conn, iid, current_order["size"], qty)
      elsif was_inactive && !will_be_inactive
        conn.execute("UPDATE shop_items SET count = GREATEST(count - #{qty}, 0), updated_at = NOW() WHERE id = #{iid}") if restocks
        ShopSizeService.adjust(conn, iid, current_order["size"], -qty)
      end
    end

    set_parts = ["updated_at = NOW()"]
    set_parts << "status = #{conn.quote(order_status)}" if order_status
    set_parts << "notes = #{conn.quote(params[:notes].to_s)}" if params.key?(:notes)
    set_parts << "user_note = #{conn.quote(params[:userNote].to_s)}" if params.key?(:userNote)
    set_parts << "tracking_number = #{conn.quote(params[:trackingNumber].to_s)}" if params.key?(:trackingNumber)
    if params.key?(:isFulfilled)
      set_parts << "is_fulfilled = #{params[:isFulfilled] ? 'true' : 'false'}"
      set_parts << (params[:isFulfilled] ? "fulfilled_by_id = #{current_user.id}, fulfilled_at = NOW()" : "fulfilled_by_id = NULL, fulfilled_at = NULL")
    end

    updated = conn.select_one("UPDATE shop_orders SET #{set_parts.join(', ')} WHERE id = #{order_id} RETURNING *")
    return render_json({ error: "Not found" }, status: :not_found) unless updated

    if params[:isFulfilled] && ENV["SLACK_BOT_TOKEN"].present?
      order_user = conn.select_one("SELECT u.slack_id, si.name AS item_name FROM shop_orders so INNER JOIN users u ON u.id = so.user_id INNER JOIN shop_items si ON si.id = so.shop_item_id WHERE so.id = #{order_id}")
      if order_user&.dig("slack_id")
        SlackService.notify_order_fulfilled(user_slack_id: order_user["slack_id"], item_name: order_user["item_name"], tracking_number: updated["tracking_number"], user_note: updated["user_note"], token: ENV["SLACK_BOT_TOKEN"]) rescue nil
      end
    end

    render_json({ id: updated["id"].to_i, status: updated["status"], order_type: updated["order_type"], notes: updated["notes"], user_note: updated["user_note"], tracking_number: updated["tracking_number"], is_fulfilled: updated["is_fulfilled"], fulfilled_at: updated["fulfilled_at"], fulfilled_by_id: updated["fulfilled_by_id"]&.to_i, fulfilled_by_username: (current_user.username if updated["fulfilled_by_id"]), shipping_address: updated["shipping_address"], created_at: updated["created_at"] })
  end

  def fulfill_orders
    ids = Array(params[:orderIds]).map(&:to_i).select(&:positive?).uniq
    return render_json({ error: "No orders given" }, status: :bad_request) if ids.empty?
    return render_json({ error: "Too many orders (max 50)" }, status: :bad_request) if ids.size > 50

    tracking = params[:trackingNumber].to_s.strip.presence
    message = params[:userNote].to_s.strip.presence
    return render_json({ error: "Message is too long (max 1500 characters)" }, status: :bad_request) if message && message.length > 1500

    conn = ActiveRecord::Base.connection
    rows = nil
    main = nil
    error = nil

    ActiveRecord::Base.transaction do
      rows = conn.select_all(<<~SQL).to_a
        SELECT so.id, so.user_id, so.status, so.is_fulfilled, so.user_note, si.name AS item_name, so.size, so.quantity
        FROM shop_orders so INNER JOIN shop_items si ON si.id = so.shop_item_id
        WHERE so.id IN (#{ids.join(',')}) ORDER BY so.id FOR UPDATE OF so
      SQL
      error = if rows.size != ids.size then "Some orders were not found"
      elsif rows.map { |r| r["user_id"] }.uniq.size > 1 then "Orders belong to different users"
      elsif (bad = rows.find { |r| ActiveModel::Type::Boolean.new.cast(r["is_fulfilled"]) || %w[cancelled deleted].include?(r["status"]) }) then "Order ##{bad['id']} is already fulfilled or cancelled"
      end
      raise ActiveRecord::Rollback if error

      tracking_sql = tracking ? ", tracking_number = #{conn.quote(tracking)}" : ""
      conn.execute("UPDATE shop_orders SET is_fulfilled = true, fulfilled_by_id = #{current_user.id}, fulfilled_at = NOW(), updated_at = NOW()#{tracking_sql} WHERE id IN (#{ids.join(',')})")
      main = rows.find { |r| r["id"].to_i == params[:mainOrderId].to_i } || rows.first
      conn.execute("UPDATE shop_orders SET user_note = #{conn.quote(message.to_s)} WHERE id = #{main['id'].to_i}") if message || (params.key?(:userNote) && main["id"].to_i == params[:mainOrderId].to_i)
    end
    return render_json({ error: error }, status: :unprocessable_entity) if error

    dm_sent = false
    if ENV["SLACK_BOT_TOKEN"].present?
      slack_id = conn.select_value("SELECT slack_id FROM users WHERE id = #{rows.first['user_id'].to_i}")
      names = rows.group_by { |r| [r["item_name"], r["size"].presence] }.map do |(name, size), group|
        total = group.sum { |r| r["quantity"].to_i }
        [name, size && "(#{size})", total > 1 ? "x#{total}" : nil].compact.join(" ")
      end
      dm_sent = SlackService.notify_orders_fulfilled(user_slack_id: slack_id, item_names: names, tracking_number: tracking, user_note: params.key?(:userNote) ? message : main["user_note"], token: ENV["SLACK_BOT_TOKEN"])
    end

    render_json({ fulfilled_ids: ids, tracking_number: tracking, fulfilled_by_username: current_user.username, dm_sent: dm_sent })
  end

  def delete_order
    order_id = params[:id].to_i
    reason = params[:reason].to_s.strip
    return render_json({ error: "Provide a short reason (min 3 chars)" }, status: :bad_request) if reason.length < 3

    conn = ActiveRecord::Base.connection
    order = conn.select_one("SELECT so.*, si.name AS item_name FROM shop_orders so INNER JOIN shop_items si ON si.id = so.shop_item_id WHERE so.id = #{order_id}")
    return render_json({ error: "Order not found" }, status: :not_found) unless order

    already = conn.select_one("SELECT 1 FROM admin_deleted_orders WHERE original_order_id = #{order_id} AND restored = false LIMIT 1") rescue nil
    return render_json({ error: "Order already archived" }, status: :conflict) if already

    refinery_orders = conn.select_all("SELECT * FROM refinery_orders WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}").to_a
    refinery_history = conn.select_all("SELECT * FROM refinery_spending_history WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}").to_a
    rolls = conn.select_all("SELECT * FROM shop_rolls WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}").to_a
    penalties = conn.select_all("SELECT * FROM shop_penalties WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}").to_a

    payload = { order: order, refineryOrders: refinery_orders, refineryHistory: refinery_history, shopRolls: rolls, shopPenalties: penalties }.to_json

    ActiveRecord::Base.transaction do
      conn.execute(<<~SQL)
        INSERT INTO admin_deleted_orders (original_order_id, user_id, shop_item_id, quantity, price_per_item, total_price, status, order_type, shipping_address, phone, item_name, created_at, deleted_payload, deleted_by, deleted_at, reason)
        VALUES (#{order_id}, #{order['user_id'].to_i}, #{order['shop_item_id'].to_i}, #{order['quantity'].to_i}, #{order['price_per_item'].to_i}, #{order['total_price'].to_i}, #{conn.quote(order['status'])}, #{conn.quote(order['order_type'])}, #{conn.quote(order['shipping_address'])}, #{conn.quote(order['phone'])}, #{conn.quote(order['item_name'])}, #{conn.quote(order['created_at'].to_s)}, #{conn.quote(payload)}::jsonb, #{current_user.id}, NOW(), #{conn.quote(reason)})
      SQL

      conn.execute("DELETE FROM refinery_spending_history WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}")
      conn.execute("DELETE FROM refinery_orders WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}")
      conn.execute("DELETE FROM shop_rolls WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}")

      if order["order_type"] == "luck_win"
        penalty = conn.select_one("SELECT probability_multiplier FROM shop_penalties WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}")
        if penalty
          restored = [100, penalty["probability_multiplier"].to_f * 2].min
          if restored >= 100
            conn.execute("DELETE FROM shop_penalties WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}")
          else
            conn.execute("UPDATE shop_penalties SET probability_multiplier = #{restored}, updated_at = NOW() WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}")
          end
        end
      else
        conn.execute("DELETE FROM shop_penalties WHERE user_id = #{order['user_id'].to_i} AND shop_item_id = #{order['shop_item_id'].to_i}")
      end

      conn.execute("DELETE FROM shop_orders WHERE id = #{order_id}")

      not_inactive = !%w[cancelled deleted].include?(order["status"])
      if not_inactive && %w[purchase luck_win].include?(order["order_type"])
        qty = order["quantity"].to_i
        conn.execute("UPDATE shop_items SET count = count + #{qty}, updated_at = NOW() WHERE id = #{order['shop_item_id'].to_i}")
      end
      ShopSizeService.adjust(conn, order["shop_item_id"], order["size"], order["quantity"].to_i) if not_inactive
    end

    render_json({ success: true })
  rescue StandardError => e
    render_json({ error: "Failed to delete order: #{e.message}" }, status: :internal_server_error)
  end

  def undo_order_preview
    conn = ActiveRecord::Base.connection
    order = conn.select_one("SELECT * FROM shop_orders WHERE id = #{params[:id].to_i}")
    return render_json({ error: "Order not found" }, status: :not_found) unless order

    plan = undo_order_plan(conn, order)
    return render_json({ error: plan[:error] }, status: :unprocessable_entity) if plan[:error]

    render_json({ roll_refund: plan[:roll_refund], upgrade_refund: plan[:upgrade_refund], total_refund: plan[:roll_refund] + plan[:upgrade_refund], restock: plan[:restock] })
  end

  def undo_order
    order_id = params[:id].to_i
    message = params[:message].to_s.strip.presence
    conn = ActiveRecord::Base.connection

    result = nil
    ActiveRecord::Base.transaction do
      result = perform_undo_order(conn, order_id, message: message)
      raise ActiveRecord::Rollback if result[:error]
    end

    return render_json({ error: result[:error] }, status: :unprocessable_entity) if result[:error]

    dm_sent = false
    if result[:slack_id].present? && ENV["SLACK_BOT_TOKEN"].present?
      dm_sent = SlackService.notify_order_undone(
        token: ENV["SLACK_BOT_TOKEN"],
        user_slack_id: result[:slack_id],
        item_name: result[:item_name],
        refund: result[:total_refund],
        message: message
      )
    end

    render_json({ success: true, total_refund: result[:total_refund], dm_sent: dm_sent })
  rescue ActiveRecord::RecordNotFound
    render_json({ error: "Order not found" }, status: :not_found)
  rescue StandardError => e
    render_json({ error: "Failed to undo order: #{e.message}" }, status: :internal_server_error)
  end

  def reject_all_orders
    internal_reason = params[:internalReason].to_s.strip
    user_reason = params[:userReason].to_s.strip
    return render_json({ error: "Internal reason is required" }, status: :bad_request) if internal_reason.length < 3
    return render_json({ error: "Reason to user is required" }, status: :bad_request) if user_reason.length < 3
    return render_json({ error: "Reasons are too long (max 1000 characters)" }, status: :bad_request) if internal_reason.length > 1000 || user_reason.length > 1000

    conn = ActiveRecord::Base.connection
    target = conn.select_one("SELECT id, slack_id FROM users WHERE id = #{params[:id].to_i}")
    return render_json({ error: "User not found" }, status: :not_found) unless target

    refund = params.key?(:refund) ? ActiveModel::Type::Boolean.new.cast(params[:refund]) : true
    label = refund ? "rejected (reject all)" : "rejected (reject all, no refund)"
    rejected = []
    skipped = []
    clawback = 0
    ActiveRecord::Base.transaction do
      orders = conn.select_rows(<<~SQL).map { |id, type| [id.to_i, type] }
        SELECT id, order_type FROM shop_orders
        WHERE user_id = #{target['id'].to_i} AND is_fulfilled = false
          AND status NOT IN ('cancelled', 'deleted')
        ORDER BY created_at DESC
      SQL
      orders.each do |oid, type|
        r = if type == "consolation"
          perform_cancel_consolation(conn, oid, message: internal_reason, action_label: "rejected (reject all, no refund)")
        else
          perform_undo_order(conn, oid, message: internal_reason, action_label: label)
        end
        if r[:error]
          skipped << { id: oid, error: r[:error] }
          next
        end
        kept = type == "consolation" || !refund
        clawback += r[:total_refund] if kept
        rejected << { id: oid, item_name: r[:item_name], refund: kept ? 0 : r[:total_refund] }
      end

      if clawback > 0
        conn.execute(<<~SQL)
          INSERT INTO user_bonuses (user_id, amount, reason, given_by, created_at)
          VALUES (#{target['id'].to_i}, #{-clawback}, #{conn.quote("reject all orders, scraps not refunded: #{internal_reason}"[0, 500])}, #{current_user.id}, NOW())
        SQL
      end
    end

    total_refund = rejected.sum { |r| r[:refund] }
    dm_sent = false
    if rejected.any? && ENV["SLACK_BOT_TOKEN"].present?
      dm_sent = SlackService.notify_orders_rejected(
        token: ENV["SLACK_BOT_TOKEN"],
        user_slack_id: target["slack_id"],
        item_names: rejected.map { |r| r[:item_name] },
        refund: total_refund,
        message: user_reason
      )
    end

    render_json({ success: true, rejected: rejected, skipped: skipped, total_refund: total_refund, withheld: clawback, dm_sent: dm_sent })
  rescue StandardError => e
    render_json({ error: "Failed to reject orders: #{e.message}" }, status: :internal_server_error)
  end

  def adjust_balance
    amount = params[:amount].to_i
    internal_reason = params[:internalReason].to_s.strip
    user_reason = params[:userReason].to_s.strip
    return render_json({ error: "Amount must be a non-zero integer" }, status: :bad_request) if amount == 0
    return render_json({ error: "Internal reason is required" }, status: :bad_request) if internal_reason.length < 3
    return render_json({ error: "Reason to user is required" }, status: :bad_request) if user_reason.length < 3
    return render_json({ error: "Internal reason is too long (max 500 characters)" }, status: :bad_request) if internal_reason.length > 500
    return render_json({ error: "Reason to user is too long (max 1000 characters)" }, status: :bad_request) if user_reason.length > 1000

    conn = ActiveRecord::Base.connection
    target = conn.select_one("SELECT id, slack_id FROM users WHERE id = #{params[:id].to_i}")
    return render_json({ error: "User not found" }, status: :not_found) unless target

    bonus = conn.select_one(<<~SQL)
      INSERT INTO user_bonuses (user_id, amount, reason, given_by, created_at)
      VALUES (#{target['id'].to_i}, #{amount}, #{conn.quote(internal_reason)}, #{current_user.id}, NOW())
      RETURNING *
    SQL

    new_balance = ScrapsService.get_user_scraps_balance(target["id"].to_i)[:balance]
    dm_sent = false
    if ENV["SLACK_BOT_TOKEN"].present?
      dm_sent = SlackService.notify_balance_adjusted(
        token: ENV["SLACK_BOT_TOKEN"],
        user_slack_id: target["slack_id"],
        amount: amount,
        new_balance: new_balance,
        message: user_reason
      )
    end

    render_json({ success: true, id: bonus["id"].to_i, amount: amount, new_balance: new_balance, dm_sent: dm_sent })
  end

  def restore_order
    original_order_id = params[:id].to_i
    conn = ActiveRecord::Base.connection
    archived = conn.select_one("SELECT * FROM admin_deleted_orders WHERE original_order_id = #{original_order_id} AND restored = false LIMIT 1")
    return render_json({ error: "Archived order not found or already restored" }, status: :not_found) unless archived

    payload = archived["deleted_payload"]
    parsed = payload.is_a?(String) ? JSON.parse(payload) : payload
    order_payload = parsed["order"]
    return render_json({ error: "Archived order payload missing" }, status: :unprocessable_entity) unless order_payload

    ActiveRecord::Base.transaction do
      existing = conn.select_one("SELECT 1 FROM shop_orders WHERE id = #{order_payload['id']} LIMIT 1")
      raise "Active order with that id already exists" if existing

      conn.execute(<<~SQL)
        INSERT INTO shop_orders (size, id, user_id, shop_item_id, quantity, price_per_item, total_price, status, order_type, shipping_address, phone, notes, later_reason, is_fulfilled, created_at, updated_at)
        OVERRIDING SYSTEM VALUE
        VALUES (#{conn.quote(order_payload['size'])}, #{order_payload['id'].to_i},#{order_payload['user_id'].to_i || order_payload['userId'].to_i}, #{order_payload['shop_item_id'].to_i || order_payload['shopItemId'].to_i}, #{order_payload['quantity'].to_i}, #{order_payload['price_per_item'].to_i || order_payload['pricePerItem'].to_i}, #{order_payload['total_price'].to_i || order_payload['totalPrice'].to_i}, #{conn.quote(order_payload['status'])}, #{conn.quote(order_payload['order_type'] || order_payload['orderType'])}, #{conn.quote(order_payload['shipping_address'] || order_payload['shippingAddress'])}, #{conn.quote(order_payload['phone'])}, #{conn.quote(order_payload['notes'])}, #{conn.quote(order_payload['later_reason'])}, #{order_payload['is_fulfilled'] || order_payload['isFulfilled'] ? 'true' : 'false'}, #{conn.quote(order_payload['created_at'] || order_payload['createdAt'])}, NOW())
      SQL

      (parsed["refineryOrders"] || []).each do |r|
        uid = r["user_id"] || r["userId"]; iid = r["shop_item_id"] || r["shopItemId"]
        conn.execute("INSERT INTO refinery_orders (user_id, shop_item_id, cost, boost_amount, created_at, updated_at) VALUES (#{uid.to_i}, #{iid.to_i}, #{r['cost'].to_i}, #{r['boost_amount'] || r['boostAmount']}, #{conn.quote(r['created_at'] || r['createdAt'])}, NOW())")
      end
      (parsed["refineryHistory"] || []).each do |h|
        uid = h["user_id"] || h["userId"]; iid = h["shop_item_id"] || h["shopItemId"]
        conn.execute("INSERT INTO refinery_spending_history (user_id, shop_item_id, cost, created_at) VALUES (#{uid.to_i}, #{iid.to_i}, #{h['cost'].to_i}, #{conn.quote(h['created_at'] || h['createdAt'])})")
      end
      (parsed["shopRolls"] || []).each do |r|
        uid = r["user_id"] || r["userId"]; iid = r["shop_item_id"] || r["shopItemId"]
        conn.execute("INSERT INTO shop_rolls (user_id, shop_item_id, rolled, threshold, won, created_at) VALUES (#{uid.to_i}, #{iid.to_i}, #{r['rolled'].to_i}, #{r['threshold'].to_i}, #{r['won'] ? 'true' : 'false'}, #{conn.quote(r['created_at'] || r['createdAt'])})")
      end

      uid = order_payload["user_id"] || order_payload["userId"]
      iid = order_payload["shop_item_id"] || order_payload["shopItemId"]
      order_type = order_payload["order_type"] || order_payload["orderType"]

      if order_type == "luck_win"
        current_penalty = conn.select_one("SELECT probability_multiplier FROM shop_penalties WHERE user_id = #{uid.to_i} AND shop_item_id = #{iid.to_i}")
        if current_penalty
          halved = [1, (current_penalty["probability_multiplier"].to_f / 2).floor].max
          conn.execute("UPDATE shop_penalties SET probability_multiplier = #{halved}, updated_at = NOW() WHERE user_id = #{uid.to_i} AND shop_item_id = #{iid.to_i}")
        else
          conn.execute("INSERT INTO shop_penalties (user_id, shop_item_id, probability_multiplier, created_at, updated_at) VALUES (#{uid.to_i}, #{iid.to_i}, 50, NOW(), NOW())")
        end
      else
        (parsed["shopPenalties"] || []).each do |p|
          puid = p["user_id"] || p["userId"]; piid = p["shop_item_id"] || p["shopItemId"]
          conn.execute("INSERT INTO shop_penalties (user_id, shop_item_id, probability_multiplier, created_at, updated_at) VALUES (#{puid.to_i}, #{piid.to_i}, #{p['probability_multiplier'].to_i}, #{conn.quote(p['created_at'] || p['createdAt'])}, NOW())")
        end
      end

      order_status = order_payload["status"]
      was_inactive = %w[cancelled deleted].include?(order_status)
      if !was_inactive && %w[purchase luck_win].include?(order_type)
        qty = order_payload["quantity"].to_i
        conn.execute("UPDATE shop_items SET count = GREATEST(count - #{qty}, 0), updated_at = NOW() WHERE id = #{iid.to_i}")
      end
      ShopSizeService.adjust(conn, iid, order_payload["size"], -order_payload["quantity"].to_i) unless was_inactive

      conn.execute("UPDATE admin_deleted_orders SET restored = true, restored_by = #{current_user.id}, restored_at = NOW() WHERE id = #{archived['id'].to_i}")
    end

    render_json({ success: true })
  rescue StandardError => e
    render_json({ error: "Failed to restore archived order: #{e.message}" }, status: :internal_server_error)
  end

  def shop_items
    rows = ActiveRecord::Base.connection.select_all("SELECT * FROM shop_items ORDER BY created_at DESC").to_a
    rows.each do |r|
      r["size_variants"] = r["size_variants"].is_a?(String) ? (JSON.parse(r["size_variants"]) rescue []) : (r["size_variants"] || [])
    end
    render_json(rows)
  end

  def create_shop_item
    name = params[:name].to_s.strip; image = params[:image].to_s.strip; description = params[:description].to_s.strip; category = params[:category].to_s.strip
    price = params[:price].to_i; count = params[:count].to_i
    base_prob = params[:baseProbability]&.to_i
    roll_cost_override = params[:rollCostOverride]&.to_i
    per_roll_mult = (params[:perRollMultiplier] || 0.05).to_f

    return render_json({ error: "All fields are required" }, status: :bad_request) if [name, image, description, category].any?(&:blank?)
    return render_json({ error: "Invalid price" }, status: :bad_request) if price < 0

    fulfillment_cost = params[:fulfillmentCost].to_s.strip.presence
    internal_shop_link = params[:internalShopLink].to_s.strip.presence
    size_variants = (params[:sizeVariants] || []).map { |v| { name: v[:name].to_s.strip, count: v[:count].to_i } }.select { |v| v[:name].present? }
    gachapon_only = ActiveModel::Type::Boolean.new.cast(params[:gachaponOnly]) ? true : false
    consolation_prize = !gachapon_only && ActiveModel::Type::Boolean.new.cast(params[:consolationPrize]) ? true : false

    pricing = ShopPricingService.compute_item_pricing(price.to_f / ScrapsService::SCRAPS_PER_DOLLAR, base_prob)
    pricing[:base_upgrade_cost] = params[:baseUpgradeCost].to_i if params[:baseUpgradeCost].to_i > 0
    pricing[:boost_amount] = params[:boostAmount].to_f if params[:boostAmount].to_f > 0

    conn = ActiveRecord::Base.connection
    conn.execute(<<~SQL)
      INSERT INTO shop_items (name, image, description, price, category, count, base_probability, base_upgrade_cost, boost_amount, roll_cost_override, per_roll_multiplier, fulfillment_cost, internal_shop_link, size_variants, gachapon_only, consolation_prize, created_at, updated_at)
      VALUES (#{conn.quote(name)}, #{conn.quote(image)}, #{conn.quote(description)}, #{price}, #{conn.quote(category)}, #{count}, #{pricing[:base_probability]}, #{pricing[:base_upgrade_cost]}, #{pricing[:boost_amount]}, #{conn.quote(roll_cost_override)}, #{per_roll_mult}, #{conn.quote(fulfillment_cost)}, #{conn.quote(internal_shop_link)}, #{conn.quote(size_variants.to_json)}, #{gachapon_only}, #{consolation_prize}, NOW(), NOW())
    SQL
    render_json({ success: true }, status: :created)
  end

  def update_shop_item
    conn = ActiveRecord::Base.connection
    set_parts = ["updated_at = NOW()"]
    set_parts << "name = #{conn.quote(params[:name].to_s.strip)}" if params.key?(:name)
    set_parts << "image = #{conn.quote(params[:image].to_s.strip)}" if params.key?(:image)
    set_parts << "description = #{conn.quote(params[:description].to_s.strip)}" if params.key?(:description)
    set_parts << "price = #{params[:price].to_i}" if params.key?(:price)
    set_parts << "category = #{conn.quote(params[:category].to_s.strip)}" if params.key?(:category)
    set_parts << "count = #{params[:count].to_i}" if params.key?(:count)
    set_parts << "base_probability = #{params[:baseProbability].to_i}" if params.key?(:baseProbability)
    set_parts << "base_upgrade_cost = #{params[:baseUpgradeCost].to_i}" if params.key?(:baseUpgradeCost)
    set_parts << "boost_amount = #{params[:boostAmount].to_f}" if params.key?(:boostAmount)
    set_parts << "roll_cost_override = #{conn.quote(params[:rollCostOverride])}" if params.key?(:rollCostOverride)
    set_parts << "fulfillment_cost = #{conn.quote(params[:fulfillmentCost].to_s.strip.presence)}" if params.key?(:fulfillmentCost)
    set_parts << "internal_shop_link = #{conn.quote(params[:internalShopLink].to_s.strip.presence)}" if params.key?(:internalShopLink)
    if params.key?(:sizeVariants)
      size_variants = (params[:sizeVariants] || []).map { |v| { name: v[:name].to_s.strip, count: v[:count].to_i } }.select { |v| v[:name].present? }
      set_parts << "size_variants = #{conn.quote(size_variants.to_json)}"
    end
    set_parts << "gachapon_only = #{ActiveModel::Type::Boolean.new.cast(params[:gachaponOnly]) ? true : false}" if params.key?(:gachaponOnly)
    set_parts << "consolation_prize = #{ActiveModel::Type::Boolean.new.cast(params[:consolationPrize]) ? true : false}" if params.key?(:consolationPrize)
    set_parts << "hidden = #{ActiveModel::Type::Boolean.new.cast(params[:hidden]) ? true : false}" if params.key?(:hidden)

    updated = conn.select_one("UPDATE shop_items SET #{set_parts.join(', ')} WHERE id = #{params[:id].to_i} RETURNING id")
    return render_json({ error: "Not found" }, status: :not_found) unless updated
    render_json({ success: true })
  end

  def delete_shop_item
    item_id = params[:id].to_i
    conn = ActiveRecord::Base.connection
    conn.execute("DELETE FROM shop_hearts WHERE shop_item_id = #{item_id}")
    conn.execute("DELETE FROM shop_rolls WHERE shop_item_id = #{item_id}")
    conn.select_all("SELECT user_id, cost FROM refinery_orders WHERE shop_item_id = #{item_id}").each do |ro|
      conn.execute(<<~SQL)
        DELETE FROM refinery_spending_history WHERE id = (
          SELECT id FROM refinery_spending_history
          WHERE user_id = #{ro['user_id'].to_i} AND shop_item_id = #{item_id} AND cost = #{ro['cost'].to_i}
          ORDER BY created_at DESC LIMIT 1
        )
      SQL
    end
    conn.execute("DELETE FROM refinery_orders WHERE shop_item_id = #{item_id}")
    conn.execute("DELETE FROM shop_penalties WHERE shop_item_id = #{item_id}")
    conn.execute("DELETE FROM shop_orders WHERE shop_item_id = #{item_id}")
    conn.execute("DELETE FROM shop_retained_items WHERE shop_item_id = #{item_id}")
    conn.execute("DELETE FROM shop_gachapon_items WHERE shop_item_id = #{item_id}")
    conn.execute("DELETE FROM shop_items WHERE id = #{item_id}")
    render_json({ success: true })
  end

  def gachapons
    conn = ActiveRecord::Base.connection
    gachapons = conn.select_all("SELECT * FROM shop_gachapons ORDER BY created_at DESC").to_a
    ids = gachapons.map { |g| g["id"].to_i }
    links = ids.any? ? conn.select_all("SELECT gachapon_id, shop_item_id FROM shop_gachapon_items WHERE gachapon_id IN (#{ids.join(',')})").to_a : []
    item_ids_by_gachapon = Hash.new { |h, k| h[k] = [] }
    links.each { |l| item_ids_by_gachapon[l["gachapon_id"].to_i] << l["shop_item_id"].to_i }

    render_json(gachapons.map { |g|
      {
        id: g["id"].to_i,
        name: g["name"],
        description: g["description"],
        image: g["image"],
        price: g["price"].to_i,
        item_ids: item_ids_by_gachapon[g["id"].to_i]
      }
    })
  end

  def resolve_gachapon_item_ids(conn)
    raw = params[:items]
    unless raw.is_a?(Array) && raw.any?
      return (params[:itemIds] || []).map(&:to_i).select(&:positive?).uniq
    end

    raw.filter_map { |entry|
      existing_id = (entry[:id] || entry[:shop_item_id]).to_i
      edit_spec = entry[:update] || entry["update"]

      if existing_id.positive? && edit_spec
        apply_gachapon_item_spec(conn, edit_spec, id: existing_id)
        next existing_id
      end

      next existing_id if existing_id.positive?

      spec = entry[:new] || entry["new"]
      next unless spec

      apply_gachapon_item_spec(conn, spec)
    }.uniq
  end

  def apply_gachapon_item_spec(conn, spec, id: nil)
    name = spec[:name].to_s.strip
    price = spec[:price].to_i
    raise GachaponError, "Gachapon items need a name and a cost above 0" if name.blank? || price <= 0
    image = spec[:image].to_s.strip
    count = spec.key?(:count) ? spec[:count].to_i : 0
    pricing = ShopPricingService.compute_item_pricing(price.to_f / ScrapsService::SCRAPS_PER_DOLLAR, nil)

    if id
      conn.execute(<<~SQL)
        UPDATE shop_items SET
          name = #{conn.quote(name)}, image = #{conn.quote(image)}, price = #{price}, count = #{count},
          base_probability = #{pricing[:base_probability]}, base_upgrade_cost = #{pricing[:base_upgrade_cost]},
          boost_amount = #{pricing[:boost_amount]}, updated_at = NOW()
        WHERE id = #{id.to_i} AND gachapon_only = true
      SQL
      id.to_i
    else
      conn.select_one(<<~SQL)["id"].to_i
        INSERT INTO shop_items (name, image, description, price, category, count, base_probability, base_upgrade_cost, boost_amount, roll_cost_override, per_roll_multiplier, size_variants, gachapon_only, created_at, updated_at)
        VALUES (#{conn.quote(name)}, #{conn.quote(image)}, '', #{price}, 'gachapon', #{count}, #{pricing[:base_probability]}, #{pricing[:base_upgrade_cost]}, #{pricing[:boost_amount]}, NULL, 0.05, '[]', true, NOW(), NOW())
        RETURNING id
      SQL
    end
  end

  def create_gachapon
    name = params[:name].to_s.strip
    description = params[:description].to_s.strip
    image = params[:image].to_s.strip
    price = params[:price].to_i

    return render_json({ error: "Name is required" }, status: :bad_request) if name.blank?
    return render_json({ error: "Invalid price" }, status: :bad_request) if price <= 0

    conn = ActiveRecord::Base.connection
    ActiveRecord::Base.transaction do
      item_ids = resolve_gachapon_item_ids(conn)
      raise GachaponError, "Add at least one item" if item_ids.empty?

      gachapon = conn.select_one(<<~SQL)
        INSERT INTO shop_gachapons (name, description, image, price, created_at, updated_at)
        VALUES (#{conn.quote(name)}, #{conn.quote(description.presence)}, #{conn.quote(image.presence)}, #{price}, NOW(), NOW())
        RETURNING id
      SQL

      item_ids.each do |item_id|
        conn.execute("INSERT INTO shop_gachapon_items (gachapon_id, shop_item_id, created_at) VALUES (#{gachapon['id'].to_i}, #{item_id}, NOW())")
      end
    end

    render_json({ success: true }, status: :created)
  rescue GachaponError => e
    render_json({ error: e.message }, status: :bad_request)
  end

  def update_gachapon
    gachapon_id = params[:id].to_i
    conn = ActiveRecord::Base.connection
    return render_json({ error: "Not found" }, status: :not_found) unless conn.select_one("SELECT 1 FROM shop_gachapons WHERE id = #{gachapon_id}")

    set_parts = ["updated_at = NOW()"]
    set_parts << "name = #{conn.quote(params[:name].to_s.strip)}" if params.key?(:name)
    set_parts << "description = #{conn.quote(params[:description].to_s.strip.presence)}" if params.key?(:description)
    set_parts << "image = #{conn.quote(params[:image].to_s.strip.presence)}" if params.key?(:image)
    set_parts << "price = #{params[:price].to_i}" if params.key?(:price)
    conn.execute("UPDATE shop_gachapons SET #{set_parts.join(', ')} WHERE id = #{gachapon_id}")

    if params.key?(:items) || params.key?(:itemIds)
      ActiveRecord::Base.transaction do
        item_ids = resolve_gachapon_item_ids(conn)
        raise GachaponError, "Add at least one item" if item_ids.empty?

        conn.execute("DELETE FROM shop_gachapon_items WHERE gachapon_id = #{gachapon_id}")
        item_ids.each do |item_id|
          conn.execute("INSERT INTO shop_gachapon_items (gachapon_id, shop_item_id, created_at) VALUES (#{gachapon_id}, #{item_id}, NOW())")
        end
      end
    end

    render_json({ success: true })
  rescue GachaponError => e
    render_json({ error: e.message }, status: :bad_request)
  end

  def delete_gachapon
    gachapon_id = params[:id].to_i
    conn = ActiveRecord::Base.connection
    conn.execute("DELETE FROM shop_gachapon_items WHERE gachapon_id = #{gachapon_id}")
    conn.execute("DELETE FROM shop_gachapons WHERE id = #{gachapon_id}")
    render_json({ success: true })
  end

  def news_index
    rows = ActiveRecord::Base.connection.select_all("SELECT * FROM news ORDER BY created_at DESC").to_a
    render_json(rows)
  end

  def create_news
    title = params[:title].to_s.strip; content = params[:content].to_s.strip
    return render_json({ error: "Title and content are required" }, status: :bad_request) if title.blank? || content.blank?
    active = params.key?(:active) ? params[:active] : true

    conn = ActiveRecord::Base.connection
    inserted = conn.select_one(<<~SQL)
      INSERT INTO news (title, content, active, created_at, updated_at)
      VALUES (#{conn.quote(title)}, #{conn.quote(content)}, #{active ? 'true' : 'false'}, NOW(), NOW())
      RETURNING *
    SQL
    bust_news_cache
    render_json(inserted, status: :created)
  end

  def update_news
    conn = ActiveRecord::Base.connection
    set_parts = ["updated_at = NOW()"]
    set_parts << "title = #{conn.quote(params[:title].to_s.strip)}" if params.key?(:title)
    set_parts << "content = #{conn.quote(params[:content].to_s.strip)}" if params.key?(:content)
    set_parts << "active = #{params[:active] ? 'true' : 'false'}" if params.key?(:active)

    updated = conn.select_one("UPDATE news SET #{set_parts.join(', ')} WHERE id = #{params[:id].to_i} RETURNING *")
    return render_json({ error: "Not found" }, status: :not_found) unless updated
    bust_news_cache
    render_json(updated)
  end

  def delete_news
    ActiveRecord::Base.connection.execute("DELETE FROM news WHERE id = #{params[:id].to_i}")
    bust_news_cache
    render_json({ success: true })
  end

  def bust_news_cache
    Rails.cache.delete("news:index:v1")
    Rails.cache.delete("news:latest:v1")
  end

  def compute_pricing
    dollar_cost = params[:dollarCost].to_f
    base_prob = params[:baseProbability]&.to_i
    stock_count = (params[:stockCount] || 1).to_i
    return render_json({ error: "dollarCost must be a positive number" }, status: :bad_request) unless dollar_cost > 0
    render_json(ShopPricingService.compute_item_pricing(dollar_cost, base_prob, stock_count))
  end

  def compute_roll_costs
    item_ids = params[:itemIds]
    items_param = params[:items]
    conn = ActiveRecord::Base.connection

    rows = if item_ids.is_a?(Array) && item_ids.any?
      conn.select_all("SELECT id, price, base_probability, roll_cost_override, per_roll_multiplier FROM shop_items WHERE id IN (#{item_ids.map(&:to_i).join(',')})").to_a
    elsif items_param.is_a?(Array)
      items_param.map { |it| { "id" => it[:id], "price" => it[:price], "base_probability" => (it[:baseProbability] || 50), "roll_cost_override" => it[:rollCostOverride], "per_roll_multiplier" => (it[:perRollMultiplier] || 0.05), "roll_count" => (it[:rollCount] || 0), "user_boost_percent" => (it[:userBoostPercent] || 0) } }
    else
      return render_json({ error: "itemIds or items required" }, status: :bad_request)
    end

    results = rows.map do |r|
      eff_prob = [(r["base_probability"].to_f + r["user_boost_percent"].to_f), 100].min
      per_roll = (r["per_roll_multiplier"] || 0.05).to_f
      base_roll = ScrapsService.calculate_roll_cost(r["price"].to_i, eff_prob, r["roll_cost_override"]&.to_i, r["base_probability"].to_f)
      prev = r["roll_count"].to_i
      { id: r["id"].to_i, base_roll_cost: base_roll, display_roll_cost: (base_roll * (1 + per_roll * prev)).round }
    end
    render_json({ results: results })
  end

  def unship_project
    project_id = params[:id].to_i
    reason = params[:reason].to_s.strip.presence || "Project has been unshipped by an admin."
    conn = ActiveRecord::Base.connection
    project = conn.select_one("SELECT id, user_id, name, status, scraps_awarded FROM projects WHERE id = #{project_id}")
    return render_json({ error: "Project not found" }, status: :not_found) unless project
    return render_json({ error: "Project is not shipped" }, status: :bad_request) unless project["status"] == "shipped"

    previous = project["scraps_awarded"].to_i
    conn.execute("UPDATE projects SET status = 'in_progress', scraps_awarded = 0, scraps_paid_amount = 0, scraps_paid_at = NULL, updated_at = NOW() WHERE id = #{project_id}")
    PayoutRollService.cancel_for_project(conn, project_id: project_id)
    AirtableRemoveJob.enqueue_for_project(conn, project_id)
    conn.execute("INSERT INTO reviews (project_id, reviewer_id, action, feedback_for_author, internal_justification, created_at) VALUES (#{project_id}, #{current_user.id}, 'denied', #{conn.quote(reason)}, 'Unshipped: removed #{previous} scraps', NOW())")
    render_json({ success: true, previous_scraps: previous })
  end

  def user_timeline
    target_id = params[:id].to_i
    conn = ActiveRecord::Base.connection

    paid_projects = conn.select_all("SELECT id, name, scraps_awarded, scraps_paid_at, status, created_at FROM projects WHERE user_id = #{target_id} AND scraps_awarded > 0").to_a
    bonuses = conn.select_all("SELECT ub.id, ub.amount, ub.reason, ub.created_at, u.username AS given_by_username FROM user_bonuses ub LEFT JOIN users u ON u.id = ub.given_by WHERE ub.user_id = #{target_id}").to_a
    shop_orders = conn.select_all("SELECT so.id, so.shop_item_id, so.total_price, so.order_type, so.status, so.created_at, si.name AS item_name FROM shop_orders so INNER JOIN shop_items si ON si.id = so.shop_item_id WHERE so.user_id = #{target_id}").to_a
    refinery_rows = conn.select_all("SELECT ro.id, ro.shop_item_id, ro.cost, ro.boost_amount, ro.created_at, si.name AS item_name FROM refinery_orders ro INNER JOIN shop_items si ON si.id = ro.shop_item_id WHERE ro.user_id = #{target_id}").to_a
    refinery_history = conn.select_all("SELECT rsh.id, rsh.shop_item_id, rsh.cost, rsh.created_at, si.name AS item_name FROM refinery_spending_history rsh INNER JOIN shop_items si ON si.id = rsh.shop_item_id WHERE rsh.user_id = #{target_id}").to_a

    last_purchase_by_item = {}
    shop_orders.each do |o|
      next unless %w[purchase luck_win].include?(o["order_type"])
      iid = o["shop_item_id"].to_i
      date = Time.parse(o["created_at"].to_s) rescue nil
      next unless date
      last_purchase_by_item[iid] = date if !last_purchase_by_item[iid] || date > last_purchase_by_item[iid]
    end

    timeline = []
    paid_projects.each { |p| timeline << { type: "earned", amount: p["scraps_awarded"].to_i, description: "project \"#{p['name']}\"", date: (p["scraps_paid_at"] || p["created_at"]).to_s, paid: !p["scraps_paid_at"].nil? } }
    bonuses.each { |b| timeline << { type: "bonus", amount: b["amount"].to_i, description: [b["reason"], (b["given_by_username"] && "(by @#{b['given_by_username']})")].compact.join(" "), date: b["created_at"].to_s, bonus_id: b["id"].to_i } }
    shop_orders.each { |o| timeline << { type: "shop_#{o['order_type']}", amount: -o["total_price"].to_i, description: o["item_name"], date: o["created_at"].to_s, item_name: o["item_name"], order_id: o["id"].to_i } }

    refinery_rows.each do |r|
      iid = r["shop_item_id"].to_i
      last = last_purchase_by_item[iid]
      r_date = Time.parse(r["created_at"].to_s) rescue nil
      locked = last && r_date && r_date <= last
      timeline << { type: "refinery_upgrade", amount: -r["cost"].to_i, description: "+#{r['boost_amount']}% boost for \"#{r['item_name']}\"", date: r["created_at"].to_s, locked: locked, item_name: r["item_name"] }
    end

    order_count_by_item = Hash.new(0)
    refinery_rows.each { |r| order_count_by_item[r["shop_item_id"].to_i] += 1 }
    history_by_item = {}
    refinery_history.each { |h| (history_by_item[h["shop_item_id"].to_i] ||= []) << h }
    history_by_item.each do |item_id, entries|
      active_count = order_count_by_item[item_id]
      entries.sort_by! { |h| Time.parse(h["created_at"].to_s) rescue Time.now }
      consumed_count = [0, entries.length - active_count].max
      entries.first(consumed_count).each do |h|
        timeline << { type: "refinery_consumed", amount: -h["cost"].to_i, description: "upgrade consumed by win for \"#{h['item_name']}\"", date: h["created_at"].to_s, item_name: h["item_name"] }
      end
    end

    timeline.sort_by! { |e| -Time.parse(e[:date].to_s).to_i rescue 0 }
    balance = ScrapsService.get_user_scraps_balance(target_id)
    render_json({ timeline: timeline, balance: balance })
  end

  def sync_hours
    project_id = params[:id].to_i
    conn = ActiveRecord::Base.connection
    proj = conn.select_one("SELECT status, github_url, playable_url FROM projects WHERE id = #{project_id}")
    return render_json({ error: "Project not found" }, status: :not_found) unless proj
    return render_json({ error: "Cannot sync hours for shipped projects" }, status: :bad_request) if proj["status"] == "shipped"

    result = HackatimeSyncJob.perform_now(project_id)
    render_json({ hours: result[:hours], updated: result[:updated] })
  end

  # --- Login allowlist ---

  def login_allowlist
    rows = LoginAllowlistEntry.order(created_at: :desc).map do |e|
      { id: e.id, identifier: e.identifier, identifier_type: e.identifier_type, note: e.note, created_at: e.created_at }
    end
    render_json({ gating: LoginAllowlistEntry.gating?, entries: rows })
  end

  # Signed-up users, for the "pick a user" flow in the allowlist UI.
  def login_allowlist_users
    conn = ActiveRecord::Base.connection
    q = params[:q].to_s.strip
    where = "1=1"
    if q.present?
      like = conn.quote("%#{q}%")
      where = "(username ILIKE #{like} OR email ILIKE #{like} OR slack_id ILIKE #{like})"
    end
    rows = conn.select_all("SELECT id, username, avatar, slack_id, email FROM users WHERE #{where} ORDER BY created_at DESC LIMIT 20").to_a

    listed = LoginAllowlistEntry.pluck(:identifier_type, :identifier)
    emails = listed.select { |t, _| t == "email" }.map { |_, i| i.downcase }.to_set
    slacks = listed.select { |t, _| t == "slack_id" }.map { |_, i| i }.to_set

    render_json(rows.map { |u|
      on_list = emails.include?(u["email"].to_s.downcase) || slacks.include?(u["slack_id"])
      { id: u["id"].to_i, username: u["username"], avatar: u["avatar"], slack_id: u["slack_id"], email: u["email"], on_list: on_list }
    })
  end

  def add_login_allowlist
    raw = params[:identifier].to_s.strip
    return render_json({ error: "Identifier required" }, status: :bad_request) if raw.blank?

    type = params[:identifier_type].to_s.presence || (raw.include?("@") ? "email" : "slack_id")
    return render_json({ error: "Invalid type" }, status: :bad_request) unless LoginAllowlistEntry::TYPES.include?(type)

    identifier = type == "email" ? raw.downcase : raw
    note = params[:note].to_s.strip.presence

    # Build the set of (type, identifier) pairs to add. If this identifier belongs to
    # a known user, pull their other identifier from the users table and add it too,
    # so an email and Slack ID for the same person are always listed together.
    pairs = [[type, identifier]]
    conn = ActiveRecord::Base.connection
    matched = if type == "email"
      conn.select_one("SELECT email, slack_id FROM users WHERE LOWER(email) = #{conn.quote(identifier)} LIMIT 1")
    else
      conn.select_one("SELECT email, slack_id FROM users WHERE slack_id = #{conn.quote(identifier)} LIMIT 1")
    end
    if matched
      pairs << ["email", matched["email"].to_s.downcase] if matched["email"].present?
      pairs << ["slack_id", matched["slack_id"]] if matched["slack_id"].present?
    end

    created = pairs.uniq.filter_map do |t, id|
      next if id.blank?
      e = LoginAllowlistEntry.find_or_initialize_by(identifier_type: t, identifier: id)
      next unless e.new_record?
      e.assign_attributes(note: note, added_by_user_id: current_user.id)
      e if e.save
    end

    if created.empty? && LoginAllowlistEntry.where(identifier_type: pairs.first[0], identifier: pairs.first[1]).none?
      return render_json({ error: "Could not add entry" }, status: :unprocessable_entity)
    end

    render_json({
      linked_user: matched.present?,
      entries: created.map { |e| { id: e.id, identifier: e.identifier, identifier_type: e.identifier_type, note: e.note, created_at: e.created_at } }
    }, status: :created)
  end

  def delete_login_allowlist
    entry = LoginAllowlistEntry.find_by(id: params[:id])
    return render_json({ error: "Not found" }, status: :not_found) unless entry
    entry.destroy
    render_json({ success: true })
  end

  def item_suggestions
    rows = ActiveRecord::Base.connection.select_all(<<~SQL).to_a
      SELECT s.id, s.name, s.image, s.description, s.vendor_url, s.created_at, s.user_id, u.username
      FROM item_suggestions s LEFT JOIN users u ON u.id = s.user_id
      ORDER BY s.created_at DESC LIMIT 200
    SQL
    render_json(rows.map { |r|
      {
        id: r["id"].to_i, name: r["name"], image: r["image"], description: r["description"],
        vendor_url: r["vendor_url"], created_at: r["created_at"], user_id: r["user_id"].to_i, username: r["username"]
      }
    })
  end

  def delete_item_suggestion
    ActiveRecord::Base.connection.execute("DELETE FROM item_suggestions WHERE id = #{params[:id].to_i}")
    render_json({ success: true })
  end

  def raffle_tickets
    rows = ActiveRecord::Base.connection.select_all(
      "SELECT id, username, avatar, raffle_tickets FROM users WHERE raffle_tickets > 0 ORDER BY raffle_tickets DESC, id ASC"
    ).to_a
    entries = ActiveRecord::Base.connection.select_all(
      "SELECT e.week, u.id, u.username, e.tickets, e.updated_at FROM raffle_entries e JOIN users u ON u.id = e.user_id WHERE e.tickets > 0 ORDER BY e.week ASC, e.tickets DESC, u.id ASC"
    ).to_a
    weeks = (1..RaffleService::WEEKS).to_h do |w|
      list = entries.select { |r| r["week"].to_i == w }
      [w.to_s, {
        drawAt: RaffleService.draw_at(w),
        open: RaffleService.open?(w),
        total: list.sum { |r| r["tickets"].to_i },
        entries: list.map { |r| { id: r["id"].to_i, username: r["username"], tickets: r["tickets"].to_i, updatedAt: r["updated_at"] } }
      }]
    end
    render_json({
      total: rows.sum { |r| r["raffle_tickets"].to_i },
      users: rows.map { |r| { id: r["id"].to_i, username: r["username"], avatar: r["avatar"], tickets: r["raffle_tickets"].to_i } },
      weeks: weeks
    })
  end

  def adjust_raffle_tickets
    render_json(RaffleService.admin_adjust(params[:id], params[:amount], params[:reason], current_user.id))
  rescue RaffleService::EntryError => e
    render_json({ error: e.message }, status: :unprocessable_entity)
  end

  def delete_user
    target_id = params[:id].to_i
    return render_json({ error: "Cannot delete yourself" }, status: :bad_request) if current_user.id == target_id

    conn = ActiveRecord::Base.connection
    project_ids = conn.select_all("SELECT id FROM projects WHERE user_id = #{target_id}").map { |r| r["id"].to_i }
    airtable_ids = conn.select_values("SELECT airtable_id FROM projects WHERE user_id = #{target_id} AND airtable_id IS NOT NULL AND airtable_id <> ''")

    conn.execute("DELETE FROM sessions WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM user_activity WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM shop_hearts WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM shop_penalties WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM shop_rolls WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM refinery_spending_history WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM refinery_orders WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM shop_orders WHERE user_id = #{target_id}")
    conn.execute("UPDATE user_bonuses SET given_by = NULL WHERE given_by = #{target_id}")
    conn.execute("DELETE FROM user_bonuses WHERE user_id = #{target_id}")
    conn.execute("UPDATE raffle_ticket_adjustments SET given_by = NULL WHERE given_by = #{target_id}")
    conn.execute("DELETE FROM raffle_ticket_adjustments WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM reviews WHERE reviewer_id = #{target_id}")

    if project_ids.any?
      ids_sql = project_ids.join(",")
      conn.execute("DELETE FROM project_activity WHERE project_id IN (#{ids_sql})")
      conn.execute("DELETE FROM reviews WHERE project_id IN (#{ids_sql})")
    end

    conn.execute("DELETE FROM project_activity WHERE user_id = #{target_id}")
    conn.execute("DELETE FROM projects WHERE user_id = #{target_id}")

    deleted = conn.select_one("DELETE FROM users WHERE id = #{target_id} RETURNING id")
    return render_json({ error: "User not found" }, status: :not_found) unless deleted
    airtable_ids.each { |aid| AirtableRemoveJob.perform_later(aid) rescue nil }

    render_json({ success: true })
  end

  TARGET_DOLLARS_PER_HOUR = (4.5..5.0)

  def budget
    conn = ActiveRecord::Base.connection
    spd = ScrapsService::SCRAPS_PER_DOLLAR
    sph = ScrapsService::SCRAPS_PER_HOUR

    shipped = conn.select_one("SELECT COUNT(*) AS n, COALESCE(SUM(COALESCE(hours_override, hours)), 0) AS h, COALESCE(SUM(CASE WHEN status <> 'shipped' AND scraps_paid_amount > 0 THEN scraps_paid_amount ELSE scraps_awarded END), 0) AS s FROM projects WHERE #{Project::COUNTS_AS_SHIPPED_SQL}")
    deleted_paid = conn.select_value("SELECT COALESCE(SUM(CASE WHEN scraps_paid_amount > 0 THEN scraps_paid_amount ELSE scraps_awarded END), 0) FROM projects WHERE scraps_awarded > 0 AND (scraps_paid_at IS NOT NULL OR scraps_paid_amount > 0) AND NOT COALESCE((#{Project::COUNTS_AS_SHIPPED_SQL}), false)").to_f
    hours = shipped["h"].to_f
    awarded = shipped["s"].to_f
    avg_mult = hours > 0 ? awarded / (hours * sph) : nil

    scores = conn.select_all("SELECT reviewer_score AS score, COUNT(*) AS n FROM reviews WHERE action = 'approved' AND reviewer_score IS NOT NULL GROUP BY reviewer_score ORDER BY reviewer_score").map { |r| { score: r["score"].to_f, count: r["n"].to_i } }
    roll_like = conn.quote("#{PayoutRollService::BONUS_REASON}:%")
    roll_delta = conn.select_value("SELECT COALESCE(SUM(amount), 0) FROM user_bonuses WHERE reason LIKE #{roll_like}").to_f
    bonuses = conn.select_value("SELECT COALESCE(SUM(amount), 0) FROM user_bonuses WHERE reason NOT LIKE #{roll_like}").to_f
    roll_stats = (conn.select_one(<<~SQL) rescue nil)
      SELECT COUNT(*) FILTER (WHERE status = 'final') AS decided,
             COUNT(*) FILTER (WHERE status = 'final' AND roll_1 IS NOT NULL) AS rolled,
             COUNT(*) FILTER (WHERE status IN ('open', 'rolled')) AS undecided,
             COALESCE(SUM(base_scraps) FILTER (WHERE status = 'final'), 0) AS decided_base,
             COALESCE(SUM(FLOOR(base_scraps * final_multiplier)) FILTER (WHERE status = 'final'), 0) AS decided_final
      FROM payout_rolls
    SQL
    roll_expected = PayoutRollService::EXPECTED_MULTIPLIER

    queue = conn.select_all("SELECT * FROM projects WHERE status IN ('waiting_for_review', 'pending_admin_approval') AND (deleted = 0 OR deleted IS NULL)").to_a
    queue_hours = queue.sum do |pr|
      already_approved = pr["scraps_paid_amount"].to_f > 0 ? (pr["hours_override"] || pr["hours"]).to_f : 0.0
      candidate = already_approved > 0 ? pr.merge("hours_override" => nil) : pr
      waiting = (EffectiveHoursService.compute_for_project(candidate)[:effective_hours] rescue (candidate["hours_override"] || candidate["hours"])).to_f
      [waiting - already_approved, 0.0].max
    end
    queue_mult = avg_mult || 1.0
    queue_scraps = queue_hours * sph * queue_mult * roll_expected

    routes = conn.select_all(<<~SQL).map { |r| { route: r["order_type"], orders: r["n"].to_i, scraps_paid: r["paid"].to_i, item_value_scraps: r["face"].to_i, fulfillment_dollars: r["fc"].to_f.round(2) } }
      SELECT so.order_type, COUNT(*) AS n, COALESCE(SUM(so.total_price), 0) AS paid,
             COALESCE(SUM(si.price * so.quantity), 0) AS face,
             COALESCE(SUM(COALESCE(si.fulfillment_cost, 0) * so.quantity), 0) AS fc
      FROM shop_orders so JOIN shop_items si ON si.id = so.shop_item_id
      WHERE so.status NOT IN ('cancelled', 'deleted', 'unclaimed')
      GROUP BY so.order_type ORDER BY so.order_type
    SQL
    unclaimed_consolation = conn.select_value("SELECT COUNT(*) FROM shop_orders WHERE order_type = 'consolation' AND status = 'unclaimed'").to_i
    refinery_spent = conn.select_value("SELECT COALESCE(SUM(cost), 0) FROM refinery_spending_history").to_f
    refinery_undoable = ScrapsService.economy(conn)[:refundable_all]
    order_scraps = conn.select_value("SELECT COALESCE(SUM(total_price), 0) FROM shop_orders WHERE status NOT IN ('cancelled', 'deleted')").to_f

    earned = awarded + deleted_paid + roll_delta + bonuses
    spent = order_scraps + refinery_spent
    item_dollars = routes.sum { |r| r[:item_value_scraps] } / spd
    fulfillment_dollars = routes.sum { |r| r[:fulfillment_dollars] }
    delivered_dollars = item_dollars + fulfillment_dollars
    committed_dollars = earned / spd
    per_hour = ->(dollars, h) { h > 0 ? (dollars / h).round(2) : nil }

    gachapons = conn.select_all("SELECT id, name, price FROM shop_gachapons ORDER BY id").map do |g|
      pool = conn.select_all("SELECT si.price FROM shop_gachapon_items l JOIN shop_items si ON si.id = l.shop_item_id WHERE l.gachapon_id = #{g['id'].to_i} AND si.count != 0").map { |r| [r["price"].to_i, 1].max }
      weights = pool.map { |pr| 1.0 / Math.sqrt(pr) }
      ev = weights.sum > 0 ? pool.each_with_index.sum { |pr, i| pr * weights[i] } / weights.sum : 0
      { id: g["id"].to_i, name: g["name"], price: g["price"].to_i, expected_prize_scraps: ev.round(1), payout_ratio: g["price"].to_i > 0 ? (ev / g["price"].to_f).round(2) : nil }
    end

    render_json({
      target_dollars_per_hour: [TARGET_DOLLARS_PER_HOUR.min, TARGET_DOLLARS_PER_HOUR.max],
      scraps_per_hour: sph,
      scraps_per_dollar: spd,
      approved: { projects: shipped["n"].to_i, hours: hours.round(1), scraps_awarded: awarded.to_i, payout_roll_scraps: roll_delta.to_i, avg_multiplier: avg_mult&.round(3), score_distribution: scores },
      payout_roll: {
        expected_multiplier: roll_expected,
        decided: roll_stats ? roll_stats["decided"].to_i : 0,
        rolled: roll_stats ? roll_stats["rolled"].to_i : 0,
        undecided: roll_stats ? roll_stats["undecided"].to_i : 0,
        realized_multiplier: roll_stats && roll_stats["decided_base"].to_f > 0 ? (roll_stats["decided_final"].to_f / roll_stats["decided_base"].to_f).round(3) : nil
      },
      bonuses_scraps: bonuses.to_i,
      deleted_projects_scraps: deleted_paid.to_i,
      queue: { projects: queue.length, hours: queue_hours.round(1), projected_scraps: queue_scraps.round, assumed_multiplier: queue_mult.round(3) },
      committed: { scraps: earned.to_i, dollars: committed_dollars.round(2), per_hour: per_hour.(committed_dollars, hours) },
      projected_with_queue: { dollars: ((earned + queue_scraps) / spd).round(2), per_hour: per_hour.((earned + queue_scraps) / spd, hours + queue_hours) },
      spent: { scraps: spent.to_i, refinery_scraps: refinery_spent.to_i, refinery_undoable_scraps: refinery_undoable.to_i, unspent_scraps: (earned - spent).to_i },
      delivered: { item_dollars: item_dollars.round(2), fulfillment_dollars: fulfillment_dollars.round(2), dollars: delivered_dollars.round(2), per_hour: per_hour.(delivered_dollars, hours) },
      routes: routes,
      unclaimed_consolation: unclaimed_consolation,
      gachapons: gachapons
    })
  end

  def pricing_config
    render_json({
      scraps_per_hour: ScrapsService::SCRAPS_PER_HOUR,
      dollars_per_hour: ScrapsService::DOLLARS_PER_HOUR,
      scraps_per_dollar: ScrapsService::SCRAPS_PER_DOLLAR,
      tier_multipliers: ScrapsService::TIER_MULTIPLIERS,
      reviewer_score_floor_mult: ScrapsService::SCORE_FLOOR_MULT,
      reviewer_score_neutral_mult: ScrapsService::SCORE_NEUTRAL_MULT,
      reviewer_score_ceil_mult: ScrapsService::SCORE_CEIL_MULT,
      version: AppVersion::SHORT,
      version_sha: AppVersion::SHA,
      version_url: AppVersion.commit_url,
      schedule: ScrapsSchedule.to_h
    })
  end

  private

  def perform_undo_order(conn, order_id, message: nil, action_label: "purchase undone")
    order = conn.select_one("SELECT so.*, si.name AS item_name, u.slack_id FROM shop_orders so INNER JOIN shop_items si ON si.id = so.shop_item_id INNER JOIN users u ON u.id = so.user_id WHERE so.id = #{order_id} FOR UPDATE OF so")
    raise ActiveRecord::RecordNotFound unless order

    plan = undo_order_plan(conn, order)
    return { error: plan[:error] } if plan[:error]

    uid = order["user_id"].to_i
    iid = order["shop_item_id"].to_i
    total_refund = plan[:roll_refund] + plan[:upgrade_refund]
    note = "[#{Time.now.utc.strftime('%Y-%m-%d')}] #{action_label} by @#{current_user.username}: refunded #{total_refund} scraps"
    note += " (#{plan[:upgrade_refund]} from upgrades)" if plan[:upgrade_refund] > 0
    note += ". Message: #{message}" if message

    conn.execute(<<~SQL)
      UPDATE shop_orders
      SET status = 'cancelled',
          internal_notes = CONCAT_WS(E'\\n', NULLIF(internal_notes, ''), #{conn.quote(note)}),
          updated_at = NOW()
      WHERE id = #{order_id}
    SQL

    conn.execute("UPDATE shop_items SET count = count + #{plan[:restock]}, updated_at = NOW() WHERE id = #{iid}") if plan[:restock] > 0
    ShopSizeService.adjust(conn, iid, order["size"], order["quantity"].to_i)

    if order["order_type"] == "luck_win"
      conn.execute("DELETE FROM shop_rolls WHERE id = #{plan[:roll_id].to_i}") if plan[:roll_id]
      conn.execute("DELETE FROM refinery_spending_history WHERE id IN (#{plan[:history_ids].join(',')})") if plan[:history_ids].any?

      penalty = conn.select_one("SELECT probability_multiplier FROM shop_penalties WHERE user_id = #{uid} AND shop_item_id = #{iid}")
      if penalty
        restored = [100, penalty["probability_multiplier"].to_f * 2].min
        if restored >= 100
          conn.execute("DELETE FROM shop_penalties WHERE user_id = #{uid} AND shop_item_id = #{iid}")
        else
          conn.execute("UPDATE shop_penalties SET probability_multiplier = #{restored}, updated_at = NOW() WHERE user_id = #{uid} AND shop_item_id = #{iid}")
        end
      end
    end

    { success: true, total_refund: total_refund, slack_id: order["slack_id"], item_name: order["item_name"] }
  end

  def perform_cancel_consolation(conn, order_id, message: nil, action_label: "rejected")
    order = conn.select_one("SELECT so.*, si.name AS item_name, u.slack_id FROM shop_orders so INNER JOIN shop_items si ON si.id = so.shop_item_id INNER JOIN users u ON u.id = so.user_id WHERE so.id = #{order_id} FOR UPDATE OF so")
    raise ActiveRecord::RecordNotFound unless order
    return { error: "Order is already cancelled" } if %w[cancelled deleted].include?(order["status"])

    note = "[#{Time.now.utc.strftime('%Y-%m-%d')}] #{action_label} by @#{current_user.username}"
    note += ". Message: #{message}" if message

    conn.execute(<<~SQL)
      UPDATE shop_orders
      SET status = 'cancelled',
          internal_notes = CONCAT_WS(E'\\n', NULLIF(internal_notes, ''), #{conn.quote(note)}),
          updated_at = NOW()
      WHERE id = #{order_id}
    SQL

    qty = order["quantity"].to_i
    iid = order["shop_item_id"].to_i
    conn.execute("UPDATE shop_items SET count = count + #{qty}, updated_at = NOW() WHERE id = #{iid}") if order["status"] != "unclaimed"
    ShopSizeService.adjust(conn, iid, order["size"], qty)

    { success: true, total_refund: order["total_price"].to_i, slack_id: order["slack_id"], item_name: order["item_name"] }
  end

  def undo_order_plan(conn, order)
    return { error: "Only purchases and won items can be undone" } unless %w[purchase luck_win].include?(order["order_type"])
    return { error: "Order is already cancelled" } if %w[cancelled deleted].include?(order["status"])

    uid = order["user_id"].to_i
    iid = order["shop_item_id"].to_i
    stock = conn.select_value("SELECT count FROM shop_items WHERE id = #{iid}").to_i
    plan = { roll_refund: order["total_price"].to_i, upgrade_refund: 0, restock: stock < 0 ? 0 : order["quantity"].to_i, roll_id: nil, history_ids: [] }
    return plan unless order["order_type"] == "luck_win"

    created = conn.quote(order["created_at"])
    plan[:roll_id] = conn.select_value(<<~SQL)
      SELECT id FROM shop_rolls
      WHERE user_id = #{uid} AND shop_item_id = #{iid} AND won = true AND created_at <= #{created}
      ORDER BY created_at DESC LIMIT 1
    SQL

    prev_win_at = conn.select_value(<<~SQL)
      SELECT created_at FROM shop_orders
      WHERE user_id = #{uid} AND shop_item_id = #{iid} AND order_type = 'luck_win' AND created_at < #{created}
      ORDER BY created_at DESC LIMIT 1
    SQL
    after = prev_win_at ? "AND created_at > #{conn.quote(prev_win_at)}" : ""
    history = conn.select_all(<<~SQL).to_a
      SELECT id, cost FROM refinery_spending_history
      WHERE user_id = #{uid} AND shop_item_id = #{iid} AND created_at <= #{created} #{after}
    SQL
    plan[:history_ids] = history.map { |h| h["id"].to_i }
    plan[:upgrade_refund] = history.sum { |h| h["cost"].to_i }
    plan
  end

  def hackatime_trust_level(ht)
    level = ht[:trust_level].to_s
    return level if %w[blue green yellow red].include?(level)
    return "red" if ht[:banned]
    return "yellow" if ht[:suspected]
    "blue"
  end

  def authenticate_reviewer
    return if %w[reviewer admin creator].include?(current_user&.role)
    render_json({ error: "Unauthorized" }, status: :unauthorized)
  end

  def authenticate_admin
    return if %w[admin creator].include?(current_user&.role)
    render_json({ error: "Unauthorized" }, status: :unauthorized)
  end

  def authenticate_creator
    return if current_user&.role == "creator"
    render_json({ error: "Unauthorized" }, status: :unauthorized)
  end

  def unified_airtable_configured?
    ENV["UNIFIED_AIRTABLE_TOKEN"].present? && ENV["UNIFIED_AIRTABLE_BASE_ID"].present? && ENV["UNIFIED_AIRTABLE_TABLE_ID"].present?
  end

  def search_unified_airtable(code_url, playable_url)
    return [] unless unified_airtable_configured?
    base_url = "https://api.airtable.com/v0/#{ENV['UNIFIED_AIRTABLE_BASE_ID']}/#{ENV['UNIFIED_AIRTABLE_TABLE_ID']}"
    seen = {}; matches = []

    [[code_url, "code_url"], [playable_url, "playable_url"]].each do |url, match_type|
      next unless url.present?
      field = match_type == "code_url" ? "Code URL" : "Playable URL"
      formula = "AND(YSWS!='scraps',{#{field}}='#{url.gsub("'", "\\'")}')"
      fetch_airtable_records(base_url, formula).each do |r|
        if seen[r["id"]]
          seen[r["id"]][:match_type] = "code_url, playable_url"
        else
          seen[r["id"]] = r.merge("match_type" => match_type)
          matches << seen[r["id"]]
        end
      end
    end
    matches
  end

  UNIFIED_HOURS_FIELDS = ["Override Hours Spent", "Hours Spent"].freeze

  def fetch_airtable_records(base_url, formula)
    results = []
    offset = nil
    hours_fields = UNIFIED_HOURS_FIELDS
    loop do
      query = URI.encode_www_form([["filterByFormula", formula], ["pageSize", "100"], ["cellFormat", "string"], ["timeZone", "UTC"], ["userLocale", "en-us"], ["fields[]", "YSWS"], ["fields[]", "Playable URL"], ["fields[]", "Code URL"]] + hours_fields.map { |f| ["fields[]", f] } + (offset ? [["offset", offset]] : []))
      resp = HTTParty.get("#{base_url}?#{query}", headers: { "Authorization" => "Bearer #{ENV['UNIFIED_AIRTABLE_TOKEN']}" })
      if resp.code == 422 && hours_fields.any?
        hours_fields = []
        next
      end
      break unless resp.success?
      data = resp.parsed_response
      (data["records"] || []).each do |rec|
        ysws = rec.dig("fields", "YSWS")
        ysws = ysws.join(", ") if ysws.is_a?(Array)
        hours_raw = hours_fields.filter_map { |f| rec.dig("fields", f).to_s.strip.presence }.first
        hours = hours_raw && Float(hours_raw.delete(","), exception: false)
        results << { "id" => rec["id"], "ysws" => ysws.to_s.strip.presence || "unknown program", "playable_url" => rec.dig("fields", "Playable URL") || "", "code_url" => rec.dig("fields", "Code URL") || "", "hours" => hours }
      end
      offset = data["offset"]
      break unless offset
    end
    results
  rescue StandardError
    []
  end
end
