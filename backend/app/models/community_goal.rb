class CommunityGoal < ApplicationRecord
  def self.current
    order(:id).last
  end
end
