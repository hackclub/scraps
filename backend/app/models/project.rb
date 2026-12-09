class Project < ApplicationRecord
  self.table_name = "projects"

  COUNTS_AS_SHIPPED_SQL = "(status = 'shipped' OR scraps_paid_amount > 0) AND (deleted = 0 OR deleted IS NULL)".freeze

  belongs_to :user
  has_many :reviews, foreign_key: :project_id
  has_many :project_activities, foreign_key: :project_id

  scope :active, -> { where("deleted = 0 OR deleted IS NULL") }
end
