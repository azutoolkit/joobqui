module JoobQUI
  module Handlers
    # Stripe Webhook Handler
    # Intercepts Stripe webhook requests and processes them before hitting the router
    class StripeWebhook
      include HTTP::Handler

      WEBHOOK_PATH = "/webhooks/stripe"

      def call(context : HTTP::Server::Context)
        if webhook_request?(context)
          handle_webhook(context)
        else
          call_next(context)
        end
      end

      private def webhook_request?(context : HTTP::Server::Context) : Bool
        context.request.path == WEBHOOK_PATH && context.request.method == "POST"
      end

      private def handle_webhook(context : HTTP::Server::Context)
        # Read the raw payload
        payload = context.request.body.try(&.gets_to_end) || ""
        signature = context.request.headers["Stripe-Signature"]?

        # Verify signature
        service = StripeService.new
        unless service.verify_webhook_signature(payload, signature)
          Log.warn { "Invalid Stripe webhook signature" }
          context.response.status_code = 400
          context.response.content_type = "application/json"
          context.response.print({error: "Invalid signature"}.to_json)
          return
        end

        # Parse the event
        event = begin
          JSON.parse(payload)
        rescue ex
          Log.error { "Failed to parse Stripe webhook payload: #{ex.message}" }
          context.response.status_code = 400
          context.response.content_type = "application/json"
          context.response.print({error: "Invalid JSON"}.to_json)
          return
        end

        event_type = event["type"]?.try(&.as_s)
        event_data = event["data"]?.try(&.["object"]?)

        unless event_type && event_data
          Log.error { "Invalid Stripe webhook event structure" }
          context.response.status_code = 400
          context.response.content_type = "application/json"
          context.response.print({error: "Invalid event structure"}.to_json)
          return
        end

        # Process the event
        result = service.handle_webhook_event(event_type, event_data)

        if result["success"] == true
          Log.info { "Stripe webhook processed: #{event_type}" }
          context.response.status_code = 200
          context.response.content_type = "application/json"
          context.response.print({received: true}.to_json)
        else
          Log.error { "Stripe webhook processing failed: #{result["error"]?}" }
          context.response.status_code = 500
          context.response.content_type = "application/json"
          context.response.print({error: result["error"]?}.to_json)
        end
      rescue ex
        Log.error { "Stripe webhook handler error: #{ex.message}" }
        context.response.status_code = 500
        context.response.content_type = "application/json"
        context.response.print({error: "Internal server error"}.to_json)
      end
    end
  end
end
