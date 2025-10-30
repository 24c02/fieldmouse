class CreateProfileFields < ActiveRecord::Migration[8.0]
  def change
    # Profile Sections (Header, Contact info, People, Affiliations, About me)
    create_table :profile_sections do |t|
      t.string :slack_id, null: false          # e.g., "Ps03BCV0RU7Q"
      t.string :label, null: false             # e.g., "Header"
      t.integer :order, null: false            # Display order
      t.string :section_type, null: false      # HEADER, CONTACT, PEOPLE, AFFILIATIONS, ADDITIONAL_INFO
      t.boolean :is_hidden, default: false
      t.boolean :can_change_hidden, default: false
      t.boolean :can_edit, default: false
      
      t.timestamps
      
      t.index :slack_id, unique: true
      t.index :order
    end

    # Profile Fields/Elements
    create_table :profile_fields do |t|
      t.references :profile_section, null: false, foreign_key: true
      
      # Basic identification
      t.string :slack_id, null: false          # e.g., "Pe09P3JBCN5D"
      t.string :element_key, null: false       # e.g., "Profile Picture", "email"
      t.string :legacy_field_id, null: false   # e.g., "Xf09P3JBCN5D"
      t.string :label, null: false             # Display label
      t.integer :order, null: false            # Display order within section
      t.string :field_type, null: false        # IMAGE, TEXT, FILE, PERSON, DATE, LINK
      
      # Display settings
      t.text :hint                             # Help text for the field
      t.boolean :is_hidden, default: false
      t.boolean :can_change_hidden, default: false
      
      # Edit permissions
      t.boolean :can_edit, default: false
      t.boolean :can_change_label, default: false
      t.boolean :can_change_search, default: false
      
      # Search/filter capabilities
      t.boolean :is_indexed, default: false
      t.boolean :is_filterable, default: false
      t.boolean :is_scim_managed, default: false
      
      # Options (for fields that can have options)
      t.boolean :can_set_options                # null means not applicable
      t.json :options                           # Field-specific options (stored as JSON)
      
      # Permissions (stored as JSON)
      t.json :permissions                       # {api: [...], ui: bool, scim: bool}
      
      # Visibility
      t.string :default_visibility              # INTERNAL_AND_EXTERNAL, INTERNAL_ONLY, USER_DEFINED
      
      # Valid data sources
      t.json :valid_data_sources                # ["API", "UI", etc.]
      
      # Type-specific fields for DATE type
      t.boolean :are_celebrations_enabled       # For DATE fields
      
      # Type-specific fields for PERSON type
      t.string :inverse_label                   # For PERSON fields (e.g., "Direct Reports")
      t.boolean :is_inverse                     # For PERSON fields
      
      # Additional metadata
      t.string :typename                        # GraphQL typename (ProfileAdminTextElement, etc.)
      
      t.timestamps
      
      t.index :slack_id, unique: true
      t.index :element_key
      t.index :field_type
      t.index [:profile_section_id, :order]
    end
  end
end