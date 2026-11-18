# Wire shapes of the Settings page. A secret's value is never sent: only whether it is set. Times are Unix milliseconds.
module JoobQUI::Api::Views
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SettingGroup, id : String, label : String, critical : Bool do
    include JSON::Serializable
  end

  # One setting. `source` is where its value comes from now: `environment` (locked: the operator's environment sets
  # it), `file` (the bootstrap file on the data volume), `database`, or `default`. `value` is nil for a secret and for a
  # setting at its default; `set` says whether a value (secret or not) is there. `pending_restart` means a saved value
  # differs from the one this process started with and waits for a restart.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Setting, name : String, group : String, label : String, type : String, help : String, store : String,
    apply : String, editable : Bool, locked : Bool, secret : Bool, set : Bool, value : String?, default : String?,
    source : String, options : Array(String), min : Int64?, max : Int64?, pending_restart : Bool,
    updated_at : Int64?, updated_by : String?, not_applied : String? = nil do
    include JSON::Serializable
  end

  # A saved value this start left out (with it the server would not have started), or a value the start changed to fail
  # closed because of one: why, and what that means for this run.
  record NotApplied, name : String, reason : String, effect : String do
    include JSON::Serializable
  end

  # A setting that waits for a restart (`name` is `licence` for a licence connected since the start).
  record PendingSetting, name : String, label : String do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  # `boot_id` changes with every start of the instance that answered (the console waits for it after a restart).
  record SettingsList, groups : Array(SettingGroup), items : Array(Setting), pending_restart : Array(PendingSetting),
    unreadable : Array(String), boot_id : String, not_applied : Array(NotApplied) = [] of NotApplied do
    include JSON::Serializable
  end

  # What a connection test found. The message never holds a password or a URL.
  record SettingTest, ok : Bool, message : String do
    include JSON::Serializable
  end

  record Restarting, restarting : Bool do
    include JSON::Serializable
  end

  # A device-code reconnect started from the console: the code to approve on the portal, and how it is going
  # (`pending`, `connected`, `denied`, `expired`, `failed`, `cancelled`).
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Reconnect, status : String, user_code : String, verification_uri : String, verification_uri_complete : String,
    expires_in : Int32, error : String? do
    include JSON::Serializable
  end

  # The licence this server is connected with (never the key). `last_check_in` is this process's last successful
  # check-in; `signed_check_ins` whether it signs them with its installation key; `restart_pending` that the saved
  # licence differs from the one this process runs under.
  #
  # `trial`: the server is not connected and runs on its organization's 14-day trial Pro key (trial mode); `status`
  # is then `trial` or `expired`, and connecting a paid licence replaces it.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Licence, connected : Bool, organization_id : String?, organization_name : String?, deployment_id : String?,
    tier : String?, status : String?, eligible : Bool?, origin : String?, last_check_in : Int64?,
    signed_check_ins : Bool, restart_pending : Bool, reconnect : Reconnect?, trial : LicenceTrial? = nil do
    include JSON::Serializable
  end

  # When the trial key ends (Unix ms) and whether it has.
  record LicenceTrial, expires_at : Int64, ended : Bool do
    include JSON::Serializable
  end
end
