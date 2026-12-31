require File.expand_path('../../test_helper', __FILE__)

class InlineIssuesControllerTest < Redmine::ControllerTest
  include RedmineInlineEditIssues::TestHelper
  fixtures(*INLINE_EDIT_FIXTURES)

  def setup
    User.current = nil
    grant_inline_edit(1)
  end

  def test_edit_multiple_should_require_login
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2]}
    assert_response 302
    assert_match %r{/login}, response.location
  end

  def test_edit_multiple_with_permission
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2]}
    assert_response :success
    assert_select 'form#inline_edit_form' do
      assert_select 'input[name=?][value=?]', 'issues[1][subject]', 'Cannot print recipes'
      assert_select 'input[name=?]', 'issues[2][subject]'
    end
  end

  def test_edit_multiple_buttons_should_be_translated
    User.find(2).update_attribute(:language, 'nl')
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2]}
    assert_response :success
    assert_select 'input#inline_edit_reset[type=reset][value=?]', ::I18n.t(:button_reset, :locale => :nl)
    # shown by the JS tooltip for an empty original value
    assert_select 'div#field_original[data-blank=?]', ::I18n.t(:label_none, :locale => :nl)
    assert_select 'h2', :text => 'Inline bewerken'
  end

  def test_edit_multiple_without_permission_should_be_refused
    @request.session[:user_id] = 3
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2]}
    assert_response 403
  end

  def test_edit_multiple_should_show_workflow_read_only_fields_as_text
    WorkflowPermission.create!(:role_id => 1, :tracker_id => 1, :old_status_id => 1,
                               :field_name => 'subject', :rule => 'readonly')
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2]}
    assert_response :success
    assert_select 'input[name=?]', 'issues[1][subject]', 0
    assert_select 'tr#issue-1 td.subject', :text => /Cannot print recipes/
    assert_select 'select[name=?]', 'issues[1][status_id]'
    # issue 2 is a feature request (tracker 2): the rule does not apply
    assert_select 'input[name=?]', 'issues[2][subject]'
  end

  def test_edit_multiple_should_show_the_status_as_text_without_workflow_transitions
    WorkflowTransition.where(:role_id => 1).delete_all
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2]}
    assert_response :success
    assert_select 'select[name=?]', 'issues[1][status_id]', 0
    assert_select 'tr#issue-1 td.status', :text => /New/
    assert_select 'input[name=?]', 'issues[1][subject]'
  end

  def test_edit_multiple_should_show_custom_fields_as_inputs_or_read_only_values
    WorkflowPermission.create!(:role_id => 1, :tracker_id => 1, :old_status_id => 1,
                               :field_name => '2', :rule => 'readonly')
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 3], :set_filter => '1',
                                    :c => ['subject', 'cf_2', 'cf_8']}
    assert_response :success
    assert_select 'input[name=?]', 'issues[1][custom_field_values][2]', 0
    assert_select 'tr#issue-1 td.cf_2', :text => /125/
    assert_select 'input[name=?][value=?]', 'issues[1][custom_field_values][8]', '2009-12-01'
  end

  def test_edit_multiple_should_show_issues_whose_attributes_are_not_editable_as_text
    grant_inline_edit(2)
    Role.find(2).remove_permission!(:edit_issues)
    Role.find(2).add_permission!(:edit_own_issues)
    @request.session[:user_id] = 3
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2]}
    assert_response :success
    assert_select 'tr#issue-1'
    assert_select 'tr#issue-1 input, tr#issue-1 select, tr#issue-1 textarea', 0
  end

  def test_edit_multiple_should_show_issues_of_a_project_without_the_permission_as_text
    # issue 5 is in subproject1, where jsmith has no role and so no inline edit permission
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 5]}
    assert_response :success
    assert_select 'input[name=?]', 'issues[1][subject]'
    assert_select 'tr#issue-5'
    assert_select 'tr#issue-5 input, tr#issue-5 select, tr#issue-5 textarea', 0
  end

  def test_edit_multiple_grouped_should_render_core_group_rows
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2, 3], :set_filter => '1',
                                    :group_by => 'tracker', :c => ['subject', 'estimated_hours']}
    assert_response :success
    assert_select 'tr.group span.expander', 2
    assert_select 'tr.group span.badge.badge-count.count', 2
    if Redmine::VERSION::MAJOR >= 6
      # core's toggleRowGroup and collapse/expand all switch the SVG icon of the expander
      assert_select 'tr.group span.expander svg use[href$=?]', '#icon--angle-down', 2
    end
    # a totals row is not a group header: collapse/expand all would look for its expander
    assert_select 'tr.inline_group_totals', 2
    assert_select 'tr.group.inline_group_totals', 0
  end

  def test_edit_multiple_should_return_to_the_list_when_the_filter_leaves_no_selected_issue
    @request.session[:user_id] = 2
    ['tracker', ''].each do |group_by|
      get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2], :set_filter => '1', :group_by => group_by,
                                      :f => ['subject'], :op => {:subject => '~'}, :v => {:subject => ['no such subject']},
                                      :back_url => '/projects/ecookbook/issues'}
      assert_redirected_to '/projects/ecookbook/issues'
      assert_equal 'No issues selected', flash[:error]
    end
  end

  def test_edit_multiple_should_link_back_to_the_list_the_user_came_from
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2],
                                    :back_url => '/projects/ecookbook/issues?query_id=1'}
    assert_response :success
    assert_select '#inline_edit_form a[href=?]', '/projects/ecookbook/issues?query_id=1', :text => 'Cancel'
    assert_select 'input[name=back_url][value=?]', '/projects/ecookbook/issues?query_id=1'
  end

  def test_edit_multiple_should_link_to_the_issue_list_when_back_url_is_not_on_this_site
    @request.session[:user_id] = 2
    ['https://other.example/', '//other.example/', 'javascript:void(0)'].each do |back_url|
      get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2], :back_url => back_url}
      assert_response :success
      assert_select '#inline_edit_form a[href=?]', '/projects/ecookbook/issues', :text => 'Cancel'
      assert_select 'input[name=back_url][value=?]', '/projects/ecookbook/issues'
    end
  end

  def test_edit_multiple_without_project_and_back_url_should_link_to_all_issues
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:ids => [1, 2]}
    assert_response :success
    assert_select '#inline_edit_form a[href=?]', '/issues', :text => 'Cancel'
  end

  def test_edit_multiple_without_selected_issues_should_stay_on_this_site
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2], :set_filter => '1',
                                    :f => ['subject'], :op => {:subject => '~'}, :v => {:subject => ['no such subject']},
                                    :back_url => 'https://other.example/'}
    assert_redirected_to '/projects/ecookbook/issues'
  end

  def test_edit_multiple_should_not_show_an_issue_the_user_cannot_see
    grant_inline_edit(1, 2)
    @request.session[:user_id] = 3 # dlopper: member of project 1 only
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 4], :set_filter => '1', :c => ['subject']}
    assert_response :success
    assert_select 'tr#issue-1'
    assert_select 'tr#issue-4', 0
    assert_not_include 'Issue on project 2', response.body
  end

  # A test of its own: Rails 6.1 (Redmine 5.1) keeps the controller's instance variables between
  # two requests of one functional test, so @project of a first request would authorize this one
  def test_edit_multiple_without_project_should_refuse_an_issue_the_user_cannot_see
    grant_inline_edit(1, 2)
    @request.session[:user_id] = 3 # dlopper: member of project 1 only
    get :edit_multiple, :params => {:ids => [1, 4], :set_filter => '1', :c => ['subject']}
    assert_response 403
    assert_not_include 'Issue on project 2', response.body
  end

  def test_edit_multiple_across_projects_with_the_permission_in_each
    grant_inline_edit(1, 2)
    @request.session[:user_id] = 2 # jsmith: Manager in project 1, Developer in project 2
    get :edit_multiple, :params => {:ids => [1, 4], :set_filter => '1', :c => ['subject']}
    assert_response :success
    assert_select 'input[name=?]', 'issues[1][subject]'
    assert_select 'input[name=?]', 'issues[4][subject]'
  end

  def test_edit_multiple_without_ids_should_respond_with_404
    @request.session[:user_id] = 2
    [{}, {:ids => ''}, {:ids => ' '}, {:ids => ['']}, {:ids => {'a' => '1'}}].each do |ids|
      [{:project_id => 'ecookbook'}, {}].each do |project|
        get :edit_multiple, :params => project.merge(ids)
        assert_response :not_found, "#{project} #{ids}"
        assert_select 'form#inline_edit_form', 0
        assert_not_include 'Cannot print recipes', response.body
      end
    end
  end

  def test_edit_multiple_with_an_unknown_issue_should_respond_with_404
    @request.session[:user_id] = 2
    [['999'], ['1', '999'], 'abc'].each do |ids|
      get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => ids}
      assert_response :not_found, ids.to_s
    end
  end

  def test_edit_multiple_should_accept_the_ids_as_one_string
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => '1 2'}
    assert_response :success
    assert_equal %w[issue-1 issue-2], css_select('#inline_edit_form tr.issue').pluck('id').sort
  end

  def test_saving_the_unchanged_form_should_change_nothing
    @request.session[:user_id] = 2
    columns = %w[tracker status priority subject assigned_to category fixed_version start_date due_date
                 estimated_hours done_ratio is_private description]
    shared = Version.create!(:project_id => 5, :name => 'Shared', :sharing => 'system')
    Issue.where(:id => 1).update_all(:fixed_version_id => shared.id, :category_id => 1, :done_ratio => 35, :priority_id => 6)
    IssuePriority.find(6).update!(:active => false)
    Project.find(1).trackers = Tracker.where(:id => [2, 3]) # issue 1 is a bug (tracker 1)

    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1], :set_filter => '1', :c => columns}
    assert_response :success
    submitted = css_select('#inline_edit_form [name^="issues[1]"]').to_h do |field|
      value =
        case field.name
        when 'select' then (field.at_css('option[selected]') || field.at_css('option'))['value']
        when 'textarea' then field.text.delete_prefix("\n")
        else field['value']
        end
      [field['name'][/\[(\w+)\]\z/, 1], value]
    end
    submitted['is_private'] = '0' # the unticked checkbox
    assert_equal ['35', '6', '1', shared.id.to_s, '1'],
                 submitted.values_at('done_ratio', 'priority_id', 'tracker_id', 'fixed_version_id', 'category_id')
    assert_no_difference 'JournalDetail.count' do
      put :update_multiple, :params => {:project_id => 'ecookbook', :issues => {'1' => submitted}}
    end
    assert_equal 'Successful update.', flash[:notice]
  end

  # redmine_view_issue_description answers this for who may not open the page of an issue
  def test_the_description_of_an_issue_whose_page_is_refused_should_be_kept
    description = Issue.find(1).description
    Issue.any_instance.stubs(:detail_access_granted?).returns(false)
    @request.session[:user_id] = 2
    get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1], :set_filter => '1', :c => %w[subject description]}
    assert_response :success
    assert_select 'input[name=?]', 'issues[1][subject]'
    assert_select 'textarea[name=?]', 'issues[1][description]', 0
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline', :description => ''}}}
    assert_response :found
    Issue.any_instance.unstub(:detail_access_granted?)
    assert_equal ['Changed inline', description], Issue.where(:id => 1).pick(:subject, :description)
  end

  def test_the_totals_should_leave_out_hidden_estimated_hours
    Issue.where(:id => [1, 2]).update_all(:estimated_hours => 7.5)
    params = {:project_id => 'ecookbook', :ids => [1, 2], :set_filter => '1', :group_by => 'project', :c => %w[subject estimated_hours]}
    @request.session[:user_id] = 2
    get :edit_multiple, :params => params
    assert_select 'td#total-estimated_hours', :text => '15.00'
    Issue.any_instance.stubs(:hidden_core_field?).returns(true) # redmine_issue_field_visibility
    get :edit_multiple, :params => params
    assert_response :success
    assert_select 'td#total-estimated_hours', :text => '0.00'
    assert_select 'tr.inline_group_totals td', :text => '0.00'
    assert_not_include '15.00', response.body
  end

  if Redmine::Plugin.installed?(:redmine_view_issue_description)
    def test_with_redmine_view_issue_description
      Issue.where(:id => [1, 2]).update_all(:assigned_to_id => nil)
      role = Role.find(1)
      role.add_permission!(:view_issue_description)
      role.set_permission_trackers(:view_issue_description, [2]) # issue 1 is a bug (tracker 1)
      role.save!
      descriptions = Issue.where(:id => [1, 2]).order(:id).pluck(:description)
      @request.session[:user_id] = 2
      get :edit_multiple, :params => {:project_id => 'ecookbook', :ids => [1, 2], :set_filter => '1', :c => %w[subject description]}
      assert_response :success
      assert_select 'textarea[name=?]', 'issues[1][description]', 0
      assert_select 'textarea[name=?]', 'issues[2][description]'
      assert_not_include descriptions.first, response.body
      put :update_multiple, :params => {:issues => {'1' => {:subject => 'One', :description => ''},
                                                    '2' => {:subject => 'Two', :description => 'Changed'}}}
      assert_equal [['One', descriptions.first], ['Two', 'Changed']],
                   Issue.where(:id => [1, 2]).order(:id).pluck(:subject, :description)
    end
  end

  if Redmine::Plugin.installed?(:redmine_issue_field_visibility)
    def test_with_redmine_issue_field_visibility
      grant_inline_edit(1, 2)
      hidden = {'estimated_hours' => '1', 'description' => '1', 'due_date' => '1'}
      Issue.where(:id => 1).update_all(:estimated_hours => 1)
      Issue.where(:id => 4).update_all(:estimated_hours => 77.25, :description => 'Not for a developer')
      @request.session[:user_id] = 2 # jsmith: Manager in project 1, Developer in project 2
      with_settings :plugin_redmine_issue_field_visibility => {'hiddenfields' => {'2' => hidden}} do
        get :edit_multiple, :params => {:ids => [1, 4], :set_filter => '1', :c => %w[subject estimated_hours description due_date]}
        assert_response :success
        assert_select 'input[name=?]', 'issues[1][estimated_hours]'
        assert_equal ['issues[4][subject]'], css_select('tr#issue-4 [name]').pluck('name')
        assert_select 'td#total-estimated_hours', :text => '1.00'
        assert_not_include 'Not for a developer', response.body
        put :update_multiple, :params => {:issues => {'4' => {:subject => 'Changed inline', :estimated_hours => '5',
                                                              :description => '', :due_date => '2030-01-01'}}}
      end
      assert_equal ['Changed inline', 77.25, 'Not for a developer', nil],
                   Issue.where(:id => 4).pick(:subject, :estimated_hours, :description, :due_date)
    end
  end

  def test_update_multiple_with_permission
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :back_url => '/projects/ecookbook/issues',
                                      :issues => {'1' => {:subject => 'Changed inline'}}}
    assert_redirected_to '/projects/ecookbook/issues'
    assert_equal 'Changed inline', Issue.find(1).subject
    assert_equal 'Successful update.', flash[:notice]
  end

  def test_update_multiple_should_return_to_the_issue_list_when_back_url_is_not_on_this_site
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook', :back_url => 'https://other.example/',
                                      :issues => {'1' => {:subject => 'Changed inline'}}}
    assert_redirected_to '/projects/ecookbook/issues'
    assert_equal 'Changed inline', Issue.find(1).subject
  end

  def test_update_multiple_without_permission_should_be_refused
    @request.session[:user_id] = 3
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline'}}}
    assert_response 403
    assert_equal 'Cannot print recipes', Issue.find(1).subject
  end

  def test_update_multiple_should_record_the_change_in_the_history
    @request.session[:user_id] = 2
    assert_difference 'Journal.count', 1 do
      put :update_multiple, :params => {:project_id => 'ecookbook',
                                        :issues => {'1' => {:subject => 'Changed inline'}}}
    end
    journal = Issue.find(1).journals.order(:id).last
    assert_equal User.find(2), journal.user
    assert_equal ['subject'], journal.details.map(&:prop_key)
  end

  def test_update_multiple_should_refuse_an_issue_the_user_cannot_see
    grant_inline_edit(1, 2)
    @request.session[:user_id] = 3
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'4' => {:subject => 'Hacked', :author_id => '3'}}}
    assert_response 403
    issue = Issue.find(4)
    assert_equal 'Issue on project 2', issue.subject
    assert_equal 2, issue.author_id
  end

  def test_update_multiple_should_save_nothing_when_one_issue_is_not_visible
    grant_inline_edit(1, 2)
    @request.session[:user_id] = 3
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline'},
                                                  '4' => {:subject => 'Hacked'}}}
    assert_response 403
    assert_equal 'Cannot print recipes', Issue.find(1).subject
    assert_equal 'Issue on project 2', Issue.find(4).subject
  end

  def test_update_multiple_should_check_the_permission_on_the_project_of_the_issue
    # jsmith may inline edit in project 1 (Manager) but not in project 2 (Developer)
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'4' => {:subject => 'Changed inline'}}}
    assert_response 403
    assert_equal 'Issue on project 2', Issue.find(4).subject
  end

  def test_update_multiple_across_projects_should_need_the_permission_in_each_project
    # jsmith: inline edit in project 1 (Manager), only edit_issues in project 2 (Developer)
    assert Role.find(2).has_permission?(:edit_issues)
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline'},
                                                  '4' => {:subject => 'Changed inline too'}}}
    assert_response 403
    assert_equal 'Cannot print recipes', Issue.find(1).subject
    assert_equal 'Issue on project 2', Issue.find(4).subject
  end

  def test_update_multiple_across_projects_without_a_project_in_the_url
    grant_inline_edit(1, 2)
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:back_url => '/issues',
                                      :issues => {'1' => {:subject => 'Changed inline'},
                                                  '4' => {:subject => 'Changed inline too'}}}
    assert_redirected_to '/issues'
    assert_equal 'Changed inline', Issue.find(1).subject
    assert_equal 'Changed inline too', Issue.find(4).subject
  end

  def test_update_multiple_should_refuse_issues_whose_attributes_are_not_editable
    grant_inline_edit(2)
    Role.find(2).remove_permission!(:edit_issues)
    Role.find(2).add_permission!(:edit_own_issues)
    @request.session[:user_id] = 3
    # issue 1 was written by jsmith, not by dlopper
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline'}}}
    assert_response 403
    assert_equal 'Cannot print recipes', Issue.find(1).subject
  end

  def test_update_multiple_should_ignore_attributes_that_are_not_safe
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline', :author_id => '3',
                                                          :closed_on => '2001-01-01 00:00:00'}}}
    assert_response 302
    issue = Issue.find(1)
    assert_equal 'Changed inline', issue.subject
    assert_equal 2, issue.author_id
    assert_nil issue.closed_on
  end

  def test_update_multiple_should_not_assign_a_priority_that_was_not_changed
    # The form submits every visible field. A plugin that derives the priority (ITIL priority
    # from impact and urgency) takes an assigned priority for a choice of the user.
    @request.session[:user_id] = 2
    Issue.any_instance.expects(:priority_id=).never
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline', :priority_id => '4'}}}
    assert_response 302
    assert_equal 'Changed inline', Issue.find(1).subject
  end

  def test_update_multiple_should_assign_a_changed_priority
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:priority_id => '5'}}}
    assert_response 302
    assert_equal 5, Issue.find(1).priority_id
  end

  def test_update_multiple_should_respect_workflow_read_only_fields
    WorkflowPermission.create!(:role_id => 1, :tracker_id => 1, :old_status_id => 1,
                               :field_name => 'subject', :rule => 'readonly')
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline', :done_ratio => '30'}}}
    assert_response 302
    issue = Issue.find(1)
    assert_equal 'Cannot print recipes', issue.subject
    assert_equal 30, issue.done_ratio
  end

  def test_update_multiple_should_show_validation_errors
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :back_url => '/projects/ecookbook/issues',
                                      :issues => {'1' => {:subject => ''}}}
    assert_redirected_to '/projects/ecookbook/issues'
    assert_match /Issue 1: Subject cannot be blank/, flash[:error]
    assert_equal 'Cannot print recipes', Issue.find(1).subject
  end

  def test_update_multiple_without_issues_should_respond_with_404
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook'}
    assert_response 404
  end

  def test_update_multiple_with_an_unknown_issue_should_respond_with_404
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline'},
                                                  '999' => {:subject => 'Nothing'}}}
    assert_response 404
    assert_equal 'Cannot print recipes', Issue.find(1).subject
  end

  def test_update_multiple_with_an_issue_id_that_is_not_a_number_should_respond_with_404
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook',
                                      :issues => {'1' => {:subject => 'Changed inline'},
                                                  'abc' => {:subject => 'Nothing'}}}
    assert_response 404
    assert_equal 'Cannot print recipes', Issue.find(1).subject
  end

  def test_update_multiple_with_a_value_that_is_not_a_set_of_attributes_should_respond_with_422
    @request.session[:user_id] = 2
    put :update_multiple, :params => {:project_id => 'ecookbook', :issues => {'1' => 'Changed inline'}}
    assert_response 422
    assert_equal 'Cannot print recipes', Issue.find(1).subject
  end

  if defined?(Webhook) # Redmine 7
    include ActiveJob::TestHelper

    def test_update_multiple_should_send_the_issue_updated_webhook_with_the_journal
      adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      Role.find(1).add_permission!(:use_webhooks)
      # redmine_view_issue_description (a GEOxyz plugin) sends issue webhooks only to users who may
      # see the description; give the hook's user that permission where the plugin is installed
      if Redmine::Plugin.installed?(:redmine_view_issue_description)
        Role.find(1).add_permission!(:view_issue_description)
      end
      hook = Webhook.new(:url => 'https://example.com/hook', :user => User.find(2),
                         :projects => [Project.find(1)], :events => ['issue.updated'], :active => true)
      hook.save!(:validate => false)
      @request.session[:user_id] = 2
      with_settings :webhooks_enabled => '1' do
        assert_enqueued_jobs 1, :only => WebhookJob do
          put :update_multiple, :params => {:project_id => 'ecookbook',
                                            :issues => {'1' => {:subject => 'Changed inline'}}}
        end
      end
      hook_id, json = enqueued_jobs.detect { |job| job[:job] == WebhookJob }[:args]
      payload = ActiveSupport::JSON.decode(json)
      assert_equal hook.id, hook_id
      assert_equal 'issue.updated', payload['type']
      assert_equal 'Changed inline', payload.dig('data', 'issue', 'subject')
      assert_equal [['subject', 'Cannot print recipes', 'Changed inline']],
                   payload.dig('data', 'journal', 'details').map { |d| d.values_at('prop_key', 'old_value', 'value') }
    ensure
      ActiveJob::Base.queue_adapter = adapter
    end
  end
end
