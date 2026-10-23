module JoobQUI::Api::Sso
  # An account as single sign-on sees it. `subject` and `issuer` are who the provider says this is, once linked.
  # An erased account (`AccountGovernance`) has no subject or issuer any more and is inactive, so it is neither found by the
  # provider's subject nor allowed in.
  # `role_locked`: an admin set the role by hand, so the provider's groups no longer change it. `email_verified`: the address
  # was confirmed (an account made by sign-up that never was cannot be claimed by someone who controls the address).
  record Person, id : Int64, email : String, username : String, role : Role, active : Bool, subject : String?, issuer : String?,
    role_locked : Bool = false, email_verified : Bool = true

  # The accounts single sign-on reads and writes. The database one is `JoobQUI::SsoAccounts`.
  abstract class Accounts
    # An account with this email exists already.
    class EmailTaken < Exception
    end

    abstract def by_subject(issuer : String, subject : String) : Person?
    abstract def by_email(email : String) : Person?
    # Ties the account to the provider's subject, only if it has none yet; false when it has one (or is gone).
    abstract def link(id : Int64, issuer : String, subject : String) : Bool
    # Ties an account that was made with a password to the subject, for `JOOBQUI_OIDC_LINK_BY_EMAIL`. Someone may have made
    # that account (or planted a password, a second factor or a token on it) before its real owner ever signed in through
    # the provider, so the same call takes everything they could have set up: the password becomes one nobody knows, the
    # second factor and its recovery codes go, the tokens the account made are revoked and its sessions end. False when
    # the account has a subject already (or is gone).
    abstract def link_existing(id : Int64, issuer : String, subject : String) : Bool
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

    def add(email : String, role : Role = Role::Viewer, active : Bool = true, subject : String? = nil, issuer : String? = nil,
            role_locked : Bool = false, email_verified : Bool = true) : Person
      @next += 1
      Person.new(@next, email, email.partition('@').first, role, active, subject, issuer, role_locked, email_verified).tap { |person| @people << person }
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

    getter reset = [] of Int64 # accounts whose password, factor, tokens and sessions link_existing took

    def link_existing(id : Int64, issuer : String, subject : String) : Bool
      return false unless link(id, issuer, subject)

      @reset << id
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
