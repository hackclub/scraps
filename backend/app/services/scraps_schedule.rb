module ScrapsSchedule
  ZONE = ActiveSupport::TimeZone["America/New_York"]
  PROJECTS_CLOSE_AT = ZONE.parse("2026-12-16 23:59:59")
  SHIP_CLOSE_AT = ZONE.parse("2026-12-18 23:59:59")
  RESHIP_CLOSE_AT = ZONE.parse("2026-12-22 23:59:59")
  SHOP_CLOSE_AT = ZONE.parse("2026-12-25 23:59:59")

  def self.to_h
    {
      projects_close_at: PROJECTS_CLOSE_AT.utc.iso8601,
      ship_close_at: SHIP_CLOSE_AT.utc.iso8601,
      reship_close_at: RESHIP_CLOSE_AT.utc.iso8601,
      shop_close_at: SHOP_CLOSE_AT.utc.iso8601
    }
  end

  def self.projects_open?
    Time.current <= PROJECTS_CLOSE_AT
  end

  def self.shipping_open?
    Time.current <= SHIP_CLOSE_AT
  end

  def self.shop_open?
    Time.current <= SHOP_CLOSE_AT
  end

  def self.submit_block_reason(conn, project)
    return nil if shipping_open?
    return "Shipping closed on Dec 18 and resubmissions closed on Dec 22." if Time.current > RESHIP_CLOSE_AT

    not_eligible = "Shipping closed on Dec 18. Only a project that was submitted before then and got rejected can be resubmitted, once, until Dec 22."
    return not_eligible unless project["status"] == "in_progress"

    project_id = project["id"].to_i
    deadline = "#{conn.quote(SHIP_CLOSE_AT.utc.iso8601)}::timestamptz"
    submitted_before = conn.select_value(
      "SELECT 1 FROM project_activity WHERE project_id = #{project_id} AND action = 'project_submitted' AND created_at <= #{deadline} LIMIT 1"
    )
    return not_eligible unless submitted_before

    last_review = conn.select_value(
      "SELECT action FROM reviews WHERE project_id = #{project_id} ORDER BY created_at DESC, id DESC LIMIT 1"
    )
    return not_eligible unless last_review == "denied"

    resubmitted = conn.select_value(
      "SELECT 1 FROM project_activity WHERE project_id = #{project_id} AND action = 'project_submitted' AND created_at > #{deadline} LIMIT 1"
    )
    return "You already used your one resubmission for this project." if resubmitted

    nil
  end
end
