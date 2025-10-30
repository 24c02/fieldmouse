require_relative './boot'

class Users < BaseCLI

  desc "dump_all", "dump all users' custom profile fields from FROM workspace (DANGEROUS)"
  option :limit, type: :numeric, default: 1000, desc: "Number of users to fetch per page"
  option :threads, type: :numeric, default: 10, desc: "Number of parallel threads for profile fetching"
  option :profile_rate_limit, type: :numeric, default: 90, desc: "Max profile.get requests/min (Tier 4: 100/min)"
  option :list_rate_limit, type: :numeric, default: 18, desc: "Max users.list requests/min (Tier 2: 20/min)"
  option :include_restricted, type: :boolean, default: false, desc: "Include multi-channel guests (is_restricted)"
  option :include_ultra_restricted, type: :boolean, default: false, desc: "Include single-channel guests (is_ultra_restricted)"
  option :skip_deleted, type: :boolean, default: false, desc: "Skip deleted users"
  option :force, type: :boolean, default: false, desc: "Re-dump users that already have profile data"
  option :start_cursor, type: :string, desc: "Resume users.list pagination from this cursor"
  def dump_all
    say "Fetching and processing users from FROM workspace...", :yellow
    say "  Using #{options[:threads]} threads", :cyan
    say "  Profile rate limit: #{options[:profile_rate_limit]}/min, List rate limit: #{options[:list_rate_limit]}/min", :cyan
    say "  Starting from cursor: #{options[:start_cursor]}", :cyan if options[:start_cursor]
    
    success_count = 0
    error_count = 0
    skipped_count = 0
    processed_count = 0
    cursor = options[:start_cursor]
    
    mutex = Mutex.new
    queue = Queue.new
    profile_rate_limiter = RateLimiter.new(options[:profile_rate_limit])
    list_rate_limiter = RateLimiter.new(options[:list_rate_limit])
    
    # Pagination thread - fetches users and queues them
    pagination_thread = Thread.new do
      begin
        loop do
          begin
            list_rate_limiter.wait
            mutex.synchronize { say "\nFetching next page of users...", :white }
            response = from_client.users_list(limit: options[:limit], cursor: cursor)
            
            members = response['members'] || []
            
            unless options[:include_restricted]
              members.reject! { |u| u['is_restricted'] }
            end
            
            unless options[:include_ultra_restricted]
              members.reject! { |u| u['is_ultra_restricted'] }
            end
            
            if options[:skip_deleted]
              members.reject! { |u| u['deleted'] }
            end
            
            mutex.synchronize { say "  Queueing #{members.size} users from this page (queue size: #{queue.size})", :white }
            
            members.each { |user| queue << user }
            
            cursor = response.dig('response_metadata', 'next_cursor')
            if cursor && !cursor.empty?
              mutex.synchronize { say "  Next cursor: #{cursor}, queue size: #{queue.size}", :cyan }
              sleep 0.5
            else
              break
            end
            
          rescue Slack::Web::Api::Errors::TooManyRequestsError => e
            retry_after = e.response.headers['retry-after'].to_i
            mutex.synchronize do
              say "  ⚠ Rate limited during pagination! Waiting #{retry_after} seconds...", :yellow
              say "  To resume from here, use: --start-cursor='#{cursor}'", :yellow
            end
            sleep retry_after
            retry
          end
        end
      ensure
        # Signal workers we're done fetching
        options[:threads].times { queue << :done }
      end
    end
    
    # Worker threads - process profiles
    workers = options[:threads].times.map do |i|
      Thread.new do
        loop do
          user = queue.pop
          break if user == :done
          
          user_id = user['id']
          user_name = user['name'] || user['real_name']
          
          mutex.synchronize do
            processed_count += 1
            say "\n[#{processed_count}] Processing #{user_id} (#{user_name})", :cyan
          end
          
          unless options[:force]
            existing = User.find_by(from_slack_id: user_id)
            if existing&.profile_data.present?
              mutex.synchronize do
                say "  ⏭ Already dumped, skipping", :yellow
                skipped_count += 1
              end
              next
            end
          end
          
          begin
            profile_rate_limiter.wait
            dump_single(user_id)
            mutex.synchronize { success_count += 1 }
          rescue Slack::Web::Api::Errors::TooManyRequestsError => e
            retry_after = e.response.headers['retry-after'].to_i
            mutex.synchronize do
              say "  ⚠ Rate limited! Waiting #{retry_after} seconds...", :yellow
            end
            sleep retry_after
            retry
          rescue => e
            mutex.synchronize do
              say "  ✗ Error: #{e.message}", :red
              error_count += 1
            end
          end
        end
      end
    end
    
    # Wait for all threads to finish
    pagination_thread.join
    workers.each(&:join)
    
    say "\n" + "="*50, :white
    say "✓ Successfully dumped: #{success_count}", :green
    say "⏭ Skipped (already dumped): #{skipped_count}", :yellow if skipped_count > 0
    say "✗ Errors: #{error_count}", :red if error_count > 0
  end

  desc "dump_single USER_ID", "dump a single user's custom profile fields from FROM workspace"
  def dump_single(user_id)
    profile_data = fetch_or_fail("profile for user #{user_id}") do
      from_client.users_profile_get(user: user_id)
    end
    return unless profile_data
    
    ActiveRecord::Base.transaction do
      user = User.find_or_initialize_by(from_slack_id: user_id)
      user.assign_attributes(
        slack_id: user_id,
        from_slack_id: user_id,
        profile_data: profile_data
      )
      
      save_record(user, "User profile saved to database")
    end
  end

  desc "restore_single FROM_USER_ID TO_USER_ID", "restore a user's profile from DB to TO workspace"
  def restore_single(from_user_id, to_user_id)
    user = User.find_by(from_slack_id: from_user_id)
    
    unless user
      say "Error: User #{from_user_id} not found in database. Run 'thor users:dump_single #{from_user_id}' first.", :red
      return
    end
    
    say "Mapping FROM field IDs to TO field IDs...", :yellow
    mapped_profile = map_profile_fields(user.profile_data)
    
    profile_only = { 'fields' => mapped_profile.dig('profile', 'fields') || {} }
    
    result = with_slack_api("Restore user profile") do
      to_client.users_profile_set(user: to_user_id, profile: profile_only)
    end
    
    user.update(to_slack_id: to_user_id, restored_at: Time.now) if result
  end

  desc "clear_past_restores", "clear restored_at for all users"
  def clear_past_restores
    count = User.where.not(restored_at: nil).count
    
    if count.zero?
      say "No users have been restored yet", :yellow
      return
    end
    
    User.update_all(restored_at: nil)
    say "✓ Cleared restored_at for #{count} users", :green
  end

  desc "restore_all", "restore all users' profiles to TO workspace (SLOW - rate limited to 30/min)"
  def restore_all
    # this is not multithreaded because with those tier negative 5 rate limits there is no hope
    users = User.where.not(profile_data: nil).where(restored_at: nil)
    
    say "Found #{users.count} users to restore", :yellow
    say "Rate limit: 10 updates/min per user, 30 profiles/min total", :yellow
    say "This will take approximately #{(users.count / 30.0 * 60).round} seconds (#{(users.count / 30.0).round(1)} minutes)", :yellow
    
    success_count = 0
    error_count = 0
    skipped_count = 0
    
    users.each_with_index do |user, index|
      user_id = user.slack_id
      skipped = false
      
      say "\n[#{index + 1}/#{users.count}] Restoring #{user_id}...", :cyan
      
      begin
        # Check if user exists in TO workspace first
        begin
          to_client.users_info(user: user_id)
        rescue Slack::Web::Api::Errors::SlackError => e
          if e.message.include?('user_not_found')
            say "  ⏭ User not found in TO workspace, skipping", :yellow
            skipped_count += 1
            skipped = true
            next
          else
            raise
          end
        end
        
        mapped_profile = map_profile_fields(user.profile_data)
        profile_only = { 'fields' => mapped_profile.dig('profile', 'fields') || {} }
        
        to_client.users_profile_set(user: user_id, profile: profile_only)
        
        user.update(to_slack_id: user_id, restored_at: Time.now)
        success_count += 1
        say "  ✓ Restored", :green
        
      rescue Slack::Web::Api::Errors::TooManyRequestsError => e
        retry_after = e.response.headers['retry-after'].to_i
        say "  ⚠ Rate limited! Waiting #{retry_after} seconds...", :yellow
        sleep retry_after
        retry
      rescue => e
        say "  ✗ Error: #{e.message}", :red
        error_count += 1
      end
      
      # Rate limiting: 2 seconds between requests = 30/min (only if we actually made the call)
      sleep 2 if !skipped && index < users.count - 1
    end
    
    say "\n" + "="*50, :white
    say "✓ Successfully restored: #{success_count}", :green
    say "⏭ Skipped (not found): #{skipped_count}", :yellow if skipped_count > 0
    say "✗ Errors: #{error_count}", :red if error_count > 0
  end
  
  private
  
  class RateLimiter
    def initialize(max_per_minute)
      @max_per_minute = max_per_minute
      @tokens = max_per_minute.to_f
      @last_refill = Time.now
      @mutex = Mutex.new
      @refill_rate = max_per_minute / 60.0 # tokens per second
    end
    
    def wait
      loop do
        sleep_time = nil
        
        @mutex.synchronize do
          now = Time.now
          elapsed = now - @last_refill
          
          # Refill tokens based on elapsed time
          @tokens = [@tokens + (elapsed * @refill_rate), @max_per_minute].min
          @last_refill = now
          
          # If we have a token, use it
          if @tokens >= 1.0
            @tokens -= 1.0
            return
          else
            # Calculate how long to wait for next token
            sleep_time = (1.0 - @tokens) / @refill_rate
          end
        end
        
        # Sleep outside the mutex
        sleep(sleep_time) if sleep_time && sleep_time > 0
      end
    end
  end
  
  def map_profile_fields(profile_data)
    return profile_data unless profile_data.is_a?(Hash)
    
    mapped = profile_data.deep_dup
    fields = mapped.dig('profile', 'fields') || {}
    
    id_map = ProfileField.where.not(from_legacy_field_id: nil, to_legacy_field_id: nil)
      .pluck(:from_legacy_field_id, :to_legacy_field_id)
      .to_h
    
    say "  Found #{id_map.size} field ID mappings (Xf IDs)", :cyan
    
    mapped_fields = {}
    fields.each do |from_id, value|
      to_id = id_map[from_id]
      if to_id
        say "  Mapping #{from_id} → #{to_id}: #{value.dig('value')}", :white
        mapped_fields[to_id] = value
      else
        say "  ⚠ No mapping for #{from_id}, skipping", :yellow
      end
    end
    
    mapped['profile']['fields'] = mapped_fields
    mapped
  end
end
