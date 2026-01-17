# Run Tests Skill

Run Crystal specs for JoobQUI.

## Usage

```
/run-tests [options]
```

## Commands

### Run All Tests

```bash
crystal spec
```

### Run Specific Test File

```bash
crystal spec spec/services/queue_service_spec.cr
```

### Run with Verbose Output

```bash
crystal spec --verbose
```

### Run Specific Line

```bash
crystal spec spec/my_spec.cr:42
```

### Run with Tags

```bash
crystal spec --tag integration
crystal spec --tag ~slow  # Exclude slow tests
```

## Test File Organization

Tests go in `spec/` mirroring `src/` structure:

```
spec/
├── spec_helper.cr
├── services/
│   ├── queue_service_spec.cr
│   └── account_service_spec.cr
├── models/
│   └── account_record_spec.cr
├── endpoints/
│   └── dashboard_spec.cr
└── joobqui_spec.cr
```

## Test Structure

```crystal
require "../spec_helper"

describe JoobQUI::QueueService do
  describe "#stop_queue" do
    it "stops a running queue" do
      service = JoobQUI::QueueService.new
      result = service.stop_queue("test_queue")

      result["success"].should be_true
      result["message"].should eq("Queue stopped")
    end

    it "returns error for invalid queue" do
      service = JoobQUI::QueueService.new
      result = service.stop_queue("nonexistent")

      result["success"].should be_false
      result["error"].should contain("not found")
    end
  end
end
```

## spec_helper.cr Template

```crystal
require "spec"
require "../src/joobqui"

# Test database setup
Spec.before_suite do
  # Setup test database
end

Spec.after_suite do
  # Cleanup
end

# Helper methods
def create_test_account
  JoobQUI::AccountRecord.new(
    email: "test@example.com",
    password: "password123",
    username: "testuser"
  )
end
```

## Common Assertions

```crystal
# Equality
result.should eq(expected)
result.should_not eq(unexpected)

# Truthiness
result.should be_true
result.should be_false
result.should be_nil
result.should_not be_nil

# Types
result.should be_a(String)
result.should be_a(Hash(String, String))

# Contains
array.should contain(item)
string.should contain("substring")

# Raises
expect_raises(Exception) { risky_operation }
expect_raises(MyError, "message") { operation }

# Empty
array.should be_empty
array.should_not be_empty
```

## Running During Development

```bash
# Watch mode (requires additional tool)
crystal spec --verbose

# Quick check single test
crystal spec spec/services/queue_service_spec.cr:15

# Full test suite before commit
crystal spec && echo "All tests passed!"
```
