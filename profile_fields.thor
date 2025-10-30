require_relative './boot'
require_relative './section_builder'

class ProfileFields < BaseCLI
  STANDARD_SECTION_TYPES = SectionBuilder::STANDARD_SECTION_TYPES

  desc "dump", "pull existing custom profile fields from FROM Slack workspace into DB"
  def dump
    sections_data = fetch_or_fail("profile fields from FROM workspace") do
      from_xoxd_client.get_admin_profile_sections
    end
    return unless sections_data
    
    say "Found #{sections_data.length} sections", :cyan
    
    ActiveRecord::Base.transaction do
      sections_data.each do |section_data|
        say "Processing section: #{section_data['label']} (#{section_data['type']})", :yellow
        
        profile_section = ProfileSection.find_or_initialize_by(from_slack_id: section_data['id'])
        profile_section.assign_attributes(
          slack_id: section_data['id'],
          from_slack_id: section_data['id'],
          label: section_data['label'],
          position: section_data['order'],
          section_type: section_data['type'],
          is_hidden: section_data['isHidden'],
          can_change_hidden: section_data['canChangeHidden'],
          can_edit: section_data['canEdit']
        )
        
        next unless save_record(profile_section, "Section saved: #{profile_section.label}")
        
        elements_data = section_data['profileAdminElements'] || []
        say "  Processing #{elements_data.length} fields...", :cyan
        
        elements_data.each do |element_data|
          label = element_data['label']&.strip
          if label.blank?
            label = element_data['elementKey'] || "Field #{element_data['id']}"
            say "    ⚠ Field #{element_data['id']} has blank label, using: #{label}", :yellow
          end
          
          field = ProfileField.find_by(from_slack_id: element_data['id']) ||
                  ProfileField.find_by(slack_id: element_data['id']) ||
                  ProfileField.new
          
          field.assign_attributes(
            profile_section: profile_section,
            slack_id: element_data['id'],
            from_slack_id: element_data['id'],
            from_legacy_field_id: element_data['legacyFieldId'],
            element_key: element_data['elementKey'],
            legacy_field_id: element_data['legacyFieldId'],
            label: label,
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
          
          save_record(field, "#{field.label} (#{field.field_type})")
        end
      end
    end
    
    display_import_summary
  end

  desc "pull_mappings", "pull TO workspace field IDs and map them by label"
  def pull_mappings
    say "Fetching current sections from TO Slack...", :green
    to_sections = to_xoxd_client.get_admin_profile_sections
    
    say "Updating field mappings...", :yellow
    
    ActiveRecord::Base.transaction do
      to_sections.each do |section_data|
        db_section = ProfileSection.find_by(section_type: section_data['type'], label: section_data['label']) ||
                     ProfileSection.find_by(section_type: section_data['type'])
        
        unless db_section
          say "  ⚠ No DB section found for #{section_data['type']}: #{section_data['label']}", :yellow
          next
        end
        
        db_section.update(to_slack_id: section_data['id'])
        
        elements_data = section_data['profileAdminElements'] || []
        elements_data.each do |element_data|
          field = db_section.profile_fields.find_by(label: element_data['label'])
          
          if field
            field.update(
              to_slack_id: element_data['id'],
              to_legacy_field_id: element_data['legacyFieldId']
            )
            say "  ✓ Mapped #{field.label}: #{field.from_legacy_field_id} → #{element_data['legacyFieldId']}", :green
          else
            say "  ⚠ No DB field found for: #{element_data['label']}", :yellow
          end
        end
      end
    end
    
    unmapped_count = ProfileField.where(to_legacy_field_id: nil).count
    mapped_count = ProfileField.where.not(to_legacy_field_id: nil).count
    
    say "\n✓ Mapping complete!", :green
    say "Mapped: #{mapped_count} fields", :cyan
    say "Unmapped: #{unmapped_count} fields", :yellow
  end

  desc "push_permissions", "update field permissions after initial push"
  def push_permissions
    say "Fetching current sections from TO Slack...", :green
    to_sections = to_xoxd_client.get_admin_profile_sections
    
    say "Reading profile sections from database...", :green
    db_sections = ProfileSection.includes(:profile_fields).order(:position)
    
    say "Finding fields that need permission updates...", :yellow
    
    # Collect only fields that had ui=true in DB (i.e., were converted during push)
    fields_to_update = []
    db_sections.each do |db_section|
      db_section.profile_fields.each do |db_field|
        if db_field.permissions && db_field.permissions['ui'] == true
          fields_to_update << {
            to_slack_id: db_field.to_slack_id,
            label: db_field.label,
            permissions: db_field.permissions
          }
        end
      end
    end
    
    say "Found #{fields_to_update.length} fields to update", :cyan
    
    to_sections.each do |section|
      section['profileAdminElements']&.each do |element|
        field_update = fields_to_update.find { |f| f[:to_slack_id] == element['id'] }
        next unless field_update
        
        # Restore to the exact DB permissions state
        element['permissions']['ui'] = field_update[:permissions]['ui']
        element['permissions']['api'] = field_update[:permissions]['api'] || []
        element['permissions']['scim'] = field_update[:permissions]['scim'] || false
        
        say "  Restoring UI permissions for: #{field_update[:label]}", :cyan
      end
    end
    
    cleaned_sections = SectionBuilder.clean_for_push(to_sections)
    
    with_slack_api("Update permissions") do
      to_xoxd_client.set_admin_profile_sections(cleaned_sections)
    end
  end

  desc "push", "push profile fields from DB back to Slack API"
  def push
    say "Reading profile sections from database...", :green
    db_sections = ProfileSection.includes(:profile_fields).order(:position)
    
    if db_sections.empty?
      say "Error: No sections found in database. Run 'thor profile_fields:dump' first.", :red
      return
    end
    
    say "Fetching current sections from TO Slack...", :green
    to_sections = to_xoxd_client.get_admin_profile_sections
    
    say "\nFound #{db_sections.count} sections in DB, #{to_sections.length} sections in TO Slack", :cyan
    
    say "Merging database data with TO Slack structure...", :yellow
    merged_sections = merge_sections(to_sections, db_sections)
    
    say "Cleaning data for Slack API...", :yellow
    cleaned_sections = SectionBuilder.clean_for_push(merged_sections)
    
    result = with_slack_api("Push profile sections") do
      to_xoxd_client.set_admin_profile_sections(cleaned_sections)
    end
    
    say "Sections pushed: #{cleaned_sections.length}", :cyan if result
  end

  desc "dry_run", "show what would be pushed without actually pushing"
  def dry_run
    say "Reading profile sections from database...", :green
    db_sections = ProfileSection.includes(:profile_fields).order(:position)
    
    if db_sections.empty?
      say "Error: No sections found in database.", :red
      return
    end
    
    say "Fetching current sections from TO Slack...", :green
    to_sections = to_xoxd_client.get_admin_profile_sections
    
    say "\n=== DRY RUN: Would push the following ===\n", :cyan
    say "Database has #{db_sections.count} sections with #{ProfileField.count} total fields", :yellow
    say "TO Slack currently has #{to_sections.length} sections\n", :yellow
    
    say "\nMerge plan:", :cyan
    
    unmatched_db_sections = db_sections.to_a.dup
    
    to_sections.each do |to_section|
      section_type = to_section['type']
      
      db_section = if STANDARD_SECTION_TYPES.include?(section_type)
        unmatched_db_sections.find { |s| s.section_type == section_type }
      else
        unmatched_db_sections.find { |s| s.section_type == section_type && s.label == to_section['label'] }
      end
      
      if db_section
        say "\n#{section_type} section: '#{to_section['label']}'", :yellow
        say "  Would merge #{db_section.profile_fields.count} fields from DB into TO's section", :cyan
        
        db_section.profile_fields.order(:position).each do |field|
          say "    • #{field.label} (#{field.field_type_value})", :white
        end
        
        unmatched_db_sections.delete(db_section)
      else
        say "\n#{section_type} section: '#{to_section['label']}'", :yellow
        say "  Would keep TO's existing data (#{to_section['profileAdminElements']&.length || 0} fields)", :white
      end
    end
    
    if unmatched_db_sections.any?
      say "\nNew sections that would be added:", :green
      unmatched_db_sections.each do |db_section|
        say "\n#{db_section.section_type} section: '#{db_section.label}'", :yellow
        say "  Would add #{db_section.profile_fields.count} new fields", :cyan
        
        db_section.profile_fields.order(:position).each do |field|
          say "    • #{field.label} (#{field.field_type_value})", :white
        end
      end
    end
    
    say "\n" + "="*60, :cyan
    say "Run 'thor profile_fields:push' to actually push to Slack", :yellow
  end

  desc "show", "display profile fields from DB in human-readable format"
  option :section, type: :string, desc: "Filter by section type"
  option :type, type: :string, desc: "Filter by field type"
  def show
    query = ProfileField.includes(:profile_section).order('profile_sections.position, profile_fields.position')
    
    query = query.joins(:profile_section).where(profile_sections: { section_type: options[:section] }) if options[:section]
    query = query.where(field_type: options[:type]) if options[:type]
    
    if query.empty?
      say "No profile fields found in database. Run 'thor profile_fields:dump' first.", :red
      return
    end
    
    current_section = nil
    
    query.each do |field|
      if current_section != field.profile_section
        current_section = field.profile_section
        say "\n#{current_section.label} (#{current_section.section_type})", [:bold, :yellow]
        say "=" * 60, :yellow
      end
      
      visibility_color = field.is_hidden ? :red : :green
      say "  [#{field.position}] #{field.label}", [:bold, visibility_color]
      say "      Type: #{field.field_type} | Key: #{field.element_key}", :white
      say "      Slack ID: #{field.slack_id} | Legacy: #{field.legacy_field_id}", :cyan
      say "      Hidden: #{field.is_hidden} | Editable: #{field.can_edit}", :white
      say "      Visibility: #{field.default_visibility}", :white
      say "      Hint: #{field.hint}", :white if field.hint.present?
      
      if field.person_field?
        say "      Inverse: #{field.inverse_label}", :magenta if field.inverse_label
      end
      
      if field.permissions
        api_perms = field.permissions['api']
        say "      API Permissions: #{api_perms.join(', ')}", :cyan if api_perms&.any?
      end
      
      say ""
    end
    
    say "\nTotal: #{ProfileSection.count} sections, #{ProfileField.count} fields", :green
  end

  desc "diff", "compare database with current Slack workspace"
  def diff
    slack_sections = fetch_or_fail("profile fields from Slack") do
      from_xoxd_client.get_admin_profile_sections
    end
    return unless slack_sections
    db_sections = ProfileSection.includes(:profile_fields).order(:position)
    
    say "\n=== Comparison ===\n", :cyan
    say "Slack: #{slack_sections.length} sections", :white
    say "DB:    #{db_sections.count} sections", :white
    
    slack_section_ids = slack_sections.map { |s| s['id'] }.to_set
    db_section_ids = db_sections.map(&:slack_id).to_set
    
    only_in_slack = slack_section_ids - db_section_ids
    if only_in_slack.any?
      say "\n--- Sections only in Slack ---", :yellow
      only_in_slack.each do |sid|
        section = slack_sections.find { |s| s['id'] == sid }
        say "  #{section['label']} (#{sid})", :red
      end
    end
    
    only_in_db = db_section_ids - slack_section_ids
    if only_in_db.any?
      say "\n--- Sections only in DB ---", :yellow
      only_in_db.each do |sid|
        section = db_sections.find { |s| s.slack_id == sid }
        say "  #{section.label} (#{sid})", :red
      end
    end
    
    slack_field_ids = slack_sections.flat_map { |s| 
      (s['profileAdminElements'] || []).map { |e| e['id'] } 
    }.to_set
    db_field_ids = ProfileField.pluck(:slack_id).to_set
    
    say "\nSlack: #{slack_field_ids.length} fields", :white
    say "DB:    #{db_field_ids.count} fields", :white
    
    only_in_slack_fields = slack_field_ids - db_field_ids
    if only_in_slack_fields.any?
      say "\n--- Fields only in Slack ---", :yellow
      only_in_slack_fields.each do |fid|
        slack_sections.each do |section|
          field = (section['profileAdminElements'] || []).find { |e| e['id'] == fid }
          if field
            say "  #{field['label']} (#{field['type']}) in #{section['label']}", :red
          end
        end
      end
    end
    
    only_in_db_fields = db_field_ids - slack_field_ids
    if only_in_db_fields.any?
      say "\n--- Fields only in DB ---", :yellow
      only_in_db_fields.each do |fid|
        field = ProfileField.includes(:profile_section).find_by(slack_id: fid)
        if field
          say "  #{field.label} (#{field.field_type}) in #{field.profile_section.label}", :red
        end
      end
    end
    
    if only_in_slack.empty? && only_in_db.empty? && 
       only_in_slack_fields.empty? && only_in_db_fields.empty?
      say "\n✓ Database and Slack are in sync!", :green
    else
      say "\n⚠ Database and Slack have differences", :yellow
    end
  end

  desc "stats", "show statistics about imported profile fields"
  def stats
    say "\n=== Profile Fields Statistics ===\n", :cyan
    
    say "Total Sections: #{ProfileSection.count}", :green
    say "Total Fields: #{ProfileField.count}", :green
    
    say "\n--- Sections ---", :yellow
    ProfileSection.order(:position).each do |section|
      say "  #{section.position}. #{section.label} (#{section.section_type})", :cyan
      say "     Fields: #{section.profile_fields.count}", :white
    end
    
    say "\n--- Fields by Type ---", :yellow
    ProfileField.group(:field_type).count.each do |type, count|
      say "  #{type}: #{count}", :cyan
    end
    
    say "\n--- Fields by Visibility ---", :yellow
    ProfileField.group(:default_visibility).count.each do |visibility, count|
      say "  #{visibility || 'null'}: #{count}", :cyan
    end
    
    say "\n--- Editable Fields ---", :yellow
    ui_editable = ProfileField.where("permissions->>'ui' = 'true'").count
    api_editable = ProfileField.where("permissions->'api' != '[]'").count
    scim_managed = ProfileField.where(is_scim_managed: true).count
    
    say "  UI Editable: #{ui_editable}", :cyan
    say "  API Editable: #{api_editable}", :cyan
    say "  SCIM Managed: #{scim_managed}", :cyan
  end
  
  private
  
  def display_import_summary
    say "\nImport complete!", :green
    say "Total sections: #{ProfileSection.count}", :cyan
    say "Total fields: #{ProfileField.count}", :cyan
  end

  def merge_sections(to_sections, db_sections)
    result_sections = []
    unmatched_db_sections = db_sections.to_a.dup
    
    to_sections.each do |to_section|
      section_type = to_section['type']
      
      db_section = if STANDARD_SECTION_TYPES.include?(section_type)
        unmatched_db_sections.find { |s| s.section_type == section_type }
      else
        unmatched_db_sections.find { |s| s.section_type == section_type && s.label == to_section['label'] }
      end
      
      if db_section
        say "  Merging #{section_type} section: '#{to_section['label']}' (#{db_section.profile_fields.count} fields from DB)", :cyan
        
        merged_section = to_section.dup
        
        to_fields_by_key = {}
        to_section['profileAdminElements']&.each do |field|
          to_fields_by_key[field['elementKey']] = field
        end
        
        merged_fields = []
        position = 1
        
        db_section.profile_fields.order(:position).each do |db_field|
          to_field = to_fields_by_key[db_field.element_key]
          
          if to_field
            say "    Updating field: #{db_field.label}", :white
            merged_field = SectionBuilder.build_field_data(db_field, to_field['id'], to_field['legacyFieldId'])
          else
            say "    Adding new field: #{db_field.label}", :yellow
            merged_field = SectionBuilder.build_field_data(db_field, nil, nil)
          end
          
          merged_field['order'] = position
          merged_fields << merged_field
          position += 1
        end
        
        merged_section['profileAdminElements'] = merged_fields
        result_sections << merged_section
        
        unmatched_db_sections.delete(db_section)
      else
        say "  Keeping TO's #{section_type} section unchanged: '#{to_section['label']}'", :white
        result_sections << to_section
      end
    end
    
    unmatched_db_sections.each do |db_section|
      say "  Adding new section from DB: '#{db_section.label}' (#{db_section.section_type}, #{db_section.profile_fields.count} fields)", :green
      
      new_section = {
        'label' => db_section.label,
        'order' => result_sections.length + 1,
        'type' => db_section.section_type,
        'isHidden' => db_section.is_hidden,
        'canChangeHidden' => db_section.can_change_hidden,
        'canEdit' => db_section.can_edit,
        'profileAdminElements' => []
      }
      
      position = 1
      db_section.profile_fields.order(:position).each do |db_field|
        say "    Adding field: #{db_field.label}", :yellow
        merged_field = SectionBuilder.build_field_data(db_field, nil, nil)
        merged_field['order'] = position
        new_section['profileAdminElements'] << merged_field
        position += 1
      end
      
      result_sections << new_section
    end
    
    result_sections
  end
end
