require "./store"

module JoobQUI::Settings
  # Seals secret settings with the key that seals channel secrets and second factors (`JOOBQUI_SECRETS_KEY`).
  class BoxSealer < Sealer
    def initialize(@box : Api::Notifications::SecretBox = Api::Notifications::SecretBox.from_env)
    end

    def seal(plain : String, binding : String) : String
      @box.seal(plain, binding)
    end

    def open(sealed : String, binding : String) : String
      @box.open(sealed, binding)
    rescue Api::Notifications::SecretBox::Unreadable
      raise Unreadable.new
    end
  end
end
