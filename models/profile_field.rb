class ProfileField < ActiveRecord::Base
  belongs_to :profile_section
  
  validates :slack_id, presence: true
  validates :from_slack_id, uniqueness: true, allow_nil: true
  validates :element_key, presence: true
  validates :legacy_field_id, presence: true
  validates :label, presence: true
  validates :position, presence: true, numericality: { only_integer: true }
  
  enum :field_type, {
    image: 'IMAGE',
    text: 'TEXT',
    file: 'FILE',
    person: 'PERSON',
    date: 'DATE',
    link: 'LINK'
  }, suffix: "field"

  validates :field_type, presence: true
  
  enum :default_visibility, {
    internal_and_external: 'INTERNAL_AND_EXTERNAL',
    internal_only: 'INTERNAL_ONLY',
    user_defined: 'USER_DEFINED'
  }, prefix: "default_visibility"
  
  def self.from_slack_api(element_data, profile_section)
    new(
      profile_section: profile_section,
      slack_id: element_data['id'],
      element_key: element_data['elementKey'],
      legacy_field_id: element_data['legacyFieldId'],
      label: element_data['label'],
      position: element_data['order'],
      field_type: element_data['type'],
      hint: element_data['hint'],
      is_hidden: element_data['isHidden'],
      can_change_hidden: element_data['canChangeHidden'],
      can_edit: element_data['canEdit'],
      can_change_label: element_data['canChangeLabel'],
      can_change_search: element_data['canChangeSearch'],
      is_indexed: element_data['isIndexed'],
      is_filterable: element_data['isFilterable'],
      is_scim_managed: element_data['isScimManaged'],
      can_set_options: element_data['canSetOptions'],
      options: element_data['options'],
      permissions: element_data['permissions'],
      default_visibility: element_data['defaultVisibility'],
      valid_data_sources: element_data['validDataSources'],
      are_celebrations_enabled: element_data['areCelebrationsEnabled'],
      inverse_label: element_data['inverseLabel'],
      is_inverse: element_data['isInverse'],
      typename: element_data['__typename']
    )
  end
  
  # Check if field can be edited via API
  def api_editable?
    permissions&.dig('api')&.any?
  end
  
  # Check if field can be edited via UI
  def ui_editable?
    permissions&.dig('ui') == true
  end
  
  # Check if field is managed by SCIM
  def scim_editable?
    permissions&.dig('scim') == true
  end
  
  # Get the actual stored enum value for field_type (uppercase)
  def field_type_value
    self.class.field_types[field_type]
  end
  
  # Get the actual stored enum value for default_visibility (uppercase)
  def default_visibility_value
    self.class.default_visibilities[default_visibility] if default_visibility.present?
  end
end