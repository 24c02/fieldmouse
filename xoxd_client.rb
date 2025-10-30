class XOXDClient
    def initialize(url, xoxd_token, xoxc_token)
        @url = url
        @xoxd_token = xoxd_token
        @xoxc_token = xoxc_token
    end

    def _client
        @_client ||= Faraday.new(url: "#{@url}/api") do |f|
            f.request :multipart
            f.request :url_encoded
            f.response :json
            f.headers['Cookie'] = "d=#{@xoxd_token}"
        end
    end

    def get(path)
        response = _client.get(path)
        response.body
    end

    def post(path, params)
        payload = {
            token: @xoxc_token,
            _x_reason: 'profiles-admin-form-container',
            _x_mode: 'online'
        }.merge(params)
        
        response = _client.post(path, payload)
        response.body
    end

    def get_admin_profile_sections = post("users.profile.getAdminSections", {}).dig('result', 'data', 'admin', 'profileAdminSections') || []

    def set_admin_profile_sections(sections_data)
        payload = {
            token: @xoxc_token,
            sections: sections_data.to_json,
            _x_reason: 'profiles-admin-form-container',
            _x_mode: 'online',
            _x_app_name: 'manage'
        }
        
        response = _client.post("users.profile.setAdminSections", payload)
        response.body
    end

    def users_profile_set(user_id, profile_data)
        payload = {
            token: @xoxc_token,
            user: user_id,
            profile: profile_data.to_json,
            _x_reason: 'profile-settings',
            _x_mode: 'online'
        }
        
        response = _client.post("users.profile.set", payload)
        response.body
    end

end