class BaseCLI < Thor
  include Thor::Actions

  no_commands do
    def from_client
      @from_client ||= Slack::Web::Client.new(token: env!('FROM_TOKEN'))
    end

    def from_xoxd_client
      @from_xoxd_client ||= XOXDClient.new(env!('FROM_URL'), env!('FROM_XOXD_TOKEN'), env!('FROM_XOXC_TOKEN'))
    end

    def to_client
      @to_client ||= Slack::Web::Client.new(token: env!('TO_TOKEN'))
    end

    def to_xoxd_client
      @to_xoxd_client ||= XOXDClient.new(env!('TO_URL'), env!('TO_XOXD_TOKEN'), env!('TO_XOXC_TOKEN'))
    end

    def env!(key)
      ENV[key] || (raise ArgumentError, "please set #{key}")
    end

    def with_slack_api(action_msg)
      result = yield
      
      if result && result['ok']
        say "\n✓ #{action_msg} successful!", :green
        result
      else
        say "\n✗ #{action_msg} failed", :red
        say "Error: #{result['error']}" if result && result['error']
        nil
      end
    rescue => e
      say "\n✗ Exception occurred: #{e.message}", :red
      say e.backtrace.first(5).join("\n"), :red
      nil
    end

    def fetch_or_fail(resource_name)
      data = yield
      
      unless data
        say "Error: Failed to fetch #{resource_name}", :red
        return nil
      end
      
      say "Successfully fetched #{resource_name}", :cyan
      data
    end

    def save_record(record, success_msg)
      if record.save
        say "  ✓ #{success_msg}", :green
        true
      else
        say "  ✗ Failed: #{record.errors.full_messages.join(', ')}", :red
        false
      end
    end
  end
end
