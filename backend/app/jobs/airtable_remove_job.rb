class AirtableRemoveJob < ApplicationJob
  queue_as :default

  def perform(airtable_id, project_id = nil)
    token = ENV["AIRTABLE_TOKEN"]
    base_id = ENV["AIRTABLE_BASE_ID"]
    table_id = ENV["AIRTABLE_TABLE_ID"] || ENV["AIRTABLE_PROJECTS_TABLE_ID"]
    return unless token.present? && base_id.present? && table_id.present? && airtable_id.present?

    resp = HTTParty.delete(
      "#{AirtableSyncJob::AIRTABLE_BASE_URL}/#{base_id}/#{table_id}/#{airtable_id}",
      headers: { "Authorization" => "Bearer #{token}" }
    )
    gone = resp.success? || resp.code == 404 || resp.body.to_s.include?("NOT_FOUND")
    unless gone
      Rails.logger.warn("[AirtableRemoveJob] DELETE failed for #{airtable_id} (project #{project_id}): #{resp.body}")
      return
    end

    return unless project_id
    conn = ActiveRecord::Base.connection
    conn.execute("UPDATE projects SET airtable_id = NULL WHERE id = #{project_id.to_i} AND airtable_id = #{conn.quote(airtable_id)}")
  end

  def self.enqueue_for_project(conn, project_id)
    airtable_id = conn.select_value("SELECT airtable_id FROM projects WHERE id = #{project_id.to_i}")
    perform_later(airtable_id, project_id.to_i) if airtable_id.present?
  rescue StandardError => e
    Rails.logger.warn("[AirtableRemoveJob] enqueue failed for project #{project_id}: #{e.message}")
  end
end
