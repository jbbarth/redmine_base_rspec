ENV['RAILS_ENV'] ||= 'test'

# load simplecov
if ENV['COVERAGE']
  require 'simplecov'
  SimpleCov.start 'rails' do
    coverage_dir 'tmp/coverage'
    ###    require "pry"
    ###    binding.pry
    # exclude core dirs coverage
    add_filter do |file|
      file.filename.include?('/lib/plugins/') ||
        !file.filename.include?('/plugins/')
    end
  end
end

# load rails/redmine
# The Redmine root is looked up from the working directory rather than from __FILE__,
# which resolves outside of the Redmine directory when the plugin is symlinked
require 'pathname'
redmine_root = Pathname(Dir.pwd).ascend.find { |dir| dir.join('config/environment.rb').exist? }
raise "Unable to find a Redmine root from #{Dir.pwd}: run the specs from the Redmine directory" unless redmine_root

require redmine_root.join('config/environment').to_s

require File.expand_path("#{::Rails.root}/test/object_helpers", __FILE__)
include ObjectHelpers
include Redmine::QuoteReply::Helper if Redmine::VERSION::MAJOR >= 6

# test gems
require 'rspec/rails'
# require 'rspec/autorun'
require 'rspec/mocks'
require 'rspec/mocks/standalone'

module AssertSelectRoot
  def document_root_element
    html_document.root
  end
end

# Chrome >= 158 rejects the "*" origin that Capybara 3.40.0 passes to Storage.clearDataForOrigin
# when resetting sessions (https://github.com/teamcapybara/capybara/issues/2865)
require 'capybara/selenium/driver'
if Gem::Version.new(Capybara::VERSION) <= Gem::Version.new('3.40.0')
  module ClearStorageWithoutWildcardOrigin
    private

    def execute_cdp(cmd, params = {})
      return super unless cmd == 'Storage.clearDataForOrigin' && params[:origin] == '*'

      types = params[:storageTypes].to_s.split(',')
      super('Network.clearBrowserCookies') if types.delete('cookies')

      origin = Capybara.current_session.server&.base_url
      super(cmd, params.merge(origin: origin, storageTypes: types.join(','))) if origin && types.any?
    end
  end
  Capybara::Selenium::Driver::ChromeDriver.prepend(ClearStorageWithoutWildcardOrigin)
end

# rspec base config
RSpec.configure do |config|
  config.mock_with :rspec
  config.filter_run :focus => true
  config.run_all_when_everything_filtered = true
  if Redmine::VERSION::MAJOR >= 6
    config.fixture_paths = "#{::Rails.root}/test/fixtures"
  else
    config.fixture_path = "#{::Rails.root}/test/fixtures"
  end
  config.use_transactional_fixtures = true
  config.infer_spec_type_from_file_location!
  config.include AssertSelectRoot, :type => :request
  # Disable sudo mode in tests, mirroring Redmine core's test_helper
  config.before(:each) do
    allow(Redmine::SudoMode).to receive(:enabled?).and_return(false)
  end
  config.before(:each, type: :system) do
    driven_by(
      :selenium,
      using: :headless_chrome,
      screen_size: [1024, 900]
    )
    Capybara.default_max_wait_time = 10
  end
  if Redmine::VERSION::MAJOR >= 5
    Rails.application.load_tasks
    config.before(:suite) do
      # Run Zeitwerk check before the suite runs
      expect {
        Rake::Task['zeitwerk:check'].invoke
      }.to_not raise_error
    end
  end
end

def with_settings(options, &block)
  saved_settings = options.keys.inject({}) do |h, k|
    h[k] = case Setting[k]
           when Symbol, false, true, nil
             Setting[k]
           else
             Setting[k].dup
           end
    h
  end
  options.each { |k, v| Setting[k] = v }
  yield
ensure
  saved_settings.each { |k, v| Setting[k] = v } if saved_settings
end

def log_user(login, password)
  return if User.current.logged? && User.current.login == login

  visit '/login'
  if current_path != '/login'
    page.reset_session!
    visit '/login'
    expect(page).to have_current_path('/login', wait: true)
  end

  if Redmine::Plugin.installed?(:redmine_omniauth_cas) &&
     Setting["plugin_redmine_omniauth_cas"]["enabled"] == 'true' &&
     Setting["plugin_redmine_omniauth_cas"]["cas_server"].present?
    click_on("ou s'authentifier par login / mot de passe")
  end

  if Redmine::Plugin.installed?(:redmine_omniauth_oidc) &&
     RedmineOmniauthOidc.enabled? && RedmineOmniauthOidc.oidc_issuer_url.present?
    click_on("ou s'authentifier par login / mot de passe")
  end

  within('#login-form form') do
    fill_in 'username', with: login
    fill_in 'password', with: password
    find('input[name=login]').click
  end
  expect(page).to have_current_path('/my/page', wait: true)
end

def log_out
  post '/logout'
  assert_redirected_to '/'
  follow_redirect!
  assert_response :success
end

def assert_mail_body_match(expected, mail, message = nil)
  if expected.is_a?(String)
    expect(mail_body(mail)).to include(expected)
  else
    assert_match expected, mail_body(mail), message
  end
end

def assert_mail_body_no_match(expected, mail, message = nil)
  if expected.is_a?(String)
    expect(mail_body(mail)).to_not include expected
  else
    assert_no_match expected, mail_body(mail), message
  end
end

def mail_body(mail)
  mail.parts.first.body.encoded
end

def uploaded_test_file(name, mime)
  fixture_file_upload("#{::Rails.root}/test/fixtures/files/#{name}", mime, true)
end
