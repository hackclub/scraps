class ShowntellController < ApplicationController
  before_action :require_auth

  rescue_from ShowntellService::EntryError do |e|
    render_json({ error: e.message }, status: :unprocessable_entity)
  end

  def show
    render_json(ShowntellService.state(current_user))
  end

  def create
    participate = ActiveModel::Type::Boolean.new.cast(params[:participate])
    raise ShowntellService::EntryError, "Choose yes or no" if participate.nil?
    render_json(ShowntellService.decide(current_user, participate, params[:projectId]))
  end

  def vote
    render_json(ShowntellService.vote(current_user, params[:project_id]))
  end
end
