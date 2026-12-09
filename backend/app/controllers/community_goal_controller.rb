class CommunityGoalController < ApplicationController
  def show
    render_json(CommunityGoalService.payload)
  end
end
