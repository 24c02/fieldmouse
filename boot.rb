require "bundler"
Bundler.require(:default)
require "dotenv"
Dotenv.load
require 'active_record'
require "active_support/all"
require_relative "xoxd_client"

loader = Zeitwerk::Loader.new

ActiveRecord::Base.establish_connection(
  adapter: 'sqlite3',
  database: 'db.db'
)

ActiveRecord::Base.logger = Logger.new(STDOUT) if ENV["NOISE"]

loader.push_dir('models')
loader.setup

require_relative "base_cli"
