class ProfileSection < ActiveRecord::Base
  has_many :profile_fields, -> { order(:position) }, dependent: :destroy
  
  validates :slack_id, presence: true, uniqueness: true
  validates :label, presence: true
  validates :position, presence: true, numericality: { only_integer: true }
  validates :section_type, presence: true
  
  SECTION_TYPES = %w[
    HEADER
    CONTACT
    PEOPLE
    AFFILIATIONS
    ADDITIONAL_INFO
    OTHER_SCIM_FIELDS
    CUSTOM
  ].freeze
  
  validates :section_type, inclusion: { in: SECTION_TYPES, allow_nil: false }
  
  def self.from_slack_api(section_data)
    new(
      slack_id: section_data['id'],
      label: section_data['label'],
      position: section_data['order'],
      section_type: section_data['type'],
      is_hidden: section_data['isHidden'],
      can_change_hidden: section_data['canChangeHidden'],
      can_edit: section_data['canEdit']
    )
  end
end

