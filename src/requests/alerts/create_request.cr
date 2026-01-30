module JoobQUI
  class Alerts::CreateRequest
    include Azu::Request

    getter name : String
    getter metric : String
    getter operator : String
    getter threshold : String
    getter severity : String
    getter duration : String
    getter queue : String
    getter description : String

    validate name, message: "Rule name is required.", presence: true
    validate metric, message: "Metric is required.", presence: true
    validate operator, message: "Operator is required.", presence: true
    validate threshold, message: "Threshold is required.", presence: true
    validate severity, message: "Severity is required.", presence: true
  end
end
