require "base64"
require "json"
require "openssl"
require "random/secure"
require "uuid"

module JoobQUI::Bootstrap
  # The bootstrap file cannot be read or written. The message names the file or the setting, never a value.
  class Invalid < Exception
  end

  # What the setup wizard saved: the settings a process needs before it can reach PostgreSQL or Redis (the
  # connections, the public URL, the generated secrets) as environment names and values, and the licence key the
  # server got by connecting to JoobQ (`license`, never put in the environment), and the private seed of the
  # installation's Ed25519 key (`installation_key`, base64), which signs its licence check-ins. `config_version` grows
  # with every save, so a `--worker` that joined by token can tell its copy is stale.
  struct Document
    include JSON::Serializable

    getter version : Int32 = 1
    getter config_version : Int64
    getter values : Hash(String, String)
    getter license : String? = nil
    getter installation_key : String? = nil
    # This installation's id in its licence check-ins: random, made once, shared by every process on this data volume,
    # so restarts and replicas are not counted as more installations.
    getter instance_id : String? = nil

    def initialize(@values : Hash(String, String), @config_version : Int64 = 1_i64, @license : String? = nil, @installation_key : String? = nil,
                   @instance_id : String? = nil)
    end

    # The installation key's seed (32 bytes), or nil when there is none or it is malformed.
    def installation_seed : Bytes?
      bytes = Base64.decode(@installation_key || return nil)
      bytes.size == 32 ? bytes : nil
    rescue Base64::Error
      nil
    end

    def inspect(io : IO) : Nil
      io << "Bootstrap::Document(version " << @config_version << ", [redacted])"
    end
  end

  # The encrypted bootstrap file on the data volume (`JOOBQUI_DATA_DIR`, default `/data`): `joobqui.conf`, AES-256-GCM
  # sealed JSON. The key is `JOOBQUI_BOOTSTRAP_KEY` (base64, 32 bytes) when set, else `joobqui.key` next to the file,
  # generated on the first save. A key kept on the same volume protects copies of the file alone (a backup, a log of
  # it), not someone who can read the whole volume: keep the key in `JOOBQUI_BOOTSTRAP_KEY` for that.
  #
  # Standard library only: it runs before anything else is loaded.
  class Store
    FILE     = "joobqui.conf"
    KEY_FILE = "joobqui.key"
    KEY_ENV  = "JOOBQUI_BOOTSTRAP_KEY"
    DIR_ENV  = "JOOBQUI_DATA_DIR"
    BINDING  = "joobqui:bootstrap:v1"

    getter dir : String

    def initialize(@dir : String, @env : Hash(String, String) | ENV.class = ENV)
    end

    def self.default(env : Hash(String, String) | ENV.class = ENV) : Store
      new(env[DIR_ENV]?.try(&.strip.presence) || "/data", env)
    end

    def path : String
      File.join(@dir, FILE)
    end

    def exists? : Bool
      File.exists?(path)
    end

    # The saved document, or nil when there is none. Raises `Invalid` when it is there but cannot be opened.
    def load : Document?
      return nil unless exists?
      key = read_key || raise Invalid.new("#{path} exists but its key is missing (#{KEY_ENV} or #{File.join(@dir, KEY_FILE)})")
      open(File.read(path), key)
    rescue ex : IO::Error
      raise Invalid.new("#{path} cannot be read")
    end

    # Writes *values* and *license* (atomically, mode 0600), with the next config version. The installation key is
    # *installation_key* when given, else the one already saved: a save never drops it, since the portal may require
    # check-ins signed with it. Returns the saved document.
    def save(values : Hash(String, String), license : String? = nil, installation_key : String? = nil) : Document
      current = load
      previous = current.try(&.config_version) || 0_i64
      document = Document.new(values, previous + 1, license, installation_key || current.try(&.installation_key),
        current.try(&.instance_id) || UUID.random.to_s)
      Dir.mkdir_p(@dir, 0o700) unless Dir.exists?(@dir)
      key = read_key || create_key
      write_private(path, seal(document, key))
      document
    rescue ex : IO::Error | File::Error
      raise Invalid.new("#{@dir} is not writable (set #{DIR_ENV} to a writable directory, such as a mounted volume)")
    end

    # The saved document with an instance id, saving one first when an older version saved none; nil without a document.
    # A data volume that cannot be written keeps the document as it is (the caller then falls back to a process id).
    def ensure_instance_id : Document?
      return nil unless exists?
      # Under the lock, re-read: replicas starting together agree on the id the first one saved.
      locked do
        document = load || return nil
        document.instance_id ? document : save(document.values, document.license)
      end
    rescue Invalid
      load
    end

    LOCK_FILE = "joobqui.connect.lock"

    # Runs the block holding an exclusive lock on this data directory (`joobqui.connect.lock`), so processes sharing the
    # volume change the file one at a time. Raises `Invalid` when the directory cannot be written.
    def locked(& : -> T) : T forall T
      Dir.mkdir_p(@dir, 0o700) unless Dir.exists?(@dir)
      File.open(File.join(@dir, LOCK_FILE), "w", perm: 0o600) do |file|
        file.flock_exclusive { yield }
      end
    rescue ex : File::Error
      raise Invalid.new("#{@dir} is not writable (set #{DIR_ENV} to a writable directory, such as a mounted volume)")
    end

    # Whether the directory can take the file (the wizard says so before the admin fills it in).
    def writable? : Bool
      if Dir.exists?(@dir)
        File::Info.writable?(@dir)
      else
        parent = File.dirname(@dir)
        Dir.exists?(parent) && File::Info.writable?(parent)
      end
    end

    def seal(document : Document, key : Bytes) : String
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.encrypt
      cipher.key = key
      iv = Random::Secure.random_bytes(12)
      cipher.iv = iv
      sealed = IO::Memory.new
      sealed.write(cipher.update("#{BINDING}\0#{document.to_json}"))
      sealed.write(cipher.final)
      {v: 1, iv: Base64.strict_encode(iv), tag: Base64.strict_encode(cipher.gcm_tag), data: Base64.strict_encode(sealed.to_slice)}.to_json
    end

    def open(text : String, key : Bytes) : Document
      json = JSON.parse(text)
      raise Invalid.new("#{path} has an unknown format") unless json.as_h? && json["v"]?.try(&.as_i?) == 1
      iv = Base64.decode(json["iv"].as_s)
      tag = Base64.decode(json["tag"].as_s)
      raise Invalid.new("#{path} has an unknown format") unless iv.size == 12 && tag.size == 16
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.decrypt
      cipher.key = key
      cipher.iv = iv
      cipher.gcm_tag = tag
      plain = IO::Memory.new
      plain.write(cipher.update(Base64.decode(json["data"].as_s)))
      plain.write(cipher.final)
      body = plain.to_s
      prefix = "#{BINDING}\0"
      raise Invalid.new("#{path} cannot be opened with this key") unless body.starts_with?(prefix)
      Document.from_json(body[prefix.bytesize..])
    rescue ex : OpenSSL::Error | Base64::Error | JSON::ParseException | KeyError | TypeCastError | ArgumentError
      raise Invalid.new("#{path} cannot be opened with this key (wrong #{KEY_ENV} or #{KEY_FILE}, or the file was changed)")
    end

    # The key from the environment, else from the key file; nil when neither exists.
    def read_key : Bytes?
      if raw = @env[KEY_ENV]?.try(&.strip.presence)
        return decode_key(raw, KEY_ENV)
      end
      file = File.join(@dir, KEY_FILE)
      return nil unless File.exists?(file)
      decode_key(File.read(file).strip, file)
    rescue ex : IO::Error
      raise Invalid.new("#{File.join(@dir, KEY_FILE)} cannot be read")
    end

    private def create_key : Bytes
      key = Random::Secure.random_bytes(32)
      write_private(File.join(@dir, KEY_FILE), Base64.strict_encode(key))
      key
    end

    private def decode_key(raw : String, source : String) : Bytes
      key = Base64.decode(raw)
      raise Invalid.new("#{source} must be 32 bytes, base64 encoded (openssl rand -base64 32)") unless key.size == 32
      key
    rescue Base64::Error
      raise Invalid.new("#{source} must be 32 bytes, base64 encoded (openssl rand -base64 32)")
    end

    # Writes beside the target and renames over it, so a crash never leaves half a file.
    private def write_private(target : String, content : String) : Nil
      temporary = "#{target}.#{Random::Secure.hex(6)}.tmp"
      begin
        File.open(temporary, "w", perm: 0o600) do |file|
          file.print(content)
          file.fsync
        end
        File.chmod(temporary, 0o600)
        File.rename(temporary, target)
      ensure
        File.delete?(temporary)
      end
    end
  end
end
