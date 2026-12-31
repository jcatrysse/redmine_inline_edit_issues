module InlineIssuesHelper
  include CustomFieldsHelper
  include ProjectsHelper

  def inline_project_id
    @project.present? ? @project.id : ""
  end

  # Issue attribute behind each editable column, to leave out what safe_attributes= would ignore
  INLINE_EDIT_ATTRIBUTES = {
    :tracker => 'tracker_id', :status => 'status_id', :priority => 'priority_id', :subject => 'subject',
    :assigned_to => 'assigned_to_id', :urgency_id => 'urgency_id', :impact_id => 'impact_id',
    :estimated_hours => 'estimated_hours', :start_date => 'start_date', :due_date => 'due_date',
    :done_ratio => 'done_ratio', :is_private => 'is_private', :description => 'description',
    :category => 'category_id', :fixed_version => 'fixed_version_id'
  }.freeze

  # The update refuses issues the user cannot edit, so they are shown as text
  def inline_editable?(issue)
    issue.attributes_editable? && User.current.allowed_to?(:issues_inline_edit, issue.project)
  end

  # redmine_view_issue_description, when installed, refuses the page of an issue to some who
  # see it in a list, and leaves its description out there
  def inline_description_visible?(issue)
    !issue.respond_to?(:detail_access_granted?) || issue.detail_access_granted?(User.current)
  end

  # The options of a select with the issue's own value among them (a shared version, a tracker
  # the project no longer has): a select without it submits its first option
  def options_with_current(options, name, value)
    value.nil? || options.any? { |_, id| id == value } ? options : options + [[name, value]]
  end

  def column_form_content(column, issue, f)
    attribute = INLINE_EDIT_ATTRIBUTES[column.name]
    if !inline_editable?(issue) || (attribute && !issue.safe_attribute?(attribute))
      column_content(column, issue)
    elsif column.class.name == "QueryCustomFieldColumn"
      custom_field_values = issue.editable_custom_field_values
      value = custom_field_values.detect { |cfv| cfv.custom_field_id == column.custom_field.id }
      value.present? ? custom_field_tag(:issues, value, issue, f) : column_content(column, issue)
    else
      case column.name
      when :tracker
        f.select :tracker_id, options_with_current(issue.project.trackers.collect { |t| [t.name, t.id] }, issue.tracker.name, issue.tracker_id)
      when :status
        # Like the issue form: without a workflow transition the status is not editable
        statuses = issue.new_statuses_allowed_to
        statuses.present? ? f.select(:status_id, statuses.collect { |p| [p.name, p.id] }) : column_content(column, issue)
      when :priority
        f.select :priority_id, options_with_current(@priorities.collect { |p| [p.name, p.id] }, issue.priority.name, issue.priority_id)
      when :subject
        f.text_field :subject, size: 20
      when :assigned_to
        f.select :assigned_to_id, principals_options_for_select(issue.assignable_users, issue.assigned_to), :include_blank => true
      when :urgency_id
        if defined?(RedmineItilPriority) && RedmineItilPriority.settings_for(issue.project, issue.tracker)
          f.select :urgency_id, [["", ""]] + RedmineItilPriority.urgency_options(issue.project, issue.tracker)
        else
          column_content(column, issue)
        end
      when :impact_id
        if defined?(RedmineItilPriority) && RedmineItilPriority.settings_for(issue.project, issue.tracker)
          f.select :impact_id, [["", ""]] + RedmineItilPriority.impact_options(issue.project, issue.tracker)
        else
          column_content(column, issue)
        end
      when :estimated_hours
        f.text_field :estimated_hours, size: 3
      when :start_date
        f.date_field(:start_date, size: 8) +
            calendar_for('issues_' + issue.id.to_s + '_start_date')
      when :due_date
        f.date_field(:due_date, size: 8) +
            calendar_for('issues_' + issue.id.to_s + '_due_date')
      when :done_ratio
        f.select :done_ratio, options_with_current((0..10).to_a.collect { |r| ["#{r * 10} %", r * 10] }, "#{issue.done_ratio} %", issue.done_ratio)
      when :is_private
        f.check_box :is_private
      when :description
        inline_description_visible?(issue) ? f.text_area(:description) : column_content(column, issue)
      when :category
        f.select :category_id, [["", ""]] + issue.project.issue_categories.collect { |t| [t.name, t.id] }
      when :fixed_version
        f.select :fixed_version_id, options_with_current([["", ""]] + issue.project.versions.collect { |t| [t.name, t.id] }, issue.fixed_version&.name, issue.fixed_version_id)
      else
        column_content(column, issue)
      end
    end
  end

  def column_display_text(column, issue)
    column_content(column, issue)
  end

  def format_column_value(value)
    case value.class.name
    when 'Time'
      format_time(value)
    when 'Date'
      format_date(value)
    when 'Float'
      sprintf "%.2f", value
    when 'TrueClass'
      l(:general_text_Yes)
    when 'FalseClass'
      l(:general_text_No)
    else
      if value.respond_to?(:name)
        h(value.name)
      elsif value.respond_to?(:title)
        h(value.title)
      else
        h(value)
      end
    end
  end

  def column_total(column, issues)
    case column.name
    when :estimated_hours
      totalEstHours(issues)
    when :spent_hours
      totalSpentHours(issues)
    end
  end

  def group_column_total(column, issues, group)
    case column.name
    when :estimated_hours
      totalGroupEstHours(issues, group)
    when :spent_hours
      totalGroupSpentHours(issues, group)
    end
  end

  def inline_edit_condition
    cond = "issues.id in (#{@ids.map { |i| i.to_i }.join(',')})"
  end

  def group_class_name(group)
    begin
      if group.present?
        # strip out white spaces from the group name
        "group_" + group.name.gsub(/\s+/, "")
      else
        ""
      end
    rescue
      ""
    end
  end

  def group_total_name(group, column)
    if group.present? && column.present?
      "#{group_class_name(group)}_total_#{column.name}"
    else
      ""
    end
  end

  private

  # A value redmine_issue_field_visibility hides from the user is not in the total either
  def estimated_hours_shown?(issue)
    issue.estimated_hours.present? &&
      !(issue.respond_to?(:hidden_core_field?) && issue.hidden_core_field?('estimated_hours'))
  end

  def totalEstHours(issues)
    estTotal = 0
    issues.each { |i| estTotal += i.estimated_hours if estimated_hours_shown?(i) }
    sprintf "%.2f", estTotal
  end

  def totalSpentHours(issues)
    spentTotal = 0
    issues.each { |i| spentTotal += i.spent_hours if i.spent_hours.present? }
    sprintf "%.2f", spentTotal
  end

  def totalGroupEstHours(issues, group)
    estTotal = 0
    issues.each do |i|
      if estimated_hours_shown?(i) && @query.group_by_column.value(i) == group
        estTotal += i.estimated_hours
      end
    end
    sprintf "%.2f", estTotal
  end

  def totalGroupSpentHours(issues, group)
    spentTotal = 0
    issues.each do |i|
      if i.spent_hours.present? && @query.group_by_column.value(i) == group
        spentTotal += i.spent_hours
      end
    end
    sprintf "%.2f", spentTotal
  end


  #####
  # Return custom field html tag corresponding to its format
  #####
  def custom_field_tag(name, custom_value, issue, _f)
    custom_field = custom_value.custom_field
    field_name = "#{name}[#{issue.id}][custom_field_values][#{custom_field.id}]"
    field_name << "[]" if custom_field.multiple?
    field_id = "#{name}_#{issue.id}_custom_field_values_#{custom_field.id}"

    css = custom_field.css_classes
    placeholder = custom_field.description
    placeholder&.tr!("\n", " ") if custom_field.field_format != "text"
    data = nil
    if custom_field.full_text_formatting?
      css += " wiki-edit"
      data = { :auto_complete => true }
    end

    tag = custom_field.format.edit_tag(
      self,
      field_id,
      field_name,
      custom_value,
      :class => css,
      :placeholder => placeholder,
      :data => data
    )

    if custom_field.field_format == "sql_search"
      params_map = {}
      if custom_field.respond_to?(:form_params) && custom_field.form_params.present?
        params_map = Hash[
          custom_field.form_params.to_s.each_line.map do |str|
            key, value = str.split("=", 2)
            next unless key && value
            adjusted = value.gsub("$('#issue_custom_field_values_#{custom_field.id}')", "$('##{field_id}')")
            [key.strip, adjusted.strip]
          end.compact
        ]
      end

      options_map = {
        search_by_click: custom_field.respond_to?(:search_by_click) ? (custom_field.search_by_click || 0) : 0,
        strict_selection: custom_field.respond_to?(:strict_selection) ? (custom_field.strict_selection || 0) : 0,
        strict_error_message: custom_field.respond_to?(:strict_error_message) ? (custom_field.strict_error_message || 'it is not valid value') : 'it is not valid value'
      }

      tag << javascript_tag(
        "observeSqlField('#{field_id}', '#{Redmine::Utils.relative_url_root}/custom_sql_search/search?project_id=#{issue.project_id}&issue_id=#{issue.id}&custom_field_id=#{custom_field.id}', #{params_map.to_json}, #{options_map.to_json})"
      )
    end

    tag
  end

end
