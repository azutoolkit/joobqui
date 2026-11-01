module JoobQUI
  # Container secrets arrive as files: `NAME_FILE=/run/secrets/name` puts the file's text (trimmed) in `NAME` and
  # drops `NAME_FILE`. A name given both ways is refused, so a stale variable cannot silently win.
  #
  # Pure standard library, because the entry points run it before anything else is required (the configuration
  # reads `ENV` while it loads). Returns what is wrong, or nil; the entry point decides to `abort`.
  module SecretFiles
    # *env* is `ENV` in production; specs pass a Hash.
    def self.load(names : Enumerable(String), env = ENV) : String?
      names.each do |name|
        file = env["#{name}_FILE"]? || next
        return "Set either #{name} or #{name}_FILE." if env.has_key?(name)

        begin
          env[name] = File.read(file).strip
        rescue IO::Error
          return "Cannot read #{name}_FILE."
        end
        env.delete("#{name}_FILE")
      end
      nil
    end
  end
end
