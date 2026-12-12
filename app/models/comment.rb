class Comment < ApplicationRecord
  belongs_to :user
  has_many :likes, dependent: :destroy

  scope :visible_to, ->(user) { where(privacy: false).or(where(user: user)) }

  scope :for_haute_couture, lambda { |user|
    visible_to(user).select(:id, :content, :user_id, :created_at, :updated_at)
  }
end
