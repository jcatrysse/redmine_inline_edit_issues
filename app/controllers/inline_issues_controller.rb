class InlineIssuesController < ApplicationController

  before_action :find_project, :only => [:edit_multiple]
  before_action :retrieve_query, :get_ids_before_edit, :only => [:edit_multiple]
  before_action :find_projects, :only => [:edit_multiple]
  # The issues come from the submitted form, so the permission is checked on their own projects:
  # @project when they share one, else @projects, where authorize requires it in every project
  before_action :find_issues_to_update, :only => [:update_multiple]
  # Declared once: a second `before_action :authorize` would replace this one and its :only list
  before_action :authorize, :only => [:edit_multiple, :update_multiple]
  before_action :check_attributes_editable, :only => [:update_multiple]

  helper :queries
  include QueriesHelper
  helper :sort
  include SortHelper
  include IssuesHelper
  include InlineIssuesHelper

  def edit_multiple
    @back_url = issue_list_url
    sort = params[:sort] || [['id', 'desc']]
    @query ||= IssueQuery.new(name: '_', project: @project)

    description_column = @query.columns.find { |c| c.name == :description }
    @query_inline_columns = description_column ? @query.inline_columns.insert(1, description_column) : @query.inline_columns
    sort_init(@query.sort_criteria.empty? ? [['id', 'desc']] : sort)
    sort_update(@query.sortable_columns)

    @query.sort_criteria = sort_criteria.to_a

    if @query.valid?
      @limit = per_page_option
      @issue_count = @query.issue_count
      @issue_pages = Paginator.new @issue_count, @limit, params['page']
      @offset ||= @issue_pages.offset

      @issues = @query.issues(:include => [:assigned_to, :tracker, :priority, :category, :fixed_version],
                              :order => sort_clause,
                              :offset => @offset,
                              :limit => @limit,
                              :conditions => inline_edit_condition)

      @ids = @issues.map(&:id)
      # The filter of the list can have changed in another tab, so that it leaves none of the selected issues
      raise Query::StatementInvalid if @ids.empty?

      @issue_count_by_group = issue_count_by_group
      @priorities = IssuePriority.active
    else
      flash[:error] = l('label_no_issues_selected')
      redirect_back_or_default @back_url and return
    end

     @update_url = @project ? update_multiple_inline_issues_path(:project_id => @project) : update_multiple_inline_issues_path(:ids => @ids)
  rescue ActiveRecord::RecordNotFound
    render_404
  rescue Query::StatementInvalid
    flash[:error] = l('label_no_issues_selected')
    redirect_back_or_default @back_url
  end

  def update_multiple
    @back_url = issue_list_url

    allow_edit_done_ratio = Setting.parent_issue_done_ratio != 'derived'
    allow_edit_dates = Setting.parent_issue_dates != 'derived'
    allow_edit_priority = Setting.parent_issue_priority != 'derived'

    # Perform issue updates
    errors = []
    @issues.each do |issue|
      issue.reload # To avoid stale issues

      # Check if the issue is a parent issue (has children)
      if issue.children.any? # Controleer of het een parent-taak is
        attribute_hash = params[:issues][issue.id.to_s].to_unsafe_hash

        # Block done_ratio if automatic calculation is enabled for parent tasks
        attribute_hash.delete('done_ratio') unless allow_edit_done_ratio

        # Block dates if automatic calculation is enabled for parent tasks
        unless allow_edit_dates
          attribute_hash.delete('start_date')
          attribute_hash.delete('due_date')
        end

        # Block priority if automatic calculation is enabled for parent tasks
        attribute_hash.delete('priority_id') unless allow_edit_priority

      else
        # If it's not a parent issue, update all fields as normal
        attribute_hash = params[:issues][issue.id.to_s].to_unsafe_hash
      end

      # The form submits every visible field: an unchanged priority is no choice of the user, and
      # assigning it would overrule a priority that a plugin derives (ITIL impact and urgency)
      attribute_hash.delete('priority_id') if attribute_hash['priority_id'].to_s == issue.priority_id.to_s

      # The form shows no input for it: an empty one would erase a description the user does not see
      attribute_hash.delete('description') unless inline_description_visible?(issue)

      # Perform the update, through the same safe attributes and workflow rules as the issue form
      issue.init_journal(User.current)
      issue.safe_attributes = attribute_hash
      unless issue.save
        errors += issue.errors.full_messages.map { |m| l(:label_issue) + " #{issue.id}: " + m }
      end
    end

    if errors.present?
      flash[:error] = errors.to_sentence
    else
      flash[:notice] = l(:notice_successful_update)
    end
    redirect_back_or_default @back_url
  end

  private

  # The list the user came from, or the issue list when back_url is absent or not on this site
  def issue_list_url
    validate_back_url(params[:back_url].to_s) || _project_issues_path(@project)
  end

  def get_ids_before_edit
    @ids = []
    if params[:ids].present?
      if params[:ids].class.name == "Array"
        @ids = params[:ids]
      elsif params[:ids].class.name == "String"
        @ids = params[:ids].split(" ")
      end
    end
    # Like core's find_issues: no selection is not the whole list
    render_404 if @ids.empty?
  end

  # Finds the issues submitted in params[:issues] (keyed by issue id), like core's find_issues
  def find_issues_to_update
    issue_ids = params[:issues].respond_to?(:keys) ? params[:issues].keys.map(&:to_s).uniq : []
    @issues = Issue.where(:id => issue_ids).to_a
    raise ActiveRecord::RecordNotFound if @issues.empty? || @issues.size != issue_ids.size
    raise ::Unauthorized unless @issues.all?(&:visible?)
    # params[:issues][id], not params[:issues].values: Rails 6.1 (Redmine 5.1) returns raw hashes there
    return render_error(:status => 422) unless issue_ids.all? { |id| params[:issues][id].respond_to?(:to_unsafe_hash) }

    @projects = @issues.filter_map(&:project).uniq
    @project = @projects.first if @projects.size == 1
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  def check_attributes_editable
    raise ::Unauthorized unless @issues.all?(&:attributes_editable?)
  end

  def find_project
    @project = Project.find(params[:project_id]) if params[:project_id].present?
    # @projects = params[:projects_id].present? ? Project.find(params[:projects_id]) : (params[:ids].present? ? Issue.find(params[:ids]).map(&:project_id).uniq : nil)
  end

  def find_projects
    issues = Issue.find(@ids)
    @ids = issues.map(&:id)
    @projects = issues.map(&:project).uniq
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  # Returns the issue count by group or nil if query is not grouped
  def issue_count_by_group
    r = nil
    if @query.grouped?
      begin
        # Rails3 will raise an (unexpected) RecordNotFound if there's only a nil group value
        r = Issue.visible.
            joins(:status, :project).
            where(@query.statement).
            joins(joins_for_order_statement(@query.group_by_statement)).
            group(@query.group_by_statement).
            where(inline_edit_condition).
            count
      rescue ActiveRecord::RecordNotFound
        r = {nil => @query.issue_count}
      end
      c = @query.group_by_column
      if c.is_a?(QueryCustomFieldColumn)
        r = r.keys.inject({}) { |h, k| h[c.custom_field.cast_value(k)] = r[k]; h }
      end
    end
    r
  rescue ::ActiveRecord::StatementInvalid => e
    raise Query::StatementInvalid.new(e.message)
  end

  # Additional joins required for the given sort options
  def joins_for_order_statement(order_options)
    joins = []

    if order_options
      if order_options.include?('authors')
        joins << "LEFT OUTER JOIN #{User.table_name} authors ON authors.id = #{queried_table_name}.author_id"
      end
      order_options.scan(/cf_\d+/).uniq.each do |name|
        column = @query.available_columns.detect { |c| c.name.to_s == name } # Use @query.available_columns
        join = column && column.custom_field.join_for_order_statement
        joins << join if join
      end
    end

    joins.any? ? joins.join(' ') : nil
  end

end
