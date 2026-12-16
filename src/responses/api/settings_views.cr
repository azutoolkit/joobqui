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

  # A setting that waits for a restart.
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
end
