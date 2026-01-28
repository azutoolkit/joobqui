require "cql"

module JoobQUI
  struct FeedbackRecord
    include CQL::Model(Int64)
    db_context schema: JOOBQ_DB, table: :feedback

    # Categories
    CATEGORY_BUG      = "bug"
    CATEGORY_FEATURE  = "feature"
    CATEGORY_QUESTION = "question"
    CATEGORY_GENERAL  = "general"

    # Status types
    STATUS_NEW      = "new"
    STATUS_REVIEWED = "reviewed"
    STATUS_RESOLVED = "resolved"

    property id : Int64?
    property account_id : Int64
    property category : String
    property message : String
    property status : String = "new"
    property created_at : Time = Time.utc
    property updated_at : Time = Time.utc

    def initialize(@account_id : Int64, @category : String, @message : String)
    end

    def self.find_by_account(account_id : Int64) : Array(FeedbackRecord)
      query.where(account_id: account_id).all
    end

    def self.pending : Array(FeedbackRecord)
      query.where(status: STATUS_NEW).all
    end
  end
end
