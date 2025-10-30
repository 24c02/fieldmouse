require_relative './boot'

class DB < Thor
  desc "migrate", "plot and schema!"
  def migrate = ActiveRecord::Base.connection.pool.migration_context.migrate
end