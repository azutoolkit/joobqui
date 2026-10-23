module JoobQUI::Api::Sso
  # An account as single sign-on sees it. `subject` and `issuer` are who the provider says this is, once linked.
  record Person, id : Int64, email : String, username : String, role : Role, active : Bool, subject : String?, issuer : String? do
    # The row an erasure leaves: nobody may sign in as it, whatever the provider says.
    def erased? : Bool
      email.matches?(/\Aerased-\d+@invalid\z/)
    end
  end

  # The accounts single sign-on reads and writes. The database one is `JoobQUI::SsoAccounts`.
  abstract class Accounts
    # An account with this email exists already.
    class EmailTaken < Exception
    end

    abstract def by_subject(issuer : String, subject : String) : Person?
    abstract def by_email(email : String) : Person?
    # Ties the account to the provider's subject, only if it has none yet; false when it has one (or is gone).
    abstract def link(id : Int64, issuer : String, subject : String) : Bool
    # A new, active account with a password nobody knows, already tied to the subject. `EmailTaken` when the email is used.
    abstract def create(email : String, username : String, role : Role, issuer : String, subject : String) : Person
    # Like a change by an admin: the account's sessions end, and the last active admin cannot be demoted
    # (`Directory::LastAdmin`).
    abstract def change_role(id : Int64, role : Role) : Nil
  end

  # Keeps accounts in memory; for specs.
  class MemoryAccounts < Accounts
    getter people = [] of Person
    getter ended = [] of Int64
    @next = 0_i64

    def add(email : String, role : Role = Role::Viewer, active : Bool = true, subject : String? = nil, issuer : String? = nil) : Person
      @next += 1
      Person.new(@next, email, email.partition('@').first, role, active, subject, issuer).tap { |person| @people << person }
    end

    def by_subject(issuer : String, subject : String) : Person?
      @people.find { |person| person.issuer == issuer && person.subject == subject }
    end

    def by_email(email : String) : Person?
      @people.find { |person| person.email == email }
    end

    def link(id : Int64, issuer : String, subject : String) : Bool
      index = @people.index { |person| person.id == id && person.subject.nil? } || return false
      @people[index] = @people[index].copy_with(subject: subject, issuer: issuer)
      true
    end

    def create(email : String, username : String, role : Role, issuer : String, subject : String) : Person
      raise EmailTaken.new if by_email(email)

      @next += 1
      Person.new(@next, email, username, role, true, subject, issuer).tap { |person| @people << person }
    end

    def change_role(id : Int64, role : Role) : Nil
      index = @people.index { |person| person.id == id } || return
      current = @people[index]
      raise Directory::LastAdmin.new if current.role.admin? && !role.admin? && current.active && @people.none? { |other| other.id != id && other.role.admin? && other.active }

      @people[index] = current.copy_with(role: role)
      @ended << id
    end
  end
end
