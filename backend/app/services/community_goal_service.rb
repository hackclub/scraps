module CommunityGoalService
  def self.progress
    conn = ActiveRecord::Base.connection
    row = conn.select_one(
      "SELECT COUNT(*) AS projects, COALESCE(SUM(COALESCE(hours_override, hours)), 0) AS hours FROM projects WHERE #{Project::COUNTS_AS_SHIPPED_SQL}"
    )
    { hours: row["hours"].to_f.round(1), projects: row["projects"].to_i }
  end

  def self.payload(include_hidden: false)
    visible = SiteSetting.enabled?(:community_goal)
    goal = CommunityGoal.current
    goal = nil unless visible || include_hidden
    return { goal: nil, visible: visible, current: progress } unless goal

    current = progress
    met_hours = goal.target_hours.nil? || current[:hours] >= goal.target_hours
    met_projects = goal.target_projects.nil? || current[:projects] >= goal.target_projects
    {
      goal: {
        reward: goal.reward,
        ends_at: goal.ends_at.utc.iso8601,
        target_hours: goal.target_hours,
        target_projects: goal.target_projects,
        reached: met_hours && met_projects,
        ended: Time.current > goal.ends_at
      },
      visible: visible,
      current: current
    }
  end

  def self.save!(reward:, ends_at:, target_hours:, target_projects:)
    reward = reward.to_s.strip
    raise ArgumentError, "Reward is required" if reward.blank?
    raise ArgumentError, "Reward must be 500 characters or less" if reward.length > 500

    ends = ends_at.present? ? (Time.iso8601(ends_at.to_s) rescue nil) : nil
    raise ArgumentError, "End date is invalid" unless ends

    hours = target_hours.presence && target_hours.to_f
    projects = target_projects.presence && target_projects.to_i
    hours = nil if hours && hours <= 0
    projects = nil if projects && projects <= 0
    raise ArgumentError, "Set shipped hours, shipped projects, or both" if hours.nil? && projects.nil?

    goal = CommunityGoal.current || CommunityGoal.new
    goal.update!(reward: reward, ends_at: ends, target_hours: hours, target_projects: projects)
  end
end
