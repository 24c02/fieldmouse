class User < ActiveRecord::Base
  validates :slack_id, presence: true, uniqueness: true
  
  def self.from_slack_api(user_data)
    new(
      slack_id: user_data['id'],
      profile_data: user_data
    )
  end
end
