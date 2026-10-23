require "../../src/joobqui"
require "../api/support"

describe JoobQUI::AccountService do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JOOBQ_DB.build # the tables; the application does this at startup (it only creates what is missing)
  end

  it "signs the account out everywhere when its password changes, and not for other edits" do
    service = JoobQUI::AccountService.new
    tag = Random.rand(1_000_000)
    account = JoobQUI::AccountRecord.new(email: "svc-#{tag}@example.com", username: "svc#{tag}", password: "Passw0rd!svc1")
    account.save
    account = JoobQUI::AccountRecord.find_by!(email: "svc-#{tag}@example.com") # saving does not hand back the id
    key = "joobqui:sessions-ended:#{account.id}"

    service.update(account.id.not_nil!, {:username => "renamed#{tag}"})
    ApiSpec.store.redis.exists(key).should eq(0)

    service.update(account.id.not_nil!, {:password => "An0ther!Passw0rd"})
    ApiSpec.store.redis.exists(key).should eq(1)

    account.delete!
  end
end
